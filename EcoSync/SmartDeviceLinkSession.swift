import ExternalAccessory
import Foundation
import SmartDeviceLink

@MainActor
final class SmartDeviceLinkSession: NSObject, SDLSession, SDLManagerDelegate {
  private var manager: SDLManager?
  private var observations: [NSObjectProtocol] = []
  private var onEvent: ((SessionEvent) -> Void)?
  private var onStop: (() -> Void)?
  private var dispatcher: AnyObject?
  private var isReady = false
  private var lostTransport = false
  private var managerStopped = false
  private var didAttemptMenu = false
  private var transportGeneration = 0
  private var systemSoftwareVersion: String?
  private var reportedCapabilities: [DiagnosticField] = []
  private let menuCommandID: UInt32 = 1

  func start(configuration: ConnectionConfiguration, onEvent: @escaping (SessionEvent) -> Void) {
    self.onEvent = onEvent
    let lifecycle: SDLLifecycleConfiguration
    switch configuration {
    case .emulator(let host, let port):
      lifecycle = SDLLifecycleConfiguration(appName: "EcoSync", fullAppId: "1234", ipAddress: host, port: port)
    case .vehicle(let appID):
      lifecycle = SDLLifecycleConfiguration(appName: "EcoSync", fullAppId: appID)
      reportAccessoryVisibility()
    }
    lifecycle.language = .esMx
    lifecycle.languagesSupported = [.esMx]
    lifecycle.allowedSecondaryTransports = []

    let logging = SDLLogConfiguration.default()
    logging.globalLogLevel = .off
    let config = SDLConfiguration(
      lifecycle: lifecycle, lockScreen: .disabled(), logging: logging,
      streamingMedia: nil, fileManager: nil, encryption: nil
    )
    let manager = SDLManager(configuration: config, delegate: self)
    self.manager = manager
    observeSDK()
    manager.start { [weak self] success, error in
      DispatchQueue.main.async {
        self?.handleReady(success: success, error: error)
      }
    }
  }

  func stop(completion: @escaping () -> Void) {
    onEvent = nil
    onStop = completion
    for observation in observations {
      NotificationCenter.default.removeObserver(observation)
    }
    observations.removeAll()
    if managerStopped {
      finishStopping()
    } else {
      manager?.stop()
    }
  }

  private func finishStopping() {
    let completion = onStop
    onStop = nil
    manager = nil
    completion?()
  }

  private func reportAccessoryVisibility() {
    let declared = Set(Bundle.main.object(forInfoDictionaryKey: "UISupportedExternalAccessoryProtocols") as? [String] ?? [])
    let matches = EAAccessoryManager.shared().connectedAccessories
      .flatMap(\.protocolStrings)
      .filter(declared.contains)
    if matches.isEmpty {
      onEvent?(.diagnostic("iOS no muestra protocolos iAP compatibles en los accesorios conectados al iniciar la prueba."))
    } else {
      onEvent?(.diagnostic("Protocolos iAP visibles para EcoSync: \(Set(matches).sorted().joined(separator: ", "))."))
    }
  }

  private func observeSDK() {
    let names: [Notification.Name] = [
      SDLTransportDidConnect, SDLTransportDidDisconnect, SDLTransportConnectError,
      SDLRPCServiceDidConnect, SDLRPCServiceConnectionDidError,
      SDLDidReceiveRegisterAppInterfaceResponse, .SDLDidReceiveSystemCapabilityUpdated
    ]
    observations = names.map { name in
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
        // SDK notifications originate on SDK queues. Never wait on the main queue from there.
        DispatchQueue.main.async {
          self?.receive(notification)
        }
      }
    }
  }

  private func receive(_ notification: Notification) {
    guard onEvent != nil, let source = notification.object as AnyObject? else { return }
    // The SDK posts its public notifications through one dispatcher for this manager.
    if let dispatcher, dispatcher !== source { return }
    dispatcher = source

    switch notification.name {
    case SDLTransportDidConnect:
      lostTransport = false
      onEvent?(.transportConnected)
    case SDLTransportDidDisconnect:
      lostTransport = true
      isReady = false
      didAttemptMenu = false
      systemSoftwareVersion = nil
      reportedCapabilities = []
      transportGeneration += 1
      onEvent?(.disconnected)
    case SDLTransportConnectError:
      let reason = errorCode(notification.userInfo?[SDLNotificationUserInfoObject] as? Error)
      if manager?.configuration.lifecycleConfig.tcpDebugMode == true, !isReady {
        onEvent?(.failed("Falló el transporte TCP (\(reason))."))
      } else {
        onEvent?(.transportIssue("SDL reportó un error de transporte (\(reason))."))
      }
    case SDLRPCServiceDidConnect:
      onEvent?(.registering)
    case SDLRPCServiceConnectionDidError:
      let reason = errorCode(notification.userInfo?[SDLNotificationUserInfoObject] as? Error)
      onEvent?(.failed("SDL no pudo abrir el servicio RPC (\(reason))."))
    case SDLDidReceiveRegisterAppInterfaceResponse:
      guard let response = notification.userInfo?[SDLNotificationUserInfoObject] as? SDLRegisterAppInterfaceResponse else { return }
      let code = response.resultCode.rawValue.rawValue
      if response.success.boolValue {
        onEvent?(.registrationAccepted(code))
      } else {
        onEvent?(.registrationRejected(code))
      }
    case .SDLDidReceiveSystemCapabilityUpdated:
      if isReady { refreshCapabilitiesAndMenu() }
    default:
      break
    }
  }

  private func handleReady(success: Bool, error: Error?) {
    guard onEvent != nil else { return }
    guard success, let response = manager?.registerResponse, response.success.boolValue else {
      onEvent?(.failed("SDL no completó el registro (\(errorCode(error)))."))
      return
    }
    isReady = true
    onEvent?(.registrationAccepted(response.resultCode.rawValue.rawValue))
    onEvent?(.diagnostic("La sesión SDL está lista para consultar capacidades."))
    refreshCapabilitiesAndMenu()
  }

  private func refreshCapabilitiesAndMenu() {
    guard isReady, let manager else { return }
    let capabilityManager = manager.systemCapabilityManager
    let window = capabilityManager.defaultMainWindowCapability
    let displays = capabilityManager.displays?.compactMap(\.displayName) ?? []
    var fields: [DiagnosticField] = []
    if let version = manager.registerResponse?.sdlMsgVersion {
      let versionParts = [version.majorVersion, version.minorVersion, version.patchVersion].compactMap { $0?.stringValue }
      fields.append(.init(id: "Versión RPC", value: versionParts.joined(separator: ".")))
    }
    if let systemSoftwareVersion {
      fields.append(.init(id: "Software del sistema", value: systemSoftwareVersion))
    }
    if !displays.isEmpty {
      fields.append(.init(id: "Pantallas", value: displays.joined(separator: ", ")))
    }
    let templates = window?.templatesAvailable ?? []
    if !templates.isEmpty {
      fields.append(.init(id: "Plantillas", value: templates.joined(separator: ", ")))
    }
    let buttons = window?.buttonCapabilities ?? []
    if !buttons.isEmpty {
      fields.append(.init(id: "Botones anunciados", value: buttons.map { $0.name.rawValue.rawValue }.joined(separator: ", ")))
    }
    if let layouts = window?.menuLayoutsAvailable, !layouts.isEmpty {
      fields.append(.init(id: "Diseños de menú", value: layouts.map { $0.rawValue.rawValue }.joined(separator: ", ")))
    }
    if let level = manager.hmiLevel {
      fields.append(.init(id: "Nivel de interfaz (HMI)", value: level.rawValue.rawValue))
    }
    if reportedCapabilities != fields {
      reportedCapabilities = fields
      onEvent?(.capabilities(fields))
    }

    guard manager.hmiLevel == .full, !didAttemptMenu else { return }
    // Before display capabilities included menu layouts, AddCommand was also used for text menus.
    if let layouts = window?.menuLayoutsAvailable {
      guard !layouts.isEmpty else {
        onEvent?(.diagnostic("El sistema anunció una lista vacía de diseños de menú."))
        return
      }
    } else {
      guard window != nil, !displays.isEmpty || !templates.isEmpty || !buttons.isEmpty else {
        onEvent?(.diagnostic("Sin capacidades anunciadas para la ventana principal. Menú pendiente."))
        return
      }
    }
    didAttemptMenu = true
    addMenuEntry(using: manager)
  }

  private func addMenuEntry(using manager: SDLManager) {
    let title = "EcoSync — Conectado"
    let generation = transportGeneration
    let menu = SDLMenuParams(menuName: title)
    let command = SDLAddCommand(cmdID: menuCommandID, menuParams: menu, vrCommands: nil, cmdIcon: nil, secondaryImage: nil)
    command.handler = { [weak self] selection in
      DispatchQueue.main.async {
        guard let self, self.isReady, self.transportGeneration == generation else { return }
        self.onEvent?(.diagnostic("Se seleccionó «\(title)» (\(selection.triggerSource.rawValue.rawValue))."))
      }
    }
    onEvent?(.diagnostic("Se solicitó «\(title)» mediante AddCommand."))
    manager.send(request: command) { [weak self] _, response, error in
      DispatchQueue.main.async {
        guard let self, self.isReady, self.transportGeneration == generation else { return }
        if let response {
          let result = response.resultCode.rawValue.rawValue
          self.onEvent?(.diagnostic(response.success.boolValue
            ? "El sistema aceptó «\(title)» (\(result))."
            : "El sistema rechazó el menú (\(result))."))
        } else {
          self.onEvent?(.diagnostic("AddCommand terminó sin respuesta (\(self.errorCode(error)))."))
        }
      }
    }
  }

  nonisolated func hmiLevel(_ oldLevel: SDLHMILevel, didChangeToLevel newLevel: SDLHMILevel) {
    DispatchQueue.main.async { [weak self] in
      self?.refreshCapabilitiesAndMenu()
    }
  }

  nonisolated func didReceiveSystemInfo(_ systemInfo: SDLSystemInfo) -> Bool {
    let version = systemInfo.systemSoftwareVersion
    DispatchQueue.main.async { [weak self] in
      self?.systemSoftwareVersion = version
    }
    return true
  }

  nonisolated func managerDidDisconnect() {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      if self.onStop != nil {
        self.finishStopping()
      } else if !self.lostTransport {
        self.managerStopped = true
        self.onEvent?(.failed("SDL cerró la sesión. Revisa la etapa anterior en la bitácora."))
      }
    }
  }

  private func errorCode(_ error: Error?) -> String {
    guard let error = error as NSError? else { return "sin código adicional" }
    return "\(error.domain) \(error.code)"
  }
}

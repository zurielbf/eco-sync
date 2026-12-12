import Foundation
import SmartDeviceLink

@MainActor
final class SmartDeviceLinkSession: NSObject, SDLSession, SDLManagerDelegate {
  private var manager: SDLManager?
  private var connectionMode = ConnectionMode.vehicle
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
  private weak var driving: DrivingScreenPresenter?
  private weak var graphics: GraphicsProbe?
  private var modernDisplayReported = false
  private var requestedModernDisplay = false
  private var didApplyDrivingFrame = false
  private var didDispatchDrivingFrame = false
  private var drivingHMI = DrivingHMIStatus()
  private var lastExplicitContext: String?
  private var distraction: String?
  private var reportedDisplaySummary: [DiagnosticField] = []
  private let menuCommandID: UInt32 = 1

  func bindDrivingScreen(_ presenter: DrivingScreenPresenter) {
    driving = presenter
  }

  func bindGraphicsProbe(_ probe: GraphicsProbe) { graphics = probe }

  func start(configuration: ConnectionConfiguration, onEvent: @escaping (SessionEvent) -> Void) {
    self.onEvent = onEvent
    connectionMode = configuration.mode
    let lifecycle = Self.lifecycleConfiguration(for: configuration)
    if configuration.mode == .vehicle { reportAccessoryVisibility() }
    let type = lifecycle.appType.rawValue.rawValue
    onEvent(.diagnostic("Registro SDL: tipo=\(type), isMediaApp=\(lifecycle.isMedia)."))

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

  static func lifecycleConfiguration(for configuration: ConnectionConfiguration) -> SDLLifecycleConfiguration {
    let lifecycle: SDLLifecycleConfiguration
    switch configuration {
    case .emulator(let host, let port):
      lifecycle = SDLLifecycleConfiguration(appName: "EcoSync", fullAppId: ConnectionConfiguration.developmentAppID,
                                            ipAddress: host, port: port)
    case .vehicle(let appID, _):
      lifecycle = SDLLifecycleConfiguration(appName: "EcoSync", fullAppId: appID)
    }
    if configuration.profile == .media {
      // SDL 7.6.1 derives RegisterAppInterface.isMediaApp from the MEDIA type.
      lifecycle.appType = .media
    }
    lifecycle.language = .esMx
    lifecycle.languagesSupported = [.esMx]
    lifecycle.allowedSecondaryTransports = []
    return lifecycle
  }

  func stop(completion: @escaping () -> Void) {
    graphics?.detach()
    driving?.disconnect()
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
    let declared = AccessoryDiscoveryService.protocolDeclarations()
    let matches = SystemExternalAccessorySource().connectedAccessories
      .flatMap { $0.matchingProtocols(declared: declared) }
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
      SDLDidReceiveRegisterAppInterfaceResponse, .SDLDidReceiveSystemCapabilityUpdated,
      .SDLDidChangeHMIStatus, .SDLDidChangeDriverDistractionState,
      .SDLDidChangePermissions, .SDLDidReceiveButtonPress, .SDLDidReceiveButtonEvent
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
      modernDisplayReported = false
      requestedModernDisplay = false
      didApplyDrivingFrame = false
      didDispatchDrivingFrame = false
      drivingHMI = DrivingHMIStatus()
      lastExplicitContext = nil
      distraction = nil
      reportedDisplaySummary = []
      graphics?.detach()
      driving?.disconnect()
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
      let update = notification.userInfo?[SDLNotificationUserInfoObject] as? SDLOnSystemCapabilityUpdated
      if update?.systemCapability.displayCapabilities != nil { modernDisplayReported = true }
      if isReady { refreshCapabilitiesAndMenu() }
    case .SDLDidChangeHMIStatus:
      guard let status = notification.userInfo?[SDLNotificationUserInfoObject] as? SDLOnHMIStatus,
            let hmi = Self.drivingStatus(from: status) else { return }
      if hmi != drivingHMI {
        drivingHMI = hmi
        if let context = hmi.context { lastExplicitContext = context }
        onEvent?(.diagnostic(
          "OnHMIStatus principal: HMI=\(hmi.level ?? "ausente"), contexto=\(hmi.context ?? "ausente"), audio=\(hmi.audio ?? "ausente")."
        ))
      }
      if isReady { refreshCapabilitiesAndMenu() }
    case .SDLDidChangeDriverDistractionState:
      guard let event = notification.userInfo?[SDLNotificationUserInfoObject] as? SDLOnDriverDistraction,
            let state = event.parameters["state"] as? String else { return }
      if distraction != state {
        distraction = state
        onEvent?(.diagnostic("Restricción de distracción SDL: \(state)."))
      }
      if isReady { refreshCapabilitiesAndMenu() }
    case .SDLDidChangePermissions:
      if isReady { refreshCapabilitiesAndMenu() }
    case .SDLDidReceiveButtonPress:
      if isReady, let press = notification.userInfo?[SDLNotificationUserInfoObject] as? SDLOnButtonPress {
        onEvent?(.diagnostic("SDL OnButtonPress: \(press.buttonName.rawValue.rawValue) (\(press.buttonPressMode.rawValue.rawValue))."))
      }
    case .SDLDidReceiveButtonEvent:
      if isReady, let event = notification.userInfo?[SDLNotificationUserInfoObject] as? SDLOnButtonEvent {
        onEvent?(.diagnostic("SDL OnButtonEvent: \(event.buttonName.rawValue.rawValue) (\(event.buttonEventMode.rawValue.rawValue))."))
      }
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
    driving?.connect(onBlockers: { [weak self] blockers in
      let message = blockers.isEmpty ? "Show habilitado." : "Show retenido: \(blockers.joined(separator: " · "))."
      self?.onEvent?(.diagnostic(message))
    }, onVisualFailure: { [weak self] reason in
      self?.graphics?.rejectVisual(reason)
    }, onVisualAccepted: { [weak self] mode in
      self?.graphics?.recordVisualAcceptance(mode)
    }) { [weak self] frame, completion in
      guard let self else {
        completion(.init(message: "La sesión SDL se cerró", dispatched: false))
        return
      }
      self.sendDrivingFrame(frame, completion: completion)
    }
    if let manager {
      graphics?.attach(manager: manager, driving: driving, mode: connectionMode, blockers: { [weak self, weak manager] in
        guard let self, self.isReady, let manager else { return ["Sesión SDL no disponible"] }
        return self.drivingDisplay(manager: manager).blockers
      }, log: { [weak self] message in
        guard let self else { return }
        let level = self.drivingHMI.level ?? "ausente"
        let context = self.drivingHMI.context ?? "ausente"
        self.onEvent?(.diagnostic("Gráficos · HMI=\(level), contexto=\(context) · \(message)"))
      })
    }
    onEvent?(.registrationAccepted(response.resultCode.rawValue.rawValue))
    onEvent?(.diagnostic("La sesión SDL está lista para consultar capacidades."))
    refreshCapabilitiesAndMenu()
  }

  private func refreshCapabilitiesAndMenu() {
    guard isReady, let manager else { return }
    let capabilityManager = manager.systemCapabilityManager
    requestModernDisplayIfAllowed(manager: manager)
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
    // Before DISPLAY capability updates, only trust fields actually supplied by the legacy peer.
    let legacyDisplay = modernDisplayReported ? nil : manager.registerResponse?.displayCapabilities
    let textFields = modernDisplayReported ? window?.textFields ?? [] : legacyDisplay?.textFields ?? []
    let drivingFields = Self.drivingFields(from: textFields)
    let newDiagnostics = drivingDiagnostics(
      manager: manager, window: window, textFields: textFields,
      displayReported: modernDisplayReported || legacyDisplay != nil, drivingFields: drivingFields
    )
    fields += newDiagnostics
    let snapshot = fields.filter { field in
      ["Versión RPC", "Plantillas", "Campos de texto (ancho × filas)", "Límites de texto usados",
       "Tipos de imagen", "Campos de imagen", "Gráficos dinámicos", "Pulsaciones anunciadas",
       "Navegación nativa", "RPC de navegación permitidos ahora"].contains(field.id)
    }
    if snapshot != reportedDisplaySummary {
      reportedDisplaySummary = snapshot
      onEvent?(.diagnostic(snapshot.map { "\($0.id): \($0.value)" }.joined(separator: " · ")))
    }
    let display = drivingDisplay(manager: manager, fields: drivingFields)
    graphics?.advanceVisualTransition()
    driving?.updateDisplay(display)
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

  private func requestModernDisplayIfAllowed(manager: SDLManager) {
    let capabilities = manager.systemCapabilityManager
    guard !modernDisplayReported, !requestedModernDisplay,
          capabilities.hmiCapabilities?.displays?.boolValue == true,
          manager.permissionManager.isRPCNameAllowed(.getSystemCapability) else { return }
    requestedModernDisplay = true
    let generation = transportGeneration
    capabilities.updateCapabilityType(.displays) { [weak self] error, _ in
      DispatchQueue.main.async {
        guard let self, self.isReady, self.transportGeneration == generation, self.onEvent != nil else { return }
        if error == nil {
          self.modernDisplayReported = true
          self.refreshCapabilitiesAndMenu()
        }
      }
    }
  }

  static func drivingFields(from fields: [SDLTextField]) -> [DrivingTextField] {
    let names: [SDLTextFieldName] = [.mainField1, .mainField2, .mainField3, .mainField4]
    return names.enumerated().compactMap { index, name in
      guard let field = fields.first(where: { $0.name == name }), field.width.intValue > 0, field.rows.intValue > 0
      else { return nil }
      let encoding: DrivingTextField.Encoding
      switch field.characterSet {
      case .utf8: encoding = .utf8
      case .iso88591: encoding = .latin1
      default: encoding = .ascii
      }
      return DrivingTextField(number: index + 1, width: min(field.width.intValue, 500), encoding: encoding)
    }
  }

  private func drivingDiagnostics(
    manager: SDLManager, window: SDLWindowCapability?, textFields: [SDLTextField],
    displayReported: Bool, drivingFields: [DrivingTextField]
  ) -> [DiagnosticField] {
    let capabilities = manager.systemCapabilityManager
    let permissions = manager.permissionManager
    let fieldNames = textFields.map {
      "\($0.name.rawValue.rawValue): \($0.width.intValue) × \($0.rows.intValue), \($0.characterSet.rawValue.rawValue)"
    }
    let imageTypes = displayReported ? window?.imageTypeSupported?.map { $0.rawValue.rawValue } ?? [] : []
    let imageFields = displayReported ? window?.imageFields?.map { $0.name.rawValue.rawValue } ?? [] : []
    let limits = drivingFields.map { "mainField\($0.number): \($0.width)" }
    let navRPCs: [SDLRPCFunctionName] = [.sendLocation, .getWayPoints, .showConstantTBT]
    let permitted = navRPCs.filter(permissions.isRPCNameAllowed).map { $0.rawValue.rawValue }
    let buttons: [String] = window?.buttonCapabilities?.map {
      let short = $0.shortPressAvailable.boolValue ? "corta" : ""
      let long = $0.longPressAvailable.boolValue ? "larga" : ""
      let raw = $0.upDownAvailable.boolValue ? "presión/liberación" : ""
      return "\($0.name.rawValue.rawValue) [\([short, long, raw].filter { !$0.isEmpty }.joined(separator: ", "))]"
    } ?? []
    return [
      .init(id: "Campos de texto (ancho × filas)", value: announced(fieldNames)),
      .init(id: "Límites de texto usados", value: announced(limits)),
      .init(id: "Tipos de imagen", value: announced(imageTypes)),
      .init(id: "Campos de imagen", value: announced(imageFields)),
      .init(id: "Gráficos dinámicos", value: imageTypes.contains("DYNAMIC") ? "Anunciados" : "Sin anuncio"),
      .init(id: "Pulsaciones anunciadas", value: announced(buttons)),
      .init(id: "Navegación nativa", value: capabilities.hmiCapabilities?.navigation.map { $0.boolValue ? "Anunciada" : "No disponible" } ?? "Sin anuncio"),
      .init(id: "RPC de navegación permitidos ahora", value: announced(permitted)),
      .init(id: "Permiso actual de SubscribeButton", value: permissions.isRPCNameAllowed(.subscribeButton) ? "Sí" : "Sin permiso informado"),
      .init(id: "Contexto HMI (OnHMIStatus)", value: drivingHMI.context ?? "Ausente"),
      .init(id: "Estado de audio SDL", value: drivingHMI.audio ?? "Ausente"),
      .init(id: "Restricción de distracción SDL", value: distraction ?? "Sin informar")
    ]
  }

  private func announced(_ values: [String]) -> String {
    values.isEmpty ? "Sin anuncio" : values.joined(separator: ", ")
  }

  static func drivingStatus(from notification: SDLOnHMIStatus) -> DrivingHMIStatus? {
    guard (notification.windowID?.intValue ?? 0) == 0 else { return nil }
    // SDLManager's 7.6.1 context/audio accessors do not forward the lifecycle manager's values.
    // Read the wire fields without importing a missing value through a nonnull enum getter.
    return DrivingHMIStatus(
      level: notification.parameters["hmiLevel"] as? String,
      context: notification.parameters["systemContext"] as? String,
      audio: notification.parameters["audioStreamingState"] as? String
    )
  }

  private func drivingDisplay(manager: SDLManager, fields: [DrivingTextField] = []) -> DrivingDisplay {
    let version = manager.registerResponse?.sdlMsgVersion
    var hmi = drivingHMI
    if manager.hmiLevel != .full {
      hmi.level = manager.hmiLevel?.rawValue.rawValue
    }
    return DrivingDisplay(
      fields: fields, hmi: hmi, showAllowed: manager.permissionManager.isRPCNameAllowed(.show),
      isRPC42: version?.majorVersion.intValue == 4 && version?.minorVersion.intValue == 2,
      distraction: distraction, lastExplicitContext: lastExplicitContext
    )
  }

  private func sendDrivingFrame(_ frame: DrivingFrame, completion: @escaping (DrivingShowFailure?) -> Void) {
    guard isReady, let manager else {
      completion(.init(message: "Show retenido: la sesión SDL no está lista.", dispatched: false))
      return
    }
    let blockers = drivingDisplay(manager: manager).blockers
    guard blockers.isEmpty else {
      completion(.init(message: "Show retenido: \(blockers.joined(separator: " · ")).", retryable: true, dispatched: false))
      return
    }
    guard let artwork = frame.artwork else {
      performDrivingShow(frame, image: nil, completion: completion)
      return
    }
    guard let graphics else {
      completion(.init(message: "No está disponible el adaptador gráfico", dispatched: false))
      return
    }
    let generation = transportGeneration
    let started = ProcessInfo.processInfo.systemUptime
    graphics.resolveVisual(artwork) { [weak self] image in
      guard let self, generation == self.transportGeneration else { return }
      if self.isReady, let manager = self.manager, !self.drivingDisplay(manager: manager).blockers.isEmpty {
        completion(.init(message: "Show gráfico retenido por HMI o permiso SDL", retryable: true, dispatched: false))
      } else if let image {
        guard ProcessInfo.processInfo.systemUptime - started <= 4,
              let latest = self.driving?.latestFrame(for: frame) else {
          completion(.init(message: "La navegación o la pista cambió durante la carga",
                           retryable: true, dispatched: false, stalledArtwork: true))
          self.graphics?.advanceVisualTransition()
          return
        }
        self.performDrivingShow(latest, image: image, completion: completion)
      } else {
        completion(.init(message: "SYNC no confirmó la carga del PNG", dispatched: false))
      }
      self.graphics?.advanceVisualTransition()
    }
  }

  private func performDrivingShow(_ frame: DrivingFrame, image: SDLImage?,
                                  completion: @escaping (DrivingShowFailure?) -> Void) {
    guard isReady, let manager else {
      completion(.init(message: "Show retenido: la sesión SDL no está lista.", dispatched: false))
      return
    }
    let display = drivingDisplay(manager: manager)
    guard display.blockers.isEmpty else {
      completion(.init(message: "Show retenido: \(display.blockers.joined(separator: " · ")).",
                       retryable: true, dispatched: false))
      return
    }
    let rpc = SDLShow()
    rpc.graphic = image
    for line in frame.lines {
      switch line.id {
      case 1: rpc.mainField1 = line.text
      case 2: rpc.mainField2 = line.text
      case 3: rpc.mainField3 = line.text
      case 4: rpc.mainField4 = line.text
      default: break
      }
    }
    if !didDispatchDrivingFrame {
      didDispatchDrivingFrame = true
      let context = display.hmi.context ?? "ausente (compatibilidad RPC 4.2)"
      onEvent?(.diagnostic("Primer Show enviado al SDK: HMI=FULL, contexto=\(context), campos=\(frame.lines.count)."))
    }
    let generation = transportGeneration
    driving?.recordSDKShowDispatch(frame)
    manager.send(request: rpc) { [weak self] _, response, error in
      DispatchQueue.main.async {
        guard let self, self.isReady, generation == self.transportGeneration, self.onEvent != nil else { return }
        if response?.success.boolValue == true {
          if !self.didApplyDrivingFrame {
            self.didApplyDrivingFrame = true
            self.onEvent?(.diagnostic("SYNC aceptó el primer Show de conducción."))
          }
          completion(nil)
        } else {
          let code = response?.resultCode.rawValue.rawValue ?? self.errorCode(error)
          let failure = DrivingShowFailure.fromSDL(code: code, receivedResponse: response != nil)
          self.onEvent?(.diagnostic(failure.message))
          completion(failure)
        }
        self.graphics?.advanceVisualTransition()
      }
    }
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
      self?.onEvent?(.diagnostic("Nivel HMI: \(oldLevel.rawValue.rawValue) → \(newLevel.rawValue.rawValue)."))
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

import Foundation
import SmartDeviceLink

// Capture SDK capability objects on the callback queue. In SDK 7.6.1
// defaultMainWindowCapability writes windowID into the object the SDK compares.
struct SDLDisplaySnapshot {
  let name: String?
  let templates: [String]
  let textFields: [DrivingTextField]
  let textDescriptions: [String]
  let imageTypes: [String]
  let imageNames: [String]
  let graphicFormats: [String]
  let graphicSize: CGSize?
  let buttons: [String]
  let menuLayouts: [String]?

  var supportsPNG: Bool { imageTypes.contains("DYNAMIC") && graphicFormats.contains("GRAPHIC_PNG") }

  init(legacy: SDLDisplayCapabilities, buttons: [SDLButtonCapabilities] = []) {
    self.init(name: legacy.displayName, templates: legacy.templatesAvailable ?? [],
              text: legacy.textFields, images: legacy.imageFields ?? [],
              types: legacy.graphicSupported.boolValue ? ["STATIC", "DYNAMIC"] : ["STATIC"],
              buttons: buttons, menus: nil)
  }

  static func modern(_ displays: [SDLDisplayCapability]?) -> Self? {
    guard let display = displays?.first,
          let window = display.windowCapabilities?.first(where: { ($0.windowID?.intValue ?? 0) == 0 }) else {
      return nil
    }
    return Self(name: display.displayName, templates: window.templatesAvailable ?? [],
                text: window.textFields ?? [], images: window.imageFields ?? [],
                types: window.imageTypeSupported?.map { $0.rawValue.rawValue } ?? [],
                buttons: window.buttonCapabilities ?? [],
                menus: window.menuLayoutsAvailable?.map { $0.rawValue.rawValue })
  }

  private init(name: String?, templates: [String], text: [SDLTextField], images: [SDLImageField],
               types: [String], buttons: [SDLButtonCapabilities], menus: [String]?) {
    self.name = name
    self.templates = templates
    textFields = SmartDeviceLinkSession.drivingFields(from: text)
    textDescriptions = text.map {
      "\($0.name.rawValue.rawValue): \($0.width.intValue) × \($0.rows.intValue), \($0.characterSet.rawValue.rawValue)"
    }
    imageTypes = types
    imageNames = images.map { $0.name.rawValue.rawValue }
    let graphic = images.first { $0.name == .graphic }
    graphicFormats = graphic?.imageTypeSupported.map { $0.rawValue.rawValue } ?? []
    graphicSize = graphic?.imageResolution.map {
      CGSize(width: $0.resolutionWidth.intValue, height: $0.resolutionHeight.intValue)
    }
    self.buttons = buttons.map { $0.name.rawValue.rawValue }
    menuLayouts = menus
  }
}

struct SDLResponseSnapshot {
  let accepted: Bool
  let code: String
  let correlation: Double?

  init(_ response: SDLRPCResponse?, error: Error? = nil) {
    accepted = response?.success.boolValue == true
    let sdkError = error as NSError?
    code = response?.resultCode.rawValue.rawValue
      ?? sdkError.map { "Error SDK \($0.code)" } ?? "SIN_RESPUESTA"
    correlation = (response?.correlationID as NSNumber?)?.doubleValue
  }

  var description: String {
    "\(accepted ? "aceptado" : "rechazado o sin respuesta") (\(code))"
  }
}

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
  private var legacyDisplay: SDLDisplaySnapshot?
  private var modernDisplay: SDLDisplaySnapshot?
  private var modernDisplaySupported = false
  private var nativeNavigation: Bool?
  private var rpc42 = false
  private var registrationResponseReported = false
  private var startupFailure: Task<Void, Never>?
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
    let extra = (lifecycle.additionalAppTypes ?? []).map { $0.rawValue.rawValue }.joined(separator: ", ")
    onEvent(.diagnostic("RegisterAppInterface configurado · perfil=\(configuration.profile.rawValue), transporte=\(configuration.mode.transport), appHMIType=\(type), tipos adicionales=\(extra.isEmpty ? "ninguno" : extra), isMediaApplication=\(lifecycle.isMedia), idioma=ES-MX."))
    onEvent(.mediaStage(.waitingForTransport))

    let logging = SDLLogConfiguration.default()
    EcoSyncConfigureSDLLogging(logging) {
      PersistentLog.shared.record(.sdk, "La biblioteca SDL emitió un aviso o error.", severity: .warning)
    }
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
    startupFailure?.cancel()
    startupFailure = nil
    graphics?.detach()
    driving?.disconnect()
    onEvent = nil
    onStop = completion
    for observation in observations {
      NotificationCenter.default.removeObserver(observation)
    }
    observations.removeAll()
    if managerStopped || manager == nil {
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
      onEvent?(.diagnostic("Protocolos iAP compatibles visibles para EcoSync: \(Set(matches).count)."))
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
        // Use the notification's display payload on its own queue before the SDK processes later RPCs.
        let payload = notification.userInfo?[SDLNotificationUserInfoObject]
        let registration = payload as? SDLRegisterAppInterfaceResponse
        let legacy = registration?.displayCapabilities.map {
          SDLDisplaySnapshot(legacy: $0, buttons: registration?.buttonCapabilities ?? [])
        }
        let modern = (payload as? SDLOnSystemCapabilityUpdated).flatMap {
          SDLDisplaySnapshot.modern($0.systemCapability.displayCapabilities)
        }
        let hmi = registration?.hmiCapabilities
        let version = registration?.sdlMsgVersion
        let response = registration.map { SDLResponseSnapshot($0) }
        let supportsDisplay = hmi?.displays?.boolValue == true
        let supportsNavigation = hmi?.navigation?.boolValue
        let isRPC42 = version?.majorVersion.intValue == 4 && version?.minorVersion.intValue == 2
        DispatchQueue.main.async {
          self?.receive(notification, registration: response, legacy: legacy, modern: modern,
                        supportsDisplay: supportsDisplay, supportsNavigation: supportsNavigation, isRPC42: isRPC42)
        }
      }
    }
  }

  private func receive(_ notification: Notification, registration: SDLResponseSnapshot?,
                       legacy: SDLDisplaySnapshot?, modern: SDLDisplaySnapshot?,
                       supportsDisplay: Bool, supportsNavigation: Bool?, isRPC42: Bool) {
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
      legacyDisplay = nil
      modernDisplay = nil
      modernDisplaySupported = false
      nativeNavigation = nil
      rpc42 = false
      registrationResponseReported = false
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
      PersistentLog.shared.record(.sdl, "Servicio RPC abierto; el SDK gestiona RegisterAppInterface.")
      onEvent?(.registering)
    case SDLRPCServiceConnectionDidError:
      let reason = errorCode(notification.userInfo?[SDLNotificationUserInfoObject] as? Error)
      onEvent?(.failed("SDL no pudo abrir el servicio RPC (\(reason))."))
    case SDLDidReceiveRegisterAppInterfaceResponse:
      guard let registration else { return }
      legacyDisplay = legacy
      rpc42 = isRPC42
      modernDisplaySupported = supportsDisplay && !isRPC42
      nativeNavigation = supportsNavigation
      startupFailure?.cancel()
      startupFailure = nil
      registrationResponseReported = true
      reportRegistration(registration)
      if registration.accepted {
        onEvent?(.registrationAccepted(registration.code))
      } else {
        onEvent?(.registrationRejected(registration.code))
      }
    case .SDLDidReceiveSystemCapabilityUpdated:
      if !rpc42, let modern { modernDisplay = modern }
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
      if isReady {
        reportMediaState()
        refreshCapabilitiesAndMenu()
      }
    case .SDLDidChangeDriverDistractionState:
      guard let event = notification.userInfo?[SDLNotificationUserInfoObject] as? SDLOnDriverDistraction,
            let state = Self.safeWireValue(event.parameters["state"]) else { return }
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
      let detail = errorCode(error)
      startupFailure?.cancel()
      startupFailure = Task { [weak self] in
        // The SDK invokes ready(false) before publishing the rejected RPC response.
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        guard let self, self.onEvent != nil else { return }
        self.startupFailure = nil
        let stage = self.registrationResponseReported ? "después de la respuesta de registro" : "antes de la respuesta de registro"
        self.onEvent?(.failed("SDL no completó la preparación \(stage) (\(detail))."))
      }
      return
    }
    isReady = true
    if !registrationResponseReported {
      let report = SDLResponseSnapshot(response)
      reportRegistration(report)
      rpc42 = response.sdlMsgVersion?.majorVersion.intValue == 4 && response.sdlMsgVersion?.minorVersion.intValue == 2
    }
    if let manager, let raw = manager.fileManager as SDLFileManager? {
      onEvent?(.diagnostic("Preparación SDL · gestor de archivos=\(raw.currentState)."))
    }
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
      graphics?.attach(manager: manager, driving: driving, mode: connectionMode, legacy: legacyDisplay,
                       isRPC42: rpc42, blockers: { [weak self, weak manager] in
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
    onEvent?(.ready)
    onEvent?(.diagnostic("La sesión SDL está lista para consultar capacidades."))
    reportMediaState()
    refreshCapabilitiesAndMenu()
  }

  private func refreshCapabilitiesAndMenu() {
    guard isReady, let manager else { return }
    requestModernDisplayIfAllowed(manager: manager)
    let advertised = modernDisplay ?? legacyDisplay
    var fields: [DiagnosticField] = []
    if let version = manager.registerResponse?.sdlMsgVersion {
      let versionParts = [version.majorVersion, version.minorVersion, version.patchVersion].compactMap { $0?.stringValue }
      fields.append(.init(id: "Versión RPC", value: versionParts.joined(separator: ".")))
    }
    if let systemSoftwareVersion {
      fields.append(.init(id: "Software del sistema", value: systemSoftwareVersion))
    }
    if let name = advertised?.name { fields.append(.init(id: "Pantallas", value: name)) }
    let templates = advertised?.templates ?? []
    if !templates.isEmpty {
      fields.append(.init(id: "Plantillas", value: templates.joined(separator: ", ")))
    }
    if let buttons = advertised?.buttons, !buttons.isEmpty {
      fields.append(.init(id: "Botones anunciados", value: buttons.joined(separator: ", ")))
    }
    if let layouts = advertised?.menuLayouts, !layouts.isEmpty {
      fields.append(.init(id: "Diseños de menú", value: layouts.joined(separator: ", ")))
    }
    if let level = manager.hmiLevel {
      fields.append(.init(id: "Nivel de interfaz (HMI)", value: level.rawValue.rawValue))
    }
    let drivingFields = advertised?.textFields ?? []
    let newDiagnostics = drivingDiagnostics(manager: manager, display: advertised, drivingFields: drivingFields)
    fields += newDiagnostics
    let snapshot = fields.filter { field in
      ["Versión RPC", "Plantillas", "Campos de texto (ancho × filas)", "Límites de texto usados",
       "Tipos de imagen", "Campos de imagen", "Gráficos dinámicos", "Pulsaciones anunciadas",
       "Navegación nativa", "RPC de navegación permitidos ahora"].contains(field.id)
    }
    if snapshot != reportedDisplaySummary {
      reportedDisplaySummary = snapshot
      onEvent?(.diagnostic("Capacidades de pantalla actualizadas · campos de texto=\(drivingFields.count) · plantillas=\(templates.count)."))
      var details = ["camposTexto": Double(drivingFields.count), "plantillas": Double(templates.count)]
      for field in drivingFields { details["anchoCampo\(field.number)"] = Double(field.width) }
      if let version = manager.registerResponse?.sdlMsgVersion {
        details["rpcMayor"] = version.majorVersion.doubleValue
        details["rpcMenor"] = version.minorVersion.doubleValue
      }
      PersistentLog.shared.record(.sdl, "Capacidades anunciadas por SYNC.", context: details)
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
    if let layouts = advertised?.menuLayouts {
      guard !layouts.isEmpty else {
        onEvent?(.diagnostic("El sistema anunció una lista vacía de diseños de menú."))
        return
      }
    } else {
      guard advertised != nil else {
        onEvent?(.diagnostic("Sin capacidades anunciadas para la ventana principal. Menú pendiente."))
        return
      }
    }
    didAttemptMenu = true
    addMenuEntry(using: manager)
  }

  private func requestModernDisplayIfAllowed(manager: SDLManager) {
    guard !rpc42, modernDisplaySupported, modernDisplay == nil, !requestedModernDisplay,
          manager.permissionManager.isRPCNameAllowed(.getSystemCapability) else { return }
    requestedModernDisplay = true
    let generation = transportGeneration
    PersistentLog.shared.record(.sdl, "Consulta de capacidades de pantalla solicitada al SDK.")
    manager.systemCapabilityManager.updateCapabilityType(.displays) { [weak self] error, capabilities in
      let display = error == nil ? SDLDisplaySnapshot.modern(capabilities.displays) : nil
      PersistentLog.shared.record(.sdl, display == nil ? "Consulta de pantalla sin datos" : "Consulta de pantalla completada")
      DispatchQueue.main.async {
        guard let self, self.isReady, self.transportGeneration == generation, self.onEvent != nil else { return }
        if let display {
          self.modernDisplay = display
          self.refreshCapabilitiesAndMenu()
        }
      }
    }
  }

  nonisolated static func drivingFields(from fields: [SDLTextField]) -> [DrivingTextField] {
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
    manager: SDLManager, display: SDLDisplaySnapshot?, drivingFields: [DrivingTextField]
  ) -> [DiagnosticField] {
    let permissions = manager.permissionManager
    let fieldNames = display?.textDescriptions ?? []
    let imageTypes = display?.imageTypes ?? []
    let imageFields = display?.imageNames ?? []
    let limits = drivingFields.map { "mainField\($0.number): \($0.width)" }
    let navRPCs: [SDLRPCFunctionName] = [.sendLocation, .getWayPoints, .showConstantTBT]
    let permitted = navRPCs.filter(permissions.isRPCNameAllowed).map { $0.rawValue.rawValue }
    let buttons = display?.buttons ?? []
    return [
      .init(id: "Campos de texto (ancho × filas)", value: announced(fieldNames)),
      .init(id: "Límites de texto usados", value: announced(limits)),
      .init(id: "Tipos de imagen", value: announced(imageTypes)),
      .init(id: "Campos de imagen", value: announced(imageFields)),
      .init(id: "Gráficos dinámicos", value: imageTypes.contains("DYNAMIC") ? "Anunciados" : "Sin anuncio"),
      .init(id: "Pulsaciones anunciadas", value: announced(buttons)),
      .init(id: "Navegación nativa", value: nativeNavigation.map { $0 ? "Anunciada" : "No disponible" } ?? "Sin anuncio"),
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
      level: safeWireValue(notification.parameters["hmiLevel"]),
      context: safeWireValue(notification.parameters["systemContext"]),
      audio: safeWireValue(notification.parameters["audioStreamingState"])
    )
  }

  private func reportMediaState() {
    guard let manager, manager.configuration.lifecycleConfig.isMedia else { return }
    let display = drivingDisplay(manager: manager)
    let stage: MediaDiagnosticStage
    if display.hmi.level != "FULL" {
      stage = .registeredWaitingForHMI
    } else if !display.showAllowed {
      stage = .registeredDisplayPolicy
    } else if !display.blockers.isEmpty {
      stage = .registeredWaitingForHMI
    } else if display.hmi.audio != "AUDIBLE" {
      stage = .registeredWaitingForAudio
    } else {
      stage = .registeredSDLAudible
    }
    onEvent?(.mediaStage(stage))
  }

  private func drivingDisplay(manager: SDLManager, fields: [DrivingTextField] = []) -> DrivingDisplay {
    var hmi = drivingHMI
    if manager.hmiLevel != .full {
      hmi.level = manager.hmiLevel?.rawValue.rawValue
    }
    return DrivingDisplay(
      fields: fields, hmi: hmi, showAllowed: manager.permissionManager.isRPCNameAllowed(.show),
      isRPC42: rpc42,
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
    manager.sendLogged(request: rpc, name: "Show") { [weak self] _, response, error in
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
    manager.sendLogged(request: command, name: "AddCommand") { [weak self] _, response, error in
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
        guard self.startupFailure == nil else { return }
        self.onEvent?(.failed("SDL cerró la sesión. Revisa la etapa anterior en la bitácora."))
      }
    }
  }

  private func reportRegistration(_ response: SDLResponseSnapshot) {
    onEvent?(.diagnostic("RegisterAppInterface respuesta · " + response.description))
    PersistentLog.shared.record(.sdl, "RegisterAppInterface: \(response.description)",
                                severity: response.accepted ? .info : .error,
                                context: response.correlation.map { ["correlacionSDL": $0] } ?? [:])
  }

  private nonisolated static func safeWireValue(_ value: Any?) -> String? {
    guard let value = value as? String else { return nil }
    let labels: Set<String> = ["NONE", "BACKGROUND", "LIMITED", "FULL", "MAIN", "VRSESSION", "MENU",
                               "HMI_OBSCURED", "ALERT", "AUDIBLE", "ATTENUATED", "NOT_AUDIBLE", "DD_ON", "DD_OFF"]
    return labels.contains(value) ? value : "NO_RECONOCIDO"
  }

  private func errorCode(_ error: Error?) -> String {
    guard let error = error as NSError? else { return "sin código adicional" }
    return "Error SDK \(error.code)"
  }
}

extension SDLManager {
  func sendLogged(request: SDLRPCRequest, name: String, component: LogComponent = .sdl,
                  completion: @escaping SDLResponseHandler) {
    let started = ProcessInfo.processInfo.systemUptime
    PersistentLog.shared.record(component, "\(name): solicitud enviada al SDK.", context: ["envioUptime": started])
    send(request: request) { original, response, error in
      let snapshot = SDLResponseSnapshot(response, error: error)
      var context = ["envioUptime": started, "duracionMs": (ProcessInfo.processInfo.systemUptime - started) * 1_000]
      context["correlacionSDL"] = snapshot.correlation ?? (original?.correlationID as NSNumber?)?.doubleValue
      PersistentLog.shared.record(component, "\(name): \(snapshot.description).",
                                  severity: snapshot.accepted ? .info : .warning, context: context)
      completion(original, response, error)
    }
  }
}

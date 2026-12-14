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
  let mediaClockFormats: [String]

  var supportsPNG: Bool { imageTypes.contains("DYNAMIC") && graphicFormats.contains("GRAPHIC_PNG") }

  init(legacy: SDLDisplayCapabilities, buttons: [SDLButtonCapabilities] = []) {
    self.init(name: legacy.displayName, templates: legacy.templatesAvailable ?? [],
              text: EcoSyncSDLTextFields(legacy), images: legacy.imageFields ?? [],
              types: EcoSyncSDLGraphicsSupported(legacy) ? ["STATIC", "DYNAMIC"] : ["STATIC"],
              buttons: buttons, menus: nil, mediaClockFormats: EcoSyncSDLClockFormats(legacy).map { $0.rawValue.rawValue })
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
                menus: window.menuLayoutsAvailable?.map { $0.rawValue.rawValue }, mediaClockFormats: [])
  }

  private init(name: String?, templates: [String], text: [SDLTextField], images: [SDLImageField],
               types: [String], buttons: [SDLButtonCapabilities], menus: [String]?, mediaClockFormats: [String]) {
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
    self.mediaClockFormats = mediaClockFormats
  }
}

/// Remote descriptions may echo RPC parameters. Keep protocol vocabulary and small metrics only.
enum SDLDiagnosticText {
  private static let vocabulary = Set("""
    a an the and are as at by for from in is it of on or to was were with yes no failed failure
    denied disallowed rejected aborted accepted unsupported supported unavailable unknown invalid
    incorrect missing ignored image images graphic secondarygraphic primary secondary template
    templateconfiguration display layout screen field fields mainfield1 mainfield2 mainfield3
    mainfield4 text data character charset encoding truncated length limit too long short
    maximum minimum size resolution dimensions width height expected received required actual
    requested provided fieldwidth exceeds exceeded smaller larger match does not found
    dynamic static graphic_png graphic_bmp graphic_jpeg png bmp jpeg jpg non_media media
    graphic_with_text text_with_graphic large_graphic_only default warnings success invalid_data
    invalid_id invalid_image unsupported_resource char_limit_exceeded generic_error out_of_memory
    application_not_registered application_registered_already user_disallowed
    too_many_pending_requests timed_out read write open store storage space available unrecognized
    file filename bytes byte pixels pixel px kb mb format rpc show putfile setdisplaylayout
    registerappinterface addcommand getfile listfiles deletefile get_system_capability
    register registration request response result code correlation connection connected disconnect
    disconnected transport session protocol service handshake retry retrying timed timeout
    error warning check processing dropped droppedpacket packet frame buffer disabled enabled
    permission permissions policy hmi full limited background main dd_on dd_off audible not_audible
    attenuated iap tcp usb bluetooth compression converted opaque transparent alpha resized
    scaled scale unsupported charset ascii iso_8859_1 utf_8 lossy partial bulk filename
    cannot unable could only must can because there this has have send sending sent too many
    pending failed_to_send file_not_found image_not_found http https empty nil null duplicate
    parameter parameters module connectionmanager invalid_format exceeded_size rejected_request
    unrecognized_format unsupported_format unsupported_type type mismatch malformed portion
    minutes seconds ms older stale active inactive already overflow insufficient response_timeout
    no_response success warnings  x
    """.split(whereSeparator: \.isWhitespace).map(String.init))
  private static let words = try? NSRegularExpression(pattern: "[A-Za-z0-9_]+")
  private static let embeddedValue = try? NSRegularExpression(
    pattern: #"(?i)\b(?:title|artist|track|destination|address|payload|message|name|ssid|mainfield[1-4]|text)\s*[:=]|[\[\{<\x22\x27]"#
  )
  private static let header = try? NSRegularExpression(
    pattern: #"^\S+\s+(🔶|❌)\s+\(SDL\)([A-Za-z][A-Za-z0-9 /_-]{0,45})?:(SDL[A-Za-z0-9_]{1,60}|NSMutableDictionary\+Store)(?:\.m)?:([0-9]{1,5})\s+[-–]\s+"#
  )
  // Module names from the 7.6.1 public formatter's built-in file map.
  private static let knownModules: Set<String> = [
    "RPC", "Protocol", "Dispatcher", "File", "Transport", "Transport/TCP", "Transport/IAP",
    "Transport/Secondary", "Encryption", "Lifecycle", "System Capability", "Lockscreen",
    "Audio and Video Streaming", "Video Streaming", "Video Streaming/Transcoding", "Audio Streaming",
    "Audio Streaming/Transcoding", "Screen", "Screen/TextAndGraphic", "Screen/SoftButton",
    "Screen/SubscribeButton", "Screen/Alert", "Screen/Menu", "Screen/ChoiceSet", "Utilities"
  ]

  static func responseInfo(_ raw: String?) -> String? {
    guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    var safe = PersistentLog.redact(raw)
    if let marker = embeddedValue?.firstMatch(in: safe, range: NSRange(safe.startIndex..., in: safe)),
       let range = Range(marker.range, in: safe) {
      // Preserve the useful prefix, never the echoed value or nested payload.
      safe = String(safe[..<range.lowerBound]) + " [redactado]"
    }
    let tokens = words?.matches(in: safe, range: NSRange(safe.startIndex..., in: safe)) ?? []
    var result: [String] = []
    for token in tokens {
      guard let range = Range(token.range, in: safe) else { continue }
      let value = String(safe[range])
      let aMetric = value.count <= 6 && value.utf8.allSatisfy { (48...57).contains($0) }
      if vocabulary.contains(value.lowercased()) || aMetric { result.append(value) }
      else if result.last != "[redactado]" { result.append("[redactado]") }
    }
    return result.isEmpty ? "[redactado]" : result.joined(separator: " ")
  }

  static func sdkLog(_ formatted: String) -> (message: String, severity: LogSeverity) {
    guard let match = header?.firstMatch(in: formatted, range: NSRange(formatted.startIndex..., in: formatted)),
          let whole = Range(match.range, in: formatted),
          let file = Range(match.range(at: 3), in: formatted),
          let line = Range(match.range(at: 4), in: formatted) else {
      return ("SDL · origen no identificado · mensaje privado omitido.", .warning)
    }
    let severity: LogSeverity = Range(match.range(at: 1), in: formatted).map { formatted[$0] == "❌" } == true
      ? .error : .warning
    let module = Range(match.range(at: 2), in: formatted).map { String(formatted[$0]) }
    let category = module.flatMap { knownModules.contains($0) ? $0 : nil } ?? String(formatted[file])
    let source = "\(formatted[file]):\(formatted[line])"
    let detail = responseInfo(String(formatted[whole.upperBound...])) ?? "sin detalle"
    return ("SDL · \(category) · \(source) · \(detail)", severity)
  }
}

struct SDLResponseSnapshot {
  let accepted: Bool
  let code: String
  let correlation: Double?
  let info: String?
  var warning: Bool { !accepted || code == "WARNINGS" }

  init(_ response: SDLRPCResponse?, error: Error? = nil) {
    accepted = (response?.parameters["success"] as? NSNumber)?.boolValue == true
    let sdkError = error as NSError?
    let reported = response?.parameters["resultCode"] as? String
    code = reported.flatMap { result in
      result.range(of: #"^[A-Z][A-Z_0-9]{0,40}$"#, options: .regularExpression) == nil ? nil : result
    } ?? (response == nil ? sdkError.map { "Error SDK \($0.code)" } ?? "SIN_RESPUESTA" : "SIN_RESULTADO")
    correlation = EcoSyncSDLCorrelation(response)?.doubleValue
    info = !accepted || code == "WARNINGS" ? SDLDiagnosticText.responseInfo(response?.info) : nil
  }

  var description: String {
    "\(accepted ? "aceptado" : "rechazado o sin respuesta") (\(code))" + (info.map { " · info: " + $0 } ?? "")
  }
}

struct SDLReportedPermissions: Equatable, Sendable {
  struct Lists: Equatable, Sendable {
    let allowed: [String]?
    let userDisallowed: [String]

    init(_ values: [String: Any]?) {
      allowed = values?["allowed"] as? [String]
      userDisallowed = values?["userDisallowed"] as? [String] ?? []
    }

    func evidence(for name: String) -> SDLPermissionEvidence {
      if userDisallowed.contains(name) { return .denied }
      guard let allowed else { return .unknown }
      return allowed.contains(name) ? .allowed : .notListed
    }
  }

  let hmi: Lists
  let parameters: Lists

  static func updates(from notification: SDLOnPermissionsChange) -> [String: Self] {
    let payload = EcoSyncSDLSerializedParameters(notification)
    let items = payload["permissionItem"] as? [[String: Any]] ?? []
    var result: [String: Self] = [:]
    for item in items {
      guard let name = item["rpcName"] as? String,
            ["Show", "ShowConstantTBT", "UpdateTurnList"].contains(name) else { continue }
      result[name] = Self(hmi: Lists(item["hmiPermissions"] as? [String: Any]),
                          parameters: Lists(item["parameterPermissions"] as? [String: Any]))
    }
    return result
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
  private var didCheckLegacyMenu = false
  private var transportGeneration = 0
  private var systemSoftwareVersion: String?
  private var reportedCapabilities: [DiagnosticField] = []
  private weak var driving: DrivingScreenPresenter?
  private weak var graphics: GraphicsProbe?
  private var legacyDisplay: SDLDisplaySnapshot?
  private var modernDisplay: SDLDisplaySnapshot?
  private var modernDisplaySupported = false
  private var nativeNavigation: Bool?
  private var navigationStreaming: Bool?
  private var reportedPermissions: [String: SDLReportedPermissions] = [:]
  private var rpc42 = false
  private var registrationResponseReported = false
  private var startupFailure: Task<Void, Never>?
  private var requestedModernDisplay = false
  private var didApplyDrivingFrame = false
  private var didDispatchDrivingFrame = false
  private var drivingHMI = DrivingHMIStatus()
  private var lastExplicitContext: String?
  private var distraction: String?
  private var lastDisplayPolicy: String?
  private var reportedDisplaySummary: [DiagnosticField] = []
  private let legacyMenuCommandID: UInt32 = 1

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
    onEvent(.diagnostic("RegisterAppInterface configurado · perfil=\(configuration.profile.title), transporte=\(configuration.mode.transport), appHMIType=\(type), tipos adicionales=\(extra.isEmpty ? "ninguno" : extra), isMediaApplication=\(lifecycle.isMedia), idioma=ES-MX."))
    onEvent(.mediaStage(.waitingForTransport))
    onEvent(.diagnostic("Menú de EcoSync: cero comandos y cero botones personalizados. Menú y Atrás nativos quedan a cargo de SYNC."))

    let logging = SDLLogConfiguration.default()
    EcoSyncConfigureSDLLogging(logging) { formatted in
      let entry = SDLDiagnosticText.sdkLog(formatted)
      PersistentLog.shared.record(.sdk, entry.message, severity: entry.severity)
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
    let sdkResponses: [Notification.Name: String] = [
      SDLDidReceivePutFileResponse: "PutFile", SDLDidReceiveListFilesResponse: "ListFiles",
      SDLDidReceiveDeleteFileResponse: "DeleteFile", SDLDidReceiveSetAppIconResponse: "SetAppIcon",
      SDLDidReceiveGetSystemCapabilitiesResponse: "GetSystemCapability",
      SDLDidReceiveUnregisterAppInterfaceResponse: "UnregisterAppInterface"
    ]
    let names: [Notification.Name] = [
      SDLTransportDidConnect, SDLTransportDidDisconnect, SDLTransportConnectError,
      SDLRPCServiceDidConnect, SDLRPCServiceConnectionDidError,
      SDLDidReceiveRegisterAppInterfaceResponse, .SDLDidReceiveSystemCapabilityUpdated,
      .SDLDidChangeHMIStatus, .SDLDidChangeDriverDistractionState,
      .SDLDidChangePermissions, .SDLDidReceiveButtonPress, .SDLDidReceiveButtonEvent
    ]
    observations = (names + Array(sdkResponses.keys)).map { name in
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
        // Use the notification's display payload on its own queue before the SDK processes later RPCs.
        let payload = notification.userInfo?[SDLNotificationUserInfoObject]
        if let rpc = sdkResponses[name], let response = payload as? SDLRPCResponse {
          let snapshot = SDLResponseSnapshot(response)
          if snapshot.warning {
            let context = snapshot.correlation.map { ["correlacionSDL": $0] } ?? [:]
            PersistentLog.shared.record(.sdl, "\(rpc) · notificación SDK: \(snapshot.description)",
                                        severity: .warning, context: context)
          }
          return
        }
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
        let supportsNavigationStreaming = hmi?.videoStreaming?.boolValue
        let changes = (payload as? SDLOnPermissionsChange).map(SDLReportedPermissions.updates) ?? [:]
        let isRPC42 = version?.majorVersion.intValue == 4 && version?.minorVersion.intValue == 2
        DispatchQueue.main.async {
          self?.receive(notification, registration: response, legacy: legacy, modern: modern,
                        supportsDisplay: supportsDisplay, supportsNavigation: supportsNavigation,
                        supportsNavigationStreaming: supportsNavigationStreaming, permissionChanges: changes, isRPC42: isRPC42)
        }
      }
    }
  }

  private func receive(_ notification: Notification, registration: SDLResponseSnapshot?,
                       legacy: SDLDisplaySnapshot?, modern: SDLDisplaySnapshot?,
                       supportsDisplay: Bool, supportsNavigation: Bool?, supportsNavigationStreaming: Bool?,
                       permissionChanges: [String: SDLReportedPermissions], isRPC42: Bool) {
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
      navigationStreaming = nil
      reportedPermissions.removeAll()
      rpc42 = false
      registrationResponseReported = false
      requestedModernDisplay = false
      didApplyDrivingFrame = false
      didDispatchDrivingFrame = false
      drivingHMI = DrivingHMIStatus()
      lastExplicitContext = nil
      distraction = nil
      lastDisplayPolicy = nil
      reportedDisplaySummary = []
      graphics?.detach()
      driving?.disconnect()
      isReady = false
      didCheckLegacyMenu = false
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
      navigationStreaming = supportsNavigationStreaming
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
      if isReady { refreshCapabilities() }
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
        refreshCapabilities()
      }
    case .SDLDidChangeDriverDistractionState:
      guard let event = notification.userInfo?[SDLNotificationUserInfoObject] as? SDLOnDriverDistraction,
            let state = Self.safeWireValue(event.parameters["state"]) else { return }
      if distraction != state {
        distraction = state
        onEvent?(.diagnostic("Restricción de distracción SDL: \(state)."))
      }
      if isReady { refreshCapabilities() }
    case .SDLDidChangePermissions:
      reportedPermissions.merge(permissionChanges) { _, latest in latest }
      if isReady { refreshCapabilities() }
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
        let display = self.drivingDisplay(manager: manager)
        if display.distraction == nil { return display.blockers + ["Espera DD_OFF para una prueba estacionada"] }
        return display.blockers
      }, restorationBlockers: { [weak self, weak manager] in
        guard let self, self.isReady, let manager else { return ["Sesión SDL no disponible"] }
        let display = self.drivingDisplay(manager: manager)
        if display.distraction == nil { return display.parkedContextBlockers + ["Espera DD_OFF para restaurar"] }
        return display.parkedContextBlockers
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
    refreshCapabilities()
  }

  private func refreshCapabilities() {
    guard isReady, let manager else { return }
    let policy = drivingDisplay(manager: manager)
    let textPermissions = policy.showTextPermissions.map(\.rawValue).joined(separator: "/")
    let detail = "Política de pantalla · DD=\(policy.distraction ?? "ausente") · HMI=\(policy.hmi.level ?? "ausente") · contexto=\(policy.hmi.context ?? "ausente") · audio=\(policy.hmi.audio ?? "ausente") · permiso Show=\(policy.showAllowed) · campos 1–4=\(textPermissions) · pasivo=\(policy.passiveEligibility)"
    if detail != lastDisplayPolicy {
      lastDisplayPolicy = detail
      onEvent?(.diagnostic(detail))
    }
    reportMediaState()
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
    fields.append(.init(id: "Plantilla activa de EcoSync", value: graphics?.activeLayoutDescription ?? "Registro · texto"))
    fields.append(.init(id: "Menú de EcoSync", value: "0 comandos · 0 botones personalizados"))
    fields.append(.init(id: "Actualización pasiva", value: policy.passiveEligibility))
    fields.append(.init(id: "Formatos de reloj multimedia", value: announced(advertised?.mediaClockFormats ?? [])))
    fields.append(.init(id: "Permiso de reloj multimedia", value: manager.permissionManager.isRPCNameAllowed(.setMediaClockTimer) ? "Sí" : "No informado"))
    let snapshot = fields.filter { field in
      ["Versión RPC", "Plantillas", "Campos de texto (ancho × filas)", "Límites de texto usados",
       "Tipos de imagen", "Campos de imagen", "Gráficos dinámicos", "Pulsaciones anunciadas",
       "Navegación integrada", "Video de navegación", "Permiso ShowConstantTBT", "Permiso UpdateTurnList",
       "Canal visual en marcha", "Formatos de reloj multimedia",
       "Permiso de reloj multimedia"].contains(field.id)
    }
    if snapshot != reportedDisplaySummary {
      reportedDisplaySummary = snapshot
      for item in snapshot where ["Navegación integrada", "Video de navegación", "Permiso ShowConstantTBT",
                                 "Permiso UpdateTurnList", "Canal visual en marcha"].contains(item.id) {
        onEvent?(.diagnostic("\(item.id) · \(item.value)"))
      }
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
    guard isReady, onEvent != nil else { return }
    driving?.updateDisplay(display)
    if reportedCapabilities != fields {
      reportedCapabilities = fields
      onEvent?(.capabilities(fields))
    }

    removeLegacyMenuIfAllowed(manager: manager, display: display)
  }

  private func removeLegacyMenuIfAllowed(manager: SDLManager, display: DrivingDisplay) {
    guard connectionMode == .vehicle, rpc42, display.distraction == "DD_OFF", display.parkedContextBlockers.isEmpty,
          !didCheckLegacyMenu, manager.permissionManager.isRPCNameAllowed(.deleteCommand) else { return }
    didCheckLegacyMenu = true
    let generation = transportGeneration
    onEvent?(.diagnostic("Limpieza de menú EcoSync: DeleteCommand del comando histórico #1."))
    manager.sendLogged(request: SDLDeleteCommand(id: legacyMenuCommandID), name: "DeleteCommand") {
      [weak self] _, response, error in
      let result = SDLResponseSnapshot(response, error: error)
      DispatchQueue.main.async {
        guard let self, self.isReady, self.transportGeneration == generation else { return }
        self.onEvent?(.diagnostic("Comando histórico #1: \(result.description) · Menú nativo pendiente de observación física."))
      }
    }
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
          self.refreshCapabilities()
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
    func authorization(_ name: SDLRPCFunctionName) -> String {
      let evidence = drivingHMI.level.flatMap { reportedPermissions[name.rawValue.rawValue]?.hmi.evidence(for: $0) } ?? .unknown
      return "\(evidence.rawValue) · SDK=\(permissions.isRPCNameAllowed(name) ? "sí" : "no")"
    }
    func capability(_ supported: Bool?) -> String {
      supported.map { $0 ? "Disponible" : "No disponible" } ?? "Sin anuncio"
    }
    let buttons = display?.buttons ?? []
    return [
      .init(id: "Campos de texto (ancho × filas)", value: announced(fieldNames)),
      .init(id: "Límites de texto usados", value: announced(limits)),
      .init(id: "Tipos de imagen", value: announced(imageTypes)),
      .init(id: "Campos de imagen", value: announced(imageFields)),
      .init(id: "Gráficos dinámicos", value: imageTypes.contains("DYNAMIC") ? "Anunciados" : "Sin anuncio"),
      .init(id: "Pulsaciones anunciadas", value: announced(buttons)),
      .init(id: "Navegación integrada", value: capability(nativeNavigation)),
      .init(id: "Video de navegación", value: capability(navigationStreaming)),
      .init(id: "Permiso ShowConstantTBT", value: authorization(.showConstantTBT)),
      .init(id: "Permiso UpdateTurnList", value: authorization(.updateTurnList)),
      .init(id: "Canal visual en marcha", value: "Autorización de Ford sin verificar para el perfil registrado"),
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
    let explicitlyDenied = hmi.level.map { reportedPermissions["Show"]?.hmi.evidence(for: $0) == .denied } ?? false
    return DrivingDisplay(
      fields: fields, hmi: hmi, showAllowed: manager.permissionManager.isRPCNameAllowed(.show) && !explicitlyDenied,
      showTextPermissions: (1...4).map {
        reportedPermissions["Show"]?.parameters.evidence(for: "mainField\($0)") ?? .unknown
      },
      physicalFord: connectionMode == .vehicle,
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
    let lines = frame.lines.filter { (1...4).contains($0.id) && display.permitsTextField($0.id) }
    for line in lines {
      switch line.id {
      case 1: rpc.mainField1 = line.text
      case 2: rpc.mainField2 = line.text
      case 3: rpc.mainField3 = line.text
      case 4: rpc.mainField4 = line.text
      default: break
      }
    }
    guard image != nil || !lines.isEmpty else {
      completion(.init(message: "Show retenido: los campos solicitados fueron denegados.", dispatched: false))
      return
    }
    if !didDispatchDrivingFrame {
      didDispatchDrivingFrame = true
      let context = display.hmi.context ?? "ausente (compatibilidad RPC 4.2)"
      onEvent?(.diagnostic("Primer Show enviado al SDK: HMI=FULL, contexto=\(context), campos=\(lines.count)."))
    }
    let generation = transportGeneration
    let template = graphics?.activeLayoutDescription ?? "Registro · texto"
    let sentFrame = DrivingFrame(layout: frame.layout, lines: lines, artwork: frame.artwork)
    let payload = sentFrame.diagnosticPayload(navigation: driving?.navigation, media: driving?.media)
    PersistentLog.shared.record(.display, "Show · \(template) · propietario=conducción · Music=\(driving?.musicAccess.rawValue ?? "Sin proveedor") · \(payload)")
    driving?.recordSDKShowDispatch(sentFrame)
    manager.sendLogged(request: rpc, name: "Show") { [weak self] _, response, error in
      let result = SDLResponseSnapshot(response, error: error)
      DispatchQueue.main.async {
        guard let self, self.isReady, generation == self.transportGeneration, self.onEvent != nil else { return }
        if result.accepted {
          if !self.didApplyDrivingFrame {
            self.didApplyDrivingFrame = true
            self.onEvent?(.diagnostic("SYNC aceptó el primer Show de conducción."))
          }
          completion(nil)
        } else {
          let failure = DrivingShowFailure.fromSDL(code: result.code, receivedResponse: response != nil)
          let followup = failure.retryable ? "reintento limitado" : (failure.payloadSpecific ? "espera otro texto" : "espera contexto o permisos")
          self.onEvent?(.diagnostic("Show: \(result.description) · decisión=\(followup) · pasivo=\(display.passiveEligibility)"))
          completion(failure)
        }
        self.graphics?.advanceVisualTransition()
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
                                severity: response.accepted ? (response.warning ? .warning : .info) : .error,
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
      context["correlacionSDL"] = snapshot.correlation ?? EcoSyncSDLCorrelation(original)?.doubleValue
      PersistentLog.shared.record(component, "\(name): \(snapshot.description).",
                                  severity: snapshot.warning ? .warning : .info, context: context)
      completion(original, response, error)
    }
  }
}

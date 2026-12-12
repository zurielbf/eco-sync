import Foundation
import Combine
import AVFAudio

enum ConnectionMode: String, CaseIterable, Identifiable {
  case emulator = "Emulador TCP"
  case vehicle = "Ford SYNC físico"

  var id: Self { self }

  var transport: String {
    switch self {
    case .emulator: "TCP de diagnóstico"
    case .vehicle: "iAP / ExternalAccessory (USB o Bluetooth)"
    }
  }
}

enum SDLRegistrationProfile: String, CaseIterable, Identifiable {
  case standard = "Sin medios"
  case media = "MEDIA · diagnóstico"
  var id: Self { self }
}

enum ConnectionConfiguration {
  static let developmentAppID = "1234"

  case emulator(host: String, port: UInt16)
  case vehicle(appID: String, profile: SDLRegistrationProfile = .standard)

  var profile: SDLRegistrationProfile {
    if case .vehicle(_, let profile) = self { return profile }
    return .standard
  }

  var mode: ConnectionMode {
    switch self {
    case .emulator: .emulator
    case .vehicle: .vehicle
    }
  }
}

enum ConnectionState: String {
  case idle = "En reposo"
  case waitingForEmulator = "Esperando al emulador"
  case waitingForAccessory = "Esperando accesorio"
  case transportConnected = "Transporte conectado"
  case registering = "Registrando"
  case registered = "Registrado"
  case disconnected = "Desconectado"
  case blocked = "Bloqueado / Error"
}

enum RegistrationStatus: String {
  case idle = "Sin registro"
  case pending = "Pendiente"
  case accepted = "Aceptado por el sistema"
  case rejected = "Rechazado por el sistema"
  case interrupted = "Interrumpido"
}

struct DiagnosticField: Equatable, Identifiable {
  let id: String
  let value: String
}

struct ConnectionEvent: Identifiable {
  let id = UUID()
  let timestamp = Date()
  let message: String
}

enum SessionEvent {
  case transportConnected
  case registering
  case registrationAccepted(String)
  case registrationRejected(String)
  case disconnected
  case failed(String)
  case transportIssue(String)
  case capabilities([DiagnosticField])
  case diagnostic(String)
}

@MainActor
protocol SDLSession: AnyObject {
  func bindDrivingScreen(_ presenter: DrivingScreenPresenter)
  func bindGraphicsProbe(_ probe: GraphicsProbe)
  func start(configuration: ConnectionConfiguration, onEvent: @escaping (SessionEvent) -> Void)
  func stop(completion: @escaping () -> Void)
}

extension SDLSession {
  func bindDrivingScreen(_ presenter: DrivingScreenPresenter) {}
  func bindGraphicsProbe(_ probe: GraphicsProbe) {}
}

@MainActor
final class ConnectionService: ObservableObject {
  @Published private(set) var state = ConnectionState.idle
  @Published private(set) var mode: ConnectionMode?
  @Published private(set) var registration = RegistrationStatus.idle
  @Published private(set) var lastError: String?
  @Published private(set) var capabilities: [DiagnosticField] = []
  @Published private(set) var events: [ConnectionEvent] = []
  @Published private(set) var isActive = false
  @Published private(set) var isClosing = false
  @Published private(set) var registrationProfile = SDLRegistrationProfile.standard
  @Published private(set) var iosAudioRoute = "Sin datos"

  let driving: DrivingScreenPresenter
  let graphicsProbe = GraphicsProbe()

  private let makeSession: () -> any SDLSession
  private let timeout: Duration
  private let supportsAccessory: Bool

  nonisolated static let platformSupportsAccessory: Bool = {
    #if targetEnvironment(simulator)
    false
    #else
    true
    #endif
  }()
  private let logLimit = 100
  private var session: (any SDLSession)?
  private var sessionID: UUID?
  private var timeoutTask: Task<Void, Never>?
  private var routeObservation: AnyCancellable?

  init(
    timeout: Duration = .seconds(45),
    supportsAccessory: Bool = ConnectionService.platformSupportsAccessory,
    appleMusicClient: (any SystemPlaybackClient)? = nil,
    makeSession: @escaping () -> any SDLSession
  ) {
    self.timeout = timeout
    self.supportsAccessory = supportsAccessory
    self.makeSession = makeSession
    driving = DrivingScreenPresenter(navigationSource: .live, appleMusicClient: appleMusicClient)
  }

  func connect(
    mode: ConnectionMode, host: String, port: String, appID: String,
    profile: SDLRegistrationProfile = .standard
  ) {
    guard !isActive, !isClosing else { return }
    self.mode = mode
    lastError = nil
    registration = .idle
    capabilities = []

    let configuration: ConnectionConfiguration
    switch mode {
    case .emulator:
      let endpoint = host.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !endpoint.isEmpty, !endpoint.contains(where: \.isWhitespace),
            !endpoint.contains("/"), let port = UInt16(port), port > 0 else {
        fail("Ingresa un nombre de host o una IP y un puerto entre 1 y 65535.")
        return
      }
      configuration = .emulator(host: endpoint, port: port)
    case .vehicle:
      guard supportsAccessory else {
        fail("La prueba iAP requiere un iPhone físico.")
        return
      }
      let identifier = appID.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !identifier.isEmpty else {
        fail("Ingresa el ID de aplicación SDL para la prueba en el vehículo.")
        return
      }
      guard profile != .media || driving.hasAuthorizedMusic else {
        fail("Elige Apple Music y autoriza el acceso antes de registrar EcoSync como MEDIA.")
        return
      }
      configuration = .vehicle(appID: identifier, profile: profile)
    }
    begin(configuration)
  }

  func observeAudioRoute() {
    if routeObservation == nil {
      routeObservation = NotificationCenter.default
        .publisher(for: AVAudioSession.routeChangeNotification)
        .receive(on: RunLoop.main)
        .sink { [weak self] in
          let reason = ($0.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.intValue
          self?.refreshAudioRoute(reason: reason)
        }
    }
    refreshAudioRoute()
    driving.refreshMusicAccess()
  }

  private func refreshAudioRoute(reason: Int? = nil) {
    let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }
    let route = ports.isEmpty ? "Sin salida informada" : ports.joined(separator: ", ")
    guard iosAudioRoute != route || reason != nil else { return }
    iosAudioRoute = route
    let detail = reason.map { " (motivo iOS \($0))" } ?? ""
    append("Ruta de audio que iOS informa a EcoSync: \(route)\(detail).")
  }

  func recordAccessoryEvent(_ event: AccessoryDiscoveryEvent) {
    append(event.message)
  }

  func disconnect() {
    guard isActive else { return }
    registration = registration == .idle ? .idle : .interrupted
    capabilities = []
    transition(.disconnected, "Conexión detenida desde EcoSync.")
    closeSession()
  }

  private func begin(_ configuration: ConnectionConfiguration) {
    let id = UUID()
    let session = makeSession()
    self.session = session
    sessionID = id
    isActive = true
    registrationProfile = configuration.profile
    let waiting: ConnectionState = configuration.mode == .vehicle ? .waitingForAccessory : .waitingForEmulator
    transition(waiting, "Inició la prueba por \(configuration.mode.transport).")
    scheduleTimeout(for: id)
    session.bindDrivingScreen(driving)
    session.bindGraphicsProbe(graphicsProbe)
    session.start(configuration: configuration) { [weak self] event in
      guard let self, self.sessionID == id else { return }
      self.receive(event, sessionID: id)
    }
  }

  private func receive(_ event: SessionEvent, sessionID: UUID) {
    switch event {
    case .transportConnected:
      guard state == .waitingForEmulator || state == .waitingForAccessory || state == .disconnected else { return }
      registration = .idle
      lastError = nil
      transition(.transportConnected, "La biblioteca SDL abrió el transporte.")
      scheduleTimeout(for: sessionID)
    case .registering:
      guard state == .transportConnected else { return }
      registration = .pending
      transition(.registering, "Servicio RPC abierto. Esperando RegisterAppInterface.")
      scheduleTimeout(for: sessionID)
    case .registrationAccepted(let result):
      guard state == .transportConnected || state == .registering else { return }
      registration = .accepted
      timeoutTask?.cancel()
      transition(.registered, "RegisterAppInterface aceptó a EcoSync (\(result)).")
    case .registrationRejected(let result):
      registration = .rejected
      fail("RegisterAppInterface rechazó a EcoSync (\(result)).")
    case .disconnected:
      guard state == .transportConnected || state == .registering || state == .registered else { return }
      if registration != .idle { registration = .interrupted }
      capabilities = []
      transition(.disconnected, "Se perdió el transporte. SDL espera una reconexión.")
      scheduleTimeout(for: sessionID)
    case .failed(let message):
      if registration == .pending || registration == .accepted { registration = .interrupted }
      capabilities = []
      fail(message)
    case .transportIssue(let message):
      lastError = message
      append(message)
    case .capabilities(let fields):
      guard state == .registered else { return }
      capabilities = fields
    case .diagnostic(let message):
      append(message)
    }
  }

  private func scheduleTimeout(for id: UUID) {
    timeoutTask?.cancel()
    timeoutTask = Task { [weak self, timeout] in
      do {
        try await Task.sleep(for: timeout)
      } catch {
        return
      }
      guard let self, self.sessionID == id else { return }
      self.expire()
    }
  }

  private func expire() {
    switch state {
    case .waitingForAccessory:
      fail("Tiempo de espera agotado. SDL no abrió una sesión iAP.")
    case .waitingForEmulator:
      fail("Tiempo de espera agotado al conectar con el emulador TCP.")
    case .transportConnected:
      fail("Tiempo de espera agotado al iniciar el servicio RPC de SDL.")
    case .registering:
      registration = .interrupted
      fail("Tiempo de espera agotado al recibir RegisterAppInterface.")
    case .disconnected:
      fail("Tiempo de espera agotado al intentar reconectar el transporte.")
    case .idle, .registered, .blocked:
      break
    }
  }

  private func fail(_ message: String) {
    lastError = message
    transition(.blocked, message)
    if isActive { closeSession() }
  }

  private func closeSession() {
    timeoutTask?.cancel()
    timeoutTask = nil
    sessionID = nil
    isClosing = true
    isActive = false
    session?.stop { [weak self] in
      self?.session = nil
      self?.isClosing = false
    }
  }

  private func transition(_ newState: ConnectionState, _ message: String) {
    state = newState
    append("\(newState.rawValue). \(message)")
  }

  private func append(_ message: String) {
    events.append(ConnectionEvent(message: message))
    if events.count > logLimit {
      events.removeFirst(events.count - logLimit)
    }
  }
}

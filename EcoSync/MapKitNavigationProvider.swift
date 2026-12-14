import AVFAudio
import CallKit
import Combine
import CoreLocation
import MapKit

@MainActor
protocol NavigationLocationSource: AnyObject {
  var authorization: CLAuthorizationStatus { get }
  var accuracyAuthorization: CLAccuracyAuthorization { get }
  var servicesEnabled: Bool? { get }
  func refreshAvailability()
  var onLocations: (([CLLocation], Date?) -> Void)? { get set }
  var onAuthorization: (() -> Void)? { get set }
  var onUnavailable: ((CLError.Code?) -> Void)? { get set }
  func requestPermission()
  func start(background: Bool)
  func stop()
}

@MainActor
final class CoreLocationNavigationSource: NSObject, NavigationLocationSource, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  var onLocations: (([CLLocation], Date?) -> Void)?
  var onAuthorization: (() -> Void)?
  var onUnavailable: ((CLError.Code?) -> Void)?
  var authorization: CLAuthorizationStatus { manager.authorizationStatus }
  var accuracyAuthorization: CLAccuracyAuthorization { manager.accuracyAuthorization }
  private(set) var servicesEnabled: Bool?
  private var availabilityCheck: Task<Void, Never>?

  override init() {
    super.init()
    manager.delegate = self
    manager.activityType = .automotiveNavigation
    manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    manager.distanceFilter = kCLDistanceFilterNone
    manager.pausesLocationUpdatesAutomatically = false
    manager.showsBackgroundLocationIndicator = true
  }

  func refreshAvailability() {
    availabilityCheck?.cancel()
    availabilityCheck = Task { [weak self] in
      let enabled = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
      guard let self, !Task.isCancelled else { return }
      self.servicesEnabled = enabled
      self.onAuthorization?()
    }
  }

  func requestPermission() { manager.requestWhenInUseAuthorization() }
  func start(background: Bool) {
    manager.allowsBackgroundLocationUpdates = background
    manager.startUpdatingLocation()
  }
  func stop() {
    manager.stopUpdatingLocation()
    manager.allowsBackgroundLocationUpdates = false
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    DispatchQueue.main.async { [weak self] in
      self?.onAuthorization?()
      self?.refreshAvailability()
    }
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    let receivedAt = Date()
    DispatchQueue.main.async { [weak self] in self?.onLocations?(locations, receivedAt) }
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
    let code = (error as? CLError)?.code
    DispatchQueue.main.async { [weak self] in self?.onUnavailable?(code) }
  }
}

struct NavigationDestination {
  let name: String
  let item: MKMapItem
}

@MainActor
protocol NavigationRouting: AnyObject {
  func routes(from origin: CLLocationCoordinate2D, to destination: NavigationDestination,
              alternatives: Bool) async throws -> [NavigationRoute]
  func cancel()
}

@MainActor
final class AppleDirections: NavigationRouting {
  private var request: MKDirections?

  func routes(from origin: CLLocationCoordinate2D, to destination: NavigationDestination,
              alternatives: Bool) async throws -> [NavigationRoute] {
    cancel()
    let parameters = MKDirections.Request()
    if #available(iOS 26, *) {
      parameters.source = MKMapItem(location: CLLocation(latitude: origin.latitude, longitude: origin.longitude),
                                    address: nil)
    } else {
      parameters.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
    }
    parameters.destination = destination.item
    parameters.transportType = .automobile
    parameters.requestsAlternateRoutes = alternatives
    let directions = MKDirections(request: parameters)
    request = directions
    defer { if request === directions { request = nil } }
    return try await directions.calculate().routes.map(NavigationRoute.init).filter { $0.path.length > 0 }
  }

  func cancel() {
    request?.cancel()
    request = nil
  }
}

@MainActor
final class NavigationTrace {
  struct Event: Identifiable {
    let id: Int
    let time: Date
    let message: String
    let fix: Int?
    let state: Int?
    let show: Int?
  }

  private(set) var events: [Event] = []
  private var nextID = 0

  @discardableResult
  func record(_ message: String, at time: Date = Date(), fix: Int? = nil, state: Int? = nil,
              show: Int? = nil, severity: LogSeverity = .debug, metrics: [String: Double] = [:]) -> Int {
    nextID += 1
    let component: LogComponent = show != nil || message.hasPrefix("Show") || message.hasPrefix("Presentador") ? .display
      : message.hasPrefix("Navegación") ? .navigation : .gps
    var context = metrics
    context["traza"] = Double(nextID)
    context["muestra"] = fix.map(Double.init)
    context["estadoRuta"] = state.map(Double.init)
    context["show"] = show.map(Double.init)
    PersistentLog.shared.record(component, message, severity: severity, at: time, context: context)
    events.append(.init(id: nextID, time: time, message: message, fix: fix, state: state, show: show))
    if events.count > 80 { events.removeFirst() }
    return nextID
  }
}

struct GPSDiagnostics {
  struct RejectedSample: Identifiable {
    let id: Int
    let receivedAt: Date
    let reason: GPSRejection
  }

  var authorization: CLAuthorizationStatus = .notDetermined
  var accuracyAuthorization: CLAccuracyAuthorization?
  var servicesEnabled: Bool?
  var isUpdating = false
  var isUpdatingInBackground = false
  var previewAccuracy: Double?
  var previewFixTime: Date?
  var horizontalAccuracy: Double?
  var sampleTime: Date?
  var lastValidPosition: Date?
  var validPositions = 0
  var speed: Double?
  var courseValid: Bool?
  var lastCallback: Date?
  var callbackTimes: [Date] = []
  var lastAcceptedFix: Date?
  var routeProgress: Double?
  var stateUpdates = 0
  var deviation: Double?
  var step: Int?
  var stepCount: Int?
  var accepted = 0
  var rejected = 0
  var recentRejections: [RejectedSample] = []
  var sourceError: String?

  mutating func recordCallback(at time: Date) {
    lastCallback = time
    callbackTimes.removeAll { time.timeIntervalSince($0) > 10 }
    callbackTimes.append(time)
    if callbackTimes.count > 120 { callbackTimes.removeFirst() }
  }

  func callbackRate(at time: Date) -> Double? {
    guard let lastCallback else { return nil }
    if time.timeIntervalSince(lastCallback) >= 10 { return 0 }
    let recent = callbackTimes.filter { time.timeIntervalSince($0) <= 10 }
    guard recent.count > 1, let first = recent.first, lastCallback > first else { return nil }
    return Double(recent.count - 1) / time.timeIntervalSince(first)
  }

  mutating func record(_ fix: CLLocation) {
    sampleTime = fix.timestamp
    horizontalAccuracy = fix.horizontalAccuracy.isFinite ? fix.horizontalAccuracy : nil
    speed = RouteProgress.hasSpeed(fix) ? fix.speed : nil
    courseValid = RouteProgress.hasCourse(fix)
    deviation = nil
    sourceError = nil
  }

  mutating func beginGuidance() {
    horizontalAccuracy = nil
    sampleTime = nil
    speed = nil
    courseValid = nil
    lastCallback = nil
    callbackTimes = []
    lastAcceptedFix = nil
    routeProgress = nil
    stateUpdates = 0
    lastValidPosition = nil
    deviation = nil
    validPositions = 0
    accepted = 0
    rejected = 0
    recentRejections = []
    sourceError = nil
  }

  mutating func recordValidPosition(_ fix: CLLocation) {
    guard lastValidPosition.map({ fix.timestamp > $0 }) ?? true else { return }
    lastValidPosition = fix.timestamp
    validPositions += 1
  }

  mutating func classify(_ reason: GPSRejection?, at time: Date) {
    guard let reason else { accepted += 1; return }
    rejected += 1
    recentRejections.insert(.init(id: rejected, receivedAt: time, reason: reason), at: 0)
    if recentRejections.count > 12 { recentRejections.removeLast() }
  }
}

@MainActor
final class MapKitNavigationProvider: ObservableObject, NavigationProvider {
  @Published private(set) var state = NavigationState(status: .idle, updatedAt: nil)
  @Published private(set) var alternatives: [NavigationRoute] = []
  @Published private(set) var selectedRoute: NavigationRoute?
  @Published private(set) var destinationName: String?
  @Published private(set) var isNavigating = false
  @Published private(set) var isForeground = true
  @Published private(set) var problem: String?
  @Published private(set) var gps = GPSDiagnostics()
  let trace = NavigationTrace()
  var maximumGPSAge: TimeInterval { settings.freshness }
  var maximumGPSAccuracy: Double { settings.maximumAccuracy }
  @Published var voiceEnabled = false { didSet { updateVoiceAvailability() } }
  @Published var fordVoiceFallback = true { didSet { updateVoiceAvailability() } }
  @Published private(set) var fordVisualHold = false
  var canUseVoice: Bool { voiceEnabled || (fordVisualHold && fordVoiceFallback) }
  @Published var backgroundEnabled = true
  var changed: (() -> Void)?
  var arrivalEstimate: Date? { state.eta }

  private let location: any NavigationLocationSource
  private let directions: any NavigationRouting
  private let now: () -> Date
  private var voice: (any NavigationSpeaking)?
  private var destination: NavigationDestination?
  private var tracker: RouteProgress?
  private var lastReroute: Date?
  private var reroutesWithoutProgress = 0
  private var permissionRequested = false
  private var processingLocationBatch = false
  private var pendingStateChange = false
  private var planningFromLocation = false
  private var locationRequestedAt: Date?
  private var task: Task<Void, Never>?
  private var watchdog: Task<Void, Never>?
  private var generation = UUID()
  private var guidanceRevision = 0
  private let settings: RouteProgress.Settings

  init(location: (any NavigationLocationSource)? = nil, directions: (any NavigationRouting)? = nil,
       settings: RouteProgress.Settings = .init(), voice: (any NavigationSpeaking)? = nil,
       now: @escaping () -> Date = Date.init) {
    self.location = location ?? CoreLocationNavigationSource()
    self.directions = directions ?? AppleDirections()
    self.settings = settings
    self.voice = voice
    self.now = now
    self.location.onLocations = { [weak self] fixes, time in self?.receive(fixes, at: time) }
    self.location.onAuthorization = { [weak self] in self?.authorizationChanged() }
    self.location.onUnavailable = { [weak self] in self?.locationUnavailable($0) }
    updateAuthorizationDiagnostics()
    self.location.refreshAvailability()
  }

  func requestLocationAccess() { location.requestPermission() }

  func setFordVisualHold(_ held: Bool) {
    guard fordVisualHold != held else { return }
    fordVisualHold = held
    updateVoiceAvailability()
    trace.record(held ? "Navegación: SYNC puede conservar la última indicación · voz=\(canUseVoice ? "activa" : "desactivada")"
                 : "Navegación: terminó la restricción de pantalla de Ford", at: now())
  }

  private func updateVoiceAvailability() {
    if canUseVoice {
      if voice == nil { voice = NavigationVoice() }
    } else {
      voice?.stop()
    }
  }

  func startNavigation(to destination: NavigationDestination) { plan(to: destination) }
  func stopNavigation() { reset() }

  func plan(to destination: NavigationDestination) {
    guard isForeground else { return }
    reset()
    gps = GPSDiagnostics()
    updateAuthorizationDiagnostics()
    self.destination = destination
    destinationName = destination.name
    planningFromLocation = true
    publish(.locating)
    authorizationChanged()
    startWatchdog()
  }

  func select(_ route: NavigationRoute) {
    guard !isNavigating, alternatives.contains(where: { $0.id == route.id }) else { return }
    selectedRoute = route
  }

  func start() {
    guard isForeground, !isNavigating, let route = selectedRoute, state.status == .preview else { return }
    beginGuidance(on: route)
    isNavigating = true
    gps.beginGuidance()
    gps.stepCount = route.stops.count
    publish(.locating)
    authorizationChanged()
    startWatchdog()
  }

  func pause() { stopNavigation() }

  func reset() {
    invalidateRequest()
    stopLocation()
    tracker = nil
    selectedRoute = nil
    alternatives = []
    destination = nil
    destinationName = nil
    problem = nil
    lastReroute = nil
    reroutesWithoutProgress = 0
    gps.step = nil
    gps.stepCount = nil
    publish(.idle)
  }

  func setForeground(_ foreground: Bool) {
    guard isForeground != foreground else { advance(); return }
    isForeground = foreground
    if foreground { location.refreshAvailability() }
    authorizationChanged()
    advance()
  }

  func advance() {
    guard isNavigating, task == nil, locationBlock == nil, isForeground || backgroundEnabled else { return }
    let time = now()
    if state.status == .running, tracker?.isFresh(at: time) != true {
      publish(.stale)
    } else if let lastPosition = gps.lastValidPosition,
              time.timeIntervalSince(lastPosition) > settings.freshness {
      publish(.stale)
    } else if state.status == .locating, let started = locationRequestedAt,
              gps.lastValidPosition == nil, time.timeIntervalSince(started) > 20 {
      publish(.weakSignal)
    }
  }

  private var isAuthorized: Bool {
    location.authorization == .authorizedWhenInUse || location.authorization == .authorizedAlways
  }

  private var locationBlock: GPSRejection? {
    if location.servicesEnabled == false { return .servicesDisabled }
    if !isAuthorized { return .permission }
    if location.accuracyAuthorization == .reducedAccuracy { return .reducedAccuracy }
    return nil
  }

  private func updateAuthorizationDiagnostics() {
    gps.authorization = location.authorization
    gps.accuracyAuthorization = isAuthorized ? location.accuracyAuthorization : nil
    gps.servicesEnabled = location.servicesEnabled
  }

  private func authorizationChanged() {
    updateAuthorizationDiagnostics()
    guard planningFromLocation || isNavigating else { return }
    if let block = locationBlock {
      stopUpdates()
      if task != nil { invalidateRequest() }
      switch block {
      case .servicesDisabled:
        problem = "Activa Localización desde Configuración para continuar."
        publish(.gpsDisabled)
      case .reducedAccuracy:
        problem = "Activa Ubicación precisa para EcoSync desde Configuración."
        publish(.approximate)
      default:
        problem = "Permite el acceso a ubicación al usar EcoSync desde Configuración."
        publish(.denied)
        if location.authorization == .notDetermined, isForeground, !permissionRequested {
          permissionRequested = true
          location.requestPermission()
        }
      }
      return
    }
    if !isForeground && (!isNavigating || !backgroundEnabled) {
      stopUpdates()
      if task == nil { publish(.locating) }
    } else if !gps.isUpdating {
      problem = nil
      if task == nil { publish(.locating) }
      let background = isNavigating && backgroundEnabled
      gps.isUpdating = true
      gps.isUpdatingInBackground = background
      locationRequestedAt = now()
      trace.record(background ? "Core Location: inicio con segundo plano" : "Core Location: inicio", at: now())
      location.start(background: background)
    }
  }

  private func stopUpdates() {
    locationRequestedAt = nil
    if gps.isUpdating {
      trace.record("Core Location: detenido", at: now())
      location.stop()
    }
    gps.isUpdating = false
    gps.isUpdatingInBackground = false
  }

  private func receive(_ fixes: [CLLocation], at receivedAt: Date?) {
    guard planningFromLocation || isNavigating else { return }
    let callbackTime = receivedAt ?? now()
    gps.recordCallback(at: callbackTime)
    let callback = trace.record("Core Location: callback (\(fixes.count) muestras)", at: callbackTime)
    processingLocationBatch = true
    for (index, fix) in fixes.enumerated() where planningFromLocation || isNavigating {
      receive(fix, callback: callback, at: callbackTime, allowVoice: index == fixes.count - 1)
    }
    processingLocationBatch = false
    if pendingStateChange {
      pendingStateChange = false
      if fixes.count > 1 {
        trace.record("Lote GPS: publicación del estado más reciente", at: now(), state: state.sequence)
      }
      changed?()
    }
  }

  private func notifyStateChange() {
    if processingLocationBatch {
      pendingStateChange = true
    } else {
      changed?()
    }
  }

  private func receive(_ fix: CLLocation, callback: Int, at receivedAt: Date, allowVoice: Bool) {
    let time = now()
    let fixID = trace.record("Muestra recibida · callback #\(callback)", at: receivedAt, metrics: [
      "precisionM": fix.horizontalAccuracy, "edadS": time.timeIntervalSince(fix.timestamp)
    ])
    gps.record(fix)
    if let block = locationBlock {
      trace.record("Validación: \(block.rawValue)", at: time, fix: fixID)
      gps.classify(block, at: time)
      authorizationChanged()
      return
    }
    guard gps.isUpdating else {
      trace.record("Validación: \(GPSRejection.updatesPaused.rawValue)", at: time, fix: fixID)
      gps.classify(.updatesPaused, at: time)
      return
    }
    let invalidPosition = RouteProgress.rejection(for: fix, now: time, settings: settings)
    if planningFromLocation {
      trace.record("Validación: \(invalidPosition?.rawValue ?? "GPS válido para vista previa")", at: time, fix: fixID)
      gps.classify(invalidPosition, at: time)
      if let invalidPosition {
        if invalidPosition != .future { publish(invalidPosition == .stale ? .stale : .weakSignal) }
        return
      }
      gps.recordValidPosition(fix)
      gps.previewAccuracy = fix.horizontalAccuracy
      gps.previewFixTime = fix.timestamp
      planningFromLocation = false
      stopUpdates()
      calculate(from: fix, reroute: false)
      return
    }

    guard task == nil, var tracker else {
      if invalidPosition == nil { gps.recordValidPosition(fix) }
      trace.record("Validación: \(invalidPosition?.rawValue ?? "GPS válido, esperando ruta")", at: time, fix: fixID)
      gps.classify(invalidPosition ?? .routing, at: time)
      return
    }
    let validation = tracker.lastTimestamp.map { fix.timestamp <= $0 } == true ? .outOfOrder : invalidPosition
    trace.record("Validación: \(validation?.rawValue ?? "GPS válido")", at: time, fix: fixID)
    let update = tracker.update(fix, now: time, lastReroute: lastReroute)
    trace.record("Proyección: \(validation != nil ? "omitida" : tracker.rejection?.rawValue ?? "aceptada")",
                 at: now(), fix: fixID)
    self.tracker = tracker
    gps.deviation = tracker.deviation
    gps.step = tracker.upcomingManeuverIndex
    if validation == nil { gps.recordValidPosition(fix) }
    gps.classify(tracker.rejection, at: time)
    if tracker.rejection == nil { gps.lastAcceptedFix = fix.timestamp }
    if tracker.stepAdvancement != .unchanged || tracker.rejection == nil {
      recordManeuver(tracker, at: time, fixID: fixID, update: update)
    }
    switch update {
    case .ignored: break
    case .unavailable:
      switch tracker.rejection {
      case .noProjection: publish(.failed, fixID: fixID)
      case .stale: publish(.stale, fixID: fixID)
      default: publish(.weakSignal, fixID: fixID)
      }
    case .uncertain(let deviation):
      let status: RouteStatus
      switch tracker.rejection {
      case .acquiringAwayFromRoute:
        status = .matchingRoute
        problem = "La posición está fuera de la ruta prevista. Si cambiaste de lugar, vuelve a planear cuando estés estacionado."
      default:
        status = .matchingRoute
        problem = nil
      }
      publish(status, deviation: deviation, fixID: fixID)
    case .offRoute(let deviation, let ready):
      publish(.offRoute, deviation: deviation, fixID: fixID)
      if ready, isForeground || backgroundEnabled {
        if reroutesWithoutProgress < 2 {
          calculate(from: fix, reroute: true)
        } else {
          problem = "No hay progreso confirmado. Detén la ruta y vuelve a calcular cuando estés estacionado."
        }
      }
    case .arrived:
      stopLocation()
      self.tracker = nil
      selectedRoute = nil
      alternatives = []
      destination = nil
      destinationName = nil
      publish(.arrived, fixID: fixID)
    case .progress(let along, let index, let deviation):
      if along >= 120 { reroutesWithoutProgress = 0 }
      gps.routeProgress = along
      let route = tracker.route
      let instruction = index.map { route.stops[$0] }
      let remaining = max(0, route.path.length - along)
      let distance = instruction.map { max(0, $0.offset - along) }
      let time = route.path.length > 0 ? route.travelTime * remaining / route.path.length : 0
      problem = nil
      gps.stateUpdates += 1
      var metrics = ["avanceM": along, "restanteM": remaining, "desviacionM": deviation, "restanteS": time]
      metrics["maniobraM"] = distance
      let sequence = trace.record("Navegación: progreso actualizado", at: now(), fix: fixID, metrics: metrics)
      state = NavigationState(
        status: .running, maneuver: instruction?.maneuver, meters: distance.map { Int($0.rounded()) },
        instruction: instruction.flatMap { $0.text.isEmpty ? nil : $0.text }, street: instruction?.street, updatedAt: fix.timestamp,
        remainingMeters: Int(remaining.rounded()), eta: now().addingTimeInterval(time),
        deviationMeters: Int(deviation.rounded()), sequence: sequence
      )
      notifyStateChange()
      if allowVoice, canUseVoice {
        voice?.follow(step: index)
        if let index, let instruction, !instruction.text.isEmpty, let distance {
          voice?.announce(instruction.text, step: index, distance: distance, speed: fix.speed)
        }
      }
    }
  }

  private func calculate(from fix: CLLocation, reroute: Bool) {
    guard let destination else { return }
    invalidateRequest()
    if reroute {
      lastReroute = now()
      reroutesWithoutProgress += 1
    }
    publish(reroute ? .rerouting : .calculating)
    problem = nil
    let requestID = generation
    let started = ProcessInfo.processInfo.systemUptime
    task = Task { [weak self, directions] in
      do {
        let routes = try await directions.routes(from: fix.coordinate, to: destination, alternatives: !reroute)
        guard let self, self.generation == requestID else { return }
        self.task = nil
        guard let first = routes.first, first.path.length > 0 else {
          self.routingFailed(reroute: reroute); return
        }
        self.trace.record("Navegación: rutas calculadas", at: self.now(), metrics: [
          "duracionMs": (ProcessInfo.processInfo.systemUptime - started) * 1_000, "alternativas": Double(routes.count)
        ])
        self.selectedRoute = first
        self.alternatives = reroute ? [] : routes
        if reroute {
          self.beginGuidance(on: first)
          self.gps.step = nil
          self.gps.stepCount = first.stops.count
          self.gps.deviation = nil
          self.locationRequestedAt = self.now()
          self.publish(.locating)
        } else {
          self.watchdog?.cancel()
          self.watchdog = nil
          self.publish(.preview)
        }
      } catch {
        guard let self, self.generation == requestID else { return }
        self.task = nil
        self.routingFailed(reroute: reroute)
      }
    }
  }

  private func beginGuidance(on route: NavigationRoute) {
    guidanceRevision += 1
    tracker = RouteProgress(route: route, settings: settings)
    voice?.reset()
    trace.record("Navegación: secuencia de maniobras iniciada", at: now(),
                 metrics: ["revisionRuta": Double(guidanceRevision), "maniobras": Double(route.stops.count)])
  }

  private func recordManeuver(_ tracker: RouteProgress, at time: Date, fixID: Int, update: RouteProgress.Update) {
    let index = tracker.upcomingManeuverIndex
    let maneuver = index.map { tracker.route.stops[$0] }
    var metrics = ["revisionRuta": Double(guidanceRevision)]
    metrics["pasoActivo"] = tracker.activeStepIndex.map(Double.init)
    metrics["indiceManiobra"] = index.map(Double.init)
    metrics["pasoManiobra"] = maneuver?.sourceStep.map(Double.init)
    if case .progress(let along, _, _) = update, let maneuver {
      metrics["maniobraM"] = max(0, maneuver.offset - along)
    }
    let identifier = index.map { "\(guidanceRevision)/\($0)" } ?? "ausente"
    let hold = tracker.rejection == .confirmingTurn ? " · indicación en espera" : ""
    trace.record("Navegación: maniobra=\(identifier) · avance=\(tracker.stepAdvancement.rawValue) · calleFuente=\(maneuver?.streetSource ?? "ausente")\(hold)",
                 at: time, fix: fixID, metrics: metrics)
  }

  private func routingFailed(reroute: Bool) {
    trace.record("Navegación: Apple Maps no devolvió una ruta utilizable", at: now(), severity: .warning)
    problem = "Apple Maps no pudo obtener una ruta en auto. Revisa la conexión y el destino."
    publish(reroute ? .offRoute : .failed)
    if !reroute { stopLocation() }
  }

  private func publish(_ status: RouteStatus, deviation: Double? = nil, fixID: Int? = nil) {
    let meters = deviation.map { Int($0.rounded()) }
    guard status != state.status || meters != state.deviationMeters else { return }
    if status != .running { voice?.stop() }
    gps.stateUpdates += 1
    let sequence = trace.record("Navegación: \(status.rawValue)", at: now(), fix: fixID)
    state = NavigationState(status: status, updatedAt: nil, deviationMeters: meters, sequence: sequence)
    notifyStateChange()
  }

  private func invalidateRequest() {
    generation = UUID()
    task?.cancel()
    task = nil
    directions.cancel()
  }

  private func stopLocation() {
    planningFromLocation = false
    isNavigating = false
    stopUpdates()
    voice?.stop()
    watchdog?.cancel()
    watchdog = nil
  }

  private func locationUnavailable(_ code: CLError.Code?) {
    guard gps.isUpdating else { return }
    gps.sourceError = code == .locationUnknown ? "Core Location no pudo obtener una posición"
      : code == .denied ? "Core Location indicó acceso denegado"
      : "Error de Core Location" + (code.map { " (\($0.rawValue))" } ?? "")
    if code == .denied {
      location.refreshAvailability()
      authorizationChanged()
    }
    if locationBlock == nil, task == nil { publish(.weakSignal) }
  }

  private func startWatchdog() {
    watchdog?.cancel()
    watchdog = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        guard let self else { return }
        if self.planningFromLocation, self.state.status == .locating,
           let requestedAt = self.locationRequestedAt, self.now().timeIntervalSince(requestedAt) > 20 {
          self.publish(.weakSignal)
        }
        self.advance()
      }
    }
  }
}

@MainActor
protocol NavigationSpeaking: AnyObject {
  func follow(step: Int?)
  func announce(_ text: String, step: Int, distance: Double, speed: Double)
  func stop()
  func reset()
}

@MainActor
private final class NavigationVoice: NSObject, CXCallObserverDelegate, NavigationSpeaking {
  private let synthesizer = AVSpeechSynthesizer()
  private let calls = CXCallObserver()
  private var announced: Set<Int> = []
  private var followedStep: Int?
  private let voice = AVSpeechSynthesisVoice(language: "es-MX")

  override init() {
    super.init()
    synthesizer.usesApplicationAudioSession = false
    synthesizer.mixToTelephonyUplink = false
    calls.setDelegate(self, queue: .main)
  }

  func announce(_ text: String, step: Int, distance: Double, speed: Double) {
    guard !calls.calls.contains(where: { !$0.hasEnded }), !synthesizer.isSpeaking,
          let voice, distance >= 1, !announced.contains(step),
          distance <= min(420, max(75, max(0, speed) * 13)) else { return }
    announced.insert(step)
    let utterance = AVSpeechUtterance(string: "En \(Int(distance.rounded())) metros, \(text)")
    utterance.voice = voice
    synthesizer.speak(utterance)
  }

  func follow(step: Int?) {
    guard followedStep != step else { return }
    stop()
    followedStep = step
  }

  func stop() {
    if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
  }

  func reset() {
    stop()
    announced = []
    followedStep = nil
  }

  nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
    if !call.hasEnded {
      DispatchQueue.main.async { [weak self] in self?.stop() }
    }
  }
}

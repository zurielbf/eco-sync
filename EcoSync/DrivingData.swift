import Foundation

enum RouteStatus: String {
  case idle = "Sin ruta"
  case running = "En curso"
  case paused = "En pausa"
  case arrived = "Destino alcanzado"
  case locating = "Buscando GPS"
  case calculating = "Calculando ruta"
  case preview = "Ruta lista"
  case denied = "Permiso requerido"
  case approximate = "Ubicación aproximada"
  case weakSignal = "Señal GPS débil"
  case stale = "Ubicación desactualizada"
  case matchingRoute = "Verificando posición"
  case gpsDisabled = "Ubicación desactivada"
  case rerouting = "Recalculando ruta"
  case offRoute = "Fuera de ruta"
  case failed = "Ruta no disponible"
}

enum Maneuver: String {
  case slightLeft = "Leve izquierda"
  case left = "Izquierda"
  case slightRight = "Leve derecha"
  case right = "Derecha"
  case straight = "Sigue recto"
  case arrival = "Llegada"
  case uTurn = "Vuelta en U"

  var symbol: String {
    switch self {
    case .slightLeft: "↖"
    case .left: "←"
    case .slightRight: "↗"
    case .right: "→"
    case .straight: "↑"
    case .arrival: "✓"
    case .uTurn: "↶"
    }
  }
}

struct NavigationState {
  let status: RouteStatus
  var maneuver: Maneuver?
  var meters: Int?
  var instruction: String?
  var street: String?
  let updatedAt: Date?
  var isSimulated = true
  var remainingMeters: Int?
  var eta: Date?
  var deviationMeters: Int?
  var sequence: Int?

  var statusText: String {
    status == .running && !isSimulated ? "Navegación activa" : status.rawValue
  }

  var distance: String? {
    guard let meters else { return nil }
    if meters < 1_000 {
      let bucket = meters <= 100 ? 5 : meters <= 500 ? 10 : 25
      let rounded = isSimulated
        ? (meters > 100 ? meters / 50 * 50 : meters)
        : min(999, ((meters + bucket - 1) / bucket) * bucket)
      return "\(rounded) m"
    }
    return (Double(meters) / 1_000).formatted(
      .number.precision(.fractionLength(1)).locale(Locale(identifier: "es_MX"))
    ) + " km"
  }
}

@MainActor
protocol NavigationProvider: AnyObject {
  var state: NavigationState { get }
  func start()
  func pause()
  func reset()
  func advance()
}

final class SimulatedNavigationProvider: NavigationProvider {
  nonisolated init() {}
  private let route: [(Maneuver, Int, String, String)] = [
    (.right, 350, "Gira a la derecha", "Av. Plan de Ayala"),
    (.straight, 1_250, "Sigue por la avenida", "Av. Universidad"),
    (.left, 200, "Gira a la izquierda", "C. del Bosque"),
    (.arrival, 100, "Llegarás al destino", "Parque Central")
  ]
  private var index = 0
  private var meters = 350
  private(set) var state = NavigationState(status: .idle, updatedAt: nil)

  func start() {
    guard state.status != .running else { return }
    if state.status == .arrived { reset() }
    publish(.running)
  }

  func pause() {
    guard state.status == .running else { return }
    publish(.paused)
  }

  func reset() {
    index = 0
    meters = route[0].1
    state = NavigationState(status: .idle, updatedAt: nil)
  }

  func advance() {
    guard state.status == .running else { return }
    meters = max(0, meters - 50)
    if meters > 0 {
      publish(.running)
    } else if index + 1 < route.count {
      index += 1
      meters = route[index].1
      publish(.running)
    } else {
      publish(.arrived)
    }
  }

  private func publish(_ status: RouteStatus) {
    let (maneuver, _, instruction, street) = route[index]
    state = NavigationState(
      status: status, maneuver: maneuver, meters: meters,
      instruction: status == .arrived ? "Llegaste al destino" : instruction,
      street: street, updatedAt: Date()
    )
  }
}

struct NowPlayingState: Equatable {
  enum Playback: String {
    case playing = "Reproduciendo"
    case paused = "En pausa"
  }

  var title: String?
  var artist: String?
  var playback: Playback?
  var elapsed: TimeInterval?
  var duration: TimeInterval?
  var sampledAt: TimeInterval?

  func timeLabel(at uptime: TimeInterval, step: Int = 1) -> String? {
    guard let elapsed, elapsed.isFinite, elapsed >= 0,
          let duration, duration.isFinite, duration > 0, duration < 864_000 else { return nil }
    let offset = playback == .playing ? sampledAt.map { max(0, uptime - $0) } ?? 0 : 0
    let seconds = Int(min(duration, elapsed + offset))
    func clock(_ seconds: Int) -> String {
      String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
    let step = max(1, step)
    return "\(clock(seconds / step * step)) / \(clock(Int(duration)))"
  }
}

@MainActor
protocol NowPlayingProvider: AnyObject {
  var state: NowPlayingState { get }
  func togglePlayback()
  func next()
  func previous()
}

final class SimulatedNowPlayingProvider: NowPlayingProvider {
  nonisolated init() {}
  private let tracks = [
    ("Amanecer", "Horizonte"),
    ("Camino de regreso", "Estación Norte"),
    ("Luces de la ciudad", "Cielo Abierto")
  ]
  private var index = 0
  private var playback = NowPlayingState.Playback.paused
  private var elapsed: TimeInterval = 72
  private var sampledAt = ProcessInfo.processInfo.systemUptime

  var state: NowPlayingState {
    .init(title: tracks[index].0, artist: tracks[index].1, playback: playback,
          elapsed: elapsed, duration: 225, sampledAt: sampledAt)
  }

  func togglePlayback() {
    let time = ProcessInfo.processInfo.systemUptime
    if playback == .playing { elapsed += time - sampledAt }
    sampledAt = time
    playback = playback == .paused ? .playing : .paused
  }
  func next() { select((index + 1) % tracks.count) }
  func previous() { select((index + tracks.count - 1) % tracks.count) }

  private func select(_ index: Int) {
    self.index = index
    elapsed = 0
    sampledAt = ProcessInfo.processInfo.systemUptime
  }
}

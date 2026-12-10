import Foundation

enum RouteStatus: String {
  case idle = "Sin ruta"
  case running = "En curso"
  case paused = "En pausa"
  case arrived = "Destino alcanzado"
}

enum Maneuver: String {
  case left = "Izquierda"
  case right = "Derecha"
  case straight = "Sigue recto"
  case arrival = "Llegada"

  var symbol: String {
    switch self {
    case .left: "←"
    case .right: "→"
    case .straight: "↑"
    case .arrival: "✓"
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

  var distance: String? {
    guard let meters else { return nil }
    if meters < 1_000 {
      let rounded = meters > 100 ? meters / 50 * 50 : meters
      return "\(rounded) m"
    }
    return (Double(meters) / 1_000).formatted(
      .number.precision(.fractionLength(1)).locale(Locale(identifier: "es_MX"))
    ) + " km"
  }
}

protocol NavigationProvider: AnyObject {
  var state: NavigationState { get }
  func start()
  func pause()
  func reset()
  func advance()
}

final class SimulatedNavigationProvider: NavigationProvider {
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

  var state: NowPlayingState {
    .init(title: tracks[index].0, artist: tracks[index].1, playback: playback)
  }

  func togglePlayback() { playback = playback == .paused ? .playing : .paused }
  func next() { index = (index + 1) % tracks.count }
  func previous() { index = (index + tracks.count - 1) % tracks.count }
}

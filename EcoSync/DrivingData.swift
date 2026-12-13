import Foundation
import UIKit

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

struct NavigationState: Equatable {
  let status: RouteStatus
  var maneuver: Maneuver?
  var meters: Int?
  var instruction: String?
  var street: String?
  let updatedAt: Date?
  var remainingMeters: Int?
  var eta: Date?
  var deviationMeters: Int?
  var sequence: Int?

  var statusText: String {
    status == .running ? "Navegación activa" : status.rawValue
  }

  var distance: String? {
    guard let meters else { return nil }
    if meters < 1_000 {
      let bucket = meters <= 100 ? 5 : meters <= 500 ? 10 : 25
      let rounded = min(999, ((meters + bucket - 1) / bucket) * bucket)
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
  var artworkURL: URL?
  var artworkImage: UIImage?
  var canSeek = false

  func position(at uptime: TimeInterval) -> TimeInterval? {
    guard let elapsed, elapsed.isFinite, elapsed >= 0, let duration,
          duration.isFinite, duration > 0, duration < 864_000 else { return nil }
    let offset = playback == .playing ? sampledAt.map { max(0, uptime - $0) } ?? 0 : 0
    return min(duration, elapsed + offset)
  }

  func timeLabel(at uptime: TimeInterval, step: Int = 1) -> String? {
    guard let position = position(at: uptime), let duration else { return nil }
    let seconds = Int(position)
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

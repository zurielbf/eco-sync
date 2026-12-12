import CoreLocation
import MapKit

struct RoutePath {
  struct Match {
    let along: Double
    let deviation: Double
    let bearing: Double
    let segment: Int
  }

  let points: [MKMapPoint]
  let offsets: [Double]

  init(points: [MKMapPoint]) {
    self.points = points
    var offsets: [Double] = points.isEmpty ? [] : [0]
    for (a, b) in zip(points, points.dropFirst()) {
      offsets.append((offsets.last ?? 0) + a.distance(to: b))
    }
    self.offsets = offsets
  }

  var length: Double { offsets.last ?? 0 }

  func turn(at offset: Double) -> Maneuver? {
    func bearing(at distance: Double) -> Double? {
      guard distance >= 0, distance < length,
            let end = offsets.firstIndex(where: { $0 > distance }), end > 0 else { return nil }
      let a = points[end - 1]
      let b = points[end]
      return atan2(b.x - a.x, a.y - b.y) * 180 / .pi
    }
    guard let before = bearing(at: offset - 12), let after = bearing(at: offset + 12) else { return nil }
    let change = (after - before).remainder(dividingBy: 360)
    guard (35..<135).contains(abs(change)) else { return nil }
    return change < 0 ? .left : .right
  }

  func matches(for coordinate: CLLocationCoordinate2D) -> [Match] {
    let location = MKMapPoint(coordinate)
    return zip(points, points.dropFirst()).enumerated().compactMap { index, pair in
      let (a, b) = pair
      let dx = b.x - a.x
      let dy = b.y - a.y
      let square = dx * dx + dy * dy
      guard square > 0 else { return nil }
      let fraction = min(1, max(0, ((location.x - a.x) * dx + (location.y - a.y) * dy) / square))
      let projected = MKMapPoint(x: a.x + fraction * dx, y: a.y + fraction * dy)
      return Match(along: offsets[index] + fraction * (offsets[index + 1] - offsets[index]),
                   deviation: location.distance(to: projected), bearing: atan2(dx, -dy) * 180 / .pi,
                   segment: index)
    }
  }
}

struct RouteInstruction {
  let offset: Double
  let text: String
  let street: String?
  let maneuver: Maneuver?
}

struct NavigationRoute: Identifiable {
  let id = UUID()
  let path: RoutePath
  let stops: [RouteInstruction]
  let distance: CLLocationDistance
  let travelTime: TimeInterval

  init(path: RoutePath, stops: [RouteInstruction], distance: Double, travelTime: TimeInterval) {
    self.path = path
    self.stops = stops
    self.distance = distance
    self.travelTime = travelTime
  }

  init(_ route: MKRoute) {
    let path = RoutePath(points: Self.points(route.polyline))
    var mapped: [RouteInstruction] = []
    var expected = 0.0
    for step in route.steps {
      let length = max(0, step.distance)
      defer { expected += length }
      let instruction = step.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !instruction.isEmpty, let start = Self.points(step.polyline).first else { continue }
      let hint = route.distance > 0 ? expected / route.distance * path.length : expected
      let previous = mapped.last?.offset ?? 0
      let candidates = path.matches(for: start.coordinate).filter { $0.along >= previous && $0.deviation <= 25 }
      guard let match = candidates.min(by: {
        $0.deviation + abs($0.along - hint) * 0.08 < $1.deviation + abs($1.along - hint) * 0.08
      }) else { continue }
      let localized = Self.localizedInstruction(instruction)
      mapped.append(.init(offset: match.along, text: localized.text, street: localized.street,
                          maneuver: localized.maneuver ?? Self.geometricTurn(instruction, at: match.along, on: path)))
    }
    self.init(path: path, stops: mapped, distance: route.distance, travelTime: route.expectedTravelTime)
  }

  private static func points(_ polyline: MKPolyline) -> [MKMapPoint] {
    Array(UnsafeBufferPointer(start: polyline.points(), count: polyline.pointCount))
  }

  static func localizedInstruction(_ instruction: String) -> (text: String, street: String?, maneuver: Maneuver?) {
    let english: [(String, String, Maneuver?)] = [
      ("make a u-turn", "Da vuelta en U", .uTurn),
      ("bear left", "Gira levemente a la izquierda", .slightLeft),
      ("bear right", "Gira levemente a la derecha", .slightRight),
      ("turn slightly left", "Gira levemente a la izquierda", .slightLeft),
      ("turn slightly right", "Gira levemente a la derecha", .slightRight),
      ("turn left", "Gira a la izquierda", .left),
      ("turn right", "Gira a la derecha", .right),
      ("keep left", "Mantente a la izquierda", .left),
      ("keep right", "Mantente a la derecha", .right),
      ("continue straight", "Sigue recto", .straight),
      ("go straight", "Sigue recto", .straight),
      ("continue", "Continúa", nil),
      ("merge", "Incorpórate", nil),
      ("take the exit", "Toma la salida", nil),
      ("enter the roundabout", "Entra a la glorieta", nil),
      ("you have arrived", "Llegaste al destino", .arrival)
    ]
    let spanish: [(String, Maneuver?)] = [
      ("gira levemente a la izquierda", .slightLeft), ("gira levemente a la derecha", .slightRight),
      ("gira a la izquierda", .left), ("gira a la derecha", .right),
      ("da vuelta a la izquierda", .left), ("da vuelta a la derecha", .right),
      ("mantente a la izquierda", .left), ("mantente a la derecha", .right),
      ("sigue recto", .straight), ("continúa recto", .straight), ("da vuelta en u", .uTurn),
      ("gira en u", .uTurn), ("retorno en u", .uTurn), ("has llegado", .arrival),
      ("llegaste", .arrival), ("gira", nil), ("toma", nil), ("sigue", nil), ("continúa", nil),
      ("incorpórate", nil), ("entra", nil), ("sal", nil), ("dirígete", nil)
    ]

    // Match the command before reading the road name. Place names may themselves contain directions.
    let lower = instruction.lowercased()
    let markers = [" onto ", " on ", " hacia ", " sobre ", " por "]
    let clause = instruction.split(separator: ",", maxSplits: 1).first.map(String.init) ?? instruction
    let roadRange = markers.compactMap { clause.range(of: $0, options: .caseInsensitive) }
      .min { $0.lowerBound < $1.lowerBound }
    let command = roadRange.map { String(clause[..<$0.lowerBound]).lowercased() } ?? lower
    if let entry = english.first(where: { command == $0.0 || command.hasPrefix($0.0 + " ") }),
       command == entry.0,
       roadRange != nil || lower == entry.0 {
      let street = streetName(in: clause, after: roadRange)
      let text = street.map { entry.1 + " por " + $0 } ?? entry.1
      return (text, street, entry.2)
    }
    if let entry = spanish.first(where: { command == $0.0 || command.hasPrefix($0.0 + " ") }) {
      return (instruction, streetName(in: clause, after: roadRange), entry.1)
    }
    return ("", nil, nil)
  }

  private static func geometricTurn(_ instruction: String, at offset: Double, on path: RoutePath) -> Maneuver? {
    let text = instruction.lowercased()
    let simpleTurn = text.hasPrefix("gira ") || text.hasPrefix("turn ")
    let ambiguous = ["glorieta", "roundabout", "retorno", "salida", "exit", "ramp", "fork"]
    guard simpleTurn, !ambiguous.contains(where: { text.contains($0) }) else { return nil }
    return path.turn(at: offset)
  }

  private static func streetName(in clause: String, after marker: Range<String.Index>?) -> String? {
    guard let marker else { return nil }
    let value = clause[marker.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = value.lowercased()
    let qualifiers = [" then ", " después ", " luego ", " toward ", " hacia ", " and ", " y "]
    let roadPrefixes = ["av. ", "avenida ", "calle ", "carretera ", "carr. ", "autopista ", "boulevard ",
                        "blvd. ", "calzada ", "calz. ", "paseo ", "eje "]
    if clause[marker].lowercased() == " hacia ", !roadPrefixes.contains(where: { lower.hasPrefix($0) }) {
      return nil
    }
    let generic = ["the ", "la próxima ", "la siguiente ", "tu destino", "la salida ", "la glorieta"]
    guard value.first?.isLetter == true || value.first?.isNumber == true,
          !generic.contains(where: { lower.hasPrefix($0) }),
          !qualifiers.contains(where: { lower.contains($0) }) else { return nil }
    return value
  }

}

enum GPSRejection: String {
  case permission = "Falta permiso de ubicación"
  case servicesDisabled = "Servicios de ubicación desactivados"
  case reducedAccuracy = "iOS solo autoriza ubicación aproximada"
  case outOfOrder = "Muestra repetida o fuera de orden"
  case future = "Marca de tiempo futura"
  case stale = "Muestra anterior al límite de vigencia"
  case invalidCoordinate = "Coordenada inválida"
  case invalidAccuracy = "Precisión horizontal inválida"
  case poorAccuracy = "Precisión horizontal insuficiente"
  case noProjection = "La ruta no tiene geometría utilizable"
  case acquiringAwayFromRoute = "Adquisición inicial fuera del corredor de ruta"
  case outsideRoute = "Muestra fuera del corredor de ruta"
  case noReachableMatch = "Sin posición compatible con el avance y el corredor"
  case headingConflict = "El rumbo confiable no coincide con el tramo alcanzable"
  case ambiguous = "Coincidencia ambigua entre tramos de la ruta"
  case confirmingPosition = "Faltan muestras consistentes para confirmar posición"
  case confirmingTurn = "Falta una segunda muestra para confirmar el paso"
  case updatesPaused = "Recepción pausada por el estado de la aplicación"
  case routing = "Recalculando la ruta"
}

struct RouteProgress {
  struct Settings {
    var maximumAccuracy = 35.0
    var freshness: TimeInterval = 12
    var offRouteDistance = 35.0
    var offRouteSamples = 3
    var rerouteCooldown: TimeInterval = 45
  }

  enum Update {
    case ignored, unavailable, uncertain(Double), offRoute(Double, ready: Bool)
    case progress(along: Double, maneuver: Int?, deviation: Double), arrived
  }

  let route: NavigationRoute
  var settings = Settings()
  private(set) var lastTimestamp: Date?
  private(set) var rejection: GPSRejection?
  private(set) var deviation: Double?
  var currentStep: Int? { lastMatch != nil && passed < route.stops.count ? passed : nil }
  private var along = 0.0
  private var lastMatch: Date?
  private var passed = 0
  private var advanceCount = 0
  private var offCount = 0
  private var firstOff: Date?
  private var arrivalCount = 0
  private var pendingMatch: (along: Double, timestamp: Date, count: Int)?

  static func rejection(for fix: CLLocation, now: Date, settings: Settings) -> GPSRejection? {
    let age = now.timeIntervalSince(fix.timestamp)
    if !age.isFinite || age < -1 { return .future }
    if age > settings.freshness { return .stale }
    if !CLLocationCoordinate2DIsValid(fix.coordinate) { return .invalidCoordinate }
    if !fix.horizontalAccuracy.isFinite || fix.horizontalAccuracy < 0 { return .invalidAccuracy }
    if fix.horizontalAccuracy > settings.maximumAccuracy { return .poorAccuracy }
    return nil
  }

  static func hasSpeed(_ fix: CLLocation) -> Bool {
    fix.speed.isFinite && fix.speed >= 0 && fix.speedAccuracy.isFinite && fix.speedAccuracy >= 0
  }

  static func hasCourse(_ fix: CLLocation) -> Bool {
    fix.course.isFinite && (0..<360).contains(fix.course)
      && fix.courseAccuracy.isFinite && fix.courseAccuracy >= 0
  }

  func isFresh(at date: Date) -> Bool {
    lastMatch.map { date.timeIntervalSince($0) <= settings.freshness } ?? false
  }

  mutating func update(_ fix: CLLocation, now: Date, lastReroute: Date?) -> Update {
    deviation = nil
    rejection = nil
    guard lastTimestamp.map({ fix.timestamp > $0 }) ?? true else {
      rejection = .outOfOrder
      return .ignored
    }
    if let reason = Self.rejection(for: fix, now: now, settings: settings) {
      if reason != .future { lastTimestamp = fix.timestamp }
      resetEvidence()
      rejection = reason
      return reason == .future ? .ignored : .unavailable
    }
    lastTimestamp = fix.timestamp

    let candidates = route.path.matches(for: fix.coordinate)
    guard let nearest = candidates.min(by: { $0.deviation < $1.deviation }) else {
      rejection = .noProjection
      return .unavailable
    }
    deviation = nearest.deviation
    let acquiring = lastMatch == nil
    let offThreshold = max(settings.offRouteDistance, fix.horizontalAccuracy * 1.5)
    if nearest.deviation > offThreshold {
      advanceCount = 0
      arrivalCount = 0
      pendingMatch = nil
      if acquiring {
        rejection = .acquiringAwayFromRoute
        return .uncertain(nearest.deviation)
      }
      rejection = .outsideRoute
      if firstOff.map({ fix.timestamp.timeIntervalSince($0) > 20 }) != false {
        offCount = 0
        firstOff = fix.timestamp
      }
      offCount += 1
      let elapsed = firstOff.map { fix.timestamp.timeIntervalSince($0) } ?? 0
      let cooled = lastReroute.map { now.timeIntervalSince($0) >= settings.rerouteCooldown } ?? true
      return .offRoute(nearest.deviation, ready: offCount >= settings.offRouteSamples && elapsed >= 2 && cooled)
    }
    offCount = 0
    firstOff = nil

    let gap = lastMatch.map { max(1, fix.timestamp.timeIntervalSince($0)) } ?? 1
    let speedKnown = Self.hasSpeed(fix)
    let speed = speedKnown ? fix.speed : 0
    let stationary = speedKnown && fix.speed < 0.8 && fix.speedAccuracy <= 1
    let reach = max(35, min(260, (speed + 12) * min(8, gap) + fix.horizontalAccuracy))
    let recovering = gap > settings.freshness
    let recoveryReach = recovering ? max(reach, min(1_800, (speed + 16) * gap)) : reach
    let headingKnown = speedKnown && speed - fix.speedAccuracy >= 4 && Self.hasCourse(fix) && fix.courseAccuracy <= 35
    let reachable = candidates.filter { match in
      (acquiring || (match.along >= along - 22 && match.along <= along + recoveryReach)) &&
        match.deviation <= min(28, max(12, fix.horizontalAccuracy * 1.15))
    }
    let viable = headingKnown ? reachable.filter {
      abs(($0.bearing - fix.course).remainder(dividingBy: 360)) <= 58
    } : reachable
    guard let best = viable.min(by: { $0.deviation < $1.deviation }) else {
      resetEvidence()
      rejection = reachable.isEmpty ? .noReachableMatch : .headingConflict
      return .uncertain(nearest.deviation)
    }

    // Clamped endpoints of consecutive polyline segments describe the same local valley.
    // Only another local minimum can compete with the best projection.
    let bySegment = Dictionary(uniqueKeysWithValues: viable.map { ($0.segment, $0) })
    let ambiguous = viable.contains { candidate in
      guard candidate.deviation <= best.deviation + max(6, fix.horizontalAccuracy * 0.7),
            abs(candidate.along - best.along) > max(30, fix.horizontalAccuracy * 2) else { return false }
      return [candidate.segment - 1, candidate.segment + 1].allSatisfy { segment in
        bySegment[segment].map { $0.deviation >= candidate.deviation } ?? true
      }
    }
    if ambiguous {
      resetEvidence()
      rejection = .ambiguous
      return .uncertain(nearest.deviation)
    }

    let needsConfirmation = (acquiring && best.along > 35) || (recovering && best.along > along + reach)
    if needsConfirmation {
      var confirmations = 1
      if let prior = pendingMatch, (0...settings.freshness).contains(fix.timestamp.timeIntervalSince(prior.timestamp)),
         best.along >= prior.along - 12, best.along <= prior.along + (stationary ? 12 : 90) {
        confirmations += prior.count
      }
      pendingMatch = (best.along, fix.timestamp, confirmations)
      guard confirmations >= (fix.horizontalAccuracy <= 15 ? 2 : 3) else {
        rejection = .confirmingPosition
        return .uncertain(best.deviation)
      }
      advanceCount = 0
    }
    pendingMatch = nil
    lastMatch = fix.timestamp
    let movingSpeed = speedKnown && speed - fix.speedAccuracy >= 0.8
    let moved = movingSpeed || (!stationary && best.along - along > max(6, fix.horizontalAccuracy))
    if acquiring || recovering || moved { along = max(along, best.along) }
    let confirmedAlong = min(along, best.along)
    let remaining = max(0, route.path.length - confirmedAlong)
    let nearEnd = remaining <= 14 && best.deviation <= 14 && fix.horizontalAccuracy <= 20
    arrivalCount = nearEnd ? arrivalCount + 1 : 0
    if arrivalCount >= 2 { return .arrived }

    let crossingThreshold = max(10, fix.horizontalAccuracy * 0.7)
    if passed < route.stops.count, confirmedAlong > route.stops[passed].offset + crossingThreshold {
      advanceCount += 1
      if advanceCount < 2 {
        rejection = .confirmingTurn
        return .uncertain(best.deviation)
      }
      repeat { passed += 1 } while passed < route.stops.count &&
        confirmedAlong > route.stops[passed].offset + crossingThreshold
      advanceCount = 0
    } else {
      advanceCount = 0
    }
    return .progress(along: along, maneuver: currentStep, deviation: best.deviation)
  }

  private mutating func resetEvidence() {
    advanceCount = 0
    arrivalCount = 0
    offCount = 0
    firstOff = nil
    pendingMatch = nil
  }
}

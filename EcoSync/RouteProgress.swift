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

  private func segment(at distance: Double) -> Int? {
    guard distance >= 0, let end = offsets.firstIndex(where: { $0 > distance }), end > 0 else { return nil }
    return end - 1
  }

  func point(at distance: Double) -> MKMapPoint? {
    if distance >= length { return points.last }
    guard let index = segment(at: distance) else { return nil }
    let a = points[index], b = points[index + 1]
    let fraction = (distance - offsets[index]) / (offsets[index + 1] - offsets[index])
    return MKMapPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
  }

  func turn(at offset: Double) -> Maneuver? {
    func bearing(at distance: Double) -> Double? {
      guard let index = segment(at: distance) else { return nil }
      let a = points[index], b = points[index + 1]
      return atan2(b.x - a.x, a.y - b.y) * 180 / .pi
    }
    guard let before = bearing(at: offset - 1), let after = bearing(at: offset + 1) else { return nil }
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
  let sourceStep: Int?

  init(offset: Double, text: String, street: String?, maneuver: Maneuver?, sourceStep: Int? = nil) {
    self.offset = offset
    self.text = text
    self.street = street
    self.maneuver = maneuver
    self.sourceStep = sourceStep
  }

  var streetSource: String { street == nil ? "ausente" : "instrucción del paso" }
}

struct NavigationRoute: Identifiable {
  struct StepGeometry {
    let points: [MKMapPoint]
    let distance: Double
    let instruction: String
  }

  let id = UUID()
  let path: RoutePath
  let stops: [RouteInstruction]
  let stepStarts: [(index: Int, offset: Double)]
  let distance: CLLocationDistance
  let travelTime: TimeInterval

  init(path: RoutePath, stops: [RouteInstruction], distance: Double, travelTime: TimeInterval,
       stepStarts: [(index: Int, offset: Double)] = []) {
    self.path = path
    self.stops = stops
    self.distance = distance
    self.travelTime = travelTime
    self.stepStarts = stepStarts
  }

  init(_ route: MKRoute) {
    let path = RoutePath(points: Self.points(route.polyline))
    let steps = route.steps.map {
      StepGeometry(points: Self.points($0.polyline), distance: $0.distance, instruction: $0.instructions)
    }
    self.init(path: path, steps: steps, distance: route.distance, travelTime: route.expectedTravelTime)
  }

  init(path: RoutePath, steps: [StepGeometry], distance: Double, travelTime: TimeInterval) {
    var mapped: [RouteInstruction] = []
    var starts: [(index: Int, offset: Double)] = []
    var expected = 0.0
    for (index, step) in steps.enumerated() {
      let geometry = RoutePath(points: step.points)
      let length = geometry.length > 0 ? geometry.length : max(0, step.distance)
      let instruction = step.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
      let hint = expected
      expected += length
      guard let start = step.points.first else { continue }
      let previous = starts.last?.offset ?? 0
      let sampleDistance = min(18, geometry.length)
      let outgoing = geometry.point(at: sampleDistance)
      func score(_ match: RoutePath.Match) -> Double {
        let continuationError = outgoing.flatMap { point in
          path.point(at: match.along + sampleDistance).map { point.distance(to: $0) }
        } ?? 0
        return match.deviation + continuationError + abs(match.along - hint) * 0.15
      }
      let candidates = path.matches(for: start.coordinate).filter { $0.along + 1 >= previous && $0.deviation <= 25 }
      guard let match = candidates.min(by: { score($0) < score($1) }) else { continue }
      let offset = max(previous, match.along)
      starts.append((index, offset))
      expected = offset + length

      // MapKit associates an instruction with the leg it enters. Arrival belongs to the destination.
      guard !instruction.isEmpty else { continue }
      let localized = Self.localizedInstruction(instruction)
      let maneuver = localized.maneuver ?? Self.geometricTurn(instruction, at: offset, on: path)
      mapped.append(.init(offset: maneuver == .arrival ? path.length : offset,
                          text: localized.text.isEmpty ? "Sigue la ruta" : localized.text,
                          street: localized.street, maneuver: maneuver, sourceStep: index))
    }
    self.init(path: path, stops: mapped.sorted { $0.offset < $1.offset },
              distance: distance, travelTime: travelTime, stepStarts: starts)
  }

  private static func points(_ polyline: MKPolyline) -> [MKMapPoint] {
    Array(UnsafeBufferPointer(start: polyline.points(), count: polyline.pointCount))
  }

  static func localizedInstruction(_ instruction: String) -> (text: String, street: String?, maneuver: Maneuver?) {
    let english: [(String, String, Maneuver?)] = [
      ("make a u-turn", "Da vuelta en U", .uTurn),
      ("bear left", "Gira levemente a la izquierda", .slightLeft),
      ("bear right", "Gira levemente a la derecha", .slightRight),
      ("take a slight left", "Gira levemente a la izquierda", .slightLeft),
      ("take a slight right", "Gira levemente a la derecha", .slightRight),
      ("take a sharp left", "Gira a la izquierda", .left),
      ("take a sharp right", "Gira a la derecha", .right),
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
    let separators = [",", ";", " and then ", " then ", " and turn ", " y luego ", " luego ", " después ",
                      " a continuación ", " y gira ", " y da vuelta ", " y toma ", " y continúa "]
    let boundary = separators.compactMap { instruction.range(of: $0, options: .caseInsensitive) }
      .min { $0.lowerBound < $1.lowerBound }
    let clause = (boundary.map { String(instruction[..<$0.lowerBound]) } ?? instruction)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = clause.lowercased()
    if ["arrive at", "the destination is", "llegarás", "el destino está", "tu destino está"].contains(where: { lower.hasPrefix($0) }) {
      return ("Llegaste al destino", nil, .arrival)
    }
    if ["at the roundabout", "en la glorieta", "en la rotonda"].contains(where: { lower == $0 }) {
      return ("Entra a la glorieta", nil, nil)
    }
    let markers = [" onto ", " on ", " hacia ", " sobre ", " por "]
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
      return (clause, streetName(in: clause, after: roadRange), entry.1)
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
  enum StepAdvancement: String {
    case unchanged = "sin cambio"
    case confirming = "esperando segunda muestra por maniobra"
    case crossed = "cruce confirmado por dos muestras"
  }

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
  private(set) var stepAdvancement = StepAdvancement.unchanged
  var upcomingManeuverIndex: Int? { lastMatch != nil && passed < route.stops.count ? passed : nil }
  var activeStepIndex: Int? {
    guard lastMatch != nil else { return nil }
    return route.stepStarts.last { $0.offset <= along }?.index
  }
  private var along = 0.0
  private var lastMatch: Date?
  private var passed = 0
  private var pendingCrossing: (along: Double, accuracy: Double)?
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
    stepAdvancement = .unchanged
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
      pendingCrossing = nil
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
    let boundary = passed < route.stops.count ? route.stops[passed].offset : nil
    let bySegment = Dictionary(uniqueKeysWithValues: viable.map { ($0.segment, $0) })
    let ambiguous = viable.contains { candidate in
      let separated = abs(candidate.along - best.along) > max(30, fix.horizontalAccuracy * 2)
      let eitherSideOfTurn = boundary.map {
        abs(candidate.segment - best.segment) > 1 &&
          min(candidate.along, best.along) < $0 - 3 && max(candidate.along, best.along) > $0 + 3
      } ?? false
      guard candidate.deviation <= best.deviation + max(6, fix.horizontalAccuracy * 0.7),
            separated || eitherSideOfTurn else { return false }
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
      pendingCrossing = nil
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

    let position = (along: confirmedAlong, accuracy: fix.horizontalAccuracy)
    // Reuse the pair only for boundaries cleared by both fixes independently.
    if let pendingCrossing {
      while cleared(passed, by: pendingCrossing), cleared(passed, by: position) {
        passed += 1
        stepAdvancement = .crossed
      }
    }
    pendingCrossing = nil
    if cleared(passed, by: position) {
      pendingCrossing = position
      if stepAdvancement == .unchanged { stepAdvancement = .confirming }
      rejection = .confirmingTurn
      return .uncertain(best.deviation)
    }
    return .progress(along: along, maneuver: upcomingManeuverIndex, deviation: best.deviation)
  }

  private func cleared(_ index: Int, by position: (along: Double, accuracy: Double)) -> Bool {
    guard route.stops.indices.contains(index) else { return false }
    let offset = route.stops[index].offset
    let spacing = route.stops.indices.contains(index + 1) ? route.stops[index + 1].offset - offset : 0
    // Leave room to present a close next turn when two accurate fixes agree on the crossing.
    let minimum = spacing > 1 ? min(10, max(3, spacing * 0.35)) : 10
    return position.along - offset > max(minimum, position.accuracy * 0.7)
  }

  private mutating func resetEvidence() {
    pendingCrossing = nil
    arrivalCount = 0
    offCount = 0
    firstOff = nil
    pendingMatch = nil
  }
}

import Combine
import Foundation

struct DrivingTextField: Equatable {
  enum Encoding: String, Equatable { case ascii, latin1, utf8 }

  let number: Int
  let width: Int
  var encoding: Encoding = .ascii

  func prepare(_ text: String) -> String {
    let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if encoding == .utf8 { return clean }
    let maximum: UInt32 = encoding == .ascii ? 127 : 255
    let converted = encoding == .ascii
      ? clean.folding(options: .diacriticInsensitive, locale: Locale(identifier: "es_MX"))
      : clean
    let supported = String(String.UnicodeScalarView(converted.unicodeScalars.filter { $0.value <= maximum }))
    return supported.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  func fit(_ text: String, width limit: Int? = nil) -> String {
    let text = prepare(text)
    let width = max(0, limit ?? self.width)
    if text.utf16.count <= width { return text }
    let suffix = width >= 4 ? "..." : ""
    var remaining = width - suffix.count
    let prefix = text.prefix { character in
      remaining -= String(character).utf16.count
      return remaining >= 0
    }
    return String(prefix) + suffix
  }
}

struct DrivingFrame: Equatable {
  enum Layout: String {
    case standard = "Dos secciones"
    case compact = "Diseño compacto"
    case composite = "Gráfico compuesto"
    case hybrid = "Gráfico y texto"
  }

  struct Line: Equatable, Identifiable {
    let id: Int
    let text: String
  }

  let layout: Layout
  let lines: [Line]
  var artwork: DrivingArtwork? = nil

  var mode: DrivingVisualMode {
    switch artwork {
    case .panel: .composite
    case .icon: .hybrid
    case nil: .text
    }
  }

  static func renderVisual(
    mode: DrivingVisualMode, navigation: NavigationState, media: NowPlayingState,
    fields: [DrivingTextField], uptime: TimeInterval, verifiedGlyphs: Set<String> = [], verifiedMusicGlyphs: Set<String> = []
  ) -> Self? {
    if mode == .text {
      return render(navigation: navigation, media: media, fields: fields, verifiedGlyphs: verifiedGlyphs, verifiedMusicGlyphs: verifiedMusicGlyphs)
    }
    let content = DrivingVisualContent(navigation: navigation, media: media,
                                       at: uptime, timeStep: 8)
    if mode == .composite { return .init(layout: .composite, lines: [], artwork: .panel(content)) }
    guard let frame = render(navigation: navigation, media: media, fields: fields) else { return nil }
    if frame.lines.count == 3 {
      let supported = fields.filter { (1...4).contains($0.number) && $0.width >= 13 }.sorted { $0.number < $1.number }
      let mediaLines = zip(supported.dropFirst(), [content.title, content.artist]).map { field, value in
        Line(id: field.number, text: field.fit(value))
      }
      return .init(layout: .hybrid, lines: Array(frame.lines.prefix(1)) + mediaLines, artwork: .icon(content.icon))
    }
    let lines = frame.lines.map { line in
      guard line.id == 4, let time = content.time, let field = fields.first(where: { $0.number == line.id }),
            line.text == field.prepare(content.artist) else { return line }
      let combined = line.text + " · " + time
      return field.prepare(combined).utf16.count <= field.width
        ? Line(id: line.id, text: field.fit(combined)) : line
    }
    return .init(layout: .hybrid, lines: lines, artwork: .icon(content.icon))
  }

  static func render(
    navigation: NavigationState, media: NowPlayingState, fields: [DrivingTextField], verifiedGlyphs: Set<String> = [],
    verifiedMusicGlyphs: Set<String> = []
  ) -> Self? {
    let fields = usableFields(fields)
    guard let first = fields.first else { return nil }
    let title = media.title?.trimmingCharacters(in: .whitespacesAndNewlines)
    let artist = media.artist?.trimmingCharacters(in: .whitespacesAndNewlines)
    let track = title.flatMap { $0.isEmpty ? nil : $0 } ?? "Sin pista"
    let performer = artist.flatMap { $0.isEmpty ? nil : $0 } ?? "Sin artista"
    let guides = navigation.status == .running || navigation.status == .paused
    let distance = guides ? navigation.distance : nil
    let status = navigation.status == .stale && first.width < navigation.statusText.count
      ? "GPS desactualizado" : navigation.statusText
    let maneuver = (guides ? navigation.maneuver?.rawValue ?? navigation.instruction : nil) ?? status
    let symbol = (guides ? navigation.maneuver : nil).flatMap { ProbeGlyph.direction($0, field: first, verified: verifiedGlyphs) }
    let plainLabel = [distance, maneuver].compactMap { $0 }.joined(separator: " | ")
    let next: String
    if let symbol, let distance {
      let shortWord: String
      switch navigation.maneuver {
      case .slightLeft: shortWord = "Izquierda"
      case .slightRight: shortWord = "Derecha"
      case .straight: shortWord = "Recto"
      default: shortWord = maneuver
      }
      let options = ["\(distance) \(symbol) \(maneuver)", "\(distance) \(symbol) \(shortWord)",
                     "\(distance) \(symbol)"]
      next = options.first { first.prepare($0).utf16.count <= first.width } ?? plainLabel
    } else if navigation.maneuver == .straight, plainLabel.count > first.width, let distance {
      next = "\(distance) | Recto"
    } else {
      next = plainLabel
    }
    let routeDetail = guides ? navigation.street : nil
    let street = routeDetail.flatMap { first.prepare($0) == first.prepare(maneuver) ? nil : $0 } ?? ""

    if fields.count == 1 {
      let separator = " / "
      let space = first.width - separator.count
      guard space >= 10 else { return nil }
      let shortDistance = distance?.replacingOccurrences(of: " ", with: "")
      let compactNav = symbol.map { [shortDistance, $0].compactMap { $0 }.joined() } ?? shortDistance ?? maneuver
      let left = min(space - 3, compactNav.count)
      let text = first.fit(compactNav, width: left)
        + separator + first.fit(track, width: space - left)
      return Self(layout: .compact, lines: [.init(id: first.number, text: text)])
    }

    let values: [String]
    switch fields.count {
    case 2: values = [next, track]
    case 3: values = [next, street, track]
    default:
      let musicField = fields[2]
      let hasRoom = musicField.width >= 9 && musicField.prepare(track).utf16.count > 0
      let note = title?.isEmpty == false && hasRoom ? ["♫", "♪"].first {
        verifiedMusicGlyphs.contains($0) && musicField.prepare($0) == $0
      } : nil
      values = [next, street, note.map { "\($0) \(track)" } ?? track, performer]
    }
    return Self(layout: fields.count == 4 ? .standard : .compact,
                lines: zip(fields, values).map { .init(id: $0.number, text: $0.fit($1)) })
  }

  static func usableFields(_ announced: [DrivingTextField]) -> [DrivingTextField] {
    let fields = announced.filter { (1...4).contains($0.number) && $0.width > 0 }
      .sorted { $0.number < $1.number }
    var seen: Set<Int> = []
    return fields.filter { seen.insert($0.number).inserted }
  }

  /// Empty values are intentional SDL clears. Never persist street names or Music metadata.
  func diagnosticPayload(navigation: NavigationState?, media: NowPlayingState?) -> String {
    let privateFields = lines.map { line in
      let width = line.text.utf16.count
      if line.text.isEmpty { return "mainField\(line.id)=\"\"" }
      if layout == .standard && line.id == 1, !line.text.contains("/"), let navigation,
         navigation.maneuver != nil || navigation.instruction == nil || ![.running, .paused].contains(navigation.status) {
        return "mainField1=\"\(line.text)\""
      }
      return "mainField\(line.id)=[redactado; \(width) UTF-16]"
    }
    let nav = navigation?.status.rawValue ?? "Sin proveedor"
    let street = navigation?.street?.isEmpty == false ? "presente" : "no informada"
    let song = media?.title?.isEmpty == false ? "presente" : "no informada"
    let artist = media?.artist?.isEmpty == false ? "presente" : "no informado"
    return "\(privateFields.joined(separator: " · ")) · navegación=\(nav) · calle=\(street) · pista=\(song) · artista=\(artist)"
  }

}

struct DrivingHMIStatus: Equatable {
  var level: String?
  var context: String?
  var audio: String?
}

enum SDLPermissionEvidence: String, Equatable {
  case allowed = "Permitido"
  case denied = "Denegado"
  case notListed = "Fuera de la lista"
  case unknown = "Sin datos"
}

struct DrivingDisplay: Equatable {
  let fields: [DrivingTextField]
  let hmi: DrivingHMIStatus
  let showAllowed: Bool
  var showTextPermissions: [SDLPermissionEvidence] = []
  var physicalFord = false
  var isRPC42 = false
  var distraction: String?
  var lastExplicitContext: String?

  private var usesLegacyContextFallback: Bool {
    hmi.context == nil && isRPC42 && distraction == "DD_OFF"
      && (lastExplicitContext == nil || lastExplicitContext == "MAIN")
  }

  var parkedContextBlockers: [String] {
    var reasons: [String] = []
    if hmi.level != "FULL" {
      reasons.append("Nivel HMI: \(hmi.level ?? "sin informar"); se requiere FULL")
    }
    if hmi.context != "MAIN", !usesLegacyContextFallback {
      if let context = hmi.context {
        reasons.append("Contexto SDL: \(context); se requiere MAIN")
      } else {
        reasons.append("Contexto SDL ausente; la compatibilidad con RPC 4.2 requiere DD_OFF y ningún contexto bloqueante previo")
      }
    }
    if let distraction, distraction != "DD_OFF" {
      reasons.append("Restricción de distracción SDL: \(distraction)")
    }
    return reasons
  }

  var blockers: [String] {
    parkedContextBlockers + (showAllowed ? [] : ["Show no está autorizado por SDL"])
  }

  var passiveEligibility: String {
    // SDL reports HMI-level RPC permissions separately. Neither those permissions nor the
    // negotiated text fields authorize a passive Show during DD_ON on this head unit.
    if distraction == "DD_ON" { return "retenido · falta autorización de Ford para DD_ON" }
    if let blocker = blockers.first { return "retenido · \(blocker)" }
    return distraction == "DD_OFF" ? "elegible · DD_OFF" : "contexto principal · distracción sin informar"
  }

  func permitsTextField(_ field: Int) -> Bool {
    let index = field - 1
    return !showTextPermissions.indices.contains(index) || showTextPermissions[index] != .denied
  }
}

struct DrivingShowFailure {
  let message: String
  var retryable = false
  var dispatched = true
  var timedOut = false
  var payloadSpecific = false
  var stalledArtwork = false

  static func fromSDL(code: String, receivedResponse: Bool) -> Self {
    let retryableCodes = ["RETRY", "REJECTED", "ABORTED", "IN_USE", "TOO_MANY_PENDING_REQUESTS", "TIMED_OUT"]
    return .init(message: "Show no se aplicó (\(code)).",
                 retryable: !receivedResponse || retryableCodes.contains(code),
                 payloadSpecific: ["INVALID_DATA", "CHAR_LIMIT_EXCEEDED"].contains(code))
  }
}

struct DrivingShowStatus {
  var sent = 0
  var accepted = 0
  var rejected = 0
  var timedOut = 0
  var lastAcceptedAt: Date?
  var lastAcceptedMode: DrivingVisualMode?
  var pending = "Sin sesión SDL"
  var lastError: String?
}

@MainActor
final class DrivingScreenPresenter: ObservableObject {
  typealias Sender = (DrivingFrame, @escaping (DrivingShowFailure?) -> Void) -> Void

  @Published private(set) var navigation: NavigationState
  @Published private(set) var media: NowPlayingState
  @Published private(set) var preview: DrivingFrame?
  @Published private(set) var lineLimit = 18
  @Published private(set) var musicAccess = MusicAccess.notDetermined
  @Published private(set) var musicMessage: String?
  @Published private(set) var showStatus = DrivingShowStatus()
  @Published private(set) var visualMode = DrivingVisualMode.text
  @Published private(set) var outputStatus = "Vista previa local"

  let liveNavigation: MapKitNavigationProvider
  let appleMusic: AppleMusicNowPlaying
  private let navigationProvider: any NavigationProvider
  private let mediaProvider: any NowPlayingProvider
  private let now: () -> TimeInterval
  private let interval: TimeInterval
  private var display: DrivingDisplay?
  private var sender: Sender?
  private var onBlockers: (([String]) -> Void)?
  private var onVisualFailure: ((String) -> Void)?
  private var onVisualAccepted: ((DrivingVisualMode) -> Void)?
  private var dispatchedFrame: DrivingFrame?
  private var lastBlockers: [String]?
  private var lastAccepted: DrivingFrame?
  private var rejectedFrame: DrivingFrame?
  private var lastSentAt: TimeInterval?
  private var inFlight: Int?
  private var nextShowID = 0
  private var retries = 0
  private var retryAt: TimeInterval?
  private let responseTimeout: TimeInterval
  private var responseTask: Task<Void, Never>?
  private var graphicsSuspended = false
  private var rejected = false
  private var generation = UUID()
  private var displayRevision = 0
  private var renderTask: Task<Void, Never>?
  private var visualTick: Task<Void, Never>?
  private var visualFields: [DrivingTextField]?
  private var verifiedGlyphs: Set<String> = []
  private var verifiedMusicGlyphs: Set<String> = []

  init(
    navigation: (any NavigationProvider)? = nil,
    liveNavigation: MapKitNavigationProvider? = nil,
    media: (any NowPlayingProvider)? = nil,
    appleMusicClient: (any SystemPlaybackClient)? = nil,
    interval: TimeInterval = 4,
    responseTimeout: TimeInterval = 20,
    now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
  ) {
    let live = liveNavigation ?? MapKitNavigationProvider()
    self.liveNavigation = live
    appleMusic = AppleMusicNowPlaying(client: appleMusicClient ?? MusicKitSystemPlaybackClient())
    navigationProvider = navigation ?? live
    mediaProvider = media ?? appleMusic
    self.navigation = navigationProvider.state
    self.media = mediaProvider.state
    self.interval = interval
    self.responseTimeout = responseTimeout
    self.now = now
    appleMusic.changed = { [weak self] in self?.refresh() }
    live.changed = { [weak self] in self?.refresh() }
    appleMusic.refresh()
    refresh()
  }

  func setForeground(_ foreground: Bool) {
    liveNavigation.setForeground(foreground)
    appleMusic.setForeground(foreground)
  }

  func start() {
    navigationProvider.start()
    refresh()
  }

  func reset() {
    navigationProvider.reset()
    refresh()
  }

  func refreshMusicAccess() { appleMusic.refresh() }
  func requestMusicAccess() async { await appleMusic.requestAccess() }

  var hasAuthorizedMusic: Bool { musicAccess == .authorized }

  func setLineLimit(_ limit: Int) {
    lineLimit = min(30, max(16, limit))
    refresh()
  }

  func togglePlayback() {
    mediaProvider.togglePlayback()
    refresh()
  }

  func nextTrack() {
    mediaProvider.next()
    refresh()
  }

  func previousTrack() {
    mediaProvider.previous()
    refresh()
  }

  func connect(onBlockers: (([String]) -> Void)? = nil, onVisualFailure: ((String) -> Void)? = nil,
               onVisualAccepted: ((DrivingVisualMode) -> Void)? = nil, sender: @escaping Sender) {
    disconnect()
    self.sender = sender
    self.onBlockers = onBlockers
    self.onVisualFailure = onVisualFailure
    self.onVisualAccepted = onVisualAccepted
  }

  func updateDisplay(_ display: DrivingDisplay) {
    if self.display?.blockers != display.blockers || self.display?.fields != display.fields ||
        self.display?.showTextPermissions != display.showTextPermissions {
      displayRevision += 1
      lastAccepted = nil
      rejectedFrame = nil
      rejected = false
      retries = 0
      retryAt = nil
      renderTask?.cancel()
      renderTask = nil
    }
    self.display = display
    liveNavigation.setFordVisualHold(display.physicalFord && display.distraction == "DD_ON")
    refresh()
  }

  func useVisualMode(_ mode: DrivingVisualMode, fields: [DrivingTextField]? = nil) {
    visualMode = mode
    visualFields = fields
    lastAccepted = nil
    rejectedFrame = nil
    visualTick?.cancel()
    visualTick = nil
    if mode != .text {
      visualTick = Task { [weak self] in
        while !Task.isCancelled {
          do { try await Task.sleep(for: .seconds(4)) } catch { return }
          guard let self else { return }
          self.appleMusic.refresh()
          self.refresh()
        }
      }
    }
    refresh()
  }

  func latestFrame(for uploaded: DrivingFrame) -> DrivingFrame? {
    if navigationProvider === liveNavigation { liveNavigation.advance() }
    guard let preview, preview.mode == uploaded.mode else { return nil }
    switch (uploaded.artwork, preview.artwork) {
    case (.panel(let rendered), .panel(let pending)):
      return rendered.hasSameGuidanceAndTrack(as: pending) ? uploaded : nil
    case (.icon(let rendered), .icon(let pending)):
      return rendered == pending ? preview : nil
    default:
      return nil
    }
  }

  func useVerifiedGlyphs(_ symbols: Set<String>, music: Set<String> = []) {
    guard symbols != verifiedGlyphs || music != verifiedMusicGlyphs else { return }
    verifiedGlyphs = symbols
    verifiedMusicGlyphs = music
    refresh()
  }

  func recordSDKShowDispatch(_ frame: DrivingFrame) {
    lastSentAt = now()
    dispatchedFrame = frame
  }

  func suspendForGraphics() -> Bool {
    guard sender != nil, inFlight == nil else { return false }
    graphicsSuspended = true
    renderTask?.cancel()
    renderTask = nil
    refresh()
    return true
  }

  var graphicsOwnsDisplay: Bool { graphicsSuspended && sender != nil }

  var canSendDiagnosticShow: Bool {
    sender != nil && inFlight == nil && (lastSentAt.map { now() - $0 >= interval } ?? true)
  }

  func reserveGraphicsShow() -> Bool {
    let time = now()
    guard graphicsSuspended, inFlight == nil,
          lastSentAt.map({ time - $0 >= interval }) ?? true else { return false }
    lastSentAt = time
    return true
  }

  func resumeAfterGraphics() {
    graphicsSuspended = false
    lastAccepted = nil
    rejectedFrame = nil
    rejected = false
    retries = 0
    retryAt = nil
    refresh()
  }

  func disconnect() {
    renderTask?.cancel()
    renderTask = nil
    responseTask?.cancel()
    responseTask = nil
    generation = UUID()
    visualTick?.cancel()
    visualTick = nil
    visualMode = .text
    visualFields = nil
    verifiedGlyphs = []
    verifiedMusicGlyphs = []
    sender = nil
    onBlockers = nil
    onVisualFailure = nil
    onVisualAccepted = nil
    dispatchedFrame = nil
    lastBlockers = nil
    display = nil
    liveNavigation.setFordVisualHold(false)
    lastAccepted = nil
    rejectedFrame = nil
    // A fresh registration must not shorten the cooldown of a parked probe.
    inFlight = nil
    graphicsSuspended = false
    rejected = false
    retries = 0
    retryAt = nil
    refresh()
  }

  func flush() {
    if navigationProvider === liveNavigation { liveNavigation.advance() }
    guard let display, let sender else { setPending("Sin sesión SDL"); return }
    guard let preview else { setPending("Sin plantilla de texto compatible"); return }
    if graphicsSuspended { setPending("Prueba gráfica activa"); return }
    if let blocker = display.blockers.first { setPending(blocker); return }
    if rejected { setPending("Retenido hasta un cambio de permisos o contexto"); return }
    if inFlight != nil { setPending("Esperando respuesta de Show"); return }
    if preview == rejectedFrame { setPending("Esperando texto distinto al rechazado"); return }
    guard preview != lastAccepted else { setPending("Contenido idéntico al aceptado"); return }

    let time = now()
    let eligibleAt = max(lastSentAt.map { $0 + interval } ?? time, retryAt ?? time)
    if eligibleAt > time {
      setPending(retryAt == nil ? "Último estado pendiente por intervalo" : "Último estado pendiente de reintento")
      if renderTask == nil {
        renderTask = Task { [weak self] in
          do { try await Task.sleep(for: .seconds(eligibleAt - time)) } catch { return }
          self?.renderTask = nil
          self?.flush()
        }
      }
      return
    }

    renderTask?.cancel()
    renderTask = nil
    lastSentAt = time
    nextShowID += 1
    let showID = nextShowID
    inFlight = showID
    dispatchedFrame = nil
    let generation = generation
    let revision = displayRevision
    let stateID = navigation.sequence
    showStatus.sent += 1
    setPending("Esperando respuesta de Show")
    liveNavigation.trace.record("Show solicitado", state: stateID, show: showID)
    let complete: (DrivingShowFailure?) -> Void = { [weak self] failure in
      guard let self, generation == self.generation else { return }
      guard self.inFlight == showID else {
        self.liveNavigation.trace.record("Show: respuesta tardía descartada", state: stateID, show: showID)
        return
      }
      self.responseTask?.cancel()
      self.responseTask = nil
      self.inFlight = nil
      let transmittedFrame = self.dispatchedFrame ?? preview
      self.dispatchedFrame = nil
      if let failure {
        if !failure.dispatched {
          self.showStatus.sent -= 1
        } else if failure.timedOut {
          self.showStatus.timedOut += 1
        } else {
          self.showStatus.rejected += 1
        }
        self.showStatus.lastError = failure.message
        self.liveNavigation.trace.record(failure.message, state: stateID, show: showID, severity: .warning,
                                         metrics: ["duracionMs": (self.now() - time) * 1_000])
        if revision == self.displayRevision {
          self.outputStatus = failure.message
          if failure.retryable {
            // Keep one pending frame and slow down if Core is still busy.
            self.retries = min(5, self.retries + 1)
            self.retryAt = self.now() + min(30, pow(2, Double(self.retries)))
          } else if failure.payloadSpecific {
            self.rejectedFrame = preview
          } else {
            self.rejected = true
          }
          if preview.mode != .text, failure.timedOut || !failure.retryable ||
              ((failure.dispatched || failure.stalledArtwork) && self.retries >= 2) {
            self.onVisualFailure?(failure.message)
          }
        }
      } else {
        self.showStatus.accepted += 1
        self.showStatus.lastAcceptedAt = Date()
        self.showStatus.lastAcceptedMode = transmittedFrame.mode
        self.showStatus.lastError = nil
        self.liveNavigation.trace.record("Show aceptado", state: stateID, show: showID,
                                         metrics: ["duracionMs": (self.now() - time) * 1_000])
        if revision == self.displayRevision {
          self.lastAccepted = transmittedFrame
          self.rejectedFrame = nil
          self.retryAt = nil
          self.retries = 0
          self.outputStatus = transmittedFrame.mode == .text ? "Plantilla predeterminada de SYNC" : transmittedFrame.mode.rawValue
          if transmittedFrame.mode != .text { self.onVisualAccepted?(transmittedFrame.mode) }
        }
      }
      self.flush()
    }
    let timeout = responseTimeout
    responseTask = Task {
      do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
      complete(.init(message: "Show sin respuesta a tiempo", retryable: true, timedOut: true))
    }
    sender(preview, complete)
  }

  private func setPending(_ message: String) {
    guard showStatus.pending != message else { return }
    showStatus.pending = message
    liveNavigation.trace.record(message, state: navigation.sequence)
  }

  private func refresh() {
    let previousSequence = navigation.sequence
    if navigation != navigationProvider.state { navigation = navigationProvider.state }
    if media != mediaProvider.state { media = mediaProvider.state }
    if musicAccess != appleMusic.access { musicAccess = appleMusic.access }
    if musicMessage != appleMusic.message { musicMessage = appleMusic.message }
    let announced = visualFields ?? display?.fields ?? (1...4).map { DrivingTextField(number: $0, width: lineLimit, encoding: .utf8) }
    let fields = announced.map {
      DrivingTextField(number: $0.number, width: min($0.width, lineLimit), encoding: $0.encoding)
    }
    let next = DrivingFrame.renderVisual(mode: visualMode, navigation: navigation, media: media,
                                         fields: fields, uptime: now(), verifiedGlyphs: verifiedGlyphs,
                                         verifiedMusicGlyphs: verifiedMusicGlyphs).flatMap { frame -> DrivingFrame? in
      guard let display else { return frame }
      let eligible = frame.lines.filter { display.permitsTextField($0.id) }
      guard !eligible.isEmpty || frame.artwork != nil else { return nil }
      return DrivingFrame(layout: frame.layout, lines: eligible, artwork: frame.artwork)
    }
    if next != preview || navigation.sequence != previousSequence {
      liveNavigation.trace.record(next == preview ? "Presentador: texto idéntico" : "Presentador: texto actualizado",
                                  state: navigation.sequence)
    }
    if preview != next { preview = next }
    if let display {
      var blockers = display.blockers
      if preview == nil { blockers.append("Espacio de texto compatible insuficiente") }
      if blockers != lastBlockers {
        lastBlockers = blockers
        onBlockers?(blockers)
      }
      if !rejected, retryAt == nil {
        outputStatus = graphicsSuspended ? "Texto en pausa durante la prueba gráfica"
          : blockers.first ?? (visualMode == .text ? "Plantilla predeterminada de SYNC" : visualMode.rawValue)
      }
    } else {
      outputStatus = "Vista previa local"
    }
    flush()
  }

}

import Combine
import Foundation

enum DrivingMediaSource: String, CaseIterable, Identifiable {
  case demo = "Medios de prueba"
  case appleMusic = "Apple Music"
  var id: Self { self }
}

enum DrivingNavigationSource: String, CaseIterable, Identifiable {
  case live = "GPS · Apple Maps"
  case demo = "Ruta de demostración"
  var id: Self { self }
}

struct DrivingTextField: Equatable {
  enum Encoding: Equatable { case ascii, latin1, utf8 }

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
    fields: [DrivingTextField], mediaSource: DrivingMediaSource, uptime: TimeInterval
  ) -> Self? {
    if mode == .text { return render(navigation: navigation, media: media, fields: fields, mediaSource: mediaSource) }
    let content = DrivingVisualContent(navigation: navigation, media: media, source: mediaSource,
                                       at: uptime, timeStep: 8)
    if mode == .composite { return .init(layout: .composite, lines: [], artwork: .panel(content)) }
    guard let frame = render(navigation: navigation, media: media, fields: fields, mediaSource: mediaSource) else { return nil }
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
    navigation: NavigationState, media: NowPlayingState, fields: [DrivingTextField],
    mediaSource: DrivingMediaSource = .demo
  ) -> Self? {
    let fields = fields.filter { (1...4).contains($0.number) && $0.width >= 13 }.sorted { $0.number < $1.number }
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
    let navigationLabel = [distance, maneuver].compactMap { $0 }.joined(separator: " | ")
    let simMarker = navigation.isSimulated && (navigation.status == .running || navigation.status == .paused)
    let navigationBudget = first.width - (fields.count < 4 && simMarker ? 4 : 0)
    let next: String
    if navigation.maneuver == .straight, navigationLabel.count > navigationBudget, let distance {
      next = "\(distance) | Recto"
    } else {
      next = navigationLabel
    }
    let routeDetail = guides ? (navigation.street ?? (navigation.isSimulated ? navigation.instruction : nil)) : nil
    let detail = routeDetail.flatMap { first.prepare($0) == first.prepare(maneuver) ? nil : $0 }
    let street = detail.map { navigation.isSimulated ? "SIM " + $0 : $0 } ?? ""
    let trackLine = mediaSource == .demo ? "Demo \(track)" : track

    if fields.count == 1 {
      let prefix = mediaSource == .demo ? "Demo " : simMarker ? "SIM " : ""
      let separator = " / "
      let space = first.width - prefix.count - separator.count
      guard space >= 10 else { return nil }
      let compactNav = distance?.replacingOccurrences(of: " ", with: "") ?? maneuver
      let left = min(space - 3, compactNav.count)
      let text = prefix + first.fit(compactNav, width: left)
        + separator + first.fit(track, width: space - left)
      return Self(layout: .compact, lines: [.init(id: first.number, text: text)])
    }

    let compactNav = simMarker ? "SIM \(next)" : next
    let values: [String]
    switch fields.count {
    case 2: values = [compactNav, trackLine]
    case 3: values = [compactNav, street, trackLine]
    default: values = [next, street, trackLine, performer]
    }
    return Self(layout: fields.count == 4 ? .standard : .compact,
                lines: zip(fields, values).map { .init(id: $0.number, text: $0.fit($1)) })
  }
}

struct DrivingHMIStatus: Equatable {
  var level: String?
  var context: String?
  var audio: String?
}

struct DrivingDisplay: Equatable {
  let fields: [DrivingTextField]
  let hmi: DrivingHMIStatus
  let showAllowed: Bool
  var isRPC42 = false
  var distraction: String?
  var lastExplicitContext: String?

  private var usesLegacyContextFallback: Bool {
    hmi.context == nil && isRPC42 && distraction == "DD_OFF"
      && (lastExplicitContext == nil || lastExplicitContext == "MAIN")
  }

  var blockers: [String] {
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
    if !showAllowed {
      reasons.append("Show no está autorizado por SDL")
    }
    return reasons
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
  @Published private(set) var navigationSource: DrivingNavigationSource
  @Published private(set) var media: NowPlayingState
  @Published private(set) var preview: DrivingFrame?
  @Published private(set) var mediaSource = DrivingMediaSource.demo
  @Published private(set) var lineLimit = 18
  @Published private(set) var musicAccess = MusicAccess.notDetermined
  @Published private(set) var musicMessage: String?
  @Published private(set) var showStatus = DrivingShowStatus()
  @Published private(set) var visualMode = DrivingVisualMode.text
  @Published private(set) var outputStatus = "Vista previa local"

  private let demoNavigation: any NavigationProvider
  let liveNavigation: MapKitNavigationProvider
  private var navigationProvider: any NavigationProvider {
    navigationSource == .live ? liveNavigation : demoNavigation
  }
  private let mediaProvider: any NowPlayingProvider
  private let appleMusic: AppleMusicNowPlaying
  private var activeMedia: any NowPlayingProvider {
    mediaSource == .appleMusic ? appleMusic : mediaProvider
  }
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
  private var simulationTask: Task<Void, Never>?
  private var visualTick: Task<Void, Never>?
  private var visualFields: [DrivingTextField]?

  init(
    navigation: any NavigationProvider = SimulatedNavigationProvider(),
    navigationSource: DrivingNavigationSource = .demo,
    liveNavigation: MapKitNavigationProvider? = nil,
    media: any NowPlayingProvider = SimulatedNowPlayingProvider(),
    appleMusicClient: (any SystemPlaybackClient)? = nil,
    interval: TimeInterval = 4,
    responseTimeout: TimeInterval = 20,
    now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
  ) {
    demoNavigation = navigation
    let live = liveNavigation ?? MapKitNavigationProvider()
    self.liveNavigation = live
    self.navigationSource = navigationSource
    mediaProvider = media
    appleMusic = AppleMusicNowPlaying(client: appleMusicClient ?? MusicKitSystemPlaybackClient())
    self.navigation = navigationSource == .live ? live.state : navigation.state
    self.media = media.state
    self.interval = interval
    self.responseTimeout = responseTimeout
    self.now = now
    appleMusic.changed = { [weak self] in self?.refresh() }
    live.changed = { [weak self] in self?.refresh() }
    refresh()
  }

  func selectNavigation(_ source: DrivingNavigationSource) {
    guard source != navigationSource, !liveNavigation.isNavigating else { return }
    stopSimulation()
    navigationProvider.reset()
    navigationSource = source
    refresh()
  }

  func planDestination(_ destination: NavigationDestination) {
    guard navigationSource == .live else { return }
    liveNavigation.startNavigation(to: destination)
  }

  func setForeground(_ foreground: Bool) {
    liveNavigation.setForeground(foreground)
  }

  func start() {
    navigationProvider.start()
    refresh()
    guard navigationSource == .demo, simulationTask == nil else { return }
    simulationTask = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(2)) } catch { break }
        guard let self else { break }
        self.navigationProvider.advance()
        self.refresh()
        if self.navigation.status != .running { break }
      }
      if !Task.isCancelled { self?.simulationTask = nil }
    }
  }

  func pause() {
    navigationProvider.pause()
    stopSimulation()
    refresh()
  }

  func reset() {
    navigationProvider.reset()
    stopSimulation()
    refresh()
  }

  func selectMedia(_ source: DrivingMediaSource) {
    guard source != mediaSource else { return }
    mediaSource = source
    if source == .appleMusic { appleMusic.select() } else { appleMusic.deselect() }
    refresh()
  }

  func refreshMusicAccess() { appleMusic.refresh() }
  func requestMusicAccess() async { await appleMusic.requestAccess() }

  var hasAuthorizedMusic: Bool { mediaSource == .appleMusic && musicAccess == .authorized }

  func setLineLimit(_ limit: Int) {
    lineLimit = min(30, max(16, limit))
    refresh()
  }

  func togglePlayback() {
    activeMedia.togglePlayback()
    refresh()
  }

  func nextTrack() {
    activeMedia.next()
    refresh()
  }

  func previousTrack() {
    activeMedia.previous()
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
    if self.display?.blockers != display.blockers || self.display?.fields != display.fields {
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
          if self.mediaSource == .appleMusic { self.appleMusic.refresh() } else { self.refresh() }
        }
      }
    }
    refresh()
  }

  func latestFrame(for uploaded: DrivingFrame) -> DrivingFrame? {
    if navigationSource == .live { liveNavigation.advance() }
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
    sender = nil
    onBlockers = nil
    onVisualFailure = nil
    onVisualAccepted = nil
    dispatchedFrame = nil
    lastBlockers = nil
    display = nil
    lastAccepted = nil
    rejectedFrame = nil
    lastSentAt = nil
    inFlight = nil
    graphicsSuspended = false
    rejected = false
    retries = 0
    retryAt = nil
    refresh()
  }

  func flush() {
    if navigationSource == .live { liveNavigation.advance() }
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
        self.liveNavigation.trace.record(failure.message, state: stateID, show: showID)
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
        self.liveNavigation.trace.record("Show aceptado", state: stateID, show: showID)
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
    navigation = navigationProvider.state
    media = activeMedia.state
    musicAccess = appleMusic.access
    musicMessage = appleMusic.message
    let announced = visualFields ?? display?.fields ?? (1...4).map { DrivingTextField(number: $0, width: lineLimit, encoding: .utf8) }
    let fields = announced.map {
      DrivingTextField(number: $0.number, width: min($0.width, lineLimit), encoding: $0.encoding)
    }
    let next = DrivingFrame.renderVisual(mode: visualMode, navigation: navigation, media: media,
                                         fields: fields, mediaSource: mediaSource, uptime: now())
    if next != preview || navigation.sequence != previousSequence {
      liveNavigation.trace.record(next == preview ? "Presentador: texto idéntico" : "Presentador: texto actualizado",
                                  state: navigation.sequence)
    }
    preview = next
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

  private func stopSimulation() {
    simulationTask?.cancel()
    simulationTask = nil
  }
}

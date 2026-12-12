import Combine
import Foundation

enum DrivingMediaSource: String, CaseIterable, Identifiable {
  case demo = "Medios de prueba"
  case appleMusic = "Apple Music"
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
  }

  struct Line: Equatable, Identifiable {
    let id: Int
    let text: String
  }

  let layout: Layout
  let lines: [Line]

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
    let distance = navigation.status == .arrived ? nil : navigation.distance
    let maneuver = navigation.maneuver?.rawValue ?? navigation.status.rawValue
    let navigationLabel = [distance, maneuver].compactMap { $0 }.joined(separator: " | ")
    let navigationBudget = first.width - (fields.count < 4 && navigation.maneuver != nil ? 4 : 0)
    let next: String
    if navigation.maneuver == .straight, navigationLabel.count > navigationBudget, let distance {
      next = "\(distance) | Recto"
    } else {
      next = navigationLabel
    }
    let street = navigation.street.map { "SIM \($0)" } ?? "Sin ruta"
    let trackLine = mediaSource == .demo ? "Demo \(track)" : track

    if fields.count == 1 {
      let prefix = mediaSource == .demo ? "Demo " : "SIM "
      let separator = " / "
      let space = first.width - prefix.count - separator.count
      guard space >= 10 else { return nil }
      let compactNav = distance?.replacingOccurrences(of: " ", with: "") ?? maneuver
      let left = min(space - 3, compactNav.count)
      let text = prefix + first.fit(compactNav, width: left)
        + separator + first.fit(track, width: space - left)
      return Self(layout: .compact, lines: [.init(id: first.number, text: text)])
    }

    let compactNav = navigation.maneuver == nil ? next : "SIM \(next)"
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

@MainActor
final class DrivingScreenPresenter: ObservableObject {
  typealias Sender = (DrivingFrame, @escaping (String?) -> Void) -> Void

  @Published private(set) var navigation: NavigationState
  @Published private(set) var media: NowPlayingState
  @Published private(set) var preview: DrivingFrame?
  @Published private(set) var mediaSource = DrivingMediaSource.demo
  @Published private(set) var lineLimit = 18
  @Published private(set) var musicAccess = MusicAccess.notDetermined
  @Published private(set) var musicMessage: String?
  @Published private(set) var outputStatus = "Vista previa local"

  private let navigationProvider: any NavigationProvider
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
  private var lastBlockers: [String]?
  private var lastSent: DrivingFrame?
  private var lastSentAt: TimeInterval?
  private var sending = false
  private var graphicsSuspended = false
  private var rejected = false
  private var generation = UUID()
  private var displayRevision = 0
  private var renderTask: Task<Void, Never>?
  private var simulationTask: Task<Void, Never>?

  init(
    navigation: any NavigationProvider = SimulatedNavigationProvider(),
    media: any NowPlayingProvider = SimulatedNowPlayingProvider(),
    appleMusicClient: (any SystemPlaybackClient)? = nil,
    interval: TimeInterval = 2,
    now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
  ) {
    navigationProvider = navigation
    mediaProvider = media
    appleMusic = AppleMusicNowPlaying(client: appleMusicClient ?? MusicKitSystemPlaybackClient())
    self.navigation = navigation.state
    self.media = media.state
    self.interval = interval
    self.now = now
    appleMusic.changed = { [weak self] in self?.refresh() }
    refresh()
  }

  func start() {
    navigationProvider.start()
    refresh()
    guard simulationTask == nil else { return }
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

  func connect(onBlockers: (([String]) -> Void)? = nil, sender: @escaping Sender) {
    disconnect()
    self.sender = sender
    self.onBlockers = onBlockers
  }

  func updateDisplay(_ display: DrivingDisplay) {
    if display != self.display {
      displayRevision += 1
      rejected = false
      if self.display?.blockers != display.blockers || self.display?.fields != display.fields {
        lastSent = nil
      }
      self.display = display
    }
    refresh()
  }

  func suspendForGraphics() -> Bool {
    guard sender != nil, !sending else { return false }
    graphicsSuspended = true
    renderTask?.cancel()
    renderTask = nil
    refresh()
    return true
  }

  func resumeAfterGraphics() {
    graphicsSuspended = false
    lastSent = nil
    rejected = false
    refresh()
  }

  func disconnect() {
    renderTask?.cancel()
    renderTask = nil
    generation = UUID()
    sender = nil
    onBlockers = nil
    lastBlockers = nil
    display = nil
    lastSent = nil
    lastSentAt = nil
    sending = false
    graphicsSuspended = false
    rejected = false
    refresh()
  }

  func flush() {
    guard let display, let sender, let preview, !sending, !rejected, !graphicsSuspended,
          display.blockers.isEmpty, preview != lastSent else { return }
    if let lastSentAt {
      let remaining = interval - (now() - lastSentAt)
      if remaining > 0 {
        if renderTask == nil {
          renderTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            self?.renderTask = nil
            self?.flush()
          }
        }
        return
      }
    }

    renderTask?.cancel()
    renderTask = nil
    lastSentAt = now()
    lastSent = preview
    sending = true
    let generation = generation
    let revision = displayRevision
    sender(preview) { [weak self] error in
      guard let self, generation == self.generation else { return }
      self.sending = false
      if let error, revision == self.displayRevision {
        self.rejected = true
        self.outputStatus = error
      } else {
        self.flush()
      }
    }
  }

  private func refresh() {
    navigation = navigationProvider.state
    media = activeMedia.state
    musicAccess = appleMusic.access
    musicMessage = appleMusic.message
    let announced = display?.fields ?? (1...4).map { DrivingTextField(number: $0, width: lineLimit, encoding: .utf8) }
    let fields = announced.map {
      DrivingTextField(number: $0.number, width: min($0.width, lineLimit), encoding: $0.encoding)
    }
    preview = DrivingFrame.render(navigation: navigation, media: media, fields: fields, mediaSource: mediaSource)
    if let display {
      var blockers = display.blockers
      if preview == nil { blockers.append("Espacio de texto compatible insuficiente") }
      if blockers != lastBlockers {
        lastBlockers = blockers
        onBlockers?(blockers)
      }
      if !rejected {
        outputStatus = graphicsSuspended ? "Texto en pausa durante la prueba gráfica"
          : blockers.first ?? "Plantilla predeterminada de SYNC"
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

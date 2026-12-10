import Combine
import Foundation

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
    navigation: NavigationState, media: NowPlayingState, fields: [DrivingTextField]
  ) -> Self? {
    let fields = fields.filter { (1...4).contains($0.number) && $0.width >= 13 }.sorted { $0.number < $1.number }
    guard let first = fields.first else { return nil }
    let title = media.title?.trimmingCharacters(in: .whitespacesAndNewlines)
    let artist = media.artist?.trimmingCharacters(in: .whitespacesAndNewlines)
    let track = title.flatMap { $0.isEmpty ? nil : $0 } ?? "Sin pista"
    let performer = artist.flatMap { $0.isEmpty ? nil : $0 } ?? "Sin artista"
    let distance = navigation.status == .arrived ? nil : navigation.distance
    let maneuver = navigation.maneuver?.rawValue ?? navigation.status.rawValue
    let cue = navigation.maneuver.flatMap { first.encoding == .utf8 ? $0.symbol : nil }
    let next = [distance, cue, maneuver].compactMap { $0 }.joined(separator: " ")
    let street = navigation.street ?? ""
    let instruction = navigation.instruction ?? navigation.status.rawValue
    let navDetails = street.isEmpty ? instruction : "\(street) / \(instruction)"
    let mediaDetails = [performer, media.playback?.rawValue].compactMap { $0 }.joined(separator: " / ")
    let paused = navigation.status == .paused ? " (pausa)" : ""

    if fields.count == 1 {
      // Give both sections their own budget and label the entire line as simulated.
      let prefix = "Demo "
      let separator = " | "
      let space = first.width - prefix.count - separator.count
      guard space >= 10 else { return nil }
      let left = (space + 1) / 2
      let compactNav = [distance, navigation.maneuver.map { String($0.rawValue.prefix(3)) }]
        .compactMap { $0 }.joined(separator: "")
      let text = prefix + first.fit(compactNav.isEmpty ? maneuver : compactNav, width: left)
        + separator + first.fit(track, width: space - left)
      return Self(layout: .compact, lines: [.init(id: first.number, text: text)])
    }

    let overview: String
    if first.width < 22, let distance {
      let shortCue = navigation.maneuver.map { String($0.rawValue.prefix(3)).lowercased() } ?? ""
      let compact = "Demo \(distance) \(shortCue)"
      overview = compact.count <= first.width ? compact : "Demo \(distance)"
    } else {
      overview = "Demo N \(next)\(paused)"
    }
    let trackLine = "Demo M \(track)"
    let values: [String]
    switch fields.count {
    case 2: values = ["\(overview) \(street)", "\(trackLine) / \(mediaDetails)"]
    case 3: values = [overview, navDetails, "\(trackLine) / \(mediaDetails)"]
    default: values = [overview, navDetails, trackLine, mediaDetails]
    }
    return Self(layout: fields.count == 4 ? .standard : .compact,
                lines: zip(fields, values).map { .init(id: $0.number, text: $0.fit($1)) })
  }
}

struct DrivingDisplay: Equatable {
  let fields: [DrivingTextField]
  let isForeground: Bool
  let showAllowed: Bool
}

@MainActor
final class DrivingScreenPresenter: ObservableObject {
  typealias Sender = (DrivingFrame, @escaping (String?) -> Void) -> Void

  @Published private(set) var navigation: NavigationState
  @Published private(set) var media: NowPlayingState
  @Published private(set) var preview: DrivingFrame?
  @Published private(set) var outputStatus = "Vista previa local"

  private let navigationProvider: any NavigationProvider
  private let mediaProvider: any NowPlayingProvider
  private let now: () -> TimeInterval
  private let interval: TimeInterval
  private var display: DrivingDisplay?
  private var sender: Sender?
  private var lastSent: DrivingFrame?
  private var lastSentAt: TimeInterval?
  private var sending = false
  private var rejected = false
  private var generation = UUID()
  private var displayRevision = 0
  private var renderTask: Task<Void, Never>?
  private var simulationTask: Task<Void, Never>?

  init(
    navigation: any NavigationProvider = SimulatedNavigationProvider(),
    media: any NowPlayingProvider = SimulatedNowPlayingProvider(),
    interval: TimeInterval = 2,
    now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
  ) {
    navigationProvider = navigation
    mediaProvider = media
    self.navigation = navigation.state
    self.media = media.state
    self.interval = interval
    self.now = now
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

  func connect(sender: @escaping Sender) {
    disconnect()
    self.sender = sender
  }

  func updateDisplay(_ display: DrivingDisplay) {
    if display != self.display {
      displayRevision += 1
      rejected = false
      if self.display?.isForeground != display.isForeground || self.display?.fields != display.fields {
        lastSent = nil
      }
      self.display = display
    }
    refresh()
  }

  func disconnect() {
    renderTask?.cancel()
    renderTask = nil
    generation = UUID()
    sender = nil
    display = nil
    lastSent = nil
    lastSentAt = nil
    sending = false
    rejected = false
    refresh()
  }

  func flush() {
    guard let display, let sender, let preview, !sending, !rejected,
          display.isForeground, display.showAllowed, preview != lastSent else { return }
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
    media = mediaProvider.state
    let fields = display?.fields ?? (1...4).map { DrivingTextField(number: $0, width: 38, encoding: .utf8) }
    preview = DrivingFrame.render(navigation: navigation, media: media, fields: fields)
    if !rejected {
      if let display {
        if preview == nil {
          outputStatus = "Espacio de texto compatible insuficiente"
        } else if !display.isForeground {
          outputStatus = "En espera de la pantalla principal de EcoSync"
        } else if !display.showAllowed {
          outputStatus = "Show no está autorizado por SDL"
        } else {
          outputStatus = "Plantilla predeterminada de SYNC"
        }
      } else {
        outputStatus = "Vista previa local"
      }
    }
    flush()
  }

  private func stopSimulation() {
    simulationTask?.cancel()
    simulationTask = nil
  }
}

import SwiftUI

enum DrivingVisualMode: String {
  case composite = "Gráfico compuesto"
  case hybrid = "Gráfico y texto"
  case text = "Solo texto"

  static func candidates(templates: [ProbeTemplate], pngSupported: Bool, size: CGSize?) -> [ProbeTemplate] {
    guard pngSupported else { return [] }
    var modes: [ProbeTemplate] = []
    if compositeFits(size), templates.contains(.largeGraphic) {
      modes.append(.largeGraphic)
    }
    modes += [ProbeTemplate.graphicWithText, .textWithGraphic].filter(templates.contains)
    return modes
  }

  static func compositeFits(_ size: CGSize?) -> Bool {
    guard let size else { return false }
    let effective = ProbeArt.size(advertised: size, composite: true)
    return effective.width >= 144 && effective.height >= 72
  }
}

struct DrivingVisualContent: Equatable {
  let icon: DrivingIcon
  let navigation: String
  let detail: String?
  let title: String
  let artist: String
  let time: String?
  let guidance: String
  let distanceMeters: Int?

  init(navigation state: NavigationState, media: NowPlayingState, source: DrivingMediaSource,
       at uptime: TimeInterval, timeStep: Int = 1) {
    let guiding = state.status == .running || (state.isSimulated && state.status == .paused)
    let maneuver = guiding ? state.maneuver : nil
    icon = DrivingIcon(state.status == .arrived ? .arrival : maneuver)
    let instruction = guiding ? state.instruction : nil
    let heading = maneuver?.rawValue ?? instruction ?? state.statusText
    let distance = guiding ? state.distance : nil
    distanceMeters = guiding ? state.meters : nil
    let prefix = state.isSimulated && guiding ? "SIM " : ""
    navigation = prefix + [distance, heading].compactMap { $0 }.joined(separator: " | ")
    detail = guiding && state.street != heading ? state.street : nil
    guidance = prefix + [state.statusText, heading, instruction, detail].compactMap { $0 }.joined(separator: "\n")
    title = (source == .demo ? "Demo " : "") + (media.title ?? "Sin pista")
    artist = media.artist ?? "Sin artista"
    time = media.timeLabel(at: uptime, step: timeStep)
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.icon == rhs.icon && lhs.navigation == rhs.navigation && lhs.detail == rhs.detail
      && lhs.title == rhs.title && lhs.artist == rhs.artist && lhs.time == rhs.time && lhs.guidance == rhs.guidance
  }

  func hasSameGuidanceAndTrack(as other: Self) -> Bool {
    guard guidance == other.guidance, title == other.title, artist == other.artist else { return false }
    if let distanceMeters, let next = other.distanceMeters, min(distanceMeters, next) < 150 {
      return abs(distanceMeters - next) <= 30
    }
    return true
  }
}

enum DrivingArtwork: Equatable {
  case icon(DrivingIcon)
  case panel(DrivingVisualContent)
}

enum DrivingMarquee {
  // This preview runs on the iPhone. SDL Show prohibits animated scrolling.
  static func window(_ text: String, width: Int, step: Int) -> String {
    guard width > 0 else { return "" }
    guard text.count > width else { return text }
    let characters = Array(text + "   ")
    let offset = max(0, step - 2) % characters.count
    return String((0..<width).map { characters[(offset + $0) % characters.count] })
  }
}

struct DrivingVisualPreview: View {
  @ObservedObject var presenter: DrivingScreenPresenter
  @State private var scrolling = false
  @State private var started = Date()

  var body: some View {
    TimelineView(.periodic(from: started, by: 1)) { context in
      let content = DrivingVisualContent(navigation: presenter.navigation, media: presenter.media,
                                         source: presenter.mediaSource, at: ProcessInfo.processInfo.systemUptime)
      let step = max(0, Int(context.date.timeIntervalSince(started)))
      VStack(alignment: .leading, spacing: 8) {
        Text(presenter.visualMode == .text ? "Diseño propuesto · SYNC en solo texto"
             : "Vista aproximada · \(presenter.visualMode.rawValue)").font(.caption)
        if presenter.visualMode == .hybrid, !scrolling, let frame = presenter.preview {
          HStack {
            graphic(content.icon, side: 54)
            VStack(alignment: .leading) {
              ForEach(frame.lines) { Text($0.text).lineLimit(1) }
            }
            Spacer(minLength: 0)
          }
          .padding(8)
          .background(.black)
          .foregroundStyle(.white)
        } else {
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              graphic(content.icon, side: 66)
              VStack(alignment: .leading) {
                line(content.navigation, step: step).font(.headline)
                if let detail = content.detail { Text(detail).lineLimit(1) }
              }
              Spacer(minLength: 0)
            }
            Rectangle().fill(.white.opacity(0.45)).frame(height: 1)
            HStack {
              graphic(.music, side: 34)
              VStack(alignment: .leading) {
                line(content.title, step: step).bold()
                line(content.artist, step: step)
              }
              Spacer(minLength: 0)
              if let time = content.time { Text(time).monospacedDigit().lineLimit(1) }
            }
            .font(.footnote)
          }
          .padding(10)
          .background(.black)
          .foregroundStyle(.white)
        }
        Toggle("Simular desplazamiento solo en iPhone", isOn: $scrolling)
          .onChange(of: scrolling) { _, _ in started = Date() }
          .onChange(of: content.guidance) { _, _ in started = Date() }
          .onChange(of: content.title) { _, _ in started = Date() }
          .onChange(of: content.artist) { _, _ in started = Date() }
      }
    }
  }

  private func line(_ value: String, step: Int) -> some View {
    Text(scrolling ? DrivingMarquee.window(value, width: 22, step: step) : value).lineLimit(1)
  }

  private func graphic(_ icon: DrivingIcon, side: CGFloat) -> some View {
    Image(uiImage: ProbeArt.drivingIcon(icon, size: CGSize(width: side, height: side)))
      .resizable().frame(width: side, height: side)
      .accessibilityHidden(true)
  }
}

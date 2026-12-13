import SwiftUI

struct MusicScreen: View {
  @ObservedObject var music: AppleMusicNowPlaying

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        if music.access == .authorized, let title = music.state.title {
          NowPlayingPanel(state: music.state, title: title, seek: music.seek,
                          previous: music.previous, toggle: music.togglePlayback, next: music.next)
        } else {
          MusicAvailability(music: music)
        }
        if music.access == .authorized {
          NavigationLink { MusicLibraryScreen(music: music) } label: {
            HStack {
              Label("Explorar biblioteca", systemImage: "music.note.list")
              Spacer()
              Image(systemName: "chevron.right").font(.footnote)
            }
            .font(.headline)
            .padding(14)
            .frame(minHeight: EcoDesign.target)
            .background(EcoDesign.surface, in: .rect(cornerRadius: 15))
          }
          .buttonStyle(EcoPressStyle())
        }
        if let message = music.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
      }
      .frame(maxWidth: 530)
      .padding(EcoDesign.margin)
      .frame(maxWidth: .infinity)
    }
    .background(EcoDesign.background)
    .navigationTitle("Música")
    .navigationBarTitleDisplayMode(.inline)
    .tint(EcoDesign.music)
  }
}

struct NowPlayingPanel: View {
  let state: NowPlayingState
  let title: String
  var seek: ((TimeInterval) -> Void)?
  let previous: () -> Void
  let toggle: () -> Void
  let next: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      AlbumArtwork(state: state, corner: 19)
        .equatable()
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity)
      VStack(alignment: .leading, spacing: 4) {
        MusicMarquee(text: title).font(.title.bold())
        if let artist = state.artist {
          MusicMarquee(text: artist).font(.title3).foregroundStyle(.secondary)
        }
      }
      if let duration = state.duration, state.position(at: 0) != nil {
        PlaybackProgress(state: state, duration: duration, seek: seek)
      }
      HStack(spacing: 24) {
        musicButton("Anterior", "backward.end.fill", action: previous)
        musicButton(state.playback == .playing ? "Pausar" : "Reproducir",
                    state.playback == .playing ? "pause.fill" : "play.fill", prominent: true, action: toggle)
        musicButton("Siguiente", "forward.end.fill", action: next)
      }
      .frame(maxWidth: .infinity)
    }
    .padding(14)
    .background {
      if state.artworkImage != nil || state.artworkURL != nil {
        GeometryReader { proxy in
          AlbumArtwork(state: state, corner: 0)
            .equatable()
            .frame(width: proxy.size.width, height: proxy.size.height)
            .scaleEffect(1.2)
            .blur(radius: 38)
            .opacity(0.14)
        }
        .clipShape(.rect(cornerRadius: EcoDesign.radius))
      }
    }
  }

  private func musicButton(_ label: String, _ icon: String, prominent: Bool = false,
                           action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: prominent ? 29 : 21, weight: .semibold))
        .frame(width: prominent ? 66 : EcoDesign.target, height: prominent ? 66 : EcoDesign.target)
        .foregroundStyle(prominent ? Color(uiColor: .systemBackground) : Color.primary)
        .background(prominent ? Color.primary : EcoDesign.surface, in: .circle)
    }
    .buttonStyle(EcoPressStyle())
    .accessibilityLabel(label)
  }
}

private struct MusicAvailability: View {
  @ObservedObject var music: AppleMusicNowPlaying
  @State private var requesting = false
  @Environment(\.openURL) private var openURL

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Image(systemName: "music.note")
        .font(.title.weight(.semibold)).foregroundStyle(EcoDesign.music)
        .frame(width: 48, height: 48)
        .background(EcoDesign.music.opacity(0.13), in: .rect(cornerRadius: 14))
        .accessibilityHidden(true)
      Text(music.access == .authorized ? "Sin reproducción" : "Apple Music")
        .font(.title.bold())
      switch music.access {
      case .notDetermined:
        Text("Autoriza Apple Music para ver tu biblioteca y controlar la reproducción.")
          .foregroundStyle(.secondary)
        Button("Autorizar Apple Music") {
          requesting = true
          Task { await music.requestAccess(); requesting = false }
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(Color(uiColor: .systemBackground))
        .controlSize(.large).disabled(requesting)
      case .denied, .restricted:
        Text(music.access == .denied
             ? "Permite el acceso a Música desde Configuración."
             : "Revisa las restricciones de contenido del iPhone.")
          .foregroundStyle(.secondary)
        PermissionSettingsLink().buttonStyle(.bordered).controlSize(.large)
      case .authorized:
        Text("Elige algo de tu biblioteca o continúa en la app Música.")
          .foregroundStyle(.secondary)
        Button("Abrir Apple Music", systemImage: "arrow.up.right") {
          if let url = URL(string: "https://music.apple.com/mx") { openURL(url) }
        }
        .buttonStyle(.bordered).controlSize(.large)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 10)
  }
}

struct HomeMusicEmpty: View {
  @ObservedObject var music: AppleMusicNowPlaying
  let openMusic: () -> Void

  var body: some View {
    if music.state.title == nil {
      Button(action: openMusic) {
        HStack(spacing: 12) {
          Image(systemName: "music.note")
            .font(.title3.weight(.semibold)).foregroundStyle(EcoDesign.music)
          VStack(alignment: .leading, spacing: 2) {
            Text("Apple Music").font(.headline).foregroundStyle(.primary)
            Text(music.access == .authorized ? "Explorar biblioteca" : music.access.rawValue)
              .font(.subheadline).foregroundStyle(.secondary)
          }
          Spacer()
          Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(13).frame(minHeight: 54)
        .background(EcoDesign.surface, in: .rect(cornerRadius: 15))
        .contentShape(.rect)
      }
      .buttonStyle(EcoPressStyle())
    }
  }
}

struct PersistentMiniPlayer: View {
  @ObservedObject var music: AppleMusicNowPlaying
  let showTiming: Bool
  let openMusic: () -> Void

  var body: some View {
    MiniPlaybackPanel(state: music.state, showTiming: showTiming, openMusic: openMusic,
                      toggle: music.togglePlayback, next: music.next)
  }
}

struct MiniPlaybackPanel: View {
  let state: NowPlayingState
  let showTiming: Bool
  let openMusic: () -> Void
  let toggle: () -> Void
  let next: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    HStack(spacing: 2) {
      Button(action: openMusic) {
        HStack(spacing: 8) {
          AlbumArtwork(state: state, corner: 7)
            .equatable().frame(width: 35, height: 35)
          VStack(alignment: .leading, spacing: 1) {
            if let title = state.title { Text(title).font(.subheadline.weight(.semibold)).lineLimit(1) }
            if !typeSize.isAccessibilitySize {
              HStack(spacing: 5) {
                if let artist = state.artist {
                  Text(artist).font(.caption).lineLimit(1)
                }
                if showTiming && state.duration != nil {
                  TimelineView(.periodic(from: .now, by: 1)) { _ in
                    if let time = state.timeLabel(at: ProcessInfo.processInfo.systemUptime) {
                      Text(time).font(.caption2.monospacedDigit()).fixedSize()
                    }
                  }
                }
              }
              .foregroundStyle(.secondary)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
      }
      .buttonStyle(EcoPressStyle())
      .accessibilityHint("Abre Música")
      miniButton(state.playback == .playing ? "Pausar" : "Reproducir",
                 state.playback == .playing ? "pause.fill" : "play.fill", action: toggle)
      miniButton("Siguiente", "forward.end.fill", action: next)
    }
    .padding(.horizontal, 10)
    .overlay(alignment: .bottomLeading) {
      if let duration = state.duration, state.position(at: 0) != nil {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
          GeometryReader { proxy in
            let fraction = (state.position(at: ProcessInfo.processInfo.systemUptime) ?? 0) / duration
            Capsule().fill(EcoDesign.music).frame(width: proxy.size.width * fraction)
          }
        }
        .frame(height: 2)
        .padding(.horizontal, 16)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
    }
    .tint(EcoDesign.music)
    .accessibilityIdentifier("reproductor-mini")
  }

  private func miniButton(_ label: String, _ icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.body.weight(.semibold))
        .frame(width: 44, height: 44)
        .contentShape(.rect)
    }
    .buttonStyle(EcoPressStyle())
    .accessibilityLabel(label)
  }
}

private struct MusicMarquee: View {
  let text: String
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.scenePhase) private var scenePhase
  @State private var textWidth: CGFloat = 0
  @State private var start = Date()

  var body: some View {
    if reduceMotion || typeSize.isAccessibilitySize || scenePhase != .active {
      Text(text).fixedSize(horizontal: false, vertical: true)
    } else {
      Text(text)
        .lineLimit(1)
        .hidden()
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
          GeometryReader { geometry in
            if textWidth > geometry.size.width + 1 {
              TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let wave = textWidth + 26
                let duration = Double(wave) / 28
                let elapsed = max(0, context.date.timeIntervalSince(start))
                let phase = elapsed.truncatingRemainder(dividingBy: duration + 2)
                let offset = min(wave, max(0, phase - 2) * 28)
                HStack(spacing: 26) { label; label }.fixedSize().offset(x: -offset)
              }
            } else {
              label
            }
          }
          .clipped()
        }
        .background(alignment: .leading) {
          label.hidden().background {
            GeometryReader { proxy in
              Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in textWidth = width }
            }
          }
        }
        .onChange(of: text) { _, _ in start = .now }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
  }

  private var label: some View { Text(text).lineLimit(1).fixedSize() }
}

struct AlbumArtwork: View, Equatable {
  let state: NowPlayingState
  var corner: CGFloat = 14

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.state.artworkURL == rhs.state.artworkURL && lhs.state.artworkImage == rhs.state.artworkImage && lhs.corner == rhs.corner
  }

  var body: some View {
    Color.clear
      .aspectRatio(1, contentMode: .fit)
      .overlay {
        if let artwork = state.artworkURL {
          AsyncImage(url: artwork) { phase in
            if let image = phase.image { image.resizable().scaledToFill() }
            else { placeholder }
          }
        } else if let image = state.artworkImage {
          Image(uiImage: image).resizable().scaledToFill()
        } else {
          placeholder
        }
      }
      .clipShape(.rect(cornerRadius: corner))
      .accessibilityHidden(true)
  }

  private var placeholder: some View {
    GeometryReader { proxy in
      EcoDesign.surface.overlay {
        Image(systemName: "music.note")
          .font(.system(size: min(64, proxy.size.width * 0.40), weight: .semibold))
          .foregroundStyle(EcoDesign.music)
      }
    }
  }
}

private struct PlaybackProgress: View {
  let state: NowPlayingState
  let duration: TimeInterval
  var seek: ((TimeInterval) -> Void)?
  @State private var editing = false
  @State private var draft: TimeInterval?

  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
      let current = state.position(at: ProcessInfo.processInfo.systemUptime) ?? 0
      VStack(spacing: 4) {
        if state.canSeek, let seek {
          Slider(value: Binding(
            get: { min(duration, draft ?? current) },
            set: { value in
              if editing { draft = value }
              else { seek(value) }
            }
          ), in: 0...duration, onEditingChanged: { active in
            editing = active
            if active { draft = current }
            else if let draft { seek(draft); self.draft = nil }
          })
          .accessibilityLabel("Posición de reproducción")
        } else {
          ProgressView(value: current, total: duration)
        }
        HStack {
          Text(clock(draft ?? current))
          Spacer()
          Text(clock(duration))
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
      }
    }
  }

  private func clock(_ seconds: TimeInterval) -> String {
    let rounded = Int(seconds)
    return String(format: "%d:%02d", rounded / 60, rounded % 60)
  }
}

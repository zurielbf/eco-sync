import SwiftUI

struct MusicScreen: View {
  @ObservedObject var music: AppleMusicNowPlaying

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        if music.access == .authorized, let title = music.state.title {
          AlbumArtwork(state: music.state)
            .equatable()
            .frame(maxWidth: 400)
            .frame(maxWidth: .infinity)
          VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title.bold())
            if let artist = music.state.artist { Text(artist).font(.title3).foregroundStyle(.secondary) }
            if let playback = music.state.playback {
              Text(playback.rawValue).font(.subheadline.weight(.medium)).foregroundStyle(EcoDesign.accent)
            }
          }
          if let duration = music.state.duration, music.state.position(at: 0) != nil {
            PlaybackProgress(state: music.state, duration: duration, seek: music.seek)
          }
          HStack(spacing: 22) {
            playerControl("Anterior", "backward.end.fill", action: music.previous)
            playerControl(music.state.playback == .playing ? "Pausar" : "Reproducir",
                          music.state.playback == .playing ? "pause.fill" : "play.fill",
                          prominent: true, action: music.togglePlayback)
            playerControl("Siguiente", "forward.end.fill", action: music.next)
          }
          .frame(maxWidth: .infinity)
        } else {
          MusicAvailability(music: music)
        }
        if let message = music.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
      }
      .frame(maxWidth: 560)
      .padding(EcoDesign.margin)
      .frame(maxWidth: .infinity)
    }
    .background(EcoDesign.background)
    .navigationTitle("Música")
  }

  private func playerControl(_ label: String, _ icon: String, prominent: Bool = false,
                             action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: prominent ? 27 : 23, weight: .semibold))
        .frame(width: prominent ? 68 : EcoDesign.target, height: prominent ? 68 : EcoDesign.target)
        .foregroundStyle(prominent ? Color(uiColor: .systemBackground) : Color.primary)
        .background(prominent ? Color.primary : EcoDesign.surface, in: .circle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

private struct MusicAvailability: View {
  @ObservedObject var music: AppleMusicNowPlaying
  @State private var requesting = false

  var body: some View {
    VStack(spacing: 16) {
      VStack(spacing: 10) {
        Image(systemName: "music.note")
          .font(.system(size: 64, weight: .medium))
          .accessibilityHidden(true)
        Text("Apple Music").font(.headline)
      }
      .foregroundStyle(EcoDesign.accent)
      .frame(maxWidth: .infinity, minHeight: 210)
      .background(EcoDesign.surface, in: .rect(cornerRadius: EcoDesign.radius))
      Text(music.access == .authorized ? "Sin reproducción" : music.access.rawValue)
        .font(.title2.bold())
      switch music.access {
      case .notDetermined:
        Text("Autoriza el acceso para ver y controlar lo que escuchas en Música.")
          .foregroundStyle(.secondary)
        Button("Autorizar Apple Music") {
          requesting = true
          Task { await music.requestAccess(); requesting = false }
        }
        .buttonStyle(.borderedProminent).disabled(requesting)
      case .denied:
        Text("Puedes permitir el acceso a Música en Configuración.").foregroundStyle(.secondary)
        PermissionSettingsLink().buttonStyle(.bordered)
      case .restricted:
        Text("Revisa las restricciones de contenido del iPhone.").foregroundStyle(.secondary)
        PermissionSettingsLink().buttonStyle(.bordered)
      case .authorized:
        Text("Cuando escuches una pista en Música, aparecerá aquí.").foregroundStyle(.secondary)
      }
    }
    .multilineTextAlignment(.center)
  }
}

struct CompactMusicPlayer: View {
  @ObservedObject var music: AppleMusicNowPlaying
  let openMusic: () -> Void

  var body: some View {
    EcoPanel {
      HStack(spacing: 12) {
        Button(action: openMusic) {
          HStack(spacing: 12) {
            AlbumArtwork(state: music.state)
              .equatable()
              .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 4) {
              Text(music.state.title ?? "Apple Music").font(.headline).foregroundStyle(.primary)
              Text(music.state.artist ?? (music.access == .authorized ? "Sin reproducción" : music.access.rawValue))
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .buttonStyle(.plain)
        if music.state.title != nil {
          let playing = music.state.playback == .playing
          Button(action: music.togglePlayback) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
              .frame(width: EcoDesign.target, height: EcoDesign.target)
          }
          .accessibilityLabel(playing ? "Pausar" : "Reproducir")
        } else {
          Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
        }
      }
    }
  }
}

private struct AlbumArtwork: View, Equatable {
  let state: NowPlayingState

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.state.artworkURL == rhs.state.artworkURL && lhs.state.artworkImage == rhs.state.artworkImage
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
      .clipShape(.rect(cornerRadius: 14))
      .accessibilityHidden(true)
  }

  private var placeholder: some View {
    GeometryReader { proxy in
      EcoDesign.surface.overlay {
        Image(systemName: "music.note")
          .font(.system(size: min(64, proxy.size.width * 0.40), weight: .semibold))
          .foregroundStyle(EcoDesign.accent)
      }
    }
  }
}

private struct PlaybackProgress: View {
  let state: NowPlayingState
  let duration: TimeInterval
  let seek: (TimeInterval) -> Void
  @State private var editing = false
  @State private var draft: TimeInterval?

  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
      let current = state.position(at: ProcessInfo.processInfo.systemUptime) ?? 0
      VStack(spacing: 4) {
        if state.canSeek {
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

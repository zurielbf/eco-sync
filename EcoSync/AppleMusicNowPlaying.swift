import Combine
import Foundation
import MediaPlayer
import MusicKit

enum MusicAccess: String {
  case notDetermined = "Permiso pendiente"
  case authorized = "Autorizado"
  case denied = "Permiso denegado"
  case restricted = "Acceso restringido"

  init(_ status: MusicAuthorization.Status) {
    switch status {
    case .notDetermined: self = .notDetermined
    case .authorized: self = .authorized
    case .denied: self = .denied
    case .restricted: self = .restricted
    @unknown default: self = .restricted
    }
  }
}

enum MusicCommand: Equatable { case toggle, next, previous, seek(TimeInterval) }

@MainActor
protocol SystemPlaybackClient: AnyObject {
  var access: MusicAccess { get }
  var snapshot: NowPlayingState { get }
  func requestAccess() async
  func observe(_ changed: @escaping () -> Void) -> AnyCancellable
  func perform(_ command: MusicCommand) async throws
}

@MainActor
final class MusicKitSystemPlaybackClient: SystemPlaybackClient {
  private var mediaArtwork: (id: MPMediaEntityPersistentID, image: UIImage?)?
  private var player: SystemMusicPlayer { .shared }
  private var fallback: any MPMusicPlayerController & MPSystemMusicPlayerController {
    MPMusicPlayerController.systemMusicPlayer
  }

  var access: MusicAccess { MusicAccess(MusicAuthorization.currentStatus) }

  func requestAccess() async {
    _ = await MusicAuthorization.request()
  }

  var snapshot: NowPlayingState {
    guard access == .authorized else { return .init() }
    if let entry = player.queue.currentEntry, !entry.title.isEmpty, player.state.playbackStatus != .stopped {
      let artist: String?
      let duration: TimeInterval?
      switch entry.item {
      case .song(let song): (artist, duration) = (song.artistName, song.duration)
      case .musicVideo(let video): (artist, duration) = (video.artistName, video.duration)
      default: (artist, duration) = (entry.subtitle, nil)
      }
      let playback: NowPlayingState.Playback?
      switch player.state.playbackStatus {
      case .playing: playback = .playing
      case .paused: playback = .paused
      default: playback = nil
      }
      let elapsed = player.playbackTime
      return .init(title: entry.title, artist: artist, playback: playback, elapsed: elapsed,
                   duration: duration, sampledAt: ProcessInfo.processInfo.systemUptime,
                   artworkURL: entry.artwork?.url(width: 720, height: 720),
                   canSeek: duration.map { $0.isFinite && $0 > 0 } == true && elapsed.isFinite)
    }

    let item = fallback.nowPlayingItem
    guard let item, fallback.playbackState != .stopped else { mediaArtwork = nil; return .init() }
    if mediaArtwork?.id != item.persistentID {
      mediaArtwork = (item.persistentID, item.artwork?.image(at: CGSize(width: 720, height: 720)))
    }
    let playback: NowPlayingState.Playback?
    switch fallback.playbackState {
    case .playing: playback = .playing
    case .paused, .interrupted: playback = .paused
    default: playback = nil
    }
    let elapsed = fallback.currentPlaybackTime
    let duration = item.playbackDuration
    return .init(title: item.title, artist: item.artist, playback: playback,
                 elapsed: elapsed, duration: duration, sampledAt: ProcessInfo.processInfo.systemUptime,
                 artworkImage: mediaArtwork?.image,
                 canSeek: duration.isFinite && duration > 0 && elapsed.isFinite)
  }

  func observe(_ changed: @escaping () -> Void) -> AnyCancellable {
    let fallback = fallback
    let center = NotificationCenter.default
    let notifications = [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange,
                         .MPMusicPlayerControllerPlaybackStateDidChange]
    let observers = notifications.map { name in
      center.addObserver(forName: name, object: fallback, queue: nil) { _ in
        DispatchQueue.main.async { changed() }
      }
    }
    fallback.beginGeneratingPlaybackNotifications()
    let queueUpdates = player.queue.objectWillChange.sink {
      DispatchQueue.main.async { changed() }
    }
    let stateUpdates = player.state.objectWillChange.sink {
      DispatchQueue.main.async { changed() }
    }
    return AnyCancellable {
      queueUpdates.cancel()
      stateUpdates.cancel()
      observers.forEach(center.removeObserver)
      fallback.endGeneratingPlaybackNotifications()
    }
  }

  func perform(_ command: MusicCommand) async throws {
    guard access == .authorized else { return }
    if player.queue.currentEntry == nil, fallback.nowPlayingItem != nil {
      switch command {
      case .toggle:
        if fallback.playbackState == .playing { fallback.pause() } else { fallback.play() }
      case .next: fallback.skipToNextItem()
      case .previous: fallback.skipToPreviousItem()
      case .seek(let time): fallback.currentPlaybackTime = time
      }
      return
    }
    switch command {
    case .toggle:
      if player.state.playbackStatus == .playing { player.pause() } else { try await player.play() }
    case .next: try await player.skipToNextEntry()
    case .previous: try await player.skipToPreviousEntry()
    case .seek(let time): player.playbackTime = time
    }
  }
}

@MainActor
final class AppleMusicNowPlaying: NowPlayingProvider, ObservableObject {
  private let client: any SystemPlaybackClient
  private var observation: AnyCancellable?
  private var commandTask: Task<Void, Never>?
  private var foregroundTask: Task<Void, Never>?
  private var requesting = false
  private var reportedAccess = false

  @Published private(set) var state = NowPlayingState()
  @Published private(set) var access = MusicAccess.notDetermined
  @Published private(set) var message: String?
  var changed: (() -> Void)?

  init(client: any SystemPlaybackClient) {
    self.client = client
  }

  func requestAccess() async {
    guard !requesting, access == .notDetermined else { return }
    requesting = true
    PersistentLog.shared.record(.music, "Solicitud de permiso de Apple Music.")
    await client.requestAccess()
    requesting = false
    refresh()
  }

  deinit { foregroundTask?.cancel() }

  func setForeground(_ active: Bool) {
    if !active {
      foregroundTask?.cancel()
      foregroundTask = nil
      return
    }
    refresh()
    guard foregroundTask == nil else { return }
    foregroundTask = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        guard let self else { return }
        if self.access == .authorized { self.refresh() }
      }
    }
  }

  func refresh() {
    let nextAccess = client.access
    let accessChanged = access != nextAccess
    if accessChanged { access = nextAccess }
    if accessChanged || !reportedAccess {
      reportedAccess = true
      PersistentLog.shared.record(.music, "Permiso de Apple Music: \(access.rawValue).")
    }
    if access == .authorized {
      if observation == nil {
        observation = client.observe { [weak self] in self?.refresh() }
      }
    } else {
      observation = nil
    }
    let next = access == .authorized ? client.snapshot : NowPlayingState()
    var stable = next
    let uptime = ProcessInfo.processInfo.systemUptime
    if let oldPosition = state.position(at: uptime), let newPosition = next.position(at: uptime),
       abs(oldPosition - newPosition) < 0.75 {
      stable.elapsed = state.elapsed
      stable.sampledAt = state.sampledAt
    }
    if state != stable {
      if state.title != next.title || state.artist != next.artist || state.playback != next.playback {
        let playback = next.playback?.rawValue ?? "Sin estado"
        let availability = next.title == nil ? "Sin reproducción" : "Pista disponible"
        PersistentLog.shared.record(.music, "\(availability) · \(playback).")
      }
      state = stable
      changed?()
    } else if accessChanged {
      changed?()
    }
  }

  func togglePlayback() { perform(.toggle) }
  func next() { perform(.next) }
  func previous() { perform(.previous) }

  func seek(to time: TimeInterval) {
    guard state.canSeek, time.isFinite, let duration = state.duration else { return }
    perform(.seek(min(max(0, time), duration)))
  }

  func play<Item: PlayableMusicItem>(_ item: Item) {
    guard access == .authorized else { return }
    runCommand {
      let player = SystemMusicPlayer.shared
      player.queue = .init(for: [item])
      try await player.play()
    }
  }

  private func perform(_ command: MusicCommand) {
    guard access == .authorized, state.title != nil else { return }
    runCommand { [client] in try await client.perform(command) }
  }

  private func runCommand(_ action: @MainActor @escaping () async throws -> Void) {
    guard commandTask == nil else { return }
    if message != nil {
      message = nil
      changed?()
    }
    commandTask = Task { [weak self] in
      guard let self else { return }
      do {
        try await action()
      } catch {
        self.message = "Música no pudo realizar el comando."
        self.changed?()
        PersistentLog.shared.record(.music, "Música no pudo realizar el comando.", severity: .warning)
      }
      self.commandTask = nil
      self.refresh()
    }
  }
}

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

enum MusicCommand { case toggle, next, previous }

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
    if let entry = player.queue.currentEntry, !entry.title.isEmpty {
      let artist: String?
      let duration: TimeInterval?
      switch entry.item {
      case .song(let song): (artist, duration) = (song.artistName, song.duration)
      case .musicVideo(let video): (artist, duration) = (video.artistName, video.duration)
      default: (artist, duration) = (nil, nil)
      }
      let playback: NowPlayingState.Playback?
      switch player.state.playbackStatus {
      case .playing: playback = .playing
      case .paused, .stopped: playback = .paused
      default: playback = nil
      }
      return .init(title: entry.title, artist: artist, playback: playback, elapsed: player.playbackTime,
                   duration: duration, sampledAt: ProcessInfo.processInfo.systemUptime)
    }

    let item = fallback.nowPlayingItem
    let playback: NowPlayingState.Playback?
    switch fallback.playbackState {
    case .playing: playback = .playing
    case .paused, .stopped, .interrupted: playback = .paused
    default: playback = nil
    }
    return .init(title: item?.title, artist: item?.artist, playback: playback,
                 elapsed: item == nil ? nil : fallback.currentPlaybackTime, duration: item?.playbackDuration,
                 sampledAt: ProcessInfo.processInfo.systemUptime)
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
      }
      return
    }
    switch command {
    case .toggle:
      if player.state.playbackStatus == .playing { player.pause() } else { try await player.play() }
    case .next: try await player.skipToNextEntry()
    case .previous: try await player.skipToPreviousEntry()
    }
  }
}

@MainActor
final class AppleMusicNowPlaying: NowPlayingProvider {
  private let client: any SystemPlaybackClient
  private var observation: AnyCancellable?
  private var isSelected = false
  private var commandTask: Task<Void, Never>?
  private var selection = UUID()

  private(set) var state = NowPlayingState()
  private(set) var access = MusicAccess.notDetermined
  private(set) var message: String?
  var changed: (() -> Void)?

  init(client: any SystemPlaybackClient) {
    self.client = client
  }

  func select() {
    isSelected = true
    refresh()
  }

  func deselect() {
    isSelected = false
    selection = UUID()
    commandTask?.cancel()
    commandTask = nil
    observation = nil
    message = nil
  }

  func requestAccess() async {
    guard isSelected else { return }
    let current = selection
    await client.requestAccess()
    guard current == selection else { return }
    refresh()
  }

  func refresh() {
    guard isSelected else { return }
    access = client.access
    if access == .authorized {
      if observation == nil {
        observation = client.observe { [weak self] in self?.refresh() }
      }
      state = client.snapshot
    } else {
      observation = nil
      state = NowPlayingState()
    }
    changed?()
  }

  func togglePlayback() { perform(.toggle) }
  func next() { perform(.next) }
  func previous() { perform(.previous) }

  private func perform(_ command: MusicCommand) {
    guard isSelected, access == .authorized, state.title != nil, commandTask == nil else { return }
    let current = selection
    message = nil
    commandTask = Task { [weak self] in
      guard let self else { return }
      do {
        try await self.client.perform(command)
      } catch {
        if current == self.selection {
          self.message = "Música no pudo realizar el comando."
        }
      }
      guard current == self.selection else { return }
      self.commandTask = nil
      self.refresh()
    }
  }
}

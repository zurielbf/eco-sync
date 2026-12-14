import SwiftUI

@main
struct EcoSyncApp: App {
  @Environment(\.scenePhase) private var scenePhase
  @StateObject private var discovery = AccessoryDiscoveryService(source: SystemExternalAccessorySource())
  @StateObject private var connection = ConnectionService { SmartDeviceLinkSession() }
  @StateObject private var destinations = SavedDestinations()
  @AppStorage("appearance") private var appearance = EcoAppearance.system
  @AppStorage("backgroundGuidance") private var background = true
  @AppStorage("voiceGuidance") private var voice = false
  @AppStorage("fordVoiceFallback") private var fordVoiceFallback = true
  @AppStorage("syncLineLimit") private var lineLimit = 18
  private let log = PersistentLog.shared

  init() {
    PersistentLog.shared.record(.lifecycle, "EcoSync inició.", context: ["compilacion": Double(EcoDesign.build) ?? 0])
  }

  var body: some Scene {
    WindowGroup {
      ProductTabs(connection: connection, discovery: discovery, destinations: destinations,
                  navigation: connection.driving.liveNavigation, music: connection.driving.appleMusic, log: log)
      .tint(EcoDesign.accent)
      .preferredColorScheme(appearance.scheme)
      .environment(\.locale, Locale(identifier: "es_MX"))
      .onChange(of: scenePhase, initial: true) { _, phase in updateLifecycle(phase) }
    }
  }

  private func updateLifecycle(_ phase: ScenePhase) {
    switch phase {
    case .active:
      log.record(.lifecycle, "EcoSync está activo.")
      connection.driving.liveNavigation.backgroundEnabled = background
      connection.driving.liveNavigation.voiceEnabled = voice
      connection.driving.liveNavigation.fordVoiceFallback = fordVoiceFallback
      connection.driving.setLineLimit(lineLimit)
      connection.driving.setForeground(true)
      discovery.activate(onEvent: connection.recordAccessoryEvent)
      connection.observeAudioRoute()
    case .inactive:
      log.record(.lifecycle, "EcoSync pasó a estado inactivo.")
    case .background:
      log.record(.lifecycle, "EcoSync pasó a segundo plano.")
      connection.driving.setForeground(false)
      let app = UIApplication.shared
      var backgroundTask = UIBackgroundTaskIdentifier.invalid
      let finish = {
        if backgroundTask != .invalid {
          app.endBackgroundTask(backgroundTask)
          backgroundTask = .invalid
        }
      }
      backgroundTask = app.beginBackgroundTask(withName: "Guardar bitácora EcoSync", expirationHandler: finish)
      Task {
        await log.flush()
        finish()
      }
    @unknown default:
      break
    }
  }
}

struct ProductTabs: View {
  let connection: ConnectionService
  let discovery: AccessoryDiscoveryService
  let destinations: SavedDestinations
  let navigation: MapKitNavigationProvider
  @ObservedObject var music: AppleMusicNowPlaying
  let log: PersistentLog
  @State private var tab: EcoTab
  @State private var intent: NavigationIntent?

  init(connection: ConnectionService, discovery: AccessoryDiscoveryService, destinations: SavedDestinations,
       navigation: MapKitNavigationProvider, music: AppleMusicNowPlaying, log: PersistentLog,
       initialTab: EcoTab = .home) {
    self.connection = connection
    self.discovery = discovery
    self.destinations = destinations
    self.navigation = navigation
    self.music = music
    self.log = log
    self._tab = State(initialValue: initialTab)
  }

  var body: some View {
    if #available(iOS 26.1, *) {
      tabs.tabViewBottomAccessory(isEnabled: hasPlayer && tab != .music) {
        mini(timing: tab == .home)
      }
    } else {
      tabs
    }
  }

  private var hasPlayer: Bool { music.access == .authorized && music.state.title != nil }

  private var tabs: some View {
    TabView(selection: $tab) {
      NavigationStack {
        legacyAccessory(timing: true) {
          HomeScreen(connection: connection, provider: navigation,
                     destinations: destinations, music: music,
                     search: { navigate(.search) }, openMusic: { tab = .music },
                     openShortcut: { navigate(.shortcut($0)) }, openFavorites: { navigate(.favorites) })
        }
      }
      .tabItem { Label(EcoTab.home.title, systemImage: "house") }
      .tag(EcoTab.home)

      NavigationStack {
        legacyAccessory {
          NavigationSetupView(provider: navigation, destinations: destinations, intent: $intent)
        }
      }
      .tabItem { Label(EcoTab.navigation.title, systemImage: "location") }
      .tag(EcoTab.navigation)

      NavigationStack { MusicScreen(music: music) }
        .tabItem { Label(EcoTab.music.title, systemImage: "music.note") }
        .tag(EcoTab.music)

      NavigationStack {
        legacyAccessory { SettingsScreen(connection: connection, discovery: discovery, log: log) }
      }
      .tabItem { Label(EcoTab.settings.title, systemImage: "gearshape") }
      .tag(EcoTab.settings)
    }
  }

  private func navigate(_ destination: NavigationIntent) {
    intent = destination
    tab = .navigation
  }

  private func mini(timing: Bool) -> some View {
    PersistentMiniPlayer(music: music, showTiming: timing, openMusic: { tab = .music })
  }

  @ViewBuilder private func legacyAccessory<Content: View>(timing: Bool = false,
                                                           @ViewBuilder content: () -> Content) -> some View {
    if #available(iOS 26.1, *) {
      content()
    } else {
      content().safeAreaInset(edge: .bottom, spacing: 0) {
        if hasPlayer {
          mini(timing: timing).background(.regularMaterial)
        }
      }
    }
  }
}

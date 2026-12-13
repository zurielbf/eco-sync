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
  @AppStorage("syncLineLimit") private var lineLimit = 18
  @State private var tab = EcoTab.home
  @State private var searchRequested = false
  @State private var placeRequest: SavedPlace?
  private let log = PersistentLog.shared

  init() {
    PersistentLog.shared.record(.lifecycle, "EcoSync inició.", context: ["compilacion": Double(EcoDesign.build) ?? 0])
  }

  var body: some Scene {
    WindowGroup {
      TabView(selection: $tab) {
        NavigationStack {
          HomeScreen(connection: connection, destinations: destinations, search: {
            searchRequested = true
            tab = .navigation
          }, openMusic: { tab = .music }, openPlace: { place in
            placeRequest = place
            tab = .navigation
          })
        }
        .tabItem { Label(EcoTab.home.title, systemImage: "house") }
        .tag(EcoTab.home)

        NavigationStack {
          NavigationSetupView(provider: connection.driving.liveNavigation, destinations: destinations,
                              searchRequested: $searchRequested, placeRequest: $placeRequest)
        }
        .tabItem { Label(EcoTab.navigation.title, systemImage: "location") }
        .tag(EcoTab.navigation)

        NavigationStack { MusicScreen(music: connection.driving.appleMusic) }
          .tabItem { Label(EcoTab.music.title, systemImage: "music.note") }
          .tag(EcoTab.music)

        NavigationStack { SettingsScreen(connection: connection, discovery: discovery, log: log) }
          .tabItem { Label(EcoTab.settings.title, systemImage: "gearshape") }
          .tag(EcoTab.settings)
      }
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

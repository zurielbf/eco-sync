import SwiftUI

@main
struct EcoSyncApp: App {
  @StateObject private var discovery = AccessoryDiscoveryService(source: SystemExternalAccessorySource())
  @StateObject private var connection = ConnectionService { SmartDeviceLinkSession() }

  var body: some Scene {
    WindowGroup {
      DiagnosticsView(connection: connection, discovery: discovery)
        .environment(\.locale, Locale(identifier: "es_MX"))
    }
  }
}

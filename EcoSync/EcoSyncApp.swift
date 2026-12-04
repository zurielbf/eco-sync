import SwiftUI

@main
struct EcoSyncApp: App {
  @StateObject private var connection = ConnectionService { SmartDeviceLinkSession() }

  var body: some Scene {
    WindowGroup {
      DiagnosticsView(connection: connection)
        .environment(\.locale, Locale(identifier: "es_MX"))
    }
  }
}

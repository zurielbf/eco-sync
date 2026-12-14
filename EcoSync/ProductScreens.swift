import CoreLocation
import SwiftUI

enum EcoDesign {
  static let spacing: CGFloat = 16
  static let margin: CGFloat = 22
  static let radius: CGFloat = 22
  static let target: CGFloat = 48
  static let accent = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
      ? UIColor(red: 0.40, green: 0.68, blue: 1, alpha: 1)
      : UIColor(red: 0.00, green: 0.33, blue: 0.82, alpha: 1)
  })
  static let background = Color(uiColor: .systemGroupedBackground)
  static let surface = Color(uiColor: .secondarySystemGroupedBackground)
  static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
}

enum EcoTab: CaseIterable {
  case home, navigation, music, settings

  var title: String {
    switch self {
    case .home: "Inicio"
    case .navigation: "Navegar"
    case .music: "Música"
    case .settings: "Ajustes"
    }
  }
}

enum EcoAppearance: String, CaseIterable {
  case system = "Sistema"
  case light = "Claro"
  case dark = "Oscuro"

  var scheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
}

struct EcoPanel<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: EcoDesign.spacing) { content }
      .padding(EcoDesign.spacing)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(EcoDesign.surface, in: .rect(cornerRadius: EcoDesign.radius))
  }
}

struct PermissionSettingsLink: View {
  @Environment(\.openURL) private var openURL
  var body: some View {
    Button("Abrir Configuración") {
      if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
    }
  }
}

struct HomeScreen: View {
  let connection: ConnectionService
  let provider: MapKitNavigationProvider
  let destinations: SavedDestinations
  let music: AppleMusicNowPlaying
  let search: () -> Void
  let openMusic: () -> Void
  let openShortcut: (DestinationShortcut) -> Void
  let openFavorites: () -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        VehicleHero(connection: connection)
        HomeNavigationSummary(provider: provider, destinations: destinations,
                              search: search, open: openShortcut, openFavorites: openFavorites)
        HomeMusicEmpty(music: music, openMusic: openMusic)
      }
      .frame(maxWidth: 620)
      .padding(.horizontal, EcoDesign.margin)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity)
    }
    .background(EcoDesign.background)
    .navigationTitle("EcoSync")
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct VehicleHero: View {
  @ObservedObject var connection: ConnectionService

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text("Ford EcoSport").font(.title.bold()).foregroundStyle(.white)
        Text("Impulse 2018  ·  SYNC 3")
          .font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.74))
      }
      EcoSportProfile()
        .frame(maxWidth: 250)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.vertical, -4)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) {
          status
          Spacer(minLength: 0)
          connect
        }
        VStack(alignment: .leading, spacing: 6) { status; connect }
      }
      if connection.fordConnectionNeedsRetry, let error = connection.lastError {
        Text(error)
          .font(.footnote).foregroundStyle(.white.opacity(0.80))
      }
    }
    .padding(17)
    .background(EcoDesign.navy, in: .rect(cornerRadius: EcoDesign.radius))
  }

  private var connect: some View {
    VehicleConnectButton(connection: connection)
      .buttonStyle(.borderedProminent)
      .tint(.white)
      .foregroundStyle(EcoDesign.navy)
  }

  private var status: some View {
    Label(statusLabel, systemImage: statusIcon)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(statusTone)
      .fixedSize(horizontal: true, vertical: false)
      .accessibilityIdentifier("estado-vehiculo")
  }

  private var statusLabel: String {
    if connection.mode == .emulator { return "Vehículo desconectado" }
    if connection.isClosing { return "Desconectando" }
    switch connection.state {
    case .idle, .waitingForEmulator: return "Vehículo desconectado"
    case .waitingForAccessory: return "Buscando vehículo"
    case .transportConnected, .registering: return "Conectando"
    case .registered: return "Conectado"
    case .disconnected: return connection.isActive ? "Conexión interrumpida" : "Vehículo desconectado"
    case .blocked: return "Conexión interrumpida"
    }
  }

  private var statusTone: Color {
    switch statusLabel {
    case "Conectado": Color(red: 0.54, green: 0.92, blue: 0.74)
    case "Conexión interrumpida": .orange
    default: Color(red: 0.62, green: 0.79, blue: 1)
    }
  }

  private var statusIcon: String {
    switch statusLabel {
    case "Conectado": "checkmark.circle.fill"
    case "Conexión interrumpida": "exclamationmark.circle"
    case "Conectando", "Buscando vehículo": "dot.radiowaves.left.and.right"
    default: "circle.dashed"
    }
  }
}

private struct HomeNavigationSummary: View {
  @ObservedObject var provider: MapKitNavigationProvider
  @ObservedObject var destinations: SavedDestinations
  let search: () -> Void
  let open: (DestinationShortcut) -> Void
  let openFavorites: () -> Void
  @State private var stopRequested = false

  var body: some View {
    if provider.isNavigating {
      EcoPanel {
        Button(action: search) {
          ManeuverHeadline(state: provider.state)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(EcoPressStyle())
        .accessibilityHint("Abre el mapa de la ruta")
        RouteReadout(eta: provider.arrivalEstimate, seconds: nil,
                     meters: provider.state.remainingMeters.map(Double.init))
        Button("Detener navegación", systemImage: "stop.circle", role: .destructive) {
          stopRequested = true
        }
        .frame(minHeight: EcoDesign.target)
      }
      .confirmationDialog("¿Detener navegación?", isPresented: $stopRequested, titleVisibility: .visible) {
        Button("Detener navegación", role: .destructive, action: provider.stopNavigation)
      }
    } else {
      VStack(alignment: .leading, spacing: 11) {
        Button(action: search) {
          HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(EcoDesign.accent)
            VStack(alignment: .leading, spacing: 2) {
              Text("¿A dónde vamos?").font(.title3.bold())
              if let name = provider.destinationName {
                Text(name).font(.subheadline).foregroundStyle(.secondary)
              }
            }
            Spacer()
            Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
          }
          .padding(14)
          .frame(minHeight: 57)
          .background(EcoDesign.surface, in: .rect(cornerRadius: 17))
          .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .buttonStyle(EcoPressStyle())
        DestinationQuickActions(destinations: destinations, open: open, openFavorites: openFavorites)
      }
    }
  }
}

struct DestinationQuickActions: View {
  @ObservedObject var destinations: SavedDestinations
  let open: (DestinationShortcut) -> Void
  var openFavorites: (() -> Void)?
  var edit: ((DestinationShortcut) -> Void)?
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    layout {
      ForEach(DestinationShortcut.allCases) { shortcut in
        action(shortcut.title, icon: shortcut.icon,
               hint: destinations[shortcut] == nil ? "Configurar destino" : "Abrir destino") { open(shortcut) }
          .contextMenu {
            if let edit, destinations[shortcut] != nil {
              Button("Cambiar \(shortcut.title)", systemImage: "pencil") { edit(shortcut) }
              Button("Quitar \(shortcut.title)", systemImage: "trash", role: .destructive) {
                destinations.set(nil, for: shortcut)
              }
            }
          }
      }
      if let openFavorites { action("Favoritos", icon: "star.fill", hint: "", run: openFavorites) }
    }
  }

  private func action(_ title: String, icon: String, hint: String, run: @escaping () -> Void) -> some View {
    Button(action: run) {
      VStack(spacing: 5) {
        Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(EcoDesign.accent)
        Text(title).font(.subheadline.weight(.medium))
        if hint == "Configurar destino" {
          Text("Configurar").font(.caption2).foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity, minHeight: 54)
      .padding(.vertical, 6)
      .background(EcoDesign.surface, in: .rect(cornerRadius: 14))
      .contentShape(.rect)
    }
    .buttonStyle(EcoPressStyle())
    .accessibilityElement(children: .combine)
    .accessibilityHint(hint)
  }
}

struct VehicleConnectButton: View {
  @ObservedObject var connection: ConnectionService
  @AppStorage("fordAppID") private var appID = ConnectionConfiguration.developmentAppID

  var body: some View {
    Button {
      if connection.isActive {
        connection.disconnect()
      } else {
        connection.connectToFord(appID: appID)
      }
    } label: {
      Label(title,
            systemImage: connection.isActive ? "link.badge.minus" : "link")
        .frame(minHeight: 36)
    }
    .disabled(connection.isClosing || (connection.isActive && connection.mode == .emulator))
    .sensoryFeedback(.selection, trigger: connection.isActive)
  }

  private var title: String {
    if connection.isClosing { return "Cerrando…" }
    if connection.isActive { return "Desconectar" }
    if connection.fordConnectionNeedsRetry { return "Reintentar" }
    return "Conectar a Ford"
  }
}

struct SettingsScreen: View {
  @ObservedObject var connection: ConnectionService
  @ObservedObject var discovery: AccessoryDiscoveryService
  @ObservedObject var log: PersistentLog
  @State private var share: LogPresentation?
  @State private var shareError = false
  @State private var preparing = false

  var body: some View {
    List {
      Section("Vehículo") {
        NavigationLink { FordSettings(connection: connection) } label: {
          Label("Conexión Ford SYNC", systemImage: "car.side")
        }
      }
      Section("Preferencias") {
        NavigationLink { NavigationPreferences(provider: connection.driving.liveNavigation) } label: {
          Label("Navegación", systemImage: "location")
        }
        NavigationLink { VoicePreferences(provider: connection.driving.liveNavigation) } label: {
          Label("Guía de voz", systemImage: "speaker.wave.2")
        }
        NavigationLink { DisplayPreferences(presenter: connection.driving) } label: {
          Label("Pantalla", systemImage: "circle.lefthalf.filled")
        }
      }
      Section("Soporte") {
        NavigationLink { DiagnosticsView(connection: connection, discovery: discovery, log: log) } label: {
          Label("Diagnóstico y bitácoras", systemImage: "waveform.path.ecg")
        }
        Button {
          preparing = true
          Task {
            defer { preparing = false }
            do {
              guard let latest = try await log.list().first else { shareError = true; return }
              share = .init(urls: try await log.export([latest]))
            } catch { shareError = true }
          }
        } label: { Label("Compartir la última bitácora", systemImage: "square.and.arrow.up") }
        .disabled(preparing)
        NavigationLink { DeveloperTools(connection: connection) } label: {
          Label("Herramientas de desarrollo", systemImage: "wrench.and.screwdriver")
        }
        NavigationLink { AboutEcoSync() } label: {
          Label("Acerca de EcoSync", systemImage: "info.circle")
        }
      }
    }
    .navigationTitle("Ajustes")
    .sheet(item: $share) { ActivityShare(urls: $0.urls) }
    .alert("No se pudo preparar la bitácora", isPresented: $shareError) {
      Button("Aceptar", role: .cancel) {}
    }
  }
}

private struct FordSettings: View {
  @ObservedObject var connection: ConnectionService
  @ObservedObject var music: AppleMusicNowPlaying
  @AppStorage("fordAppID") private var appID = ConnectionConfiguration.developmentAppID

  init(connection: ConnectionService) {
    self.connection = connection
    self.music = connection.driving.appleMusic
  }

  var body: some View {
    Form {
      Section("Conexión iAP") {
        LabeledContent("Estado", value: connection.state.rawValue)
        VehicleConnectButton(connection: connection)
        if connection.fordConnectionNeedsRetry, let error = connection.lastError { Text(error).font(.footnote) }
      }
      Section("Registro SDL") {
        LabeledContent("Conexión habitual", value: SDLRegistrationProfile.media.title)
        TextField("ID de aplicación SDL", text: $appID)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        Text("Autoriza Apple Music en la pestaña Música para mostrar información de reproducción.")
          .font(.footnote).foregroundStyle(.secondary)
        LabeledContent("Permiso de Apple Music", value: music.access.rawValue)
        LabeledContent("Etapa multimedia", value: connection.mediaStage.rawValue)
      }
      .disabled(connection.isActive || connection.isClosing)
    }
    .navigationTitle("Ford SYNC")
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct NavigationPreferences: View {
  @ObservedObject var provider: MapKitNavigationProvider
  @AppStorage("backgroundGuidance") private var background = true

  var body: some View {
    Form {
      Toggle("Navegar con el iPhone bloqueado", isOn: $background)
        .disabled(provider.isNavigating)
      if provider.gps.authorization == .notDetermined {
        Button("Autorizar ubicación", action: provider.requestLocationAccess)
      } else {
        PermissionSettingsLink()
      }
    }
    .navigationTitle("Navegación")
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: background) { _, value in provider.backgroundEnabled = value }
  }
}

private struct VoicePreferences: View {
  @ObservedObject var provider: MapKitNavigationProvider
  @AppStorage("voiceGuidance") private var voice = false
  @AppStorage("fordVoiceFallback") private var fallback = true

  var body: some View {
    Form {
      Toggle("Indicaciones habladas", isOn: $voice)
      Toggle("Usar voz cuando SYNC restringe la pantalla", isOn: $fallback)
      Text("SYNC puede conservar el último giro mostrado mientras la pantalla está restringida.")
        .font(.footnote).foregroundStyle(.secondary)
      LabeledContent("Idioma", value: "Español (México)")
    }
    .navigationTitle("Guía de voz")
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: voice) { _, value in provider.voiceEnabled = value }
    .onChange(of: fallback) { _, value in provider.fordVoiceFallback = value }
  }
}

private struct DisplayPreferences: View {
  @ObservedObject var presenter: DrivingScreenPresenter
  @AppStorage("appearance") private var appearance = EcoAppearance.system
  @AppStorage("syncLineLimit") private var lineLimit = 18

  var body: some View {
    Form {
      Picker("Apariencia", selection: $appearance) {
        ForEach(EcoAppearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }
      Section("Ford SYNC") {
        Stepper("Caracteres por renglón: \(lineLimit)", value: $lineLimit, in: 16...30)
      }
    }
    .navigationTitle("Pantalla")
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: lineLimit) { _, value in presenter.setLineLimit(value) }
  }
}

private struct DeveloperTools: View {
  @Environment(\.scenePhase) private var scenePhase
  @ObservedObject var connection: ConnectionService
  @AppStorage("fordAppID") private var appID = ConnectionConfiguration.developmentAppID
  @State private var host = "127.0.0.1"
  @State private var port = "12345"

  var body: some View {
    Form {
      Section("Registro manual en Ford") {
        Picker("Perfil de prueba", selection: $connection.troubleshootingProfile) {
          ForEach(SDLRegistrationProfile.allCases) { Text($0.title).tag($0) }
        }
        .disabled(connection.isActive || connection.isClosing)
        Button(connection.fordConnectionNeedsRetry ? "Reintentar prueba" : "Conectar con perfil de prueba") {
          connection.connectForTroubleshooting(appID: appID)
        }
        .disabled(connection.isActive || connection.isClosing)
        Text("El perfil de prueba se guarda. Inicio y Conexión Ford SYNC usan Multimedia.")
          .font(.footnote).foregroundStyle(.secondary)
        if connection.fordConnectionNeedsRetry, let error = connection.lastError { Text(error).font(.footnote) }
      }
      Section("Emulador SDL por TCP") {
        TextField("Host o dirección IP", text: $host)
          .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
          .disabled(connection.isActive || connection.isClosing)
        TextField("Puerto TCP", text: $port).keyboardType(.numberPad)
          .disabled(connection.isActive || connection.isClosing)
        if connection.isActive, connection.mode == .emulator {
          Button("Detener emulador", role: .destructive, action: connection.disconnect)
        } else {
          Button("Conectar al emulador") {
            connection.connectToEmulator(host: host, port: port)
          }
          .disabled(connection.isActive || connection.isClosing)
        }
        LabeledContent("Estado", value: connection.state.rawValue)
        if connection.mode == .emulator, let error = connection.lastError { Text(error).font(.footnote) }
      }
      GraphicsProbePanel(probe: connection.graphicsProbe)
    }
    .navigationTitle("Herramientas de desarrollo")
    .navigationBarTitleDisplayMode(.inline)
    .onDisappear { connection.graphicsProbe.requestParkedRestore("salida de herramientas") }
    .onChange(of: scenePhase) { _, phase in
      if phase == .background { connection.graphicsProbe.requestParkedRestore("app en segundo plano") }
    }
  }
}

private struct AboutEcoSync: View {
  var body: some View {
    Form {
      LabeledContent("Compilación", value: EcoDesign.build)
      LabeledContent("Vehículo", value: "Ford EcoSport Impulse 2018")
      LabeledContent("Unidad original", value: "SYNC 3 · 2.3.18095")
      Text("EcoSync es un acompañante de uso personal con Apple Maps, Apple Music y Ford AppLink.")
    }
    .navigationTitle("Acerca de EcoSync")
    .navigationBarTitleDisplayMode(.inline)
  }
}

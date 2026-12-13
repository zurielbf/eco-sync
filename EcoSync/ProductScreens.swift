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
  @ObservedObject var connection: ConnectionService
  @ObservedObject var destinations: SavedDestinations
  let search: () -> Void
  let openMusic: () -> Void
  let openPlace: (SavedPlace) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        vehicle
        HomeNavigationSummary(provider: connection.driving.liveNavigation, search: search)
        VStack(alignment: .leading, spacing: 8) {
          Label("Favoritos", systemImage: "star").font(.headline)
          if destinations.favorites.isEmpty {
            Text("Guarda un destino desde Navegar.").font(.subheadline).foregroundStyle(.secondary)
          }
          ForEach(destinations.favorites.prefix(4)) { place in
            Button { openPlace(place) } label: {
              Label(place.title, systemImage: "mappin.circle")
                .frame(maxWidth: .infinity, minHeight: EcoDesign.target, alignment: .leading)
            }
          }
        }
        CompactMusicPlayer(music: connection.driving.appleMusic, openMusic: openMusic)
      }
      .frame(maxWidth: 620)
      .padding(.horizontal, EcoDesign.margin)
      .padding(.vertical, EcoDesign.spacing)
      .frame(maxWidth: .infinity)
    }
    .background(EcoDesign.background)
    .navigationTitle("EcoSync")
  }

  private var vehicle: some View {
    VStack(alignment: .leading, spacing: 16) {
      Image(systemName: "car.side.fill")
        .font(.system(size: 34, weight: .semibold))
        .foregroundStyle(.white)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text("Ford EcoSport").font(.title.bold()).foregroundStyle(.white)
        Text("Impulse 2018 · SYNC 3").font(.subheadline).foregroundStyle(.white.opacity(0.75))
      }
      Label(connection.mode == .emulator && connection.isActive ? "Emulador activo" : connection.state.rawValue,
            systemImage: connection.mode == .vehicle && connection.state == .registered ? "checkmark.circle.fill" : "circle.dashed")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color(red: 0.55, green: 0.76, blue: 1))
      if connection.state == .blocked {
        let message = connection.mediaStage == .musicAuthorizationRequired
          ? "Autoriza Apple Music para conectar con el perfil MEDIA."
          : "Revisa la conexión en Ajustes."
        Text(message).font(.footnote).foregroundStyle(.white.opacity(0.85))
      }
      VehicleConnectButton(connection: connection)
        .buttonStyle(.borderedProminent)
        .tint(.white)
        .foregroundStyle(.black)
    }
    .padding(20)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color(red: 0.09, green: 0.11, blue: 0.15), in: .rect(cornerRadius: EcoDesign.radius))
  }
}

private struct HomeNavigationSummary: View {
  @ObservedObject var provider: MapKitNavigationProvider
  let search: () -> Void

  var body: some View {
    EcoPanel {
      Label("Ruta", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
        .font(.headline)
      Text(provider.destinationName ?? provider.state.statusText)
        .font(.title3.weight(.semibold))
      if let instruction = provider.state.instruction {
        Text([provider.state.distance, instruction].compactMap { $0 }.joined(separator: " · "))
          .foregroundStyle(.secondary)
      }
      if let problem = provider.problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
      Button(action: search) {
        Label(provider.isNavigating ? "Ver navegación" : "Buscar destino", systemImage: "magnifyingglass")
          .frame(minHeight: 36)
      }
      .buttonStyle(.bordered)
    }
  }
}

struct VehicleConnectButton: View {
  @ObservedObject var connection: ConnectionService
  @AppStorage("fordAppID") private var appID = ConnectionConfiguration.developmentAppID
  @AppStorage("fordProfile") private var profile = SDLRegistrationProfile.standard

  var body: some View {
    Button {
      if connection.isActive {
        connection.disconnect()
      } else {
        connection.connect(mode: .vehicle, host: "", port: "", appID: appID, profile: profile)
      }
    } label: {
      Label(connection.isActive ? "Desconectar" : connection.isClosing ? "Cerrando sesión…" : "Conectar a Ford",
            systemImage: connection.isActive ? "link.badge.minus" : "link")
        .frame(minHeight: 36)
    }
    .disabled(connection.isClosing)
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
  @AppStorage("fordProfile") private var profile = SDLRegistrationProfile.standard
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
        if let error = connection.lastError { Text(error).font(.footnote) }
      }
      Section("Registro SDL") {
        Picker("Perfil", selection: $profile) {
          ForEach(SDLRegistrationProfile.allCases) { Text($0.rawValue).tag($0) }
        }
        TextField("ID de aplicación SDL", text: $appID)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        Text("Usa el perfil MEDIA para diagnosticar la fuente de audio. Requiere autorizar Apple Music en la pestaña Música.")
          .font(.footnote).foregroundStyle(.secondary)
        if profile == .media {
          LabeledContent("Permiso de Apple Music", value: music.access.rawValue)
          LabeledContent("Etapa MEDIA", value: connection.mediaStage.rawValue)
        }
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

  var body: some View {
    Form {
      Toggle("Indicaciones habladas", isOn: $voice)
      LabeledContent("Idioma", value: "Español (México)")
    }
    .navigationTitle("Guía de voz")
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: voice) { _, value in provider.voiceEnabled = value }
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
  @ObservedObject var connection: ConnectionService
  @State private var host = "127.0.0.1"
  @State private var port = "12345"

  var body: some View {
    Form {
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
            connection.connect(mode: .emulator, host: host, port: port, appID: "")
          }
          .disabled(connection.isActive || connection.isClosing)
        }
        LabeledContent("Estado", value: connection.state.rawValue)
        if let error = connection.lastError { Text(error).font(.footnote) }
      }
      GraphicsProbePanel(probe: connection.graphicsProbe)
    }
    .navigationTitle("Herramientas de desarrollo")
    .navigationBarTitleDisplayMode(.inline)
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

import CoreLocation
import MapKit
import SwiftUI

@MainActor
private final class DestinationSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
  @Published private(set) var results: [MKLocalSearchCompletion] = []
  @Published private(set) var error: String?
  private let completer = MKLocalSearchCompleter()
  private var search: MKLocalSearch?
  private var placeRequest: MKMapItemRequest?
  private var revision = UUID()

  override init() {
    super.init()
    completer.delegate = self
    completer.resultTypes = [.address, .pointOfInterest]
  }

  func query(_ text: String) {
    cancel()
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    completer.queryFragment = text
  }

  func resolve(_ completion: MKLocalSearchCompletion, found: @escaping (NavigationDestination) -> Void) {
    cancel()
    completer.queryFragment = ""
    let request = MKLocalSearch(request: MKLocalSearch.Request(completion: completion))
    search = request
    let revision = revision
    Task {
      do {
        let response = try await request.start()
        guard self.revision == revision else { return }
        self.search = nil
        guard let item = response.mapItems.first else {
          self.error = "Apple Maps no encontró ese destino."
          return
        }
        found(.init(name: item.name ?? completion.title, item: item))
      } catch {
        guard self.revision == revision else { return }
        self.search = nil
        self.error = "No se pudo buscar el destino. Revisa la conexión."
      }
    }
  }

  func reopen(_ place: SavedPlace, found: @escaping (NavigationDestination) -> Void) -> Bool {
    guard #available(iOS 18, *), let raw = place.mapIdentifier,
          let identifier = MKMapItem.Identifier(rawValue: raw) else { return false }
    cancel()
    completer.queryFragment = ""
    let request = MKMapItemRequest(mapItemIdentifier: identifier)
    placeRequest = request
    let revision = revision
    Task {
      do {
        let item = try await request.mapItem
        guard self.revision == revision else { return }
        self.placeRequest = nil
        found(.init(name: item.name ?? place.title, item: item))
      } catch {
        guard self.revision == revision else { return }
        self.placeRequest = nil
        self.error = "No se pudo abrir el destino guardado. Vuelve a buscarlo en Apple Maps."
      }
    }
    return true
  }

  func cancel() {
    revision = UUID()
    search?.cancel()
    placeRequest?.cancel()
    placeRequest = nil
    search = nil
    completer.cancel()
    results = []
    error = nil
  }

  nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.search == nil, !self.completer.queryFragment.isEmpty else { return }
      self.results = Array(self.completer.results.prefix(8))
    }
  }

  nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.completer.queryFragment.isEmpty else { return }
      self.error = "No se pudo completar la búsqueda."
    }
  }
}

enum DestinationShortcut: String, CaseIterable, Identifiable, Codable {
  case home, work
  var id: Self { self }
  var title: String { self == .home ? "Casa" : "Trabajo" }
  var icon: String { self == .home ? "house.fill" : "briefcase.fill" }
}

enum NavigationIntent: Equatable {
  case search, favorites, shortcut(DestinationShortcut)
}

struct SavedPlace: Codable, Identifiable, Equatable {
  let title: String
  let subtitle: String
  let mapIdentifier: String?
  var query: String { [title, subtitle].filter { !$0.isEmpty }.joined(separator: ", ") }
  var id: String { mapIdentifier ?? query }
}

@MainActor
final class SavedDestinations: ObservableObject {
  @Published private(set) var favorites: [SavedPlace] = []
  @Published private(set) var recents: [SavedPlace] = []
  @Published private(set) var shortcuts: [DestinationShortcut: SavedPlace] = [:]
  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let data = defaults.data(forKey: "favorites") {
      favorites = (try? JSONDecoder().decode([SavedPlace].self, from: data)) ?? []
    }
    if let data = defaults.data(forKey: "destinationShortcuts") {
      shortcuts = (try? JSONDecoder().decode([DestinationShortcut: SavedPlace].self, from: data)) ?? [:]
    }
    if let data = defaults.data(forKey: "recents") {
      recents = (try? JSONDecoder().decode([SavedPlace].self, from: data)) ?? []
    }
  }

  subscript(_ shortcut: DestinationShortcut) -> SavedPlace? { shortcuts[shortcut] }

  func set(_ place: SavedPlace?, for shortcut: DestinationShortcut) {
    shortcuts[shortcut] = place
    defaults.set(try? JSONEncoder().encode(shortcuts), forKey: "destinationShortcuts")
  }

  func record(_ place: SavedPlace) {
    recents.removeAll { $0.id == place.id }
    recents.insert(place, at: 0)
    recents = Array(recents.prefix(10))
    defaults.set(try? JSONEncoder().encode(recents), forKey: "recents")
  }

  func toggleFavorite(_ place: SavedPlace) {
    if isFavorite(place) {
      favorites.removeAll { $0.id == place.id }
    } else {
      favorites.append(place)
    }
    defaults.set(try? JSONEncoder().encode(favorites), forKey: "favorites")
  }

  func isFavorite(_ place: SavedPlace) -> Bool {
    favorites.contains { $0.id == place.id }
  }

  func clearRecents() {
    recents = []
    defaults.removeObject(forKey: "recents")
  }
}

struct NavigationSetupView: View {
  @ObservedObject var provider: MapKitNavigationProvider
  @ObservedObject var destinations: SavedDestinations
  @Binding var intent: NavigationIntent?
  @StateObject private var search = DestinationSearch()
  @State private var query = ""
  @State private var selected: SavedPlace?
  @State private var setup: DestinationShortcut?
  @State private var riskAccepted = false
  @State private var showSheet = false
  @State private var focusOnOpen = false
  @State private var browsingSavedPlaces = false
  @State private var detent: PresentationDetent = .medium
  @State private var recenter = UUID()
  @State private var stopRequested = false
  @FocusState private var searchFocused: Bool

  var body: some View {
    RouteMap(route: provider.selectedRoute, alternatives: provider.alternatives, authorized: canShowLocation,
             navigating: provider.isNavigating, recenter: recenter)
      .equatable()
      .safeAreaInset(edge: .top, spacing: 0) { mapBar }
      .safeAreaInset(edge: .bottom, spacing: 0) { dock }
      .navigationTitle("Navegar")
      .toolbar(.hidden, for: .navigationBar)
    .toolbarBackground(EcoDesign.background, for: .tabBar)
    .toolbarBackground(.visible, for: .tabBar)
      .sheet(isPresented: $showSheet, onDismiss: {
        searchFocused = false
      }) {
        sheetContent
          .presentationDetents([.medium, .large], selection: $detent)
          .presentationBackgroundInteraction(.enabled(upThrough: .medium))
          .presentationContentInteraction(.scrolls)
          .presentationDragIndicator(.visible)
          .presentationBackground(EcoDesign.surface)
      }
      .confirmationDialog("¿Detener navegación?", isPresented: $stopRequested, titleVisibility: .visible) {
        Button("Detener navegación", role: .destructive, action: provider.stopNavigation)
      }
      .onChange(of: intent, initial: true) { _, next in
        guard let next else { return }
        intent = nil
        guard !provider.isNavigating else { return }
        switch next {
        case .search: beginSearch()
        case .favorites:
          query = ""
          setup = nil
          search.cancel()
          browsingSavedPlaces = true
          presentSheet()
        case .shortcut(let shortcut): open(shortcut)
        }
      }
      .onChange(of: provider.state.status, initial: true) { _, status in
        if status == .preview { presentSheet() }
      }
  }

  private var canShowLocation: Bool {
    provider.gps.authorization == .authorizedWhenInUse || provider.gps.authorization == .authorizedAlways
  }

  private var mapBar: some View {
    HStack(spacing: 10) {
      if provider.isNavigating {
        Label(provider.destinationName ?? "Navegación activa", systemImage: "location.fill")
          .font(.subheadline.weight(.semibold))
          .padding(.horizontal, 13)
          .frame(minHeight: EcoDesign.target)
          .ecoGlass(Capsule())
      } else {
        Button(action: beginSearch) {
          Label("Buscar en Apple Maps", systemImage: "magnifyingglass")
            .font(.body.weight(.medium))
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, minHeight: EcoDesign.target, alignment: .leading)
            .contentShape(.capsule)
        }
        .buttonStyle(EcoPressStyle())
        .ecoGlass(Capsule(), interactive: true)
        .accessibilityIdentifier("buscar-en-mapa")
      }
      Spacer(minLength: 0)
      if canShowLocation || provider.gps.authorization == .notDetermined {
        Button {
          if canShowLocation { recenter = UUID() }
          else { provider.requestLocationAccess() }
        } label: {
          Image(systemName: "location.fill")
            .font(.body.weight(.semibold))
            .frame(width: EcoDesign.target, height: EcoDesign.target).contentShape(.circle)
        }
        .buttonStyle(EcoPressStyle())
        .ecoGlass(Circle(), interactive: true)
        .accessibilityLabel(canShowLocation ? "Centrar en mi ubicación" : "Mostrar mi ubicación")
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 7)
    .background(.bar)
  }

  private var dock: some View {
    Group {
      if provider.isNavigating {
        VStack(alignment: .leading, spacing: 10) {
          ManeuverHeadline(state: provider.state)
          if provider.fordVisualHold {
            Label(provider.canUseVoice ? "SYNC puede mostrar el giro anterior. Sigue la voz." :
                    "SYNC puede mostrar el giro anterior. Guía de voz desactivada.",
                  systemImage: "exclamationmark.circle")
              .font(.footnote).foregroundStyle(.secondary)
          }
          ViewThatFits(in: .horizontal) {
            HStack {
              readout
              Spacer(minLength: 6)
              stopButton
            }
            VStack(alignment: .leading, spacing: 8) { readout; stopButton }
          }
          if let problem = provider.problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Button {
          browsingSavedPlaces = false
          presentSheet()
        } label: {
          HStack {
            Image(systemName: provider.selectedRoute == nil ? "point.topleft.down.to.point.bottomright.curvepath" : "location.fill")
              .foregroundStyle(EcoDesign.accent)
            VStack(alignment: .leading, spacing: 3) {
              Text(provider.destinationName ?? "Tus destinos").font(.headline)
              if let route = provider.selectedRoute {
                Text("\(RouteReadout.minutes(route.travelTime)) · \(RouteReadout.distance(route.distance))").font(.subheadline)
              } else {
                Text(provider.state.status == .idle ? "Casa, trabajo y lugares guardados" : provider.state.statusText)
                  .font(.subheadline).foregroundStyle(.secondary)
              }
            }
            Spacer()
            Image(systemName: "chevron.up").font(.footnote.weight(.semibold))
          }
          .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
          .contentShape(.rect)
        }
        .buttonStyle(EcoPressStyle())
        .accessibilityIdentifier("abrir-panel-destinos")
      }
    }
    .padding(.horizontal, 15)
    .padding(.vertical, 10)
    .background(EcoDesign.surface, in: .rect(cornerRadius: 20))
    .padding(.horizontal, 10)
    .padding(.bottom, 4)
  }

  private var stopButton: some View {
    Button("Detener", systemImage: "stop.circle", role: .destructive) { stopRequested = true }
      .buttonStyle(.bordered)
      .controlSize(.large)
      .accessibilityLabel("Detener navegación")
  }

  private var readout: some View {
    RouteReadout(eta: provider.arrivalEstimate, seconds: provider.arrivalEstimate?.timeIntervalSinceNow,
                 meters: provider.state.remainingMeters.map(Double.init))
  }

  private var sheetContent: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Text(setup.map { "Configurar \($0.title)" }
               ?? (browsingSavedPlaces ? "Destinos" : provider.isNavigating ? "En ruta" : provider.destinationName ?? "Destinos"))
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
          Spacer()
          Button("Cerrar panel", systemImage: "xmark.circle.fill") { showSheet = false }
            .labelStyle(.iconOnly)
            .font(.title2)
            .frame(width: 44, height: 44)
        }
        if provider.isNavigating {
          ManeuverHeadline(state: provider.state)
          readout
          Button("Detener navegación", role: .destructive) {
            showSheet = false
            provider.stopNavigation()
          }
        } else {
          if focusOnOpen || setup != nil || browsingSavedPlaces || provider.state.status == .idle || !query.isEmpty {
            searchField
          }
          if search.results.isEmpty && query.isEmpty && setup == nil {
            if browsingSavedPlaces || provider.state.status == .idle || provider.state.status == .arrived {
              DestinationQuickActions(destinations: destinations, open: open, edit: edit)
              locationAction
              places("Favoritos", icon: "star", entries: destinations.favorites)
              places("Recientes", icon: "clock", entries: destinations.recents)
            } else {
              preview
            }
          }
        }
        if let error = search.error { Text(error).font(.footnote).foregroundStyle(.secondary) }
      }
      .padding(.horizontal, EcoDesign.margin)
      .padding(.top, 14)
      .padding(.bottom, 20)
    }
    .scrollDismissesKeyboard(.interactively)
    .onAppear { searchFocused = focusOnOpen }
  }

  private var searchField: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 10) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
        TextField("Buscar en Apple Maps", text: $query)
          .focused($searchFocused)
          .accessibilityIdentifier("buscar-destino")
          .onChange(of: query) { _, text in search.query(text) }
        if !query.isEmpty {
          Button { query = ""; search.cancel() } label: {
            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
          }
          .accessibilityLabel("Borrar búsqueda")
        }
      }
      .padding(.leading, 14)
      .padding(.trailing, 4)
      .frame(minHeight: EcoDesign.target)
      .background(EcoDesign.surface, in: .rect(cornerRadius: 15))
      ForEach(Array(search.results.enumerated()), id: \.offset) { _, result in
        Button {
          search.resolve(result) { destination in
            let identifier: String?
            if #available(iOS 18, *) { identifier = destination.item.identifier?.rawValue }
            else { identifier = nil }
            let place = SavedPlace(title: result.title, subtitle: result.subtitle, mapIdentifier: identifier)
            if let setup { destinations.set(place, for: setup) }
            query = ""
            plan(destination, place: place)
          }
        } label: {
          VStack(alignment: .leading, spacing: 3) {
            Text(result.title).foregroundStyle(.primary)
            if !result.subtitle.isEmpty { Text(result.subtitle).font(.caption).foregroundStyle(.secondary) }
          }
          .padding(.horizontal, 12)
          .frame(maxWidth: .infinity, minHeight: EcoDesign.target, alignment: .leading)
        }
        .background(EcoDesign.surface, in: .rect(cornerRadius: 12))
      }
    }
  }

  private var preview: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let route = provider.selectedRoute {
        RouteReadout(eta: Date().addingTimeInterval(route.travelTime), seconds: route.travelTime, meters: route.distance)
        if provider.alternatives.count > 1 {
          Picker("Ruta", selection: Binding(
            get: { route.id },
            set: { id in
              if let option = provider.alternatives.first(where: { $0.id == id }) { provider.select(option) }
            }
          )) {
            ForEach(provider.alternatives) { option in
              Text("\(RouteReadout.distance(option.distance)) · \(RouteReadout.minutes(option.travelTime))").tag(option.id)
            }
          }
        }
      }
      if let problem = provider.problem {
        Text(problem).font(.subheadline).foregroundStyle(.secondary)
      } else if provider.state.status == .calculating || provider.state.status == .locating {
        ProgressView(provider.state.statusText)
      }
      if provider.state.status == .preview {
        Toggle("Acepto el aviso de navegación", isOn: $riskAccepted)
        Text("La guía en tiempo real puede ser inexacta. Inicia con el vehículo estacionado.")
          .font(.footnote).foregroundStyle(.secondary)
        Button {
          provider.start()
          showSheet = false
        } label: {
          Text("Iniciar navegación").frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent).disabled(!riskAccepted)
        .sensoryFeedback(.selection, trigger: provider.isNavigating)
      }
      HStack {
        Button("Cerrar ruta") {
          provider.reset()
          selected = nil
          riskAccepted = false
          showSheet = false
        }
        Spacer()
        if let selected {
          let favorite = destinations.isFavorite(selected)
          Button(favorite ? "Quitar favorito" : "Guardar favorito", systemImage: favorite ? "star.fill" : "star") {
            destinations.toggleFavorite(selected)
          }
        }
      }
      .frame(minHeight: EcoDesign.target)
    }
  }

  @ViewBuilder private var locationAction: some View {
    if !canShowLocation {
      if provider.gps.authorization == .notDetermined {
        Button("Mostrar mi ubicación", systemImage: "location", action: provider.requestLocationAccess)
      } else {
        Text("Permite el acceso a la ubicación para calcular rutas.").font(.subheadline)
        PermissionSettingsLink()
      }
    }
  }

  private func places(_ title: String, icon: String, entries: [SavedPlace]) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Label(title, systemImage: icon).font(.headline)
        Spacer()
        if title == "Recientes" && !entries.isEmpty {
          Button("Borrar", role: .destructive, action: destinations.clearRecents)
            .font(.footnote).frame(minHeight: 44)
        }
      }
      if entries.isEmpty {
        Text(title == "Favoritos" ? "Aún no hay favoritos." : "Aún no hay destinos recientes.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      ForEach(entries) { place in
        Button { open(place) } label: {
          Text(place.title).frame(maxWidth: .infinity, minHeight: EcoDesign.target, alignment: .leading)
        }
        .contextMenu {
          let favorite = destinations.isFavorite(place)
          Button(favorite ? "Quitar de favoritos" : "Guardar en favoritos",
                 systemImage: favorite ? "star.slash" : "star") {
            destinations.toggleFavorite(place)
          }
          ForEach(DestinationShortcut.allCases) { shortcut in
            Button("Guardar como \(shortcut.title)", systemImage: shortcut.icon) { destinations.set(place, for: shortcut) }
          }
        }
      }
    }
  }

  private func presentSheet() {
    if !showSheet { detent = .medium; focusOnOpen = false }
    showSheet = true
  }

  private func beginSearch() {
    setup = nil
    browsingSavedPlaces = false
    detent = .large
    focusOnOpen = true
    showSheet = true
  }

  private func edit(_ shortcut: DestinationShortcut) {
    beginSearch()
    setup = shortcut
    query = ""
    search.cancel()
    searchFocused = true
  }

  private func open(_ shortcut: DestinationShortcut) {
    if let place = destinations[shortcut] {
      open(place)
    } else {
      edit(shortcut)
    }
  }

  private func open(_ place: SavedPlace) {
    setup = nil
    searchFocused = false
    if !search.reopen(place, found: { plan($0, place: place) }) {
      beginSearch()
      query = place.query
      search.query(query)
      searchFocused = true
    } else {
      presentSheet()
    }
  }

  private func plan(_ destination: NavigationDestination, place: SavedPlace) {
    selected = place
    setup = nil
    browsingSavedPlaces = false
    query = ""
    destinations.record(place)
    riskAccepted = false
    focusOnOpen = false
    searchFocused = false
    provider.plan(to: destination)
    detent = .medium
  }
}

private struct RouteMap: View, Equatable {
  let route: NavigationRoute?
  let alternatives: [NavigationRoute]
  let authorized: Bool
  let navigating: Bool
  let recenter: UUID
  @State private var camera = initialPosition

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.route?.id == rhs.route?.id && lhs.alternatives.map(\.id) == rhs.alternatives.map(\.id)
      && lhs.authorized == rhs.authorized && lhs.navigating == rhs.navigating && lhs.recenter == rhs.recenter
  }

  private static let overview = MapCameraPosition.region(.init(
    center: .init(latitude: 23.6, longitude: -102.5),
    span: .init(latitudeDelta: 19, longitudeDelta: 22)
  ))
  private static let initialPosition = MapCameraPosition.userLocation(fallback: overview)

  var body: some View {
    Map(position: $camera) {
      if authorized { UserAnnotation() }
      if !navigating {
        ForEach(alternatives.filter { $0.id != route?.id }) { alternative in
          MapPolyline(coordinates: alternative.path.points.map(\.coordinate))
            .stroke(EcoDesign.accent.opacity(0.38), lineWidth: 4)
        }
      }
      if let route {
        MapPolyline(coordinates: route.path.points.map(\.coordinate))
          .stroke(EcoDesign.accent, lineWidth: 5)
        if let destination = route.path.points.last?.coordinate {
          Marker("Destino", coordinate: destination)
        }
      }
    }
    .mapControls {
      MapCompass()
      MapScaleView()
    }
    .accessibilityLabel("Mapa de Apple Maps")
    .onChange(of: route?.id, initial: true) { _, _ in updateCamera() }
    .onChange(of: authorized) { _, _ in if route == nil { updateCamera() } }
    .onChange(of: navigating) { _, _ in updateCamera() }
    .onChange(of: recenter) { _, _ in camera = authorized ? Self.initialPosition : Self.overview }
  }

  private func updateCamera() {
    guard let route else { camera = authorized ? Self.initialPosition : Self.overview; return }
    let bounds = route.path.points.reduce(MKMapRect.null) { rect, point in
      rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
    }
    let preview = MapCameraPosition.rect(bounds.insetBy(dx: -max(800, bounds.width * 0.14),
                                                        dy: -max(800, bounds.height * 0.14)))
    camera = navigating && authorized ? .userLocation(fallback: preview) : preview
  }
}

struct GPSDiagnosticView: View {
  @ObservedObject var provider: MapKitNavigationProvider

  var body: some View {
    DisclosureGroup("Diagnóstico GPS") {
      TimelineView(.periodic(from: .now, by: 1)) { context in
        let gps = provider.gps
        LabeledContent("Estado", value: provider.state.statusText)
        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
          LabeledContent("Compilación", value: build)
        }
        LabeledContent("Permiso", value: permission(gps.authorization))
        LabeledContent("Precisión autorizada", value: accuracy(gps.accuracyAuthorization))
        LabeledContent("Servicios de ubicación", value: availability(gps.servicesEnabled))
        LabeledContent("Recepción", value: reception(gps))
        if let accuracy = gps.previewAccuracy, let time = gps.previewFixTime {
          LabeledContent("GPS al calcular la ruta",
                         value: "\(measurement(accuracy, unit: "m")) · hace \(age(time, at: context.date))")
        }
        LabeledContent("Precisión horizontal", value: measurement(gps.horizontalAccuracy, unit: "m"))
        LabeledContent("Edad de la muestra", value: age(gps.sampleTime, at: context.date))
        LabeledContent("Velocidad", value: measurement(gps.speed.map { $0 * 3.6 }, unit: "km/h"))
        LabeledContent("Rumbo", value: gps.courseValid.map { $0 ? "Válido" : "No válido" } ?? "No disponible")
        LabeledContent("Último callback", value: age(gps.lastCallback, at: context.date))
        LabeledContent("Distancia a la ruta", value: measurement(gps.deviation, unit: "m"))
        LabeledContent("Próxima maniobra", value: step(gps))
        LabeledContent("Última posición GPS válida", value: age(gps.lastValidPosition, at: context.date))
        LabeledContent("Posiciones GPS válidas", value: gps.validPositions.formatted())
        LabeledContent(provider.isNavigating ? "Aceptadas para guiar" : "Muestras aceptadas",
                       value: gps.accepted.formatted())
        LabeledContent("Muestras rechazadas", value: gps.rejected.formatted())
        if let error = gps.sourceError { Text(error).foregroundStyle(.secondary) }
        if !gps.recentRejections.isEmpty {
          Text("Últimos rechazos").font(.subheadline)
          ForEach(gps.recentRejections) { sample in
            Text("\(sample.receivedAt.formatted(.dateTime.hour().minute().second())) · \(sample.reason.rawValue)")
              .font(.caption)
          }
        }
        Text("Modo automóvil, máxima precisión para navegación, sin filtro de distancia ni pausas automáticas. Límites de la muestra: \(measurement(provider.maximumGPSAccuracy, unit: "m")) y \(measurement(provider.maximumGPSAge, unit: "s")).")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
    }
  }

  private func permission(_ status: CLAuthorizationStatus) -> String {
    switch status {
    case .notDetermined: "Sin solicitar"
    case .restricted: "Restringido"
    case .denied: "Denegado"
    case .authorizedAlways: "Siempre"
    case .authorizedWhenInUse: "Al usar la app"
    @unknown default: "No disponible"
    }
  }

  private func accuracy(_ accuracy: CLAccuracyAuthorization?) -> String {
    switch accuracy {
    case .fullAccuracy: "Precisa"
    case .reducedAccuracy: "Aproximada"
    default: "No disponible"
    }
  }

  private func availability(_ enabled: Bool?) -> String {
    enabled.map { $0 ? "Activados" : "Desactivados" } ?? "No disponible"
  }

  private func reception(_ gps: GPSDiagnostics) -> String {
    if !gps.isUpdating { return "Detenida" }
    if !provider.isForeground { return "En segundo plano" }
    return gps.isUpdatingInBackground ? "En primer plano, con segundo plano habilitado" : "En primer plano"
  }

  private func age(_ date: Date?, at now: Date) -> String {
    measurement(date.map { now.timeIntervalSince($0) }, unit: "s")
  }

  private func measurement(_ value: Double?, unit: String) -> String {
    guard let value else { return "No disponible" }
    return value.formatted(.number.precision(.fractionLength(1))) + " " + unit
  }

  private func step(_ gps: GPSDiagnostics) -> String {
    guard let index = gps.step, let count = gps.stepCount else { return "No disponible" }
    return "\(index + 1) de \(count)"
  }
}

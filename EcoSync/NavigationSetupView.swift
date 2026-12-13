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
  private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let data = defaults.data(forKey: "favorites") {
      favorites = (try? JSONDecoder().decode([SavedPlace].self, from: data)) ?? []
    }
    if let data = defaults.data(forKey: "recents") {
      recents = (try? JSONDecoder().decode([SavedPlace].self, from: data)) ?? []
    }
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
  @Binding var searchRequested: Bool
  @Binding var placeRequest: SavedPlace?
  @StateObject private var search = DestinationSearch()
  @State private var query = ""
  @State private var selected: SavedPlace?
  @State private var riskAccepted = false
  @FocusState private var searchFocused: Bool

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: EcoDesign.spacing) {
        if provider.isNavigating { routeSummary }
        if !provider.isNavigating { searchField }
        RouteMap(route: provider.selectedRoute, authorized: canShowLocation, navigating: provider.isNavigating)
          .equatable()
        if !provider.isNavigating, provider.state.status != .idle { routeSummary }
        if !provider.isNavigating {
          if !canShowLocation { locationAction }
          if search.results.isEmpty {
            places("Favoritos", icon: "star", entries: destinations.favorites)
            places("Recientes", icon: "clock", entries: destinations.recents)
          }
        }
      }
      .frame(maxWidth: 700)
      .padding(.horizontal, EcoDesign.margin)
      .padding(.bottom, 24)
      .frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.interactively)
    .background(EcoDesign.background)
    .navigationTitle("Navegar")
    .onChange(of: searchRequested, initial: true) { _, pending in
      guard pending else { return }
      searchRequested = false
      searchFocused = !provider.isNavigating
    }
    .onChange(of: placeRequest, initial: true) { _, place in
      guard let place else { return }
      placeRequest = nil
      if !provider.isNavigating { open(place) }
    }
    .toolbar {
      if !destinations.recents.isEmpty && !provider.isNavigating {
        Menu("Más opciones", systemImage: "ellipsis.circle") {
          Button("Borrar destinos recientes", role: .destructive, action: destinations.clearRecents)
        }
      }
    }
  }

  private var canShowLocation: Bool {
    provider.gps.authorization == .authorizedWhenInUse || provider.gps.authorization == .authorizedAlways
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
            plan(destination, place: .init(title: result.title, subtitle: result.subtitle, mapIdentifier: identifier))
            query = ""
          }
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(result.title).foregroundStyle(.primary)
            if !result.subtitle.isEmpty { Text(result.subtitle).font(.caption).foregroundStyle(.secondary) }
          }
          .padding(.horizontal, 12)
          .frame(maxWidth: .infinity, minHeight: EcoDesign.target, alignment: .leading)
        }
        .background(EcoDesign.surface, in: .rect(cornerRadius: 12))
      }
      if let error = search.error { Text(error).font(.footnote).foregroundStyle(.secondary) }
    }
  }

  private var routeSummary: some View {
    EcoPanel {
      if provider.isNavigating {
        HStack(alignment: .center, spacing: 16) {
          Image(systemName: maneuverIcon).font(.system(size: 42, weight: .semibold))
            .foregroundStyle(EcoDesign.accent).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 4) {
            if let distance = provider.state.distance {
              Text(distance).font(.largeTitle.bold().monospacedDigit())
            }
            Text(provider.state.instruction ?? provider.state.statusText).font(.headline)
          }
        }
      }
      if let name = provider.destinationName {
        HStack {
          Text(name).font(.title3.weight(.semibold))
          Spacer()
          if let selected, !provider.isNavigating {
            let favorite = destinations.isFavorite(selected)
            Button { destinations.toggleFavorite(selected) } label: {
              Image(systemName: favorite ? "star.fill" : "star")
                .frame(width: EcoDesign.target, height: EcoDesign.target)
            }
            .accessibilityLabel(favorite ? "Quitar de favoritos" : "Guardar en favoritos")
          }
        }
      }
      if let route = provider.selectedRoute {
        if provider.alternatives.count > 1 && !provider.isNavigating {
          Picker("Ruta", selection: Binding(
            get: { route.id },
            set: { id in
              if let option = provider.alternatives.first(where: { $0.id == id }) { provider.select(option) }
            }
          )) {
            ForEach(provider.alternatives) { option in
              Text("\(distance(option.distance)) · \(minutes(option.travelTime))").tag(option.id)
            }
          }
          .pickerStyle(.menu)
        }
        if let eta = provider.arrivalEstimate ?? (provider.isNavigating ? nil : Date().addingTimeInterval(route.travelTime)) {
          LabeledContent("Llegada estimada") { Text(eta, style: .time) }
          LabeledContent("Tiempo restante", value: minutes(eta.timeIntervalSinceNow))
        }
        if let remaining = provider.state.remainingMeters.map(Double.init) ?? (provider.isNavigating ? nil : route.distance) {
          LabeledContent("Distancia restante", value: distance(remaining))
        }
      }
      if let problem = provider.problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
      if provider.isNavigating {
        Button("Detener navegación", role: .destructive) { provider.stopNavigation() }
          .buttonStyle(.bordered)
      } else {
        if provider.state.status == .preview {
          Toggle("Acepto el aviso de navegación", isOn: $riskAccepted)
          Text("La guía en tiempo real puede ser inexacta. Inicia con el vehículo estacionado.")
            .font(.footnote).foregroundStyle(.secondary)
          Button("Iniciar navegación", action: provider.start)
            .buttonStyle(.borderedProminent).disabled(!riskAccepted)
        }
        Button("Cerrar ruta") {
          provider.reset()
          selected = nil
          riskAccepted = false
        }
        .frame(minHeight: EcoDesign.target)
      }
    }
  }

  private var maneuverIcon: String {
    switch provider.state.maneuver {
    case .slightLeft: "arrow.up.left"
    case .left: "arrow.turn.up.left"
    case .slightRight: "arrow.up.right"
    case .right: "arrow.turn.up.right"
    case .straight: "arrow.up"
    case .arrival: "flag.checkered"
    case .uTurn: "arrow.uturn.down"
    case nil: "location"
    }
  }

  @ViewBuilder private var locationAction: some View {
    if provider.gps.authorization == .notDetermined {
      Button(action: provider.requestLocationAccess) { Label("Mostrar mi ubicación", systemImage: "location") }
        .buttonStyle(.bordered)
    } else {
      Text("Permite el acceso a la ubicación para calcular rutas.").font(.subheadline)
      PermissionSettingsLink()
    }
  }

  private func places(_ title: String, icon: String, entries: [SavedPlace]) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(title, systemImage: icon).font(.headline)
      if entries.isEmpty {
        Text(title == "Favoritos" ? "Los lugares que guardes aparecerán aquí." : "Aún no hay destinos recientes.")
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
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func open(_ place: SavedPlace) {
    searchFocused = false
    if !search.reopen(place, found: { plan($0, place: place) }) {
      query = place.query
      search.query(query)
      searchFocused = true
    }
  }

  private func plan(_ destination: NavigationDestination, place: SavedPlace) {
    selected = place
    destinations.record(place)
    riskAccepted = false
    searchFocused = false
    provider.plan(to: destination)
  }

  private func distance(_ meters: Double) -> String {
    if meters < 1_000 { return "\(Int(meters.rounded())) m" }
    return (meters / 1_000).formatted(.number.precision(.fractionLength(1))) + " km"
  }

  private func minutes(_ seconds: TimeInterval) -> String {
    "\(max(1, Int((seconds / 60).rounded(.up)))) min"
  }
}

private struct RouteMap: View, Equatable {
  let route: NavigationRoute?
  let authorized: Bool
  let navigating: Bool
  @State private var camera = initialPosition

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.route?.id == rhs.route?.id && lhs.authorized == rhs.authorized && lhs.navigating == rhs.navigating
  }

  private static let overview = MapCameraPosition.region(.init(
    center: .init(latitude: 23.6, longitude: -102.5),
    span: .init(latitudeDelta: 19, longitudeDelta: 22)
  ))
  private static let initialPosition = MapCameraPosition.userLocation(fallback: overview)

  var body: some View {
    Map(position: $camera) {
      if authorized { UserAnnotation() }
      if let route {
        MapPolyline(coordinates: route.path.points.map(\.coordinate))
          .stroke(EcoDesign.accent, lineWidth: 5)
        if let destination = route.path.points.last?.coordinate {
          Marker("Destino", coordinate: destination)
        }
      }
    }
    .mapControls {
      if authorized { MapUserLocationButton() }
      MapCompass()
      MapScaleView()
    }
    .frame(height: navigating ? 290 : 335)
    .clipShape(.rect(cornerRadius: EcoDesign.radius))
    .accessibilityLabel("Mapa de Apple Maps")
    .onChange(of: route?.id, initial: true) { _, _ in updateCamera() }
    .onChange(of: authorized) { _, _ in if route == nil { updateCamera() } }
    .onChange(of: navigating) { _, _ in updateCamera() }
  }

  private func updateCamera() {
    guard let route, !navigating else { camera = authorized ? Self.initialPosition : Self.overview; return }
    let bounds = route.path.points.reduce(MKMapRect.null) { rect, point in
      rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
    }
    camera = .rect(bounds.insetBy(dx: -max(800, bounds.width * 0.14), dy: -max(800, bounds.height * 0.14)))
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
        LabeledContent("Paso actual", value: step(gps))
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

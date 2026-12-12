import CoreLocation
import MapKit
import SwiftUI

@MainActor
private final class DestinationSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
  @Published private(set) var results: [MKLocalSearchCompletion] = []
  @Published private(set) var error: String?
  private let completer = MKLocalSearchCompleter()
  private var search: MKLocalSearch?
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

  func cancel() {
    revision = UUID()
    search?.cancel()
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

struct NavigationSetupView: View {
  @ObservedObject var provider: MapKitNavigationProvider
  let onDestination: (NavigationDestination) -> Void
  @StateObject private var search = DestinationSearch()
  @State private var query = ""
  @State private var camera = MapCameraPosition.automatic
  @State private var riskAccepted = false

  var body: some View {
    if !provider.isNavigating {
      Text("Busca el destino con el vehículo estacionado.")
        .font(.footnote)
      TextField("Buscar destino en Apple Maps", text: $query)
        .onChange(of: query) { _, text in search.query(text) }
      ForEach(Array(search.results.enumerated()), id: \.offset) { _, result in
        Button {
          search.resolve(result) { destination in
            query = ""
            onDestination(destination)
          }
        } label: {
          VStack(alignment: .leading) {
            Text(result.title)
            if !result.subtitle.isEmpty {
              Text(result.subtitle).font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }
      if let error = search.error { Text(error).foregroundStyle(.secondary) }
    }

    if let name = provider.destinationName { LabeledContent("Destino", value: name) }
    if let route = provider.selectedRoute {
      if !provider.isNavigating {
        Map(position: $camera) {
          MapPolyline(coordinates: route.path.points.map(\.coordinate))
            .stroke(.blue, lineWidth: 5)
        }
        .frame(height: 200)
        .onChange(of: route.id, initial: true) { _, _ in
          let bounds = route.path.points.reduce(MKMapRect.null) { rect, point in
            rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
          }
          camera = .rect(bounds.insetBy(dx: -max(800, bounds.width * 0.16), dy: -max(800, bounds.height * 0.16)))
        }
        LabeledContent("Ruta prevista", value: routeDescription(route))
      }
      if provider.alternatives.count > 1, !provider.isNavigating {
        Picker("Alternativas", selection: Binding(
          get: { route.id }, set: { id in
            if let option = provider.alternatives.first(where: { $0.id == id }) { provider.select(option) }
          }
        )) {
          ForEach(provider.alternatives) { option in Text(routeDescription(option)).tag(option.id) }
        }
      }
    }

    if let remaining = provider.state.remainingMeters {
      LabeledContent("Restante", value: meters(Double(remaining)))
    }
    if let eta = provider.arrivalEstimate {
      LabeledContent("Llegada estimada") { Text(eta, format: .dateTime.hour().minute()) }
    }
    if let instruction = provider.state.instruction {
      LabeledContent("Indicaciones", value: instruction)
    }
    if let problem = provider.problem { Text(problem).foregroundStyle(.secondary) }

    GPSDiagnosticView(provider: provider)
    Toggle("Guía de voz en español (México)", isOn: $provider.voiceEnabled)
    Toggle("Navegar con el iPhone bloqueado", isOn: $provider.backgroundEnabled)
      .disabled(provider.isNavigating)
    if provider.isNavigating {
      Button("Detener navegación", role: .destructive) { provider.stopNavigation() }
    } else if provider.state.status != .idle {
      if provider.state.status == .preview {
        Toggle("Acepto el aviso de navegación", isOn: $riskAccepted)
        Text("Usas esta guía de ruta en tiempo real bajo tu propio riesgo. Los datos de ubicación pueden ser inexactos.")
          .font(.footnote)
        Button("Iniciar navegación") { provider.start() }
          .disabled(!riskAccepted)
      }
      Button("Cancelar ruta") {
        search.cancel()
        provider.reset()
        riskAccepted = false
      }
    }
  }

  private func meters(_ value: Double) -> String {
    (value / 1_000).formatted(.number.precision(.fractionLength(1))) + " km"
  }

  private func routeDescription(_ route: NavigationRoute) -> String {
    "\(meters(route.distance)) · \(max(1, Int((route.travelTime / 60).rounded(.up)))) min"
  }
}


private struct GPSDiagnosticView: View {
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

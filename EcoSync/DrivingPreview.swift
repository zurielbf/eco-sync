import SwiftUI

struct DrivingPreview: View {
  @ObservedObject var presenter: DrivingScreenPresenter

  var body: some View {
    Section("Pantalla de SYNC") {
      LabeledContent("Salida a SYNC", value: presenter.outputStatus)
      DisclosureGroup("Diseño visual de conducción") {
        DrivingVisualPreview(presenter: presenter)
        LabeledContent("Desplazamiento en SYNC", value: "Inactivo · texto recortado")
        LabeledContent("Cuadros de desplazamiento enviados", value: "0")
        LabeledContent("Cadencia de salida", value: presenter.showStatus.pending)
        LabeledContent("Último cuadro aceptado", value: presenter.showStatus.lastAcceptedMode?.rawValue ?? "No disponible")
      }
      DisclosureGroup("Sincronización GPS y SYNC") {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          let gps = presenter.liveNavigation.gps
          let show = presenter.showStatus
          LabeledContent("Frecuencia de callbacks GPS", value: measure(gps.callbackRate(at: context.date), "Hz"))
          LabeledContent("Edad de la última muestra aceptada",
                         value: measure(gps.lastAcceptedFix.map { context.date.timeIntervalSince($0) }, "s"))
          LabeledContent("Precisión horizontal", value: measure(gps.horizontalAccuracy, "m"))
          LabeledContent("Velocidad", value: measure(gps.speed.map { $0 * 3.6 }, "km/h"))
          LabeledContent("Avance en la ruta", value: measure(gps.routeProgress, "m"))
          LabeledContent("Distancia a la próxima maniobra", value: measure(presenter.navigation.meters.map(Double.init), "m"))
          LabeledContent("Actualizaciones de navegación", value: gps.stateUpdates.formatted())
          LabeledContent("Show enviados", value: show.sent.formatted())
          LabeledContent("Show aceptados", value: show.accepted.formatted())
          LabeledContent("Show rechazados", value: show.rejected.formatted())
          LabeledContent("Show sin respuesta a tiempo", value: show.timedOut.formatted())
          LabeledContent("Actualización pendiente", value: show.pending)
          LabeledContent("Último Show aceptado",
                         value: measure(show.lastAcceptedAt.map { context.date.timeIntervalSince($0) }, "s"))
          if let error = show.lastError { Text(error).font(.footnote) }
          DisclosureGroup("Trazas recientes") {
            ForEach(presenter.liveNavigation.trace.events.suffix(24).reversed()) { event in
              let ids = [event.fix.map { "GPS #\($0)" }, event.state.map { "Ruta #\($0)" },
                         event.show.map { "Show #\($0)" }].compactMap { $0 }
              Text("#\(event.id) · \(event.time.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3)))) · \(event.message) \(ids.joined(separator: " · "))")
                .font(.caption)
            }
          }
        }
      }
      if let preview = presenter.preview {
        VStack(alignment: .leading, spacing: 6) {
          Text("Vista previa · \(preview.layout.rawValue)").font(.footnote)
          ForEach(preview.lines) { line in
            Text(line.text).font(.system(.callout, design: .monospaced))
          }
        }
        .accessibilityElement(children: .combine)
      }

    }
  }

  private func measure(_ value: Double?, _ unit: String) -> String {
    guard let value else { return "No disponible" }
    return "\(value.formatted(.number.precision(.fractionLength(1)))) \(unit)"
  }
}

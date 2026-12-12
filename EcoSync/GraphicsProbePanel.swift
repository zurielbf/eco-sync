import SwiftUI

struct GraphicsProbePanel: View {
  @ObservedObject var probe: GraphicsProbe
  @State private var template = ProbeTemplate.graphicWithText
  @State private var parked = false

  var body: some View {
    Section {
      DisclosureGroup("Prueba aislada de gráficos en SYNC") {
        Text("Primero prueba una flecha blanca sobre fondo negro en un PNG de 185 × 185 px. EcoSync pausa el texto hasta que restaures la pantalla.")
          .font(.footnote)
        Toggle("El vehículo está estacionado", isOn: $parked)
        Text(probe.capabilitySummary).font(.footnote).foregroundStyle(.secondary)
        LabeledContent("Recuperación", value: probe.manualRecovery)
        LabeledContent("Estado", value: probe.status)
        LabeledContent("Vista en el Ford", value: probe.physicalObservation)
        if !probe.templates.isEmpty {
          Picker("Plantilla", selection: $template) {
            ForEach(ProbeTemplate.allCases) { option in
              Text(option.rawValue).tag(option).disabled(!probe.templates.contains(option))
            }
          }
          .disabled(probe.isBusy)
          Button("Aplicar plantilla y cargar flecha PNG") { probe.prepare(template) }
            .disabled(!parked || !probe.canRunParkedProbe || probe.isBusy || probe.trial.layoutIsUnknown || !probe.templates.contains(template))
        }
        if let layout = probe.layout {
          LabeledContent("Plantilla confirmada", value: layout.rawValue)
          if probe.trial.filename != nil {
            Button("Enviar flecha a SYNC") { probe.showTestArrow() }.disabled(!parked || probe.isBusy)
          }
        }
        if probe.hasObservation {
          HStack {
            Button("Sí se ve la flecha") { probe.observe(true) }
            Spacer()
            Button("No se ve la flecha") { probe.observe(false) }
          }
          .buttonStyle(.borderless)
        }
        if probe.holdsDisplay {
          Button("Restaurar solo texto") { probe.restore() }.disabled(probe.isBusy)
        }
      }
      .disabled(probe.visualOwnsDisplay)

      DisclosureGroup("Diseño visual en SYNC") {
        LabeledContent("Plantilla del diseño", value: probe.visualLayoutLabel)
        LabeledContent("Última carga PNG", value: probe.visualUploadStatus)
        if let latency = probe.visualUploadMS {
          LabeledContent("Tiempo de carga", value: "\(latency) ms")
        }
        Text(probe.visualReason).font(.footnote).foregroundStyle(.secondary)
        if probe.visualOwnsDisplay {
          if probe.visualTemplate != nil, probe.visualFrameAccepted {
            Button("Confirmar imagen visible en SYNC") { probe.confirmVisual() }
            Button("Imagen no visible: probar siguiente diseño") { probe.rejectVisual() }
          }
          Button("Restaurar solo texto") { probe.stopVisual() }.disabled(probe.isBusy)
        } else {
          Button("Probar mejor diseño visual disponible") { probe.startVisual() }
            .disabled(!parked || !probe.visualCanStart || probe.isBusy || probe.holdsDisplay)
        }
      }
    }
    .onChange(of: probe.templates) { _, options in
      if options.isEmpty { parked = false }
      if !options.contains(template), let first = options.first { template = first }
    }
  }
}

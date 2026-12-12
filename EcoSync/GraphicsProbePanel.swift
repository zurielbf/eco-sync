import SwiftUI

struct GraphicsProbePanel: View {
  @ObservedObject var probe: GraphicsProbe
  @State private var template = ProbeTemplate.graphicWithText
  @State private var icon = ProbeIcon.left
  @State private var includeText = false
  @State private var expanded = false

  var body: some View {
    Section {
      DisclosureGroup("Diseño visual en SYNC") {
        Text("Activa la prueba con el vehículo estacionado y EcoSync en la pantalla de SYNC. El diseño de texto se usa al iniciar.")
          .font(.footnote)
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
          Button("Restaurar solo texto") { probe.stopVisual() }
            .disabled(probe.isBusy)
        } else {
          Button("Probar mejor diseño visual disponible") { probe.startVisual() }
            .disabled(!probe.visualCanStart || probe.isBusy || probe.holdsDisplay)
        }
      }
      DisclosureGroup("Prueba gráfica de SYNC", isExpanded: $expanded) {
        Text("Haz la prueba con el vehículo estacionado y EcoSync abierto en SYNC.")
          .font(.footnote)
        LabeledContent("Estado", value: probe.status)
        Text(probe.capabilitySummary).font(.footnote).foregroundStyle(.secondary)
        if !probe.templates.isEmpty {
          Picker("Plantilla", selection: $template) {
            ForEach(ProbeTemplate.allCases) { option in
              Text(option.rawValue).tag(option)
                .disabled(!probe.templates.contains(option))
            }
          }
          .disabled(probe.isBusy)
          Button("Aplicar plantilla y precargar PNG") { probe.prepare(template) }
            .disabled(probe.isBusy || !probe.templates.contains(template))
        }
        if let layout = probe.layout {
          LabeledContent("Plantilla confirmada", value: layout.rawValue)
          LabeledContent("Iconos cargados", value: "\(probe.uploadedIcons.count)/\(ProbeIcon.allCases.count)")
          Picker("Icono", selection: $icon) {
            ForEach(ProbeIcon.allCases) { Text($0.rawValue).tag($0) }
          }
          if layout != .largeGraphic { Toggle("Incluir texto de conducción", isOn: $includeText) }
          Button("Mostrar icono") { probe.show(icon, withText: includeText) }
            .disabled(probe.isBusy || !probe.uploadedIcons.contains(icon))
          Button("Generar y mostrar PNG compuesto") { probe.showComposite() }
            .disabled(probe.isBusy)
        }
        if probe.hasObservation {
          HStack {
            Button("Se ve") { probe.observe(true) }
            Spacer()
            Button("No se ve") { probe.observe(false) }
          }
          .buttonStyle(.borderless)
        }
        if probe.holdsDisplay {
          Button("Restaurar pantalla de texto") { probe.restore() }
            .disabled(probe.isBusy)
        }
      }
      .disabled(probe.visualOwnsDisplay)
    }
    .onChange(of: probe.templates) { _, options in
      if !options.contains(template), let first = options.first { template = first }
    }
  }
}

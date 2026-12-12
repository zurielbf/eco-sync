import SwiftUI

struct GraphicsProbePanel: View {
  @ObservedObject var probe: GraphicsProbe
  @State private var template = ProbeTemplate.graphicWithText
  @State private var icon = ProbeIcon.left
  @State private var includeText = false
  @State private var expanded = false

  var body: some View {
    Section {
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
          LabeledContent("Iconos cargados", value: "\(probe.uploadedIcons.count)/5")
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
    }
    .onChange(of: probe.templates) { _, options in
      if !options.contains(template), let first = options.first { template = first }
    }
  }
}

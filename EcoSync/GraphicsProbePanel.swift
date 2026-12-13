import SwiftUI

struct GraphicsProbePanel: View {
  @ObservedObject var probe: GraphicsProbe
  @State private var template = ProbeTemplate.graphicWithText
  @State private var parked = false
  @State private var format = ProbeImageFormat.png
  @State private var glyph = ProbeGlyph.candidates[0]
  @State private var glyphField = 1
  @State private var visibleFields = 4

  var body: some View {
    Section {
      Toggle("El vehículo está estacionado", isOn: $parked)
      DisclosureGroup("Texto de registro en SYNC") {
        LabeledContent("Plantilla", value: probe.activeLayoutDescription)
        Button("Volver a registrar y restaurar texto") { probe.requestRegistrationText() }
          .disabled(!parked || !probe.canTestGlyphs || probe.holdsDisplay || probe.isBusy)
        Picker("Renglones visibles", selection: $visibleFields) {
          ForEach(0...4, id: \.self) { Text(String($0)).tag($0) }
        }
        Button("Registrar observación física") { probe.recordTextVisibility(visibleFields) }
          .disabled(!parked || !probe.canTestGlyphs || probe.holdsDisplay || probe.isBusy)
        LabeledContent("Resultado", value: probe.status)
      }
      DisclosureGroup("Prueba aislada de gráficos en SYNC") {
        Text("La flecha blanca y las cuatro marcas usan la resolución anunciada por la plantilla seleccionada. Confirma lo que ves en el Ford antes de restaurar el texto.")
          .font(.footnote)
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
          Picker("Formato", selection: $format) {
            ForEach(ProbeImageFormat.allCases) { Text($0.rawValue).tag($0) }
          }
          .disabled(probe.isBusy)
          Button("Aplicar plantilla y cargar imagen") { probe.prepare(template, format: format) }
            .disabled(!parked || !probe.canRunParkedProbe || probe.isBusy || probe.trial.layoutIsUnknown || !probe.templates.contains(template))
        }
        if let layout = probe.layout {
          LabeledContent("Plantilla confirmada", value: layout.rawValue)
          if probe.trial.filename != nil {
            Button("Enviar flecha a SYNC") { probe.showTestArrow() }.disabled(!parked || probe.isBusy)
          }
        }
        if probe.hasObservation {
          Button("Flecha y marcas visibles") { probe.observe(.complete) }.disabled(!parked)
          Button("Imagen parcial") { probe.observe(.partial) }.disabled(!parked)
          Button("Imagen no visible") { probe.observe(.absent) }.disabled(!parked)
        }
        if probe.holdsDisplay {
          Button("Restaurar solo texto") { probe.restore() }.disabled(probe.isBusy)
        }
      }
      .disabled(probe.visualOwnsDisplay || probe.isGlyphProbeActive)

      DisclosureGroup("Prueba aislada de símbolos") {
        Text("Prueba un símbolo por vez en el campo elegido. Confirma la visibilidad en el Ford. Usa mainField1 para flechas y mainField3 para notas musicales.")
          .font(.footnote)
        if !probe.glyphFields.isEmpty {
          Picker("Campo", selection: $glyphField) {
            ForEach(probe.glyphFields, id: \.self) { field in Text("mainField\(field)").tag(field) }
          }
          .disabled(probe.isBusy || probe.glyphObservation != nil)
        }
        Picker("Símbolo", selection: $glyph) {
          ForEach(ProbeGlyph.candidates) { item in
            Text("\(item.text) · \(item.codepoints)").tag(item)
          }
        }
        .disabled(probe.isBusy || probe.glyphObservation != nil)
        Button("Enviar símbolo a SYNC") { probe.testGlyph(glyph, field: glyphField) }
          .disabled(!parked || !probe.canTestGlyphs || probe.isBusy || probe.glyphObservation != nil
                    || probe.visualOwnsDisplay || probe.layout != nil)
        Button("Probar espacios y alineación") { probe.testTextAlignment() }
          .disabled(!parked || !probe.canTestAlignment || probe.isBusy || probe.glyphObservation != nil
                    || probe.visualOwnsDisplay || probe.layout != nil)
        if let observation = probe.glyphObservation {
          Text(observation.instruction)
          Button("Visible y correcto") { probe.observeGlyph(rendered: true) }.disabled(!parked)
          Button("Ausente, parcial o distinto") { probe.observeGlyph(rendered: false) }.disabled(!parked)
        }
        if probe.isGlyphProbeActive {
          Button("Terminar prueba y restaurar texto") { probe.finishGlyphProbe() }.disabled(probe.isBusy)
        }
        if probe.canUseGlyphFallback {
          LabeledContent("Símbolos verificados y guardados", value: probe.verifiedGlyphs.sorted().joined(separator: " "))
          Toggle("Usar los símbolos confirmados si prefieres texto", isOn: Binding(
            get: { probe.glyphFallbackEnabled }, set: probe.setGlyphFallback
          ))
          .disabled(!parked)
        }
        LabeledContent("Resultado", value: probe.status)
      }

      if probe.allowsExperimentalVisualMode {
        DisclosureGroup("Diseño visual en el emulador") {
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
    }
    .onChange(of: probe.glyphFields, initial: true) { _, fields in
      if !fields.contains(glyphField), let first = fields.first { glyphField = first }
    }
    .onChange(of: probe.templates) { _, options in
      if options.isEmpty { parked = false }
      if !options.contains(template), let first = options.first { template = first }
    }
  }
}

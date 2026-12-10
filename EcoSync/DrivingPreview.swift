import SwiftUI

struct DrivingPreview: View {
  @ObservedObject var presenter: DrivingScreenPresenter

  var body: some View {
    Section("Conducción simulada") {
      LabeledContent("Ruta", value: presenter.navigation.status.rawValue)
      if let maneuver = presenter.navigation.maneuver {
        LabeledContent(maneuver.rawValue, value: presenter.navigation.distance ?? "Sin distancia")
      }
      if let street = presenter.navigation.street {
        LabeledContent("Próxima calle", value: street)
      }
      if let update = presenter.navigation.updatedAt {
        LabeledContent("Última actualización") { Text(update, format: .dateTime.hour().minute().second()) }
      }
      HStack {
        if presenter.navigation.status == .running {
          Button("Pausar ruta", action: presenter.pause)
        } else {
          Button("Iniciar ruta", action: presenter.start)
        }
        Spacer()
        Button("Reiniciar ruta", action: presenter.reset)
      }
      .buttonStyle(.borderless)

      LabeledContent("Pista de prueba", value: presenter.media.title ?? "Sin pista")
      LabeledContent("Artista", value: presenter.media.artist ?? "Sin artista")
      LabeledContent("Estado simulado", value: presenter.media.playback?.rawValue ?? "Sin estado")
      HStack {
        Button("Anterior", action: presenter.previousTrack)
        Spacer()
        Button(presenter.media.playback == .playing ? "Pausar" : "Reproducir", action: presenter.togglePlayback)
        Spacer()
        Button("Siguiente", action: presenter.nextTrack)
      }
      .buttonStyle(.borderless)

      LabeledContent("Salida a SYNC", value: presenter.outputStatus)
      if let preview = presenter.preview {
        VStack(alignment: .leading, spacing: 6) {
          Text("Vista previa · \(preview.layout.rawValue)").font(.footnote)
          ForEach(preview.lines) { line in
            Text(line.text).font(.system(.callout, design: .monospaced))
          }
        }
        .accessibilityElement(children: .combine)
      }
      Text("Ruta y música de demostración. Haz la prueba con el vehículo estacionado.")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
  }
}

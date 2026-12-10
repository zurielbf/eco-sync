import SwiftUI

struct DrivingPreview: View {
  @ObservedObject var presenter: DrivingScreenPresenter
  let mediaSourceLocked: Bool
  @State private var requesting = false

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

      Picker("Datos de medios", selection: Binding(
        get: { presenter.mediaSource }, set: presenter.selectMedia
      )) {
        ForEach(DrivingMediaSource.allCases) { Text($0.rawValue).tag($0) }
      }
      .disabled(mediaSourceLocked || requesting)
      if presenter.mediaSource == .appleMusic {
        LabeledContent("Acceso a Música", value: presenter.musicAccess.rawValue)
        if presenter.musicAccess == .notDetermined {
          Button("Autorizar Apple Music") {
            requesting = true
            Task {
              await presenter.requestMusicAccess()
              requesting = false
            }
          }
          .disabled(requesting)
        }
        if let message = presenter.musicMessage { Text(message).font(.footnote) }
        Text("La pista y los controles corresponden a Música. La ruta de audio se informa por separado.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      LabeledContent("Pista", value: presenter.media.title ?? "Sin pista")
      LabeledContent("Artista", value: presenter.media.artist ?? "Sin artista")
      LabeledContent("Estado de reproducción", value: presenter.media.playback?.rawValue ?? "Sin estado")
      HStack {
        Button("Anterior", action: presenter.previousTrack)
        Spacer()
        Button(presenter.media.playback == .playing ? "Pausar" : "Reproducir", action: presenter.togglePlayback)
        Spacer()
        Button("Siguiente", action: presenter.nextTrack)
      }
      .buttonStyle(.borderless)

      .disabled(presenter.mediaSource == .appleMusic
        && (!presenter.hasAuthorizedMusic || presenter.media.title == nil))

      Stepper(value: Binding(get: { presenter.lineLimit }, set: presenter.setLineLimit), in: 16...30) {
        Text("Máximo por renglón: \(presenter.lineLimit)")
      }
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
      Text("La ruta es simulada. Haz la prueba con el vehículo estacionado.")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
  }
}

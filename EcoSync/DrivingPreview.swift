import SwiftUI

struct DrivingPreview: View {
  @ObservedObject var presenter: DrivingScreenPresenter
  let mediaSourceLocked: Bool
  @State private var requesting = false

  var body: some View {
    Section("Navegación y medios") {
      Picker("Navegación", selection: Binding(get: { presenter.navigationSource }, set: presenter.selectNavigation)) {
        ForEach(DrivingNavigationSource.allCases) { Text($0.rawValue).tag($0) }
      }
      .disabled(presenter.navigationSource == .live && presenter.liveNavigation.isNavigating)
      LabeledContent("Ruta", value: presenter.navigation.statusText)
      if let maneuver = presenter.navigation.maneuver {
        LabeledContent(maneuver.rawValue, value: presenter.navigation.distance ?? "Sin distancia")
      } else if let distance = presenter.navigation.distance {
        LabeledContent("Próxima maniobra", value: distance)
      }
      if let street = presenter.navigation.street {
        LabeledContent("Próxima calle", value: street)
      }
      if let update = presenter.navigation.updatedAt {
        LabeledContent("Última actualización") { Text(update, format: .dateTime.hour().minute().second()) }
      }
      if presenter.navigationSource == .live {
        NavigationSetupView(provider: presenter.liveNavigation, onDestination: presenter.planDestination)
      } else {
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
      }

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
      Text(presenter.navigationSource == .demo
        ? "La ruta es simulada. Haz la prueba con el vehículo estacionado."
        : "Configura la ruta con el vehículo estacionado.")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
  }

  private func measure(_ value: Double?, _ unit: String) -> String {
    guard let value else { return "No disponible" }
    return "\(value.formatted(.number.precision(.fractionLength(1)))) \(unit)"
  }
}

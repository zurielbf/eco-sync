import SwiftUI

struct DiagnosticsView: View {
  @ObservedObject var connection: ConnectionService
  @ObservedObject var discovery: AccessoryDiscoveryService
  @ObservedObject var log: PersistentLog

  var body: some View {
    Form {
      accessorySection
        Section("Diagnóstico") {
          LabeledContent("Modo de la prueba", value: connection.mode?.rawValue ?? "Sin sesión")
          LabeledContent("Estado", value: connection.state.rawValue)
          LabeledContent("Transporte", value: connection.mode?.transport ?? "Sin sesión")
          LabeledContent("Registro SDL", value: connection.registration.rawValue)
          LabeledContent("Perfil SDL", value: connection.registrationProfile.rawValue)
          if connection.registrationProfile == .media {
            LabeledContent("Etapa MEDIA", value: connection.mediaStage.rawValue)
          }
          LabeledContent("Ruta de audio iOS", value: connection.iosAudioRoute)
          LabeledContent("Último error", value: connection.lastError ?? "Ninguno")
        }
        Section("Capacidades del sistema") {
          if connection.capabilities.isEmpty {
            Text("Sin datos anunciados.").foregroundStyle(.secondary)
          }
          ForEach(connection.capabilities) { field in
            LabeledContent(field.id, value: field.value)
          }
        }
        GPSDiagnosticView(provider: connection.driving.liveNavigation)
        DrivingPreview(presenter: connection.driving)
        GraphicsDiagnosticSummary(probe: connection.graphicsProbe)
        MusicDiagnosticSummary(music: connection.driving.appleMusic)
        logSummary
        Section("Eventos recientes") {
          if connection.events.isEmpty {
            Text("Sin eventos.").foregroundStyle(.secondary)
          }
          ForEach(connection.events.reversed()) { event in
            VStack(alignment: .leading, spacing: 4) {
              Text(event.timestamp, format: .dateTime.day().month().hour().minute().second())
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
              Text(event.message).font(.callout)
            }
            .textSelection(.enabled)
          }
        }
      }

    .navigationTitle("Diagnóstico")
  }

  private var logSummary: some View {
    Section("Bitácora local") {
      LabeledContent("Compilación", value: EcoDesign.build)
      LabeledContent("Archivo actual", value: log.status.fileName ?? "Sin archivo activo")
      LabeledContent("Estado", value: log.status.failure ?? (log.status.fileName == nil ? "En espera" : "Guardando"))
      NavigationLink("Administrar bitácoras") { LogManagementView(log: log) }
    }
  }
  private var accessorySection: some View {
    Section {
      LabeledContent("Accesorios visibles", value: "\(discovery.accessories.count)")
      Button("Actualizar accesorios") { discovery.refresh() }
      LabeledContent("Última búsqueda") {
        if let date = discovery.lastDiscovery {
          Text(date, format: .dateTime.day().month().hour().minute().second())
        } else {
          Text("No disponible")
        }
      }

      if discovery.accessories.isEmpty {
        Text(discovery.lastDiscovery == nil
          ? "Búsqueda pendiente."
          : "No se detectaron accesorios mediante ExternalAccessory. SYNC aún podría admitir AppLink.")
      }
      ForEach(Array(discovery.accessories.enumerated()), id: \.offset) { _, accessory in
        accessoryDetails(accessory)
      }
    } header: {
      Text("Accesorios detectados")
    } footer: {
      Text("La lista muestra únicamente los accesorios que iOS expone a EcoSync mediante ExternalAccessory. Una coincidencia de protocolo por sí sola no confirma acceso a iAP ni autorización de AppLink.")
    }
  }

  private func accessoryDetails(_ accessory: AccessorySnapshot) -> some View {
    let matches = discovery.matchingProtocols(for: accessory)
    return DisclosureGroup {
      LabeledContent("Nombre", value: displayValue(accessory.name))
      LabeledContent("Fabricante", value: displayValue(accessory.manufacturer))
      LabeledContent("Número de modelo", value: displayValue(accessory.modelNumber))
      LabeledContent("Versión de firmware", value: displayValue(accessory.firmwareRevision))
      LabeledContent("Versión de hardware", value: displayValue(accessory.hardwareRevision))
      LabeledContent("Estado de conexión", value: accessory.isConnected ? "Conectado" : "Desconectado")
      VStack(alignment: .leading, spacing: 4) {
        Text("Protocolos anunciados")
        Text(displayValue(accessory.protocolStrings.joined(separator: "\n")))
          .font(.footnote.monospaced())
          .foregroundStyle(.secondary)
          .textSelection(.enabled)
      }
      if !matches.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          Text("Protocolos coincidentes")
          Text(matches.joined(separator: "\n"))
            .font(.footnote.monospaced())
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }
      }
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        Text(displayValue(accessory.name))
        Text(matches.isEmpty
          ? "Accesorio visible sin protocolos coincidentes"
          : "Protocolo declarado compatible encontrado")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
    }
  }

  private func displayValue(_ value: String) -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "No disponible" : trimmed
  }
}

private struct MusicDiagnosticSummary: View {
  @ObservedObject var music: AppleMusicNowPlaying

  var body: some View {
    Section("Apple Music") {
      LabeledContent("Permiso", value: music.access.rawValue)
      LabeledContent("Reproducción", value: music.state.playback?.rawValue ?? "Sin reproducción")
      LabeledContent("Avance disponible", value: music.state.canSeek ? "Sí" : "No")
      if let message = music.message { Text(message) }
    }
  }
}

private struct GraphicsDiagnosticSummary: View {
  @ObservedObject var probe: GraphicsProbe

  var body: some View {
    Section("Gráficos") {
      LabeledContent("Estado", value: probe.status)
      LabeledContent("Capacidades", value: probe.capabilitySummary)
    }
  }
}

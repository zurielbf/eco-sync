import SwiftUI

struct DiagnosticsView: View {
  @Environment(\.scenePhase) private var scenePhase
  @ObservedObject var connection: ConnectionService
  @ObservedObject var discovery: AccessoryDiscoveryService
  @State private var mode = ConnectionMode.emulator
  @State private var profile = SDLRegistrationProfile.standard
  @State private var host = "127.0.0.1"
  @State private var port = "12345"
  @State private var appID = ConnectionConfiguration.developmentAppID

  var body: some View {
    NavigationStack {
      Form {
        accessorySection

        Section("Prueba de conexión") {
          Picker("Modo", selection: $mode) {
            ForEach(ConnectionMode.allCases) { Text($0.rawValue).tag($0) }
          }
          .pickerStyle(.segmented)
          .disabled(connection.isActive || connection.isClosing)

          switch mode {
          case .emulator:
            TextField("Host o dirección IP", text: $host)
              .keyboardType(.URL)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .disabled(connection.isActive || connection.isClosing)
            TextField("Puerto TCP", text: $port)
              .keyboardType(.numberPad)
              .disabled(connection.isActive || connection.isClosing)
          case .vehicle:
            Picker("Registro en SYNC", selection: $profile) {
              ForEach(SDLRegistrationProfile.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(connection.isActive || connection.isClosing)
            if profile == .media {
              Text("Selecciona y autoriza Apple Music en Navegación y medios. Para cambiar el registro, desconecta y vuelve a conectar.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            TextField("ID de aplicación SDL", text: $appID)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .disabled(connection.isActive || connection.isClosing)
            Text("\(ConnectionConfiguration.developmentAppID) es un identificador de desarrollo no oficial. Los requisitos de autorización de Ford y iOS siguen aplicando.")
              .font(.footnote)
              .foregroundStyle(.secondary)
            Text("Prueba con el vehículo estacionado y EcoSync abierto en el iPhone.")
              .font(.footnote)
              .foregroundStyle(.secondary)
          }

          if connection.isActive {
            Button("Desconectar", role: .destructive) { connection.disconnect() }
          } else {
            Button(connection.isClosing ? "Cerrando sesión…" : "Conectar") {
              connection.connect(mode: mode, host: host, port: port, appID: appID, profile: profile)
            }
            .disabled(connection.isClosing)
          }
        }

        DrivingPreview(
          presenter: connection.driving,
          mediaSourceLocked: (connection.isActive || connection.isClosing) && connection.registrationProfile == .media
        )

        GraphicsProbePanel(probe: connection.graphicsProbe)

        Section("Diagnóstico") {
          LabeledContent("Modo de la prueba", value: connection.mode?.rawValue ?? mode.rawValue)
          LabeledContent("Estado", value: connection.state.rawValue)
          LabeledContent("Transporte", value: (connection.mode ?? mode).transport)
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
        Section("Eventos") {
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
      .navigationTitle("EcoSync")
      .onChange(of: scenePhase, initial: true) { _, phase in
        if phase != .inactive { connection.driving.setForeground(phase == .active) }
        if phase == .active {
          discovery.activate(onEvent: connection.recordAccessoryEvent)
          connection.observeAudioRoute()
        }
      }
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

import SwiftUI

struct DiagnosticsView: View {
  @ObservedObject var connection: ConnectionService
  @State private var mode = ConnectionMode.emulator
  @State private var host = "127.0.0.1"
  @State private var port = "12345"
  @State private var appID = ""

  var body: some View {
    NavigationStack {
      Form {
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
            TextField("ID de aplicación SDL", text: $appID)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .disabled(connection.isActive || connection.isClosing)
            Text("Prueba con el vehículo estacionado y EcoSync abierto en el iPhone.")
              .font(.footnote)
              .foregroundStyle(.secondary)
          }

          if connection.isActive {
            Button("Desconectar", role: .destructive) { connection.disconnect() }
          } else {
            Button(connection.isClosing ? "Cerrando sesión…" : "Conectar") {
              connection.connect(mode: mode, host: host, port: port, appID: appID)
            }
            .disabled(connection.isClosing)
          }
        }

        Section("Diagnóstico") {
          LabeledContent("Modo de la prueba", value: connection.mode?.rawValue ?? mode.rawValue)
          LabeledContent("Estado", value: connection.state.rawValue)
          LabeledContent("Transporte", value: (connection.mode ?? mode).transport)
          LabeledContent("Registro SDL", value: connection.registration.rawValue)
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
    }
  }
}

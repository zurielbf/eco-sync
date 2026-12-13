import SwiftUI
import UIKit

struct LogPresentation: Identifiable {
  let id = UUID()
  let urls: [URL]
  var exportToFolder = false
}

struct ActivityShare: UIViewControllerRepresentable {
  let urls: [URL]

  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: urls, applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct LogFolderPicker: UIViewControllerRepresentable {
  let urls: [URL]

  func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
    UIDocumentPickerViewController(forExporting: urls, asCopy: true)
  }
  func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

struct LogManagementView: View {
  @Environment(\.scenePhase) private var scenePhase
  @ObservedObject var log: PersistentLog
  @AppStorage(PersistentLog.retentionKey) private var limit = PersistentLog.defaultRetention
  @State private var files: [LogFile] = []
  @State private var selected: Set<URL> = []
  @State private var selecting = false
  @State private var share: LogPresentation?
  @State private var busy = false
  @State private var deleteAll = false
  @State private var deleteFile: LogFile?
  @State private var failed = false

  var body: some View {
    List {
      Section("Almacenamiento") {
        LabeledContent("Espacio usado", value: size(files.reduce(0) { $0 + $1.size }))
        Picker("Límite de bitácoras", selection: $limit) {
          ForEach(PersistentLog.retentionOptions, id: \.self) { Text("\($0) MiB").tag($0) }
        }
        .onChange(of: limit) { _, value in
          run { try await log.setRetention(value); try await reload() }
        }
        Text("Al llegar al límite se eliminan primero los archivos más antiguos. Puedes conservar una copia en Archivos.")
          .font(.footnote).foregroundStyle(.secondary)
        if let failure = log.status.failure { Text(failure).foregroundStyle(.secondary) }
      }
      Section("Archivos de sesión") {
        if files.isEmpty { Text("Todavía no hay bitácoras.").foregroundStyle(.secondary) }
        ForEach(files) { file in
          if selecting {
            Button {
              if !selected.insert(file.id).inserted { selected.remove(file.id) }
            } label: {
              HStack {
                Image(systemName: selected.contains(file.id) ? "checkmark.circle.fill" : "circle")
                  .accessibilityHidden(true)
                details(file)
              }
            }
            .accessibilityAddTraits(selected.contains(file.id) ? [.isSelected] : [])
          } else {
            NavigationLink { LogInspector(log: log, file: file) } label: { details(file) }
              .swipeActions {
                Button("Eliminar", role: .destructive) { deleteFile = file }
              }
          }
        }
      }
      Section("Compartir y exportar") {
        Button("Compartir la última bitácora", systemImage: "square.and.arrow.up") {
          if let file = files.first { prepare([file]) }
        }
        .disabled(files.isEmpty)
        if selecting {
          Button("Compartir selección", systemImage: "square.and.arrow.up") {
            prepare(files.filter { selected.contains($0.id) })
          }
          .disabled(selected.isEmpty)
        }
        Button("Exportar todas como ZIP", systemImage: "archivebox") { prepare(nil, archive: true, folder: true) }
          .disabled(files.isEmpty)
        Button("Eliminar todas las bitácoras", role: .destructive) { deleteAll = true }
          .disabled(files.isEmpty)
      }
      .disabled(busy)
    }
    .navigationTitle("Bitácoras")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      Button(selecting ? "Listo" : "Seleccionar") {
        selecting.toggle()
        selected.removeAll()
      }
      .disabled(files.isEmpty)
    }
    .task { do { try await reload() } catch { failed = true } }
    .refreshable { do { try await reload() } catch { failed = true } }
    .onChange(of: log.status.fileName) { _, _ in run { try await reload() } }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { run { try await reload() } }
    }
    .sheet(item: $share) {
      if $0.exportToFolder { LogFolderPicker(urls: $0.urls) }
      else { ActivityShare(urls: $0.urls) }
    }
    .confirmationDialog("¿Eliminar todas las bitácoras?", isPresented: $deleteAll, titleVisibility: .visible) {
      Button("Eliminar todas", role: .destructive) { run { try await log.deleteAll(); try await reload() } }
      Button("Cancelar", role: .cancel) {}
    }
    .confirmationDialog("¿Eliminar esta bitácora?", isPresented: Binding(
      get: { deleteFile != nil }, set: { if !$0 { deleteFile = nil } }
    ), titleVisibility: .visible, presenting: deleteFile) { file in
      Button("Eliminar", role: .destructive) { run { try await log.delete(file); try await reload() } }
      Button("Cancelar", role: .cancel) {}
    }
    .alert("No se pudo completar la operación de bitácoras", isPresented: $failed) {
      Button("Aceptar", role: .cancel) {}
    }
  }

  private func details(_ file: LogFile) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(file.name).font(.callout.monospaced()).foregroundStyle(.primary)
      Text("\(file.created.formatted(.dateTime.day().month().year().hour().minute())) · \(size(file.size))")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  private func reload() async throws {
    files = try await log.list()
    selected.formIntersection(files.map(\.id))
  }

  private func size(_ bytes: Int) -> String {
    Int64(bytes).formatted(.byteCount(style: .file))
  }

  private func prepare(_ entries: [LogFile]?, archive: Bool = false, folder: Bool = false) {
    run {
      let urls = try await log.export(entries, archive: archive)
      if !urls.isEmpty { share = .init(urls: urls, exportToFolder: folder) }
    }
  }

  private func run(_ operation: @MainActor @escaping () async throws -> Void) {
    Task {
      busy = true
      defer { busy = false }
      do { try await operation() } catch { failed = true }
    }
  }
}

private struct LogInspector: View {
  let log: PersistentLog
  let file: LogFile
  @State private var entries: [LogEntry] = []
  @State private var severity: LogSeverity?
  @State private var component: LogComponent?
  @State private var query = ""
  @State private var loadFailed = false

  var body: some View {
    List {
      Section {
        Picker("Severidad", selection: $severity) {
          Text("Todas").tag(nil as LogSeverity?)
          ForEach(LogSeverity.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
        Picker("Componente", selection: $component) {
          Text("Todos").tag(nil as LogComponent?)
          ForEach(LogComponent.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
      }
      if loadFailed {
        Text("No se pudo leer la bitácora.").foregroundStyle(.secondary)
      } else if filtered.isEmpty {
        Text("Sin eventos que mostrar.").foregroundStyle(.secondary)
      } else {
        ForEach(filtered) { entry in
          VStack(alignment: .leading, spacing: 5) {
            Text("#\(entry.sequence) · \(entry.severity.rawValue) · \(entry.component.rawValue)")
              .font(.caption.weight(.semibold))
            Text(entry.timestamp, format: .dateTime.day().month().hour().minute().second())
              .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Text(entry.message).font(.callout)
            if !entry.context.isEmpty {
              Text(metrics(entry)).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
          }
          .textSelection(.enabled)
        }
      }
    }
    .navigationTitle("Eventos de la sesión")
    .navigationBarTitleDisplayMode(.inline)
    .searchable(text: $query, prompt: "Buscar eventos")
    .task { await reload() }
    .refreshable { await reload() }
  }

  private var filtered: [LogEntry] {
    entries.reversed().filter { entry in
      (severity == nil || severity == entry.severity) &&
      (component == nil || component == entry.component) &&
      (query.isEmpty || [entry.message, entry.component.rawValue, entry.severity.rawValue,
                        entry.sequence.formatted(.number.grouping(.never)), metrics(entry)]
        .contains { $0.localizedStandardContains(query) })
    }
  }

  private func metrics(_ entry: LogEntry) -> String {
    entry.context.keys.sorted().map { key in
      "\(key)=\(entry.context[key, default: 0].formatted(.number.precision(.fractionLength(0...2))))"
    }.joined(separator: " · ")
  }

  private func reload() async {
    do {
      entries = try await log.entries(in: file)
      loadFailed = false
    } catch {
      loadFailed = true
    }
  }
}

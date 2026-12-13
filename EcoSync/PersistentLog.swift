import Combine
import Foundation
import zlib

enum LogSeverity: String, CaseIterable, Codable, Sendable {
  case debug = "Detalle"
  case info = "Información"
  case warning = "Advertencia"
  case error = "Error"
}

enum LogComponent: String, CaseIterable, Codable, Sendable {
  case lifecycle = "Aplicación"
  case accessory = "Accesorios"
  case connection = "Conexión"
  case sdl = "SDL"
  case sdk = "Biblioteca SDL"
  case graphics = "Gráficos"
  case media = "MEDIA"
  case music = "Música"
  case gps = "GPS"
  case navigation = "Navegación"
  case display = "Pantalla SYNC"
}

struct LogEntry: Codable, Identifiable, Sendable {
  var id: UInt64 { sequence }
  let timestamp: Date
  let sequence: UInt64
  let severity: LogSeverity
  let component: LogComponent
  let sessionID: UUID
  let message: String
  let context: [String: Double]
}

struct LogFile: Identifiable, Sendable {
  var id: URL { url }
  let url: URL
  let created: Date
  let size: Int
  var name: String { url.lastPathComponent }
}

struct LogStatus: Equatable, Sendable {
  var fileName: String?
  var failure: String?
}

final class PersistentLog: ObservableObject, @unchecked Sendable {
  static let shared = PersistentLog(
    directory: URL.documentsDirectory.appending(path: "Logs", directoryHint: .isDirectory),
    preferences: .standard
  )
  static let retentionOptions = [32, 64, 128, 256]
  static let retentionKey = "logStorageLimitMiB"
  static let defaultRetention = 128

  @Published private(set) var status = LogStatus()
  private let queue = DispatchQueue(label: "EcoSync.bitacora", qos: .utility)
  private let directory: URL
  private let rotationBytes: Int
  private let preferences: UserDefaults?
  private let session = UUID()
  private let started = Date()
  private let files = FileManager.default
  private var sequence: UInt64 = 0
  private var part = 0
  private var bytes = 0
  private var retention: Int
  private var activeURL: URL?
  private var handle: FileHandle?
  private var retryAfter = Date.distantPast
  private var lost = 0

  init(directory: URL, rotationBytes: Int = 2 * 1_024 * 1_024, preferences: UserDefaults? = nil) {
    self.directory = directory
    self.rotationBytes = max(1, rotationBytes)
    self.preferences = preferences
    let saved = preferences?.integer(forKey: Self.retentionKey) ?? 0
    retention = Self.retentionOptions.contains(saved) ? saved : Self.defaultRetention
  }

  func record(_ component: LogComponent, _ message: String, severity: LogSeverity = .info,
              at time: Date = Date(), context: [String: Double] = [:]) {
    queue.async {
      self.sequence += 1
      let entry = LogEntry(timestamp: time, sequence: self.sequence, severity: severity,
                           component: component, sessionID: self.session,
                           message: Self.redact(message), context: context.filter { $0.value.isFinite })
      guard Date() >= self.retryAfter else { self.lost += 1; return }
      do {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .formatted(Self.timestampFormatter())
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(entry)
        data.append(0x0A)
        if self.handle == nil || self.bytes + data.count > self.rotationBytes || !self.activeFileExists {
          try self.close()
          try self.openPart()
        }
        guard let handle = self.handle else { throw CocoaError(.fileWriteUnknown) }
        try handle.write(contentsOf: data)
        self.bytes += data.count
        if severity == .error { try handle.synchronize() }
      } catch {
        self.lost += 1
        self.reportWriteFailure()
      }
    }
  }

  func flush() async {
    await withCheckedContinuation { continuation in
      queue.async {
        do { try self.handle?.synchronize() } catch { self.reportWriteFailure() }
        continuation.resume()
      }
    }
  }

  func list() async throws -> [LogFile] { try await perform { try self.listOnQueue() } }

  func entries(in file: LogFile) async throws -> [LogEntry] {
    try await perform {
      let data = try Data(contentsOf: file.url)
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .formatted(Self.timestampFormatter())
      return data.split(separator: 0x0A).compactMap { try? decoder.decode(LogEntry.self, from: Data($0)) }
    }
  }

  func setRetention(_ limit: Int) async throws {
    guard Self.retentionOptions.contains(limit) else { return }
    try await perform {
      self.retention = limit
      self.preferences?.set(limit, forKey: Self.retentionKey)
      try self.prune()
    }
  }

  func delete(_ file: LogFile) async throws {
    try await perform { try self.remove(file.url) }
  }

  func deleteAll() async throws {
    try await perform {
      for file in try self.listOnQueue() { try self.remove(file.url) }
    }
  }

  /// Creates a stable copy in Caches for sharing while the active log may keep changing.
  func export(_ selection: [LogFile]? = nil, archive: Bool = false) async throws -> [URL] {
    try await perform {
      try self.handle?.synchronize()
      let selected = try selection ?? self.listOnQueue()
      guard !selected.isEmpty else { return [] }
      let root = URL.cachesDirectory.appending(path: "Exportaciones", directoryHint: .isDirectory)
      try self.files.createDirectory(at: root, withIntermediateDirectories: true)
      let cutoff = Date().addingTimeInterval(-86_400)
      for item in try self.files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey]) {
        if let created = try? item.resourceValues(forKeys: [.creationDateKey]).creationDate, created < cutoff {
          try self.files.removeItem(at: item)
        }
      }
      let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
      try self.files.createDirectory(at: folder, withIntermediateDirectories: true)
      do {
        if archive {
          let url = folder.appending(path: "EcoSync-Logs.zip")
          try LogArchive.write(selected, to: url)
          return [url]
        }
        return try selected.map { file in
          let copy = folder.appending(path: file.name)
          try self.files.copyItem(at: file.url, to: copy)
          return copy
        }
      } catch {
        try? self.files.removeItem(at: folder)
        throw error
      }
    }
  }

  private func perform<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { continuation.resume(with: Result(catching: operation)) }
    }
  }

  private var activeFileExists: Bool {
    activeURL.map { files.fileExists(atPath: $0.path) } ?? false
  }

  private func openPart() throws {
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    var privateFolder = directory
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try privateFolder.setResourceValues(values)
    let stamp = Self.timestampFormatter().string(from: started).replacingOccurrences(of: ":", with: "-")
    part += 1
    let suffix = part == 1 ? "" : "-p\(part)"
    let name = "\(stamp)-\(session.uuidString.prefix(8))\(suffix).log"
    let url = directory.appending(path: name)
    try Data().write(to: url, options: [.withoutOverwriting, .completeFileProtectionUntilFirstUserAuthentication])
    handle = try FileHandle(forWritingTo: url)
    activeURL = url
    bytes = 0
    let limit = retention * 1_024 * 1_024
    do {
      try prune(reserving: min(rotationBytes, limit))
      publish(failure: lost > 0 ? "Se omitieron \(lost) eventos por un error de almacenamiento." : nil)
    } catch {
      publish(failure: "Se escribe la bitácora, pero no se pudo aplicar el límite de almacenamiento.")
    }
  }

  private func close() throws {
    let previous = handle
    handle = nil
    activeURL = nil
    if let previous {
      defer { try? previous.close() }
      try previous.synchronize()
    }
  }

  private func reportWriteFailure() {
    try? close()
    retryAfter = Date().addingTimeInterval(2)
    publish(failure: "No se pudo escribir la bitácora (\(lost) eventos omitidos).")
  }

  private func publish(failure: String? = nil) {
    let snapshot = LogStatus(fileName: activeURL?.lastPathComponent, failure: failure)
    DispatchQueue.main.async { if self.status != snapshot { self.status = snapshot } }
  }

  private func listOnQueue() throws -> [LogFile] {
    guard files.fileExists(atPath: directory.path) else { return [] }
    let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
    return try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
      .filter { $0.pathExtension == "log" }
      .compactMap { url in
        let data = try url.resourceValues(forKeys: keys)
        guard data.isRegularFile == true, data.isSymbolicLink != true else { return nil }
        return LogFile(url: url, created: data.creationDate ?? .distantPast, size: data.fileSize ?? 0)
      }
      .sorted { $0.created == $1.created ? $0.name > $1.name : $0.created > $1.created }
  }

  private func remove(_ url: URL) throws {
    if url == activeURL {
      try close()
      publish(failure: lost > 0 ? "Se omitieron \(lost) eventos por un error de almacenamiento." : nil)
    }
    try files.removeItem(at: url)
  }

  private func prune(reserving: Int = 0) throws {
    let listed = try listOnQueue()
    var total = listed.reduce(0) { $0 + $1.size } + reserving
    for file in listed.reversed() where file.url != activeURL && total > retention * 1_024 * 1_024 {
      try files.removeItem(at: file.url)
      total -= file.size
    }
  }

  private static func timestampFormatter() -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
    return formatter
  }

  // Defense in depth. Producers pass controlled text and numeric diagnostics only.
  private static let sensitivePatterns = [
    #"(?i)\b(?:authorization|bearer|token|password|contraseña|secret|api[_ -]?key|credential|vin|serial(?:number)?|udid|device[_ -]?id|accessory[_ -]?id|hardware[_ -]?id|latitude|longitude|latitud|longitud)\b.*"#,
    #"(?i)\b[A-HJ-NPR-Z0-9]{17}\b"#,
    #"(?i)\b(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}\b"#,
    #"(?i)\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b|\b[0-9a-f]{8}-[0-9a-f]{16}\b"#,
    #"[-+]?\d{1,3}\.\d{3,}\s*[,;/ ]\s*[-+]?\d{1,3}\.\d{3,}"#,
    #"(?i)https?://\S+|\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#
  ].compactMap { try? NSRegularExpression(pattern: $0) }

  static func redact(_ message: String) -> String {
    var text = String(message.prefix(2_048)).split(whereSeparator: \.isNewline).joined(separator: " ")
    for pattern in sensitivePatterns {
      text = pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                              withTemplate: "[redactado]")
    }
    return text
  }
}

/// ZIP32 with stored entries. Log rotation and retention keep archives below the format limits.
private enum LogArchive {
  static func write(_ files: [LogFile], to url: URL) throws {
    try Data().write(to: url, options: .withoutOverwriting)
    let output = try FileHandle(forWritingTo: url)
    defer { try? output.close() }
    var central = Data()
    var offset: UInt32 = 0
    for file in files {
      let contents = try Data(contentsOf: file.url)
      let name = Data(file.name.utf8)
      guard let size = UInt32(exactly: contents.count), let nameSize = UInt16(exactly: name.count),
            UInt64(offset) + UInt64(size) + UInt64(nameSize) + 30 < UInt64(UInt32.max) else {
        throw CocoaError(.fileWriteOutOfSpace)
      }
      let checksum = contents.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, size)) }
      var common = Data()
      for value: UInt16 in [20, 0x0800, 0, 0, 0x0021] { common.put(value) }
      for value in [checksum, size, size] { common.put(value) }
      common.put(nameSize)
      common.put(UInt16(0))
      var local = Data()
      local.put(UInt32(0x04034B50))
      local.append(common)
      local.append(name)
      try output.write(contentsOf: local)
      try output.write(contentsOf: contents)
      central.put(UInt32(0x02014B50))
      central.put(UInt16(20))
      central.append(common)
      for value: UInt16 in [0, 0, 0] { central.put(value) }
      central.put(UInt32(0))
      central.put(offset)
      central.append(name)
      offset += UInt32(local.count) + size
    }
    guard let count = UInt16(exactly: files.count), let directorySize = UInt32(exactly: central.count) else {
      throw CocoaError(.fileWriteOutOfSpace)
    }
    try output.write(contentsOf: central)
    var end = Data()
    end.put(UInt32(0x06054B50))
    for value: UInt16 in [0, 0, count, count] { end.put(value) }
    end.put(directorySize)
    end.put(offset)
    end.put(UInt16(0))
    try output.write(contentsOf: end)
    try output.synchronize()
  }
}

private extension Data {
  mutating func put<T: FixedWidthInteger>(_ value: T) {
    Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
  }
}

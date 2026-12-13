import Foundation
import XCTest
@testable import EcoSync

final class PersistentLogTests: XCTestCase {
  private func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
  }

  func testConcurrentWritesCreateOneOrderedSession() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = PersistentLog(directory: directory)
    DispatchQueue.concurrentPerform(iterations: 150) { index in
      log.record(.connection, "Evento", context: ["prueba": Double(index)])
    }
    await log.flush()

    let files = try await log.list()
    XCTAssertEqual(files.count, 1)
    let file = try XCTUnwrap(files.first)
    XCTAssertTrue(file.name.contains("Z-"))
    let entries = try await log.entries(in: file)
    XCTAssertEqual(entries.map(\.sequence), Array(1...150).map(UInt64.init))
    XCTAssertEqual(Set(entries.map(\.sessionID)).count, 1)
    XCTAssertEqual(Set(entries.compactMap { $0.context["prueba"] }).count, 150)
  }

  func testRotationPreservesEarlierPartsAndRelaunchCreatesAnotherSession() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let first = PersistentLog(directory: directory, rotationBytes: 400)
    for _ in 0..<10 { first.record(.gps, "Muestra de GPS aceptada") }
    await first.flush()
    let before = try await first.list()
    XCTAssertGreaterThan(before.count, 1)
    var recovered: [LogEntry] = []
    for file in before {
      let entries = try await first.entries(in: file)
      recovered.append(contentsOf: entries)
    }
    XCTAssertEqual(recovered.map(\.sequence).sorted(), Array(1...10).map(UInt64.init))

    let second = PersistentLog(directory: directory)
    second.record(.lifecycle, "Nueva ejecución")
    let after = try await second.list()
    XCTAssertEqual(after.count, before.count + 1)
    let newest = try XCTUnwrap(after.first { !before.map(\.id).contains($0.id) })
    let entries = try await second.entries(in: newest)
    XCTAssertEqual(entries.first?.sequence, 1)
    XCTAssertNotEqual(entries.first?.sessionID, recovered.first?.sessionID)
  }

  @MainActor
  func testWriteFailureIsVisibleAndMemoryDiagnosticsDoNotThrow() async throws {
    let invalid = temporaryDirectory()
    try Data().write(to: invalid)
    defer { try? FileManager.default.removeItem(at: invalid) }
    let log = PersistentLog(directory: invalid)
    log.record(.connection, "Registro fallido", severity: .error)
    await log.flush()
    for _ in 0..<20 where log.status.failure == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertNotNil(log.status.failure)
    XCTAssertNil(log.status.fileName)
  }

  func testRedactionAndAnInterruptedFinalEntry() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = PersistentLog(directory: directory)
    log.record(.gps, "GPS 19.432608, -99.133209 · desviación 14 m")
    log.record(.sdl, "Identificador 00008160-00046D5C3A70000A")
    log.record(.music, "Authorization: Bearer sample-secret")
    log.record(.accessory, "VIN 1FTFW1E50JFA00001")
    log.record(.accessory, "device_id=example-identifier")
    await log.flush()
    let files = try await log.list()
    let file = try XCTUnwrap(files.first)
    let raw = try String(contentsOf: file.url, encoding: .utf8)
    for sensitive in ["19.432608", "-99.133209", "00046D5C3A70000A", "sample-secret", "1FTFW1E50JFA00001", "example-identifier"] {
      XCTAssertFalse(raw.contains(sensitive))
    }
    XCTAssertTrue(raw.contains("desviación 14 m"))
    let handle = try FileHandle(forWritingTo: file.url)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{incompleto:".utf8))
    try handle.close()
    let decoded = try await log.entries(in: file)
    XCTAssertEqual(decoded.count, 5)
  }

  func testExportsZipAndCopiesStayIntactAfterDeletingLogs() async throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let log = PersistentLog(directory: directory, rotationBytes: 1)
    log.record(.lifecycle, "Primer archivo")
    log.record(.gps, "Segundo archivo")
    let files = try await log.list()
    XCTAssertEqual(files.count, 2)
    let copies = try await log.export([files[0]])
    let archive = try await log.export(archive: true)
    let copy = try XCTUnwrap(copies.first)
    let zip = try XCTUnwrap(archive.first)
    defer {
      try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
      try? FileManager.default.removeItem(at: zip.deletingLastPathComponent())
    }
    let zipped = try Data(contentsOf: zip)
    XCTAssertEqual(Array(zipped.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
    XCTAssertEqual(Array(zipped.suffix(22).prefix(4)), [0x50, 0x4B, 0x05, 0x06])
    for file in files {
      let original = try Data(contentsOf: file.url)
      XCTAssertNotNil(zipped.range(of: original))
      XCTAssertNotNil(zipped.range(of: Data(file.name.utf8)))
    }
    try await log.delete(files[0])
    let remaining = try await log.list()
    XCTAssertEqual(remaining.map(\.id), [files[1].id])
    try await log.deleteAll()
    let empty = try await log.list()
    XCTAssertTrue(empty.isEmpty)
    XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
    log.record(.lifecycle, "Bitácora nueva después de eliminar")
    let recreated = try await log.list()
    XCTAssertEqual(recreated.count, 1)
    XCTAssertFalse(files.map(\.id).contains(recreated[0].id))
  }

  @MainActor
  func testRecentAndFavoriteDestinationsRestoreWithoutCoordinates() throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let place = SavedPlace(title: "Biblioteca", subtitle: "Centro", mapIdentifier: nil)
    let store = SavedDestinations(defaults: defaults)
    store.record(place)
    store.toggleFavorite(place)
    let restored = SavedDestinations(defaults: defaults)
    XCTAssertEqual(restored.recents, [place])
    XCTAssertEqual(restored.favorites, [place])
    restored.clearRecents()
    restored.toggleFavorite(place)
    let cleared = SavedDestinations(defaults: defaults)
    XCTAssertTrue(cleared.recents.isEmpty)
    XCTAssertTrue(cleared.favorites.isEmpty)
  }
}

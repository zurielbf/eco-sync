import Combine
import XCTest
@testable import EcoSync

@MainActor
final class AccessoryDiscoveryServiceTests: XCTestCase {
  func testEmptyListCompletesWithNoAccessibleAccessory() {
    let source = TestAccessorySource()
    let service = AccessoryDiscoveryService(source: source)
    var events: [AccessoryDiscoveryEvent] = []

    service.activate { events.append($0) }

    XCTAssertTrue(service.accessories.isEmpty)
    XCTAssertNotNil(service.lastDiscovery)
    XCTAssertEqual(events, [.started(.initial), .noAccessibleAccessory, .completed(accessoryCount: 0)])
  }

  func testOneDetectedAccessoryRetainsItsMetadata() {
    let snapshot = makeAccessory(name: "Test head unit", protocols: ["test.protocol"])
    let source = TestAccessorySource(accessories: [snapshot])
    let service = AccessoryDiscoveryService(source: source)

    service.activate { _ in }

    XCTAssertEqual(service.accessories, [snapshot])
  }

  func testMultipleAccessoriesAreKeptSeparate() {
    let first = makeAccessory(name: "First", protocols: ["test.first"])
    let second = makeAccessory(name: "Second", protocols: ["test.second"])
    let service = AccessoryDiscoveryService(source: TestAccessorySource(accessories: [first, second]))
    var events: [AccessoryDiscoveryEvent] = []

    service.activate { events.append($0) }

    XCTAssertEqual(service.accessories, [first, second])
    XCTAssertEqual(events.last, .completed(accessoryCount: 2))
  }

  func testMatchingProtocolsAreExactUniqueAndNeverWrittenToTheLog() {
    let first = makeAccessory(name: "Private accessory name", protocols: [
      "test.private", "test.private", "test.shared", "TEST.CASE", "test.only-advertised"
    ])
    let second = makeAccessory(name: "Other private name", protocols: ["test.shared"])
    let source = TestAccessorySource(accessories: [first, second])
    let service = AccessoryDiscoveryService(source: source, declaredProtocols: [
      "test.private", "test.shared", "test.case", "test.only-declared"
    ])
    var events: [AccessoryDiscoveryEvent] = []
    let connection = ConnectionService { XCTFail("Discovery started an SDL session"); return UnusedSDLSession() }

    service.activate {
      events.append($0)
      connection.recordAccessoryEvent($0)
    }

    XCTAssertEqual(service.matchingProtocols(for: first), ["test.private", "test.shared"])
    XCTAssertEqual(service.matchingProtocols(for: second), ["test.shared"])
    XCTAssertTrue(events.contains(.compatibleProtocols(accessoryCount: 2, protocolCount: 2)))
    XCTAssertEqual(connection.events.map(\.message), events.map(\.message))
    XCTAssertFalse(connection.events.contains { event in
      event.message.contains("Private accessory name") || event.message.contains("Other private name")
        || event.message.contains("test.") || event.message.contains("Test model")
    })
    XCTAssertEqual(connection.state, .idle)
  }

  func testNoMatchingProtocolStillShowsTheAccessory() {
    let snapshot = makeAccessory(name: "Visible", protocols: ["test.other"])
    let source = TestAccessorySource(accessories: [snapshot])
    let service = AccessoryDiscoveryService(source: source, declaredProtocols: ["test.expected"])
    var events: [AccessoryDiscoveryEvent] = []

    service.activate { events.append($0) }

    XCTAssertEqual(service.accessories, [snapshot])
    XCTAssertTrue(service.matchingProtocols(for: snapshot).isEmpty)
    XCTAssertEqual(events, [.started(.initial), .completed(accessoryCount: 1)])
  }

  func testConnectionAndDisconnectionRefreshTheSnapshot() {
    let source = TestAccessorySource()
    let service = AccessoryDiscoveryService(source: source)
    var events: [AccessoryDiscoveryEvent] = []
    service.activate { events.append($0) }

    let snapshot = makeAccessory(name: "Connected accessory", protocols: [])
    source.accessories = [snapshot]
    source.emit(.connected)
    XCTAssertEqual(service.accessories, [snapshot])

    source.accessories = []
    source.emit(.disconnected)
    XCTAssertTrue(service.accessories.isEmpty)
    XCTAssertEqual(source.queryCount, 3)
    XCTAssertEqual(Array(events.dropFirst(3)), [
      .accessoryConnected, .started(.accessoryChange), .completed(accessoryCount: 1),
      .accessoryDisconnected, .started(.accessoryChange), .noAccessibleAccessory, .completed(accessoryCount: 0)
    ])
  }

  func testManualRefreshQueriesAgainWithoutAnotherObserver() throws {
    let source = TestAccessorySource()
    let service = AccessoryDiscoveryService(source: source)
    var events: [AccessoryDiscoveryEvent] = []
    service.activate { events.append($0) }
    let initial = try XCTUnwrap(service.lastDiscovery)

    let snapshot = makeAccessory(name: "New accessory", protocols: [])
    source.accessories = [snapshot]
    service.refresh()

    XCTAssertEqual(service.accessories, [snapshot])
    XCTAssertGreaterThanOrEqual(try XCTUnwrap(service.lastDiscovery), initial)
    XCTAssertEqual(source.queryCount, 2)
    XCTAssertEqual(source.observationCount, 1)
    XCTAssertEqual(Array(events.suffix(2)), [.started(.manual), .completed(accessoryCount: 1)])
  }

  func testReturningToForegroundRefreshesWithoutDuplicateObservers() {
    let source = TestAccessorySource()
    let service = AccessoryDiscoveryService(source: source)
    var events: [AccessoryDiscoveryEvent] = []
    service.activate { events.append($0) }

    service.activate { events.append($0) }

    XCTAssertEqual(source.queryCount, 2)
    XCTAssertEqual(source.observationCount, 1)
    XCTAssertTrue(events.contains(.started(.foreground)))
  }

  func testHostedAppReadsItsActualProtocolDeclarations() throws {
    let declared = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UISupportedExternalAccessoryProtocols") as? [String])
    let first = try XCTUnwrap(declared.first)
    let snapshot = makeAccessory(name: "Test accessory", protocols: [first])
    let service = AccessoryDiscoveryService(source: TestAccessorySource(accessories: [snapshot]))

    XCTAssertEqual(AccessoryDiscoveryService.protocolDeclarations(), Set(declared))
    XCTAssertEqual(service.matchingProtocols(for: snapshot), [first])
  }

  func testSystemDiscoveryCompletesWithoutStartingSDL() {
    let service = AccessoryDiscoveryService(source: SystemExternalAccessorySource())
    var events: [AccessoryDiscoveryEvent] = []
    service.activate { events.append($0) }

    XCTAssertNotNil(service.lastDiscovery)
    XCTAssertEqual(events.first, .started(.initial))
    XCTAssertEqual(events.last, .completed(accessoryCount: service.accessories.count))
  }

  private func makeAccessory(name: String, protocols: [String]) -> AccessorySnapshot {
    AccessorySnapshot(
      name: name, manufacturer: "Test manufacturer", modelNumber: "Test model",
      firmwareRevision: "2.0", hardwareRevision: "1.0", protocolStrings: protocols,
      isConnected: true
    )
  }
}

@MainActor
private final class TestAccessorySource: ExternalAccessorySource {
  var accessories: [AccessorySnapshot]
  private(set) var queryCount = 0
  private(set) var observationCount = 0
  private var onChange: ((AccessoryChange) -> Void)?

  init(accessories: [AccessorySnapshot] = []) {
    self.accessories = accessories
  }

  var connectedAccessories: [AccessorySnapshot] {
    queryCount += 1
    return accessories
  }

  func observeChanges(_ onChange: @escaping (AccessoryChange) -> Void) -> AnyCancellable {
    observationCount += 1
    self.onChange = onChange
    return AnyCancellable {}
  }

  func emit(_ change: AccessoryChange) {
    onChange?(change)
  }
}

@MainActor
private final class UnusedSDLSession: SDLSession {
  func start(configuration: ConnectionConfiguration, onEvent: @escaping (SessionEvent) -> Void) {
    XCTFail("Discovery started an SDL session")
  }

  func stop(completion: @escaping () -> Void) {
    XCTFail("Discovery stopped an SDL session")
    completion()
  }
}

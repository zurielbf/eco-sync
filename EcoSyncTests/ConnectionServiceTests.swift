import Combine
import XCTest
@testable import EcoSync

@MainActor
final class ConnectionServiceTests: XCTestCase {
  func testRegistrationRequiresAnAcceptedRPC() {
    let (service, session) = connectedService()
    XCTAssertEqual(service.state, .waitingForEmulator)
    XCTAssertEqual(service.registration, .idle)

    session.emit(.transportConnected)
    XCTAssertEqual(service.state, .transportConnected)
    XCTAssertEqual(service.registration, .idle)
    session.emit(.registering)
    XCTAssertEqual(service.state, .registering)
    XCTAssertEqual(service.registration, .pending)

    let fields = [DiagnosticField(id: "Versión RPC", value: "5.0")]
    session.emit(.capabilities(fields))
    XCTAssertTrue(service.capabilities.isEmpty)
    session.emit(.registrationAccepted("SUCCESS"))
    session.emit(.capabilities(fields))
    XCTAssertEqual(service.state, .registered)
    XCTAssertEqual(service.registration, .accepted)
    XCTAssertEqual(service.capabilities, fields)
  }

  func testDisconnectAndReconnectRequireNewRegistration() {
    let (service, session) = connectedService()
    session.register()
    session.emit(.capabilities([.init(id: "Botones", value: "OK")]))
    session.emit(.disconnected)
    XCTAssertEqual(service.state, .disconnected)
    XCTAssertEqual(service.registration, .interrupted)
    XCTAssertTrue(service.capabilities.isEmpty)

    session.emit(.registrationAccepted("SUCCESS"))
    XCTAssertEqual(service.state, .disconnected)
    session.register()
    XCTAssertEqual(service.state, .registered)
    XCTAssertEqual(service.registration, .accepted)
  }

  func testManualStopIgnoresOldCallbacksBeforeAndAfterRetry() {
    let first = TestSession()
    let second = TestSession()
    let service = ConnectionService { first.didStop ? second : first }
    start(service)
    first.register()

    service.disconnect()
    start(service)
    XCTAssertEqual(second.startCount, 0)
    XCTAssertTrue(service.isClosing)
    first.finishStopping()

    start(service)
    XCTAssertEqual(second.startCount, 1)
    first.emit(.transportConnected)
    first.emit(.registrationRejected("DISALLOWED"))
    XCTAssertNil(service.lastError)
    XCTAssertEqual(service.state, .waitingForEmulator)
    second.register()
    XCTAssertEqual(service.state, .registered)
  }

  func testRegistrationRejectionRecordsResultAndStops() {
    let (service, session) = connectedService()
    session.emit(.transportConnected)
    session.emit(.registering)
    session.emit(.registrationRejected("DISALLOWED"))
    session.emit(.disconnected)

    XCTAssertEqual(service.state, .blocked)
    XCTAssertEqual(service.registration, .rejected)
    XCTAssertTrue(service.lastError?.contains("DISALLOWED") == true)
    XCTAssertTrue(session.didStop)
    XCTAssertFalse(service.isActive)
  }

  func testSDKShutdownInvalidatesAnAcceptedRegistration() {
    let (service, session) = connectedService()
    session.register()
    session.emit(.capabilities([.init(id: "Versión RPC", value: "5.0")]))
    session.emit(.failed("SDL cerró la sesión."))
    XCTAssertEqual(service.state, .blocked)
    XCTAssertEqual(service.registration, .interrupted)
    XCTAssertTrue(service.capabilities.isEmpty)
    XCTAssertTrue(session.didStop)
  }

  func testTransportFailureDoesNotCountAsRegistrationFailure() {
    let (service, session) = connectedService()
    session.emit(.failed("Falló el transporte TCP."))
    XCTAssertEqual(service.state, .blocked)
    XCTAssertEqual(service.registration, .idle)
    XCTAssertEqual(service.lastError, "Falló el transporte TCP.")
  }

  func testConnectionTimeoutStopsTheSession() async {
    let (service, session) = connectedService(timeout: .zero)
    await expectTimeout(service)
    XCTAssertTrue(service.lastError?.contains("emulador TCP") == true)
    XCTAssertTrue(session.didStop)
  }

  func testRegistrationTimeoutInterruptsPendingRegistration() async {
    let (service, session) = connectedService(timeout: .zero)
    session.emit(.transportConnected)
    session.emit(.registering)
    await expectTimeout(service)
    XCTAssertTrue(service.lastError?.contains("RegisterAppInterface") == true)
    XCTAssertEqual(service.registration, .interrupted)
    XCTAssertTrue(session.didStop)
  }

  func testGraphicsRecoveryWaitsForStopAndReregistersSameConfiguration() {
    let previous = TestSession()
    let replacement = TestSession()
    let service = ConnectionService(supportsAccessory: true) { previous.didStop ? replacement : previous }
    service.connectToFord(appID: "1234")
    XCTAssertFalse(service.restoreRegistrationDefault())
    previous.register()
    XCTAssertTrue(service.restoreRegistrationDefault())
    XCTAssertFalse(service.restoreRegistrationDefault())
    XCTAssertEqual(replacement.startCount, 0)
    previous.emit(.registrationRejected("DISALLOWED"))
    XCTAssertEqual(service.state, .disconnected)
    previous.finishStopping()
    XCTAssertEqual(replacement.startCount, 1)
    guard case .vehicle("1234", .media)? = replacement.configuration else {
      return XCTFail("Expected the same vehicle ID and profile")
    }
    replacement.register()
    XCTAssertEqual(service.registration, .accepted)
  }

  func testDefaultMediaRegistrationIsIndependentOfMusicPermissionAndLogsPolicyResult() {
    let music = MusicPlaybackStub(access: .denied)
    let session = TestSession()
    let service = ConnectionService(supportsAccessory: true, appleMusicClient: music) { session }
    service.connectToFord(appID: "1234")
    XCTAssertEqual(session.configuration?.profile, .media)
    XCTAssertEqual(service.mediaStage, .waitingForTransport)
    session.emit(.transportConnected)
    XCTAssertEqual(service.mediaStage, .transportOpen)
    session.emit(.registering)
    XCTAssertEqual(service.mediaStage, .waitingForRegistration)
    session.emit(.registrationRejected("DISALLOWED"))
    XCTAssertEqual(service.mediaStage, .policyRejected)
    XCTAssertEqual(service.registration, .rejected)
    XCTAssertTrue(service.fordConnectionNeedsRetry)
    XCTAssertTrue(service.events.contains { $0.message.contains("DISALLOWED") })
    XCTAssertTrue(music.commands.isEmpty)
  }

  func testTroubleshootingPreferencePersistsAndNormalFordConnectionsUseMedia() throws {
    let suite = "EcoSync.ConnectionServiceTests.\(UUID())"
    let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    preferences.set("Sin medios", forKey: "fordProfile")
    let first = ConnectionService(supportsAccessory: true, preferences: preferences) { TestSession() }
    XCTAssertEqual(first.troubleshootingProfile, .media)
    first.troubleshootingProfile = .standard

    let session = TestSession()
    let relaunched = ConnectionService(supportsAccessory: true, preferences: preferences) { session }
    XCTAssertEqual(relaunched.troubleshootingProfile, .standard)
    relaunched.connectForTroubleshooting(appID: "1234")
    XCTAssertEqual(session.configuration?.profile, .standard)
    relaunched.disconnect()
    session.finishStopping()
    relaunched.connectToFord(appID: "1234")
    XCTAssertEqual(session.configuration?.profile, .media)
    XCTAssertEqual(relaunched.troubleshootingProfile, .standard)
  }

  func testFordRetryWaitsForCloseAndKeepsMediaAfterRejection() {
    let first = TestSession()
    let retry = TestSession()
    let service = ConnectionService(supportsAccessory: true) { first.didStop ? retry : first }
    service.connectToFord(appID: "1234")
    first.emit(.transportConnected)
    first.emit(.registering)
    first.emit(.registrationRejected("DISALLOWED"))
    XCTAssertTrue(service.fordConnectionNeedsRetry)
    service.connectToFord(appID: "1234")
    XCTAssertEqual(retry.startCount, 0)
    first.finishStopping()
    XCTAssertEqual(retry.startCount, 0)
    service.connectToFord(appID: "1234")
    XCTAssertEqual(retry.configuration?.profile, .media)
    XCTAssertNil(service.lastError)

    retry.register()
    retry.emit(.disconnected)
    retry.register()
    XCTAssertEqual(retry.startCount, 1)
    XCTAssertEqual(service.registration, .accepted)
    XCTAssertEqual(service.registrationProfile, .media)
  }

  func testDevelopmentIDUsesPhysicalTransportAndPreservesRejection() {
    let session = TestSession()
    let service = ConnectionService(supportsAccessory: true) { session }
    service.connectToFord(appID: ConnectionConfiguration.developmentAppID)

    guard case .vehicle(let identifier, _)? = session.configuration else {
      return XCTFail("Expected a physical SDL session")
    }
    XCTAssertEqual(identifier, "1234")
    session.emit(.transportConnected)
    session.emit(.registering)
    session.emit(.registrationRejected("DISALLOWED"))

    XCTAssertEqual(service.state, .blocked)
    XCTAssertEqual(service.registration, .rejected)
    XCTAssertEqual(service.lastError, "RegisterAppInterface rechazó a EcoSync (DISALLOWED).")
  }

  func testAccessoryTimeoutPreservesModeAndDoesNotLogTheAppID() async {
    let session = TestSession()
    let service = ConnectionService(timeout: .zero, supportsAccessory: true) { session }
    let appID = "private-test-id"
    service.connectToFord(appID: "  \(appID)  ")

    guard case .vehicle(let identifier, _)? = session.configuration else {
      return XCTFail("Expected a physical SDL session")
    }
    XCTAssertEqual(identifier, appID)

    XCTAssertEqual(service.mode, .vehicle)
    XCTAssertEqual(service.state, .waitingForAccessory)
    session.emit(.transportIssue("SDL reportó un error de transporte."))
    XCTAssertEqual(service.state, .waitingForAccessory)
    XCTAssertNotNil(service.lastError)

    await expectTimeout(service)
    XCTAssertTrue(service.lastError?.contains("sesión iAP") == true)
    XCTAssertFalse(service.events.contains { $0.message.contains(appID) })
    XCTAssertTrue(session.didStop)
  }

  func testLogBoundsEntriesAndKeepsLatestEvents() {
    let (service, session) = connectedService()
    for index in 0..<110 { session.emit(.diagnostic("Evento \(index)")) }
    XCTAssertEqual(service.events.count, 100)
    XCTAssertEqual(service.events.first?.message, "Evento 10")
    XCTAssertEqual(service.events.last?.message, "Evento 109")
  }

  func testInvalidPortBlocksWithoutStartingAConnection() {
    let session = TestSession()
    let service = ConnectionService { session }
    service.connectToEmulator(host: "127.0.0.1", port: "65536")
    XCTAssertEqual(service.state, .blocked)
    XCTAssertEqual(session.startCount, 0)
  }

  #if targetEnvironment(simulator)
  func testPhysicalModeCannotUseSimulatorTCP() {
    let session = TestSession()
    let service = ConnectionService { session }
    service.connectToFord(appID: "test-id")
    XCTAssertEqual(service.state, .blocked)
    XCTAssertEqual(service.mode, .vehicle)
    XCTAssertEqual(session.startCount, 0)
  }
  #endif

  private func expectTimeout(_ service: ConnectionService) async {
    let blocked = expectation(description: "Session timeout")
    let observation = service.$state
      .filter { $0 == .blocked }
      .prefix(1)
      .sink { _ in blocked.fulfill() }
    await fulfillment(of: [blocked], timeout: 2)
    observation.cancel()
  }

  private func connectedService(timeout: Duration = .seconds(45)) -> (ConnectionService, TestSession) {
    let session = TestSession()
    let service = ConnectionService(timeout: timeout) { session }
    start(service)
    return (service, session)
  }

  private func start(_ service: ConnectionService) {
    service.connectToEmulator(host: "127.0.0.1", port: "12345")
  }
}

@MainActor
final class TestSession: SDLSession {
  private var onEvent: ((SessionEvent) -> Void)?
  private var onStop: (() -> Void)?
  private(set) var didStop = false
  private(set) var startCount = 0
  private(set) var configuration: ConnectionConfiguration?

  func start(configuration: ConnectionConfiguration, onEvent: @escaping (SessionEvent) -> Void) {
    self.configuration = configuration
    self.onEvent = onEvent
    startCount += 1
  }

  func stop(completion: @escaping () -> Void) {
    didStop = true
    onStop = completion
  }

  func finishStopping() {
    onStop?()
    onStop = nil
  }

  func emit(_ event: SessionEvent) {
    onEvent?(event)
  }

  func register() {
    emit(.transportConnected)
    emit(.registering)
    emit(.registrationAccepted("SUCCESS"))
  }
}

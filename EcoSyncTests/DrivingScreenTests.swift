import XCTest
@testable import EcoSync

@MainActor
final class DrivingScreenTests: XCTestCase {
  private let activeDisplay = DrivingDisplay(
    fields: (1...4).map { DrivingTextField(number: $0, width: 42, encoding: .utf8) },
    isForeground: true, showAllowed: true
  )

  func testTrackAndManeuverChangesPreserveTheOtherSection() throws {
    let navigation = SimulatedNavigationProvider()
    let presenter = DrivingScreenPresenter(navigation: navigation)
    presenter.start()
    defer { presenter.reset() }
    let first = try XCTUnwrap(presenter.preview)
    XCTAssertTrue(first.lines[0].text.contains("350 m"))
    XCTAssertTrue(first.lines[1].text.contains("Av. Plan de Ayala"))
    XCTAssertTrue(first.lines[2].text.contains("Amanecer"))
    XCTAssertTrue(first.lines[3].text.contains("Horizonte"))

    presenter.nextTrack()
    let trackChanged = try XCTUnwrap(presenter.preview)
    XCTAssertEqual(Array(trackChanged.lines.prefix(2)), Array(first.lines.prefix(2)))
    XCTAssertNotEqual(trackChanged.lines[2], first.lines[2])
    for _ in 0..<7 { navigation.advance() }
    presenter.togglePlayback()
    presenter.togglePlayback()
    let navigationChanged = try XCTUnwrap(presenter.preview)
    XCTAssertTrue(navigationChanged.lines[0].text.contains("Sigue recto"))
    XCTAssertEqual(Array(navigationChanged.lines.suffix(2)), Array(trackChanged.lines.suffix(2)))
  }

  func testDeterministicRoutePausesAndVisitsAllManeuvers() {
    let provider = SimulatedNavigationProvider()
    provider.start()
    provider.advance()
    XCTAssertEqual(provider.state.meters, 300)
    provider.pause()
    provider.advance()
    XCTAssertEqual(provider.state.meters, 300)
    provider.start()

    var sequence: [Maneuver] = [.right]
    for _ in 0..<70 {
      provider.advance()
      if let maneuver = provider.state.maneuver, sequence.last != maneuver { sequence.append(maneuver) }
    }
    XCTAssertEqual(sequence, [.right, .straight, .left, .arrival])
    XCTAssertEqual(provider.state.status, .arrived)
    XCTAssertEqual(provider.state.meters, 0)
    XCTAssertNotNil(provider.state.updatedAt)
    provider.reset()
    XCTAssertEqual(provider.state.status, .idle)
    XCTAssertNil(provider.state.updatedAt)
  }

  func testTruncationHonorsWidthAndPreservesGraphemes() {
    let field = DrivingTextField(number: 1, width: 8, encoding: .utf8)
    XCTAssertEqual(field.fit("🚗🚙🚕🚎🚑"), "🚗🚙...")
    XCTAssertLessThanOrEqual(field.fit("🚗🚙🚕🚎🚑").utf16.count, field.width)
    let legacy = DrivingTextField(number: 1, width: 20)
    XCTAssertEqual(legacy.fit("Gira → dirección"), "Gira direccion")
  }

  func testUsesOnlyAdvertisedFieldsAndCompactsBothSections() throws {
    let navigation = SimulatedNavigationProvider()
    navigation.start()
    let media = NowPlayingState(title: "Amanecer", artist: "Horizonte")
    let compact = try XCTUnwrap(DrivingFrame.render(
      navigation: navigation.state, media: media, fields: [.init(number: 3, width: 25)]
    ))
    XCTAssertEqual(compact.layout, .compact)
    XCTAssertEqual(compact.lines.map(\.id), [3])
    XCTAssertTrue(compact.lines[0].text.hasPrefix("Demo "))
    XCTAssertTrue(compact.lines[0].text.contains("350"))
    XCTAssertTrue(compact.lines[0].text.contains("Amanecer"))
    XCTAssertLessThanOrEqual(compact.lines[0].text.count, 25)
    XCTAssertNil(DrivingFrame.render(navigation: navigation.state, media: media, fields: [.init(number: 1, width: 12)]))
    XCTAssertNil(DrivingFrame.render(navigation: navigation.state, media: media, fields: [.init(number: 5, width: 42)]))
  }

  func testMissingNavigationAndMediaShowExplicitFallbacks() throws {
    let frame = try XCTUnwrap(DrivingFrame.render(
      navigation: NavigationState(status: .idle, updatedAt: nil),
      media: NowPlayingState(title: "  ", artist: nil, playback: nil),
      fields: activeDisplay.fields
    ))
    XCTAssertTrue(frame.lines.contains { $0.text.contains("Sin ruta") })
    XCTAssertTrue(frame.lines.contains { $0.text.contains("Sin pista") })
    XCTAssertTrue(frame.lines.contains { $0.text.contains("Sin artista") })
  }

  func testThrottlingCoalescesUpdatesAndDeduplicatesIdenticalFrames() {
    var clock: TimeInterval = 0
    var frames: [DrivingFrame] = []
    let presenter = DrivingScreenPresenter(now: { clock })
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    presenter.flush()
    presenter.nextTrack()
    presenter.nextTrack()
    XCTAssertEqual(frames.count, 1)
    clock = 1
    presenter.flush()
    XCTAssertEqual(frames.count, 1)
    clock = 2
    presenter.flush()
    presenter.flush()
    XCTAssertEqual(frames.count, 2)
    XCTAssertTrue(frames.last?.lines[2].text.contains("Luces de la ciudad") == true)
    presenter.disconnect()
  }

  func testWaitsForForegroundAndPermissionAndRestoresOnReentry() {
    var frames: [DrivingFrame] = []
    let presenter = DrivingScreenPresenter(interval: 0)
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(.init(fields: activeDisplay.fields, isForeground: false, showAllowed: true))
    presenter.nextTrack()
    presenter.updateDisplay(.init(fields: activeDisplay.fields, isForeground: true, showAllowed: false))
    XCTAssertTrue(frames.isEmpty)
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames.count, 1)
    presenter.updateDisplay(.init(fields: activeDisplay.fields, isForeground: false, showAllowed: true))
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames.count, 2)
    XCTAssertEqual(frames.first, frames.last)
  }

  func testDisconnectRestoresLatestFrameAndIgnoresOldReply() {
    let presenter = DrivingScreenPresenter(interval: 0)
    var oldReply: ((String?) -> Void)?
    presenter.connect { _, done in oldReply = done }
    presenter.updateDisplay(activeDisplay)
    presenter.disconnect()
    presenter.nextTrack()

    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    oldReply?("Respuesta antigua")
    XCTAssertEqual(frames.count, 1)
    XCTAssertTrue(frames[0].lines[2].text.contains("Camino de regreso"))
    XCTAssertEqual(presenter.outputStatus, "Plantilla predeterminada de SYNC")
  }

  func testRejectionSuspendsTrafficUntilTheDisplayContextChanges() {
    let presenter = DrivingScreenPresenter(interval: 0)
    var calls = 0
    presenter.connect { _, done in
      calls += 1
      done("Show no se aplicó (DISALLOWED).")
    }
    presenter.updateDisplay(activeDisplay)
    presenter.nextTrack()
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(calls, 1)
    XCTAssertTrue(presenter.outputStatus.contains("DISALLOWED"))
    presenter.updateDisplay(.init(fields: activeDisplay.fields, isForeground: false, showAllowed: true))
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(calls, 2)
  }
}

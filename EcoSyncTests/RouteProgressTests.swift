import CoreLocation
import MapKit
import SwiftUI
import UIKit
import XCTest
@testable import EcoSync

@MainActor
final class RouteProgressTests: XCTestCase {
  private let epoch = Date(timeIntervalSince1970: 50_000)
  private let origin = CLLocationCoordinate2D(latitude: 19, longitude: -99)

  func testHighwayTraceKeepsLatestDistanceAndMusicAcrossThrottleLockAndHMIRecovery() async throws {
    let source = LocationFixture(.authorizedWhenInUse)
    let path = makeRoute([(0, 0), (400, 0), (400, 400)]).path
    let route = NavigationRoute(path: path, stops: [
      .init(offset: path.offsets[1], text: "Gira a la derecha", street: "Av. Morelos", maneuver: .right)
    ], distance: path.length, travelTime: 30)
    let router = DirectionsFixture(routes: [route])
    let music = MusicPlaybackStub(access: .authorized)
    music.snapshot = .init(title: "Primera", artist: "Artista")
    var seconds = 0.0
    let provider = MapKitNavigationProvider(location: source, directions: router,
                                            now: { self.epoch.addingTimeInterval(seconds) })
    let presenter = DrivingScreenPresenter(liveNavigation: provider,
                                           appleMusicClient: music, now: { seconds })
    presenter.liveNavigation.plan(to: destination())
    source.onLocation?(fix(0, 0, at: 0, speed: 0))
    await wait { provider.state.status == .preview }
    presenter.start()
    defer { presenter.disconnect(); presenter.reset() }
    let fields = (1...4).map { DrivingTextField(number: $0, width: 18, encoding: .utf8) }
    let display = DrivingDisplay(fields: fields, hmi: .init(level: "FULL", context: "MAIN"),
                                 showAllowed: true, isRPC42: true)
    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }

    for second in 1...8 {
      seconds = Double(second)
      source.onLocation?(fix(27.78 * seconds, 0, at: seconds, course: 90, speed: 27.78))
      if second == 1 { presenter.updateDisplay(display) }
      if second == 4 { music.update(.init(title: "Segunda", artist: "Artista")) }
    }
    XCTAssertEqual(provider.gps.accepted, 8)
    XCTAssertEqual(try XCTUnwrap(provider.gps.callbackRate(at: epoch.addingTimeInterval(seconds))), 1, accuracy: 0.01)
    XCTAssertEqual(try XCTUnwrap(provider.gps.speed) * 3.6, 100, accuracy: 0.02)
    XCTAssertEqual(frames.count, 2)
    XCTAssertEqual(frames.map { $0.lines[0].text }, ["380 m | Derecha", "270 m | Derecha"])
    XCTAssertEqual(frames.last?.lines[2].text, "Segunda")
    XCTAssertEqual(frames.last?.lines[1].text, "Av. Morelos")

    presenter.setForeground(false)
    presenter.updateDisplay(.init(fields: fields, hmi: .init(level: "BACKGROUND", context: "MAIN"),
                                  showAllowed: true, isRPC42: true))
    for second in 9...12 {
      seconds = Double(second)
      source.onLocation?(fix(27.78 * seconds, 0, at: seconds, course: 90, speed: 27.78))
    }
    XCTAssertEqual(source.starts, [false, true])
    XCTAssertEqual(provider.gps.accepted, 12)
    XCTAssertEqual(frames.count, 2)
    presenter.updateDisplay(display)
    XCTAssertEqual(frames.count, 3)
    XCTAssertEqual(frames.last?.lines[0].text, "70 m | Derecha")
    XCTAssertEqual(frames.last?.lines[2].text, "Segunda")

    seconds = 25
    presenter.setForeground(true)
    XCTAssertEqual(provider.state.status, .stale)
    XCTAssertEqual(frames.last?.lines[0].text, "GPS desactualizado")
    XCTAssertEqual(frames.last?.lines[1].text, "")
    seconds = 29
    source.onLocation?(fix(382, 0, at: seconds, course: 90, speed: 27.78))
    XCTAssertEqual(provider.state.status, .running)
    XCTAssertEqual(frames.last?.lines[0].text, "20 m | Derecha")
    XCTAssertEqual(presenter.showStatus.accepted, 5)
    XCTAssertTrue(provider.trace.events.contains { $0.message == "Show aceptado" && $0.state != nil && $0.show != nil })
  }

  func testProlongedDistractionRetainsLatestFixAndRecoveryNeverUsesStaleGuidance() async throws {
    let source = LocationFixture(.authorizedWhenInUse)
    let route = makeRoute([(0, 0), (4_000, 0), (4_000, 1_000)], stops: [
      .init(offset: 4_000, text: "Gira a la derecha", street: "Avenida de prueba", maneuver: .right)
    ])
    var seconds = 0.0
    let provider = MapKitNavigationProvider(location: source, directions: DirectionsFixture(routes: [route]),
                                            now: { self.epoch.addingTimeInterval(seconds) })
    let presenter = DrivingScreenPresenter(liveNavigation: provider, now: { seconds })
    provider.plan(to: destination())
    source.onLocation?(fix(0, 0, at: 0))
    await wait { provider.state.status == .preview }
    provider.start()
    defer { presenter.disconnect(); provider.stopNavigation() }
    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    var display = DrivingDisplay(fields: (1...4).map { .init(number: $0, width: 28, encoding: .utf8) },
                                 hmi: .init(level: "FULL", context: "MAIN"), showAllowed: true,
                                 isRPC42: true, distraction: "DD_ON")
    presenter.updateDisplay(display)
    for second in 1...232 {
      seconds = Double(second)
      source.onLocation?(fix(seconds * 10, 0, at: seconds, course: 90, speed: 10))
    }
    XCTAssertEqual(provider.gps.accepted, 232)
    XCTAssertEqual(frames.count, 0)
    XCTAssertEqual(presenter.showStatus.pending, "Restricción de distracción SDL: DD_ON")
    let latest = try XCTUnwrap(presenter.preview)
    XCTAssertTrue(latest.lines[0].text.contains("Derecha"))

    display = .init(fields: display.fields, hmi: display.hmi, showAllowed: false,
                    isRPC42: true, distraction: "DD_OFF")
    presenter.updateDisplay(display)
    XCTAssertTrue(frames.isEmpty)
    display = .init(fields: display.fields, hmi: display.hmi, showAllowed: true,
                    isRPC42: true, distraction: "DD_OFF")
    presenter.updateDisplay(display)
    XCTAssertEqual(frames, [latest])

    display.distraction = "DD_ON"
    presenter.updateDisplay(display)
    seconds += 85
    presenter.flush()
    display.distraction = "DD_OFF"
    presenter.updateDisplay(display)
    XCTAssertEqual(frames.count, 2)
    XCTAssertEqual(provider.state.status, .stale)
    XCTAssertTrue(frames[1].lines[0].text.contains("GPS"))
    XCTAssertFalse(frames[1].lines[0].text.contains("Derecha"))
    XCTAssertEqual(frames[1].lines[1].text, "")
  }

  func testLocationBatchProcessesEachFixAndSendsOnlyItsNewestState() async {
    let path = makeRoute([(0, 0), (100, 0), (100, 100)]).path
    let route = NavigationRoute(path: path, stops: [
      .init(offset: path.offsets[1], text: "Gira a la derecha", street: nil, maneuver: .right)
    ], distance: path.length, travelTime: 20)
    let source = LocationFixture(.authorizedWhenInUse)
    var clock = epoch
    let provider = MapKitNavigationProvider(location: source, directions: DirectionsFixture(routes: [route]),
                                            now: { clock })
    var elapsed = 0.0
    let presenter = DrivingScreenPresenter(liveNavigation: provider, now: { elapsed })
    presenter.liveNavigation.plan(to: destination())
    source.onLocation?(fix(0, 0, at: 0))
    await wait { provider.state.status == .preview }
    presenter.start()
    defer { presenter.disconnect(); presenter.reset() }
    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(.init(fields: (1...4).map { .init(number: $0, width: 20) },
                                  hmi: .init(level: "FULL", context: "MAIN"), showAllowed: true))
    XCTAssertEqual(frames.count, 1)
    frames.removeAll()
    elapsed = 4
    clock = epoch.addingTimeInterval(3)
    source.onLocations?([fix(10, 0, at: 1), fix(30, 0, at: 2), fix(53, 0, at: 3)], clock)
    XCTAssertEqual(provider.gps.accepted, 3)
    XCTAssertEqual(provider.gps.callbackTimes.count, 1)
    XCTAssertEqual(provider.gps.routeProgress ?? 0, 53, accuracy: 1)
    XCTAssertEqual(frames.count, 1)
    XCTAssertEqual(frames.first?.lines[0].text, "50 m | Derecha")
    let states = provider.trace.events.filter { $0.message == "Navegación: progreso actualizado" }
    XCTAssertEqual(states.count, 3)
    XCTAssertEqual(provider.trace.events.last { $0.message == "Show aceptado" }?.state, states.last?.id)
  }

  func testUrbanTraceKeepsBothTurnBoundariesAndStreetNames() {
    let path = makeRoute([(0, 0), (100, 0), (100, 100), (220, 100)], stops: [
      .init(offset: 100, text: "Gira a la derecha", street: "Av. Morelos", maneuver: .right),
      .init(offset: 200, text: "Gira a la izquierda", street: "Calle Juárez", maneuver: .left)
    ])
    var tracker = RouteProgress(route: path)
    let points = [(0.0, 0.0), (24, 0), (48, 0), (72, 0), (94, 0), (100, 15), (100, 32),
                  (100, 55), (100, 75), (100, 95), (116, 100), (138, 100)]
    var previousAlong = 0.0
    var indices: [Int?] = []
    for (i, point) in points.enumerated() {
      let result = update(&tracker, x: point.0, y: point.1, at: Double(i) * 2)
      if case .progress(let along, let step, _) = result {
        XCTAssertGreaterThanOrEqual(along, previousAlong)
        previousAlong = along
        indices.append(step)
      } else {
        XCTAssertEqual(tracker.rejection, .confirmingTurn)
        XCTAssertTrue([5, 10].contains(i))
      }
    }
    XCTAssertEqual(indices, [0, 0, 0, 0, 0, 1, 1, 1, 1, nil])
  }

  func testLocalizedCommandsPreserveRoadNamesAndClearMissingRoad() throws {
    let right = NavigationRoute.localizedInstruction("Turn right onto Av. José María Morelos")
    XCTAssertEqual(right.maneuver, .right)
    XCTAssertEqual(right.street, "Av. José María Morelos")
    XCTAssertEqual(right.text, "Gira a la derecha por Av. José María Morelos")
    let left = NavigationRoute.localizedInstruction("Turn left onto Right Way")
    XCTAssertEqual(left.street, "Right Way")
    XCTAssertEqual(left.maneuver, .left)
    XCTAssertNil(NavigationRoute.localizedInstruction("Gira a la derecha").street)
    XCTAssertNil(NavigationRoute.localizedInstruction("Turn right onto the ramp").street)
    XCTAssertEqual(NavigationRoute.localizedInstruction("At a complicated junction").text, "")
    let compound = NavigationRoute.localizedInstruction("Gira a la derecha por Calle Uno, después gira a la izquierda por Calle Dos")
    XCTAssertEqual(compound.text, "Gira a la derecha por Calle Uno")
    XCTAssertEqual(compound.street, "Calle Uno")
    XCTAssertEqual(compound.maneuver, .right)
    XCTAssertEqual(NavigationRoute.localizedInstruction("Gira a la derecha por Calle Uno y gira a la izquierda por Calle Dos").text,
                   "Gira a la derecha por Calle Uno")
    XCTAssertEqual(NavigationRoute.localizedInstruction("Take a slight left onto Calle Uno").maneuver, .slightLeft)
    let navigation = NavigationState(status: .running, maneuver: .right, meters: 350,
                                     instruction: "Gira a la derecha", updatedAt: epoch)
    let fields = (1...4).map { DrivingTextField(number: $0, width: 20, encoding: .utf8) }
    let frame = try XCTUnwrap(DrivingFrame.render(navigation: navigation,
                                                media: .init(title: "Pista", artist: "Artista"),
                                                fields: fields))
    XCTAssertEqual(frame.lines.map(\.text), ["350 m | Derecha", "", "Pista", "Artista"])
  }

  func testMapKitStepMappingKeepsEmptyApproachAndAnchorsEachInstructionToItsOwnJunction() throws {
    let route = mappedRoute(
      legs: [[(0, 0)], [(0, 0), (100, 0)], [(100, 0), (100, 8)], [(100, 8), (220, 8)]],
      instructions: ["", "", "Turn right onto Calle Uno", "Turn left onto Calle Dos"]
    )
    let first = try XCTUnwrap(route.stops.first)
    let second = try XCTUnwrap(route.stops.last)
    XCTAssertEqual(route.stepStarts.map(\.index), [0, 1, 2, 3])
    XCTAssertEqual(route.stops.count, 2)
    let approach = makeRoute([(0, 0), (100, 0)]).path.length
    let connection = makeRoute([(100, 0), (100, 8)]).path.length
    XCTAssertEqual(first.offset, approach, accuracy: 0.01)
    XCTAssertEqual(second.offset, approach + connection, accuracy: 0.01)
    XCTAssertEqual(first.sourceStep, 2)
    XCTAssertEqual(first.street, "Calle Uno")
    XCTAssertEqual(first.maneuver, .right)
    XCTAssertEqual(second.sourceStep, 3)
    XCTAssertEqual(second.street, "Calle Dos")
    XCTAssertEqual(second.maneuver, .left)

    var tracker = RouteProgress(route: route)
    _ = update(&tracker, x: 10, y: 0, at: 0)
    guard case .progress(let along, 0, _) = update(&tracker, x: 70, y: 0, at: 3) else {
      return XCTFail("The street on the far side of the first intersection is still upcoming")
    }
    XCTAssertEqual(tracker.activeStepIndex, 1)
    XCTAssertEqual(first.offset - along, 30, accuracy: 0.2)
  }

  func testArrivalInstructionUsesDestinationAndUnknownInstructionKeepsItsBoundary() throws {
    let route = mappedRoute(
      legs: [[(0, 0), (100, 0)], [(100, 0), (100, 50)], [(100, 50), (240, 50)]],
      instructions: ["", "At a complicated junction", "The destination is on your right"]
    )
    XCTAssertEqual(route.stops.map(\.maneuver), [nil, .arrival])
    XCTAssertEqual(route.stops.map(\.sourceStep), [1, 2])
    let approach = makeRoute([(0, 0), (100, 0)]).path.length
    XCTAssertEqual(try XCTUnwrap(route.stops.first).offset, approach, accuracy: 0.01)
    XCTAssertEqual(try XCTUnwrap(route.stops.last).offset, route.path.length, accuracy: 0.2)
  }

  func testOvershootRequiresTwoFixesBeyondEachCloselySpacedTurn() {
    let route = mappedRoute(
      legs: [[(0, 0), (100, 0)], [(100, 0), (100, 14)], [(100, 14), (250, 14)], [(250, 14), (250, 150)]],
      instructions: ["", "Turn right onto Calle Uno", "Turn left onto Calle Dos", "Turn right onto Calle Tres"]
    )
    var tracker = RouteProgress(route: route)
    _ = update(&tracker, x: 10, y: 0, at: 0)
    _ = update(&tracker, x: 75, y: 0, at: 3)
    guard case .uncertain = update(&tracker, x: 100, y: 12, at: 5),
          case .uncertain = update(&tracker, x: 113, y: 14, at: 7) else {
      return XCTFail("A single fix beyond the second turn cannot expose the third")
    }
    XCTAssertEqual(tracker.upcomingManeuverIndex, 1)
    XCTAssertEqual(tracker.stepAdvancement, .crossed)
    guard case .progress(_, 2, _) = update(&tracker, x: 123, y: 14, at: 8) else {
      return XCTFail("The pair of fixes beyond the second turn permits advancing")
    }
  }

  func testAccurateFixesCanConfirmAFirstTurnBeforeReachingTheNextEightMetersAway() {
    let route = mappedRoute(
      legs: [[(0, 0), (100, 0)], [(100, 0), (100, 8)], [(100, 8), (230, 8)]],
      instructions: ["", "Turn right onto Calle Uno", "Turn left onto Calle Dos"]
    )
    var tracker = RouteProgress(route: route)
    _ = update(&tracker, x: 10, y: 0, at: 0)
    _ = update(&tracker, x: 60, y: 0, at: 3)
    _ = update(&tracker, x: 97, y: 0, at: 5)
    for (time, y) in [(6.0, 5.0), (7.0, 6.0)] {
      let jitter = fix(100, y, at: time, accuracy: 3, speed: 0)
      guard case .progress(_, 0, _) = tracker.update(jitter, now: jitter.timestamp, lastReroute: nil) else {
        return XCTFail("Stationary jitter must leave the first turn active")
      }
    }
    guard case .uncertain = update(&tracker, x: 100, y: 5, at: 8, accuracy: 3),
          case .progress(let along, 1, _) = update(&tracker, x: 100, y: 6, at: 9, accuracy: 3) else {
      return XCTFail("Two moving, accurate fixes must expose the upcoming second turn")
    }
    XCTAssertEqual(route.stops[1].offset - along, 2, accuracy: 0.1)
  }

  func testNearbyReturnLegCannotMoveGuidancePastTheNextIntersection() {
    let route = mappedRoute(
      legs: [[(0, 0), (100, 0)], [(100, 0), (100, 8)], [(100, 8), (55, 8)], [(55, 8), (55, 100)]],
      instructions: ["", "Turn right onto Calle Uno", "Turn right onto Calle Dos", "Turn left onto Calle Tres"]
    )
    var tracker = RouteProgress(route: route)
    _ = update(&tracker, x: 15, y: 0, at: 0, course: 90)
    _ = update(&tracker, x: 50, y: 0, at: 2, course: 90)
    _ = update(&tracker, x: 78, y: 0, at: 4, course: 90)
    guard case .uncertain = update(&tracker, x: 92, y: 8, at: 6, accuracy: 12) else {
      return XCTFail("Both projections are plausible and straddle the turn")
    }
    XCTAssertEqual(tracker.rejection, .ambiguous)
    XCTAssertEqual(tracker.upcomingManeuverIndex, 0)
  }

  func testRerouteReplacesVoiceAndDisplayTogetherWhileDistractionHoldsShow() async throws {
    let first = mappedRoute(legs: [[(0, 0), (100, 0)], [(100, 0), (100, 150)]],
                            instructions: ["", "Turn right onto Calle Uno"])
    let replacement = mappedRoute(legs: [[(54, -75), (100, -75)], [(100, -75), (100, -170)]],
                                  instructions: ["", "Turn left onto Calle Nueva"])
    let source = LocationFixture(.authorizedWhenInUse)
    let directions = DirectionsFixture(routes: [first])
    directions.recalculatedRoutes = [replacement]
    let voice = VoiceFixture()
    var seconds = 0.0
    let provider = MapKitNavigationProvider(location: source, directions: directions, voice: voice,
                                            now: { self.epoch.addingTimeInterval(seconds) })
    let presenter = DrivingScreenPresenter(liveNavigation: provider, now: { seconds })
    presenter.setLineLimit(30)
    provider.plan(to: destination())
    source.onLocation?(fix(0, 0, at: 0))
    await wait { provider.state.status == .preview }
    provider.start()
    defer { presenter.disconnect(); provider.stopNavigation() }
    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    var display = DrivingDisplay(fields: (1...4).map { .init(number: $0, width: 30) },
                                 hmi: .init(level: "FULL", context: "MAIN"), showAllowed: true,
                                 physicalFord: true, isRPC42: true, distraction: "DD_ON")
    presenter.updateDisplay(display)
    XCTAssertFalse(provider.voiceEnabled)
    XCTAssertTrue(provider.canUseVoice)
    provider.fordVoiceFallback = false
    XCTAssertFalse(provider.canUseVoice)
    provider.fordVoiceFallback = true
    func send(_ x: Double, _ y: Double, at time: Double) {
      seconds = time
      source.onLocation?(fix(x, y, at: time))
    }
    send(20, 0, at: 1)
    send(50, 0, at: 3)
    XCTAssertEqual(voice.instructions.last?.text, "Gira a la derecha por Calle Uno")
    send(50, -75, at: 5)
    send(52, -75, at: 6)
    send(54, -75, at: 7)
    await wait { provider.state.status == .locating }
    XCTAssertEqual(voice.resets, 2)
    XCTAssertNil(provider.state.street)
    send(70, -75, at: 8)
    XCTAssertEqual(voice.instructions.last?.text, "Gira a la izquierda por Calle Nueva")
    XCTAssertEqual(voice.instructions.last?.step, 0)
    XCTAssertEqual(try XCTUnwrap(voice.instructions.last?.distance), 30, accuracy: 0.2)
    XCTAssertTrue(frames.isEmpty)
    display.distraction = "DD_OFF"
    presenter.updateDisplay(display)
    XCTAssertFalse(provider.canUseVoice)
    XCTAssertEqual(frames.first?.lines[0].text, "30 m | Izquierda")
    XCTAssertEqual(frames.first?.lines[1].text, "Calle Nueva")
    XCTAssertFalse(provider.trace.events.contains { $0.message.contains("Calle Nueva") })
  }

  func testSmallGPSRegressionDoesNotMoveTheDisplayedPositionBackwards() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (300, 0)]))
    _ = update(&tracker, x: 10, y: 0, at: 0)
    guard case .progress(let before, _, _) = update(&tracker, x: 30, y: 0, at: 1),
          case .progress(let after, _, _) = update(&tracker, x: 25, y: 0, at: 2) else {
      return XCTFail("Expected both reliable positions to be processed")
    }
    XCTAssertEqual(after, before, accuracy: 0.1)
  }

  func testDistanceFollowsBendAndStepsAdvanceOnlyAfterTwoFixes() {
    let route = makeRoute([(0, 0), (100, 0), (100, 100)], stops: [
      .init(offset: 100, text: "Gira a la derecha", street: nil, maneuver: .right),
      .init(offset: 190, text: "Llegada", street: nil, maneuver: .arrival)
    ])
    var tracker = RouteProgress(route: route)
    _ = update(&tracker, x: 0, y: 0, at: 0)
    _ = update(&tracker, x: 35, y: 0, at: 2)
    guard case .progress(let distance, let maneuver, _) = update(&tracker, x: 70, y: 0, at: 4) else {
      return XCTFail("Expected route progress")
    }
    XCTAssertEqual(distance, 70, accuracy: 2)
    XCTAssertEqual(route.path.length - distance, 130, accuracy: 2)
    XCTAssertEqual(maneuver, 0)

    guard case .progress(_, 0, _) = update(&tracker, x: 100, y: 4, at: 6) else {
      return XCTFail("Keep the turn before clearing the intersection")
    }
    guard case .uncertain = update(&tracker, x: 100, y: 18, at: 8) else {
      return XCTFail("Hold instructions during step confirmation")
    }
    guard case .progress(let along, 1, _) = update(&tracker, x: 100, y: 24, at: 10) else {
      return XCTFail("Expected next maneuver")
    }
    XCTAssertEqual(along, 124, accuracy: 2)
  }

  func testParallelOppositeLanesUseHeadingOrReportAmbiguity() {
    let route = makeRoute([(0, 0), (35, 0), (35, 12), (0, 12)])
    var tracker = RouteProgress(route: route)
    _ = update(&tracker, x: 10, y: 0, at: 0)
    guard case .uncertain = update(&tracker, x: 20, y: 6, at: 2, accuracy: 8) else {
      return XCTFail("Parallel lanes should be ambiguous without heading")
    }
    guard case .progress(let along, _, _) = update(&tracker, x: 20, y: 6, at: 3, accuracy: 8, course: 90) else {
      return XCTFail("Reliable heading should select the eastbound leg")
    }
    XCTAssertEqual(along, 20, accuracy: 1)
  }

  func testCrossingDoesNotJumpToLaterLeg() {
    let route = makeRoute([(0, 0), (100, 0), (100, -100), (40, -100), (40, 60)])
    var tracker = RouteProgress(route: route)
    _ = update(&tracker, x: 10, y: 0, at: 0)
    guard case .progress(let along, _, _) = update(&tracker, x: 40, y: 0, at: 2) else {
      return XCTFail("Keep progress on the reachable leg")
    }
    XCTAssertEqual(along, 40, accuracy: 1)
  }

  func testPoorStaleAndOutOfOrderFixesCannotAdvance() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (200, 0)]))
    _ = update(&tracker, x: 10, y: 0, at: 0)
    guard case .unavailable = update(&tracker, x: 100, y: 0, at: 1, accuracy: 67) else {
      return XCTFail("Expected rejection of poor GPS")
    }
    guard case .ignored = update(&tracker, x: 120, y: 0, at: 0) else {
      return XCTFail("Expected rejection of an older fix")
    }
    guard case .unavailable = tracker.update(fix(120, 0, at: 2), now: epoch.addingTimeInterval(30), lastReroute: nil) else {
      return XCTFail("Expected rejection of a stale fix")
    }
    XCTAssertFalse(tracker.isFresh(at: epoch.addingTimeInterval(20)))
  }

  func testReacquisitionAfterSignalGapRequiresTwoPlausibleFixes() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (1_000, 0)]))
    _ = update(&tracker, x: 10, y: 0, at: 0)
    guard case .uncertain = update(&tracker, x: 400, y: 0, at: 30, course: 90),
          case .progress(let along, _, _) = update(&tracker, x: 419, y: 0, at: 32, course: 90) else {
      return XCTFail("Confirm the new position after a signal gap")
    }
    XCTAssertEqual(along, 419, accuracy: 2)
  }

  func testOffRouteRequiresConsistentSamplesAndRespectsCooldown() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (200, 0)]))
    _ = update(&tracker, x: 0, y: 0, at: -1)
    guard case .offRoute(_, false) = update(&tracker, x: 0, y: 60, at: 0),
          case .offRoute(_, false) = update(&tracker, x: 5, y: 60, at: 1),
          case .offRoute(_, false) = update(&tracker, x: 10, y: 60, at: 2, lastReroute: epoch) else {
      return XCTFail("Expected multiple observations and cooldown")
    }
    _ = update(&tracker, x: 0, y: 60, at: 45, lastReroute: epoch)
    _ = update(&tracker, x: 5, y: 60, at: 46, lastReroute: epoch)
    guard case .offRoute(_, true) = update(&tracker, x: 10, y: 60, at: 47, lastReroute: epoch) else {
      return XCTFail("Expected reroute after fresh consistent observations")
    }
  }

  func testArrivalRequiresTwoNearEndFixes() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (85, 0)]))
    _ = update(&tracker, x: 0, y: 0, at: 0)
    _ = update(&tracker, x: 30, y: 0, at: 2)
    _ = update(&tracker, x: 55, y: 0, at: 4)
    guard case .progress = update(&tracker, x: 77, y: 0, at: 6),
          case .arrived = update(&tracker, x: 82, y: 0, at: 8) else {
      return XCTFail("Expected confirmed arrival")
    }
  }

  func testStationaryVehicleBeyondPreviewOriginAcquiresWithoutSpeedOrCourse() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (40, 0), (80, 0), (140, 0), (250, 0)]))
    let first = fix(98, 0, at: 0, speed: 0)
    guard case .uncertain = tracker.update(first, now: first.timestamp, lastReroute: nil) else {
      return XCTFail("A position beyond the route origin must be confirmed")
    }
    XCTAssertEqual(tracker.rejection, .confirmingPosition)
    let second = fix(98, 0, at: 2, speed: -1)
    guard case .progress(let along, _, let deviation) = tracker.update(second, now: second.timestamp, lastReroute: nil) else {
      return XCTFail("A stationary or speedless sample can establish a route position")
    }
    XCTAssertEqual(along, 98, accuracy: 1)
    XCTAssertEqual(deviation, 0, accuracy: 0.25)
    XCTAssertFalse(RouteProgress.hasCourse(second))
    XCTAssertNil(tracker.rejection)
  }

  func testUsableButLessPreciseFixesCanAcquireWithExtraConfirmation() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (200, 0)]))
    for second in 0..<2 {
      guard case .uncertain = update(&tracker, x: 85, y: 0, at: Double(second), accuracy: 26) else {
        return XCTFail("A position beyond the origin needs more evidence with lower precision")
      }
      XCTAssertEqual(tracker.rejection, .confirmingPosition)
    }
    guard case .progress = update(&tracker, x: 85, y: 0, at: 2, accuracy: 26) else {
      return XCTFail("Consistent fixes within the accuracy limit can establish guidance")
    }
  }

  func testStationaryDriftDoesNotPassManeuver() {
    let route = makeRoute([(0, 0), (100, 0)], stops: [
      .init(offset: 22, text: "Gira", street: nil, maneuver: .right)
    ])
    var tracker = RouteProgress(route: route)
    for (index, x) in [19.0, 34, 36, 33].enumerated() {
      let sample = fix(x, 0, at: Double(index) * 2, accuracy: 16, speed: 0)
      guard case .progress(let along, 0, _) = tracker.update(sample, now: sample.timestamp, lastReroute: nil) else {
        return XCTFail("GPS drift must keep the current turn")
      }
      XCTAssertEqual(along, 19, accuracy: 0.25)
    }
  }

  func testMissingSpeedAllowsObservedMotionButFiltersStationaryNoise() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (100, 0)]))
    for (index, x) in [18.0, 27, 25, 45].enumerated() {
      let sample = fix(x, 0, at: Double(index) * 2, accuracy: 12, speed: -1)
      guard case .progress(let along, _, _) = tracker.update(sample, now: sample.timestamp, lastReroute: nil) else {
        return XCTFail("Missing speed should not prevent a position match")
      }
      XCTAssertEqual(along, index < 3 ? 18 : 45, accuracy: 0.5)
    }
  }

  func testRouteProjectionReportsMetersAndIgnoresClampedAdjacentEndpoints() {
    let route = makeRoute([(0, 0), (15, 0), (34, 0), (50, 0), (100, 0)])
    var tracker = RouteProgress(route: route)
    guard case .progress(let along, _, let deviation) = update(&tracker, x: 10, y: 20, at: 0, accuracy: 23) else {
      return XCTFail("Nearby points on the same straight leg must not create route ambiguity")
    }
    XCTAssertEqual(along, 10, accuracy: 0.25)
    XCTAssertEqual(deviation, 20, accuracy: 0.25)
  }

  func testInitialOffRouteSamplesDoNotTriggerRerouteBeforeAcquisition() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (250, 0)]))
    for second in 0..<5 {
      guard case .uncertain = update(&tracker, x: 20, y: 60, at: Double(second)) else {
        return XCTFail("Initial fixes cannot confirm a deviation from established guidance")
      }
      XCTAssertEqual(tracker.rejection, .acquiringAwayFromRoute)
    }
    guard case .progress = update(&tracker, x: 20, y: 0, at: 5) else {
      return XCTFail("Guidance should resume as soon as a reliable position is established")
    }
  }

  func testGPSDiagnosticsRejectAndRecoverWhileRouteRemainsActive() async throws {
    let source = LocationFixture(.authorizedWhenInUse)
    let router = DirectionsFixture(routes: [makeRoute([(0, 0), (150, 0)])])
    var clock = epoch
    let provider = MapKitNavigationProvider(location: source, directions: router, now: { clock })
    provider.plan(to: destination())
    source.onLocation?(fix(0, 0, at: 0))
    await wait { provider.state.status == .preview }
    provider.start()
    clock = epoch.addingTimeInterval(1)
    source.onLocation?(fix(10, 0, at: 1, accuracy: 67, speed: -1))
    XCTAssertEqual(provider.state.status, .weakSignal)
    XCTAssertEqual(provider.gps.horizontalAccuracy, 67)
    XCTAssertNil(provider.gps.speed)
    XCTAssertEqual(provider.gps.recentRejections.first?.reason, .poorAccuracy)

    clock = epoch.addingTimeInterval(22)
    source.onLocation?(fix(10, 0, at: 2, speed: 0))
    XCTAssertEqual(provider.state.status, .stale)
    XCTAssertEqual(provider.gps.recentRejections.first?.reason, .stale)
    XCTAssertEqual(clock.timeIntervalSince(try XCTUnwrap(provider.gps.sampleTime)), 20)
    XCTAssertEqual(provider.gps.lastCallback, clock)

    clock = epoch.addingTimeInterval(23)
    source.onLocation?(fix(10, 0, at: 23, speed: 0))
    XCTAssertEqual(provider.state.statusText, "Navegación activa")
    XCTAssertEqual(try XCTUnwrap(provider.gps.deviation), 0, accuracy: 0.25)
    XCTAssertEqual(provider.gps.horizontalAccuracy, 5)
    XCTAssertEqual(provider.gps.speed, 0)
    XCTAssertEqual(provider.gps.courseValid, false)
    XCTAssertEqual(provider.gps.accepted, 1)
    XCTAssertEqual(provider.gps.validPositions, 1)
    XCTAssertEqual(provider.gps.previewAccuracy, 5)
    XCTAssertEqual(provider.gps.rejected, 2)
    provider.reset()
  }

  func testInvalidSpeedAccuracyCannotVetoAStationaryPosition() {
    var tracker = RouteProgress(route: makeRoute([(0, 0), (200, 0)]))
    let sample = fix(20, 0, at: 0, course: 270, speed: 8, speedAccuracy: -1)
    XCTAssertFalse(RouteProgress.hasSpeed(sample))
    XCTAssertTrue(RouteProgress.hasCourse(sample))
    guard case .progress = tracker.update(sample, now: sample.timestamp, lastReroute: nil) else {
      return XCTFail("Core Location reported an invalid speed, so course cannot veto a valid position")
    }
  }

  func testPreviewFixIsSeparateAndRepeatedCallbacksCannotKeepRouteUncertaintyFresh() async {
    let source = LocationFixture(.authorizedWhenInUse)
    let router = DirectionsFixture(routes: [makeRoute([(0, 0), (200, 0)])])
    var clock = epoch
    let provider = MapKitNavigationProvider(location: source, directions: router, now: { clock })
    provider.plan(to: destination())
    source.onLocation?(fix(0, 0, at: 0, accuracy: 7, speed: 0))
    await wait { provider.state.status == .preview }
    XCTAssertEqual(provider.gps.validPositions, 1)
    XCTAssertEqual(provider.gps.previewAccuracy, 7)
    provider.start()
    XCTAssertNil(provider.gps.lastCallback)
    XCTAssertEqual(provider.gps.validPositions, 0)
    XCTAssertEqual(provider.gps.previewFixTime, epoch)

    clock = epoch.addingTimeInterval(1)
    let conflicting = fix(20, 0, at: 1, course: 270)
    source.onLocation?(conflicting)
    XCTAssertEqual(provider.state.status, .matchingRoute)
    XCTAssertEqual(provider.gps.validPositions, 1)
    XCTAssertEqual(provider.gps.accepted, 0)
    XCTAssertEqual(provider.gps.recentRejections.first?.reason, .headingConflict)

    clock = epoch.addingTimeInterval(14)
    source.onLocation?(conflicting)
    XCTAssertEqual(provider.gps.lastCallback, clock)
    XCTAssertEqual(provider.gps.validPositions, 1)
    provider.advance()
    XCTAssertEqual(provider.state.status, .stale)

    clock = epoch.addingTimeInterval(15)
    source.onLocation?(fix(20, 0, at: 15, speed: 0))
    XCTAssertEqual(provider.state.status, .running)
    XCTAssertEqual(provider.gps.accepted, 1)
    XCTAssertEqual(provider.gps.validPositions, 2)
    provider.reset()
  }

  func testReducedAccuracyAndDisabledServicesRecoverWithoutReselectingRoute() async {
    let source = LocationFixture(.authorizedWhenInUse)
    source.accuracyAuthorization = .reducedAccuracy
    let router = DirectionsFixture(routes: [makeRoute([(0, 0), (150, 0)])])
    let provider = MapKitNavigationProvider(location: source, directions: router, now: { self.epoch })
    provider.plan(to: destination())
    XCTAssertEqual(provider.state.status, .approximate)
    XCTAssertTrue(source.starts.isEmpty)
    source.servicesEnabled = false
    source.onAuthorization?()
    XCTAssertEqual(provider.state.status, .gpsDisabled)
    source.servicesEnabled = true
    source.accuracyAuthorization = .fullAccuracy
    source.onAuthorization?()
    XCTAssertEqual(provider.state.status, .locating)
    source.onLocation?(fix(0, 0, at: 0))
    await wait { provider.state.status == .preview }
    XCTAssertEqual(router.requests, [true])
    provider.reset()
  }

  func testDeniedLocationDoesNotQueryDirections() {
    let source = LocationFixture(.denied)
    let router = DirectionsFixture(routes: [])
    let provider = MapKitNavigationProvider(location: source, directions: router)
    provider.plan(to: destination())
    XCTAssertEqual(provider.state.status, .denied)
    XCTAssertEqual(router.requests.count, 0)
    XCTAssertTrue(source.starts.isEmpty)
  }

  func testPreviewAlternativesAndActiveLocationLifecycle() async {
    let route = makeRoute([(0, 0), (100, 0)], stops: [.init(offset: 95, text: "Gira", street: nil, maneuver: nil)])
    let alternative = makeRoute([(0, 0), (50, 30), (100, 0)])
    let router = DirectionsFixture(routes: [route, alternative])
    let source = LocationFixture(.authorizedWhenInUse)
    var clock = epoch
    let provider = MapKitNavigationProvider(location: source, directions: router, now: { clock })
    provider.plan(to: destination())
    XCTAssertEqual(source.starts, [false])
    source.onLocation?(fix(0, 0, at: 0))
    await wait { provider.state.status == .preview }
    XCTAssertEqual(router.requests, [true])
    XCTAssertEqual(provider.alternatives.count, 2)
    provider.select(alternative)
    XCTAssertEqual(provider.selectedRoute?.id, alternative.id)
    provider.select(route)
    provider.start()
    XCTAssertEqual(source.starts, [false, true])
    clock = epoch.addingTimeInterval(1)
    source.onLocation?(fix(15, 0, at: 1))
    XCTAssertEqual(provider.state.status, .running)
    XCTAssertNotNil(provider.arrivalEstimate)
    provider.setForeground(false)
    XCTAssertEqual(source.starts, [false, true])
    clock = epoch.addingTimeInterval(20)
    provider.setForeground(true)
    XCTAssertEqual(provider.state.status, .stale)
    XCTAssertNil(provider.state.instruction)
    XCTAssertNil(provider.arrivalEstimate)
    provider.stopNavigation()
    XCTAssertFalse(provider.isNavigating)
    XCTAssertNil(provider.selectedRoute)
    XCTAssertGreaterThan(source.stops, 0)
  }

  func testDisablingLockedNavigationStopsGPSUntilForeground() async {
    let source = LocationFixture(.authorizedWhenInUse)
    let router = DirectionsFixture(routes: [makeRoute([(0, 0), (100, 0)])])
    let provider = MapKitNavigationProvider(location: source, directions: router, now: { self.epoch })
    provider.backgroundEnabled = false
    provider.plan(to: destination())
    source.onLocation?(fix(0, 0, at: 0))
    await wait { provider.state.status == .preview }
    provider.start()
    let stops = source.stops
    provider.setForeground(false)
    XCTAssertEqual(source.stops, stops + 1)
    XCTAssertTrue(provider.isNavigating)
    XCTAssertEqual(provider.state.status, .locating)
    provider.setForeground(true)
    XCTAssertEqual(source.starts, [false, false, false])
    provider.reset()
  }

  func testFailedRouteAndParkedPreviewCancellation() async {
    let router = DirectionsFixture(routes: [])
    let source = LocationFixture(.authorizedWhenInUse)
    let provider = MapKitNavigationProvider(location: source, directions: router, now: { self.epoch })
    provider.plan(to: destination())
    source.onLocation?(fix(0, 0, at: 0))
    await wait { provider.state.status == .failed }
    XCTAssertEqual(provider.state.status, .failed)
    provider.plan(to: destination())
    source.onLocation?(fix(0, 0, at: 0))
    provider.reset()
    await Task.yield()
    XCTAssertEqual(provider.state.status, .idle)
    XCTAssertNil(provider.selectedRoute)
    XCTAssertGreaterThan(router.cancellations, 0)
  }

  func testLiveTextFallbackKeepsRealMediaAndSuppressesStaleManeuver() throws {
    let fields = (1...4).map { DrivingTextField(number: $0, width: 24, encoding: .utf8) }
    let music = NowPlayingState(title: "Canción", artist: "Artista")
    let live = NavigationState(status: .running, meters: 80, instruction: "Toma la salida",
                               street: nil, updatedAt: epoch)
    let frame = try XCTUnwrap(DrivingFrame.render(navigation: live, media: music, fields: fields))
    XCTAssertTrue(frame.lines[0].text.contains("80 m"))
    XCTAssertEqual(frame.lines[2].text, "Canción")
    XCTAssertEqual(frame.lines[3].text, "Artista")
    XCTAssertFalse(frame.lines.contains { $0.text.contains("SIM") })
    let stale = NavigationState(status: .stale, updatedAt: nil)
    let staleFrame = try XCTUnwrap(DrivingFrame.render(navigation: stale, media: music, fields: fields))
    XCTAssertEqual(staleFrame.lines[0].text, "Ubicación desactualizada")
    XCTAssertEqual(staleFrame.lines[1].text, "")
    XCTAssertEqual(staleFrame.lines.suffix(2), frame.lines.suffix(2))
    for state: RouteStatus in [.locating, .denied, .approximate, .weakSignal, .rerouting, .stale, .matchingRoute] {
      let blocked = NavigationState(status: state, maneuver: .right, meters: 80, street: "Calle",
                                    updatedAt: epoch)
      let statusFrame = try XCTUnwrap(
        DrivingFrame.render(navigation: blocked, media: music, fields: fields)
      )
      XCTAssertFalse(statusFrame.lines[0].text.contains("80 m"))
      XCTAssertEqual(statusFrame.lines[1].text, "")
      XCTAssertEqual(statusFrame.lines.suffix(2), frame.lines.suffix(2))
    }
    let compact = try XCTUnwrap(DrivingFrame.render(navigation: live, media: music,
                                                   fields: [fields[0]]))
    XCTAssertEqual(compact.layout, .compact)
    XCTAssertTrue(compact.lines[0].text.contains("Canción"))
  }

  private func makeRoute(_ points: [(Double, Double)], stops: [RouteInstruction] = []) -> NavigationRoute {
    let path = RoutePath(points: points.map { MKMapPoint(coordinate($0.0, $0.1)) })
    return .init(path: path, stops: stops, distance: path.length, travelTime: 50)
  }

  private func mappedRoute(legs: [[(Double, Double)]], instructions: [String]) -> NavigationRoute {
    let steps = zip(legs, instructions).map { leg, instruction in
      let path = makeRoute(leg).path
      return NavigationRoute.StepGeometry(points: path.points, distance: path.length, instruction: instruction)
    }
    let path = RoutePath(points: steps.flatMap(\.points))
    return NavigationRoute(path: path, steps: steps, distance: path.length, travelTime: 50)
  }

  func testPremiumVisualStatesWithIsolatedFixtures() async throws {
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let original = scene.windows.first(where: \.isKeyWindow)
    let window = UIWindow(windowScene: scene)
    let preferences = "ECO-009-visual-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: preferences))
    let destinations = SavedDestinations(defaults: defaults)
    let session = TestSession()
    let connection = ConnectionService(supportsAccessory: true) { session }
    let discovery = AccessoryDiscoveryService(source: SystemExternalAccessorySource())
    let log = PersistentLog(directory: FileManager.default.temporaryDirectory.appending(path: preferences))
    let client = MusicPlaybackStub(access: .authorized)
    let music = AppleMusicNowPlaying(client: client)
    music.refresh()
    connection.connectToFord(appID: "1234")
    session.register()
    XCTAssertEqual(connection.state, .registered)
    defer {
      window.isHidden = true
      window.rootViewController = nil
      original?.makeKeyAndVisible()
      defaults.removePersistentDomain(forName: preferences)
    }

    let artwork = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { drawing in
      UIColor(red: 0.09, green: 0.15, blue: 0.28, alpha: 1).setFill()
      drawing.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
      UIColor(red: 0.96, green: 0.42, blue: 0.56, alpha: 1).setFill()
      UIBezierPath(ovalIn: CGRect(x: 72, y: 52, width: 176, height: 176)).fill()
      UIColor(red: 0.32, green: 0.65, blue: 1, alpha: 1).setStroke()
      let ring = UIBezierPath(ovalIn: CGRect(x: 37, y: 115, width: 174, height: 127))
      ring.lineWidth = 14
      ring.stroke()
    }

    for scheme in [ColorScheme.light, .dark] {
      let name = scheme == .light ? "light" : "dark"
      let source = LocationFixture(.authorizedWhenInUse)
      let route = makeRoute([(0, 0), (350, 0), (350, 300)], stops: [
        .init(offset: 350, text: "Gira a la derecha", street: "Av. Paseo de la Reforma", maneuver: .right)
      ])
      let second = makeRoute([(0, 0), (0, 300), (350, 300)])
      let provider = MapKitNavigationProvider(location: source, directions: DirectionsFixture(routes: [route, second]),
                                              now: { self.epoch })
      func tabs(_ initialTab: EcoTab) -> ProductTabs {
        ProductTabs(connection: connection, discovery: discovery, destinations: destinations,
                    navigation: provider, music: music, log: log, initialTab: initialTab)
      }

      client.update(.init())
      await capture(tabs(.home), "\(name)-home-connected", in: window, scheme: scheme)
      await capture(tabs(.music), "\(name)-music-no-playback", in: window, scheme: scheme)

      provider.plan(to: .init(name: "Museo de Arte Moderno", item: .forCurrentLocation()))
      source.onLocation?(fix(0, 0, at: 0))
      await wait { provider.state.status == .preview }
      XCTAssertEqual(provider.alternatives.count, 2)
      await capture(tabs(.navigation), "\(name)-route-preview", in: window, scheme: scheme)

      provider.start()
      source.onLocation?(fix(10, 0, at: 0))
      XCTAssertTrue(provider.isNavigating)
      XCTAssertEqual(provider.state.maneuver, .right)
      await capture(tabs(.navigation), "\(name)-route-active", in: window, scheme: scheme)

      client.update(.init(title: "Órbita de medianoche", artist: "Estudio de prueba", playback: .playing,
                          elapsed: 72, duration: 235, artworkImage: artwork, canSeek: true))
      await capture(tabs(.home), "\(name)-home-active-mini", in: window, scheme: scheme)
      await capture(tabs(.music), "\(name)-music-playing", in: window, scheme: scheme)

      let library = NavigationStack {
        MusicLibraryScreen(music: music, loadPage: { _, _, _ in
          ([.init(id: "visual-test", title: "Órbita de medianoche", subtitle: "Estudio de prueba",
                  artwork: nil, action: .play { _ in })], false)
        })
      }
      await capture(library, "\(name)-music-library", in: window, scheme: scheme)
      XCTAssertTrue(client.commands.isEmpty)
      provider.stopNavigation()
    }
  }

  func testDestinationShortcutsPersistAndCanBeClearedIndependently() throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SavedDestinations(defaults: defaults)
    let home = SavedPlace(title: "Lugar de prueba", subtitle: "Casa", mapIdentifier: nil)
    let work = SavedPlace(title: "Lugar de prueba", subtitle: "Trabajo", mapIdentifier: nil)
    store.set(home, for: .home)
    store.set(work, for: .work)
    let restored = SavedDestinations(defaults: defaults)
    XCTAssertEqual(restored[.home], home)
    XCTAssertEqual(restored[.work], work)
    restored.set(nil, for: .home)
    XCTAssertNil(SavedDestinations(defaults: defaults)[.home])
    XCTAssertEqual(SavedDestinations(defaults: defaults)[.work], work)
  }

  private func capture<Screen: View>(_ screen: Screen, _ name: String, in window: UIWindow,
                                     scheme: ColorScheme) async {
    window.overrideUserInterfaceStyle = scheme == .light ? .light : .dark
    window.rootViewController = UIHostingController(rootView:
      screen.preferredColorScheme(scheme).environment(\.locale, Locale(identifier: "es_MX"))
    )
    window.makeKeyAndVisible()
    try? await Task.sleep(for: .milliseconds(650))
    let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
    let image = renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
    let attachment = XCTAttachment(image: image)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  private func coordinate(_ x: Double, _ y: Double) -> CLLocationCoordinate2D {
    let point = MKMapPoint(origin)
    let scale = MKMetersPerMapPointAtLatitude(origin.latitude)
    return MKMapPoint(x: point.x + x / scale, y: point.y + y / scale).coordinate
  }

  private func fix(_ x: Double, _ y: Double, at seconds: TimeInterval,
                   accuracy: Double = 5, course: Double = -1, speed: Double = 12,
                   speedAccuracy: Double = 1) -> CLLocation {
    CLLocation(coordinate: coordinate(x, y), altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5,
               course: course, courseAccuracy: 10, speed: speed, speedAccuracy: speedAccuracy,
               timestamp: epoch.addingTimeInterval(seconds))
  }

  private func update(_ tracker: inout RouteProgress, x: Double, y: Double, at seconds: TimeInterval,
                      accuracy: Double = 5, course: Double = -1, lastReroute: Date? = nil) -> RouteProgress.Update {
    let fix = fix(x, y, at: seconds, accuracy: accuracy, course: course)
    return tracker.update(fix, now: fix.timestamp, lastReroute: lastReroute)
  }

  private func destination() -> NavigationDestination {
    .init(name: "Destino de prueba", item: .forCurrentLocation())
  }

  private func wait(_ done: () -> Bool) async {
    for _ in 0..<50 {
      if done() { return }
      try? await Task.sleep(for: .milliseconds(10))
    }
  }
}

@MainActor
private final class LocationFixture: NavigationLocationSource {
  var authorization: CLAuthorizationStatus
  var accuracyAuthorization: CLAccuracyAuthorization = .fullAccuracy
  var servicesEnabled: Bool? = true
  var onLocations: (([CLLocation], Date?) -> Void)?
  var onLocation: ((CLLocation) -> Void)? { { [weak self] fix in self?.onLocations?([fix], nil) } }
  var onAuthorization: (() -> Void)?
  var onUnavailable: ((CLError.Code?) -> Void)?
  var starts: [Bool] = []
  var stops = 0
  init(_ authorization: CLAuthorizationStatus) { self.authorization = authorization }
  func refreshAvailability() {}
  func requestPermission() {}
  func start(background: Bool) { starts.append(background) }
  func stop() { stops += 1 }
}

@MainActor
private final class DirectionsFixture: NavigationRouting {
  let result: [NavigationRoute]
  var recalculatedRoutes: [NavigationRoute]?
  var requests: [Bool] = []
  var cancellations = 0
  init(routes: [NavigationRoute]) { result = routes }
  func routes(from origin: CLLocationCoordinate2D, to destination: NavigationDestination,
              alternatives: Bool) async throws -> [NavigationRoute] {
    requests.append(alternatives)
    return alternatives ? result : recalculatedRoutes ?? result
  }
  func cancel() { cancellations += 1 }
}

@MainActor
private final class VoiceFixture: NavigationSpeaking {
  var instructions: [(text: String, step: Int, distance: Double)] = []
  var resets = 0
  func follow(step: Int?) {}
  func announce(_ text: String, step: Int, distance: Double, speed: Double) {
    instructions.append((text, step, distance))
  }
  func stop() {}
  func reset() { resets += 1 }
}

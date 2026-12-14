import Combine
import ImageIO
import SmartDeviceLink
import XCTest
@testable import EcoSync

@MainActor
final class DrivingScreenTests: XCTestCase {
  private let activeDisplay = DrivingDisplay(
    fields: (1...4).map { DrivingTextField(number: $0, width: 42, encoding: .utf8) },
    hmi: .init(level: "FULL", context: "MAIN"), showAllowed: true
  )

  func testCalibrationUsesTheExactTemplateDimensionsAndEncodesAllThreeOpaqueFormats() throws {
    let signatures: [ProbeImageFormat: [UInt8]] = [
      .png: [137, 80, 78, 71, 13, 10, 26, 10], .bmp: [0x42, 0x4D], .jpeg: [0xFF, 0xD8]
    ]
    for size in [CGSize(width: 770, height: 255), CGSize(width: 370, height: 250)] {
      for format in ProbeImageFormat.allCases {
        let data = try XCTUnwrap(ProbeArt.calibration(size: size, format: format))
        XCTAssertTrue(data.starts(with: try XCTUnwrap(signatures[format])))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, Int(size.width))
        XCTAssertEqual(image.height, Int(size.height))
        XCTAssertTrue([.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo))
      }
    }
    XCTAssertNil(ProbeArt.calibration(size: .zero, format: .png))
    XCTAssertNil(ProbeArt.calibration(size: .init(width: 2_048, height: 2_048), format: .bmp))
  }

  func testRegistrationRecoveryUsesOnlyAdvertisedNames() {
    XCTAssertNil(GraphicsProbe.advertisedRestore(in: ["GRAPHIC_WITH_TEXT", "LARGE_GRAPHIC_ONLY"], isMedia: false))
    XCTAssertEqual(GraphicsProbe.advertisedRestore(in: ["NON_MEDIA", "GRAPHIC_WITH_TEXT"], isMedia: false), "NON_MEDIA")
    XCTAssertNil(GraphicsProbe.advertisedRestore(in: ["NON-MEDIA"], isMedia: true))
  }

  func testWarningInfoRetainsProtocolDetailsAndRedactsPayloads() {
    let rpc = SDLShowResponse()
    rpc.success = NSNumber(value: true)
    rpc.resultCode = .warnings
    rpc.info = "Unsupported image format PNG expected 770 x 255; mainField1: Route to private landmark"
    var result = SDLResponseSnapshot(rpc)
    XCTAssertTrue(result.accepted)
    XCTAssertNil(result.correlation)
    XCTAssertTrue(result.warning)
    XCTAssertEqual(result.info, "Unsupported image format PNG expected 770 x 255 [redactado]")

    rpc.success = NSNumber(value: false)
    rpc.resultCode = .rejected
    rpc.info = "Invalid image width 370. VIN 1FTFW1E50JFA00001"
    result = SDLResponseSnapshot(rpc)
    XCTAssertEqual(result.info, "Invalid image width 370 [redactado]")
    rpc.success = NSNumber(value: true)
    rpc.resultCode = .success
    XCTAssertNil(SDLResponseSnapshot(rpc).info)

    let sdk = SDLDiagnosticText.sdkLog("09:52:07:324 🔶 (SDL)Protocol:SDLV2ProtocolHeader:25 - Invalid packet size 42; token=private")
    XCTAssertEqual(sdk.severity, .warning)
    XCTAssertTrue(sdk.message.contains("Protocol · SDLV2ProtocolHeader:25"))
    XCTAssertTrue(sdk.message.contains("Invalid packet size 42"))
    XCTAssertFalse(sdk.message.contains("private"))
    XCTAssertEqual(SDLDiagnosticText.sdkLog("09:52:07:324 ❌ (SDL):SDLProxy:70 - RPC connection failed").severity, .error)
    let transport = SDLDiagnosticText.sdkLog("09:52:07:324 ❌ (SDL)Transport/IAP:SDLIAPTransport:70 - Protocol connection failed")
    XCTAssertEqual(transport.severity, .error)
    XCTAssertTrue(transport.message.contains("Transport/IAP · SDLIAPTransport:70"))
    XCTAssertFalse(SDLDiagnosticText.sdkLog("unformatted private value").message.contains("private"))
  }

  func testGlyphProbeUsesAnnouncedEncodingAndFallbackRequiresVerifiedGlyph() throws {
    let utf8 = DrivingTextField(number: 1, width: 18, encoding: .utf8)
    let ascii = DrivingTextField(number: 1, width: 18, encoding: .ascii)
    let arrow = ProbeGlyph(text: "→")
    XCTAssertEqual(arrow.codepoints, "U+2192")
    XCTAssertEqual(arrow.sample(in: utf8), "GLY [→]")
    XCTAssertNil(arrow.sample(in: ascii))
    XCTAssertEqual(ProbeGlyph(text: ">").sample(in: ascii), "GLY [>]")
    XCTAssertNil(ProbeGlyph(text: "█").sample(in: .init(number: 2, width: 18, encoding: .latin1)))

    let nav = NavigationState(status: .running, maneuver: .right, meters: 50, updatedAt: nil)
    let fields = [utf8, .init(number: 2, width: 18)]
    let normal = try XCTUnwrap(DrivingFrame.render(navigation: nav, media: .init(), fields: fields))
    XCTAssertEqual(normal.lines.first?.text, "50 m | Derecha")
    let verified = try XCTUnwrap(DrivingFrame.render(navigation: nav, media: .init(), fields: fields, verifiedGlyphs: ["→"]))
    XCTAssertEqual(verified.lines.first?.text, "50 m → Derecha")
    let unsupported = try XCTUnwrap(DrivingFrame.render(navigation: nav, media: .init(),
                                                    fields: [ascii, fields[1]], verifiedGlyphs: ["→"]))
    XCTAssertEqual(unsupported.lines.first?.text, "50 m | Derecha")
  }

  func testFourAdvertisedFieldsRemainInTheirRolesWhenNarrowAndGlyphsAreVerified() throws {
    let fields = [DrivingTextField(number: 1, width: 16, encoding: .utf8),
                  .init(number: 2, width: 12, encoding: .utf8),
                  .init(number: 3, width: 12, encoding: .utf8),
                  .init(number: 4, width: 10, encoding: .utf8)]
    let nav = NavigationState(status: .running, maneuver: .slightRight, meters: 140,
                              instruction: "Vía del usuario", street: "Calle Privada", updatedAt: nil)
    let music = NowPlayingState(title: "Pista privada", artist: "Nombre privado")
    let frame = try XCTUnwrap(DrivingFrame.render(navigation: nav, media: music, fields: fields,
                                                 verifiedGlyphs: ["↗"], verifiedMusicGlyphs: ["♫"]))
    XCTAssertEqual(frame.layout, .standard)
    XCTAssertEqual(frame.lines.map(\.id), [1, 2, 3, 4])
    XCTAssertEqual(frame.lines[0].text, "140 m ↗ Derecha")
    XCTAssertTrue(frame.lines[1].text.hasPrefix("Calle Pri"))
    XCTAssertTrue(frame.lines[2].text.hasPrefix("♫ Pista"))
    XCTAssertTrue(frame.lines[3].text.hasPrefix("Nombre"))
    let logs = frame.diagnosticPayload(navigation: nav, media: music)
    XCTAssertTrue(logs.contains("140 m ↗ Derecha"))
    for privateText in ["Calle", "Pista", "Nombre", "Vía"] { XCTAssertFalse(logs.contains(privateText)) }
    XCTAssertTrue(logs.contains("mainField4="))
  }

  func testGlyphCalibrationPersistsByFieldProfileAndAnnouncedLayout() throws {
    let label = "EcoSyncGlyphTest-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: label))
    defer { defaults.removePersistentDomain(forName: label) }
    let fields: [DrivingTextField] = [.init(number: 1, width: 18, encoding: .utf8),
                                     .init(number: 3, width: 18, encoding: .utf8)]
    let scope = GlyphCalibrationStore.scope(isMedia: false, fields: fields)
    let otherProfile = GlyphCalibrationStore.scope(isMedia: true, fields: fields)
    let store = GlyphCalibrationStore(defaults: defaults)
    store.save(.init(fields: [1: ["→"], 3: ["♫", "private track"]], enabled: true), scope: scope)
    let reloaded = GlyphCalibrationStore(defaults: defaults)
    XCTAssertEqual(reloaded.load(scope).fields, [1: ["→"], 3: ["♫"]])
    XCTAssertTrue(reloaded.load(scope).enabled)
    XCTAssertTrue(reloaded.load(otherProfile).fields.isEmpty)
    XCTAssertTrue(reloaded.load(GlyphCalibrationStore.scope(isMedia: false, fields: [fields[0]])).fields.isEmpty)
  }

  func testSDKSerializationPreservesFixedProbePayloadIncludingSlashAndSpaces() throws {
    let show = SDLShow()
    show.mainField1 = "GLY [\\]"
    show.mainField2 = "|I I  X|"
    show.mainField3 = "GLY [♫]"
    show.mainField4 = ""
    let parameters = EcoSyncSDLSerializedParameters(show)
    XCTAssertEqual(parameters["mainField1"] as? String, "GLY [\\]")
    XCTAssertEqual(parameters["mainField2"] as? String, "|I I  X|")
    XCTAssertEqual(parameters["mainField3"] as? String, "GLY [♫]")
    XCTAssertEqual(parameters["mainField4"] as? String, "")
    XCTAssertNil(parameters["softButtons"])
    XCTAssertNil(parameters["mediaClock"])
  }

  func testRegistrationRecoveryKeepsFourSecondCooldownAfterParkedShow() {
    var seconds = 10.0
    var frames: [DrivingFrame] = []
    let presenter = DrivingScreenPresenter(now: { seconds })
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames.count, 1)
    seconds = 14
    XCTAssertTrue(presenter.suspendForGraphics())
    XCTAssertTrue(presenter.reserveGraphicsShow())
    presenter.disconnect()
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    seconds = 15
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames.count, 1)
    seconds = 18
    presenter.flush()
    XCTAssertEqual(frames.count, 2)
    XCTAssertEqual(frames.last?.lines.map(\.id), [1, 2, 3, 4])
    presenter.disconnect()
  }

  func testIsolatedGraphicDoesNotShowAfterLayoutRejectionOrFailedUpload() {
    var trial = ParkedGraphicTrial()
    let rejected = trial.begin()
    XCTAssertTrue(trial.layoutFinished(ticket: rejected, accepted: false, receivedResponse: true))
    XCTAssertFalse(trial.mayNeedLayoutRecovery)
    XCTAssertNil(trial.beginShow())

    let failedUpload = trial.begin()
    XCTAssertTrue(trial.layoutFinished(ticket: failedUpload, accepted: true, receivedResponse: true))
    XCTAssertTrue(trial.mayNeedLayoutRecovery)
    XCTAssertTrue(trial.uploadFinished(ticket: failedUpload, filename: nil))
    XCTAssertNil(trial.beginShow())
  }

  func testDisconnectedTrialRejectsStaleUploadAndShowCallbacks() {
    var trial = ParkedGraphicTrial()
    let disconnected = trial.begin()
    XCTAssertTrue(trial.layoutFinished(ticket: disconnected, accepted: true, receivedResponse: true))
    trial = ParkedGraphicTrial()
    let replacement = trial.begin()
    XCTAssertTrue(trial.layoutFinished(ticket: replacement, accepted: true, receivedResponse: true))
    XCTAssertFalse(trial.uploadFinished(ticket: disconnected, filename: "old.png"))
    XCTAssertNil(trial.beginShow())
    XCTAssertTrue(trial.uploadFinished(ticket: replacement, filename: "exact.png"))
    XCTAssertEqual(trial.beginShow(), "exact.png")
    XCTAssertFalse(trial.showFinished(ticket: disconnected, accepted: true))
    XCTAssertTrue(trial.showFinished(ticket: replacement, accepted: true))
    XCTAssertEqual(trial.phase, .awaitingObservation)
  }

  func testUnknownLayoutStateRequiresRecoveryAndPresenterKeepsNewTextPending() {
    var trial = ParkedGraphicTrial()
    let ticket = trial.begin()
    XCTAssertTrue(trial.layoutFinished(ticket: ticket, accepted: false, receivedResponse: false))
    XCTAssertTrue(trial.mayNeedLayoutRecovery)
    XCTAssertTrue(trial.layoutIsUnknown)
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), interval: 0)
    var frames = 0
    presenter.connect { _, done in frames += 1; done(nil) }
    presenter.updateDisplay(activeDisplay)
    XCTAssertTrue(presenter.suspendForGraphics())
    XCTAssertTrue(presenter.graphicsOwnsDisplay)
    presenter.nextTrack()
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames, 1)
    presenter.disconnect()
    XCTAssertFalse(presenter.graphicsOwnsDisplay)
  }

  func testDashboardHasDistinctManeuversAndMusicNotePNG() throws {
    let maneuvers: [Maneuver?] = [.straight, .slightLeft, .left, .slightRight, .right, .uTurn, .arrival, nil]
    let size = CGSize(width: 80, height: 80)
    let arrows = try maneuvers.map {
      try XCTUnwrap(ProbeArt.drivingIcon(DrivingIcon($0), size: size).pngData())
    }
    let note = try XCTUnwrap(ProbeArt.drivingIcon(.music, size: size).pngData())
    XCTAssertEqual(Set(arrows + [note]).count, 9)
    let nav = NavigationState(status: .running, maneuver: .right, meters: 350, street: "Av. Morelos",
                              updatedAt: nil)
    let media = NowPlayingState(title: "Pista", artist: "Artista", elapsed: 72, duration: 225)
    let panel = DrivingVisualContent(navigation: nav, media: media, at: 0)
    XCTAssertEqual(panel.icon, .right)
    XCTAssertEqual(panel.navigation, "350 m | Derecha")
    XCTAssertEqual(panel.detail, "Av. Morelos")
    XCTAssertEqual(panel.time, "01:12 / 03:45")
    let dashboard = ProbeArt.dashboard(panel, size: CGSize(width: 192, height: 96))
    XCTAssertEqual(dashboard.cgImage?.width, 192)
    XCTAssertEqual(dashboard.cgImage?.height, 96)
    XCTAssertNotNil(dashboard.pngData())
    var different = nav
    different.maneuver = .left
    let changed = DrivingVisualContent(navigation: different, media: media, at: 0)
    XCTAssertNotEqual(dashboard.pngData(), ProbeArt.dashboard(changed, size: dashboard.size).pngData())
  }

  func testVisualStrategyFallsBackOnPNGAndEffectiveDimensions() {
    let options: [ProbeTemplate] = [.textWithGraphic, .graphicWithText, .largeGraphic]
    XCTAssertEqual(DrivingVisualMode.candidates(templates: options, pngSupported: true, size: .init(width: 192, height: 96)),
                   [.largeGraphic, .graphicWithText, .textWithGraphic])
    XCTAssertEqual(DrivingVisualMode.candidates(templates: options, pngSupported: true, size: .init(width: 1000, height: 100)),
                   [.graphicWithText, .textWithGraphic])
    XCTAssertEqual(DrivingVisualMode.candidates(templates: options, pngSupported: false, size: nil), [])
    XCTAssertEqual(DrivingVisualMode.candidates(templates: [.largeGraphic], pngSupported: true, size: nil), [])
  }

  func testHybridKeepsBothMediaFieldsAndTextFallbackKeepsFourRows() throws {
    let nav = NavigationState(status: .running, maneuver: .slightRight, meters: 150,
                              instruction: "Gira levemente a la derecha", updatedAt: nil)
    let media = NowPlayingState(title: "Una pista de título bastante largo", artist: "Artista de nombre extenso")
    let fields = (1...4).map { DrivingTextField(number: $0, width: 18) }
    let hybrid = try XCTUnwrap(DrivingFrame.renderVisual(mode: .hybrid, navigation: nav, media: media,
                                 fields: Array(fields.prefix(3)), uptime: 0))
    XCTAssertEqual(hybrid.artwork, .icon(.slightRight))
    XCTAssertTrue(hybrid.lines[1].text.hasPrefix("Una pista"))
    XCTAssertTrue(hybrid.lines[2].text.hasPrefix("Artista"))
    XCTAssertTrue(hybrid.lines.allSatisfy { $0.text.count <= 18 })
    let text = try XCTUnwrap(DrivingFrame.renderVisual(mode: .text, navigation: nav, media: media,
                                fields: fields, uptime: 0))
    XCTAssertEqual(text.mode, .text)
    XCTAssertEqual(text.lines.count, 4)
    XCTAssertEqual(text.lines[1].text, "")
    XCTAssertTrue(text.lines[2].text.hasSuffix("..."))
    XCTAssertTrue(text.lines[3].text.hasSuffix("..."))
  }

  func testMarqueeStepsStayLocalAndCannotDelayNavigation() throws {
    let nav = SimulatedNavigationProvider()
    var clock: TimeInterval = 0
    let presenter = DrivingScreenPresenter(navigation: nav, now: { clock })
    defer { presenter.disconnect(); presenter.reset() }
    let long = "Gira a la derecha por una avenida extensa"
    XCTAssertEqual(DrivingMarquee.window(long, width: 8, step: 0), "Gira a l")
    XCTAssertEqual(DrivingMarquee.window(long, width: 8, step: 3), "ira a la")
    XCTAssertEqual(DrivingMarquee.window("Corto", width: 8, step: 3), "Corto")
    nav.start()
    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    presenter.useVisualMode(.composite)
    for step in 0...12 { _ = DrivingMarquee.window(long, width: 8, step: step) }
    XCTAssertEqual(frames.count, 1)

    let old = try XCTUnwrap(presenter.preview)
    for _ in 0..<7 { nav.advance() }
    presenter.setLineLimit(24)
    XCTAssertNil(presenter.latestFrame(for: old))
    clock = 4
    presenter.flush()
    XCTAssertEqual(frames.count, 2)
    guard case .panel(let panel) = frames.last?.artwork else { return XCTFail("Expected a driving panel") }
    XCTAssertEqual(panel.icon, .straight)
    XCTAssertEqual(presenter.showStatus.lastAcceptedMode, .composite)
  }

  func testVisualRejectionRestoresTextAndReconnectUsesLatestState() {
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), interval: 0)
    defer { presenter.disconnect() }
    var frames: [DrivingFrame] = []
    var errors: [String] = []
    presenter.connect(onVisualFailure: { reason in
      errors.append(reason)
      presenter.useVisualMode(.text)
      presenter.resumeAfterGraphics()
    }) { frame, done in
      frames.append(frame)
      done(frame.mode == .composite ? .init(message: "PNG sin respuesta", dispatched: false) : nil)
    }
    presenter.updateDisplay(activeDisplay)
    presenter.useVisualMode(.composite)
    XCTAssertEqual(frames.map(\.mode), [.text, .composite, .text])
    XCTAssertEqual(errors, ["PNG sin respuesta"])
    XCTAssertEqual(presenter.showStatus.lastAcceptedMode, .text)
    presenter.disconnect()
    presenter.nextTrack()
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames.last?.mode, .text)
    XCTAssertTrue(frames.last?.lines[2].text.contains("Camino de") == true)
  }

  func testPlaybackTimingRequiresBothFiniteValues() {
    XCTAssertNil(NowPlayingState(title: "Pista", elapsed: 72).timeLabel(at: 72))
    XCTAssertNil(NowPlayingState(elapsed: .nan, duration: 225).timeLabel(at: 72))
    XCTAssertNil(NowPlayingState(elapsed: 72, duration: .infinity).timeLabel(at: 72))
    XCTAssertEqual(NowPlayingState(playback: .playing, elapsed: 70, duration: 225, sampledAt: 100)
      .timeLabel(at: 102), "01:12 / 03:45")
    XCTAssertEqual(NowPlayingState(playback: .paused, elapsed: 72, duration: 225, sampledAt: 100)
      .timeLabel(at: 120), "01:12 / 03:45")
  }

  func testGraphicsProbeSuspendsTextAndResendsLatestFrameOnRestore() {
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), interval: 0)
    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames.count, 1)
    XCTAssertTrue(presenter.suspendForGraphics())

    presenter.nextTrack()
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames.count, 1)
    XCTAssertTrue(presenter.outputStatus.contains("prueba gráfica"))

    let latest = presenter.preview
    presenter.resumeAfterGraphics()
    XCTAssertEqual(frames.count, 2)
    XCTAssertEqual(frames.last, latest)
  }

  func testGraphicsProbeWaitsForTextAlreadyInFlightAndResetsOnDisconnect() {
    let presenter = DrivingScreenPresenter(interval: 0)
    var complete: ((DrivingShowFailure?) -> Void)?
    presenter.connect { _, done in complete = done }
    presenter.updateDisplay(activeDisplay)

    XCTAssertFalse(presenter.suspendForGraphics())
    complete?(nil)
    XCTAssertTrue(presenter.suspendForGraphics())
    presenter.disconnect()

    var restored = 0
    presenter.connect { _, done in restored += 1; done(nil) }
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(restored, 1)
  }

  func testProbePNGDimensionsAndDistinctIcons() throws {
    let size = ProbeArt.size(advertised: CGSize(width: 640, height: 320), composite: false)
    XCTAssertEqual(size, CGSize(width: 320, height: 160))
    XCTAssertEqual(ProbeArt.size(advertised: nil, composite: false), CGSize(width: 64, height: 64))
    let files = try ProbeIcon.allCases.map { icon in
      let image = ProbeArt.icon(icon, size: size)
      XCTAssertEqual(image.cgImage?.width, Int(size.width))
      XCTAssertEqual(image.cgImage?.height, Int(size.height))
      return try XCTUnwrap(image.pngData())
    }
    XCTAssertEqual(Set(files).count, 5)
    let composite = ProbeArt.composite(["350 m | Derecha", "SIM Calle", "Demo Pista", "Artista"], size: size)
    XCTAssertEqual(composite.cgImage?.width, Int(size.width))
    XCTAssertNotNil(composite.pngData())
  }

  func testTrackAndManeuverChangesPreserveTheOtherSection() throws {
    let navigation = SimulatedNavigationProvider()
    let presenter = DrivingScreenPresenter(navigation: navigation, media: SimulatedNowPlayingProvider())
    presenter.setLineLimit(30)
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

  func testAppleMusicExternalTrackChangePreservesNavigationAndReconnectRestoresLatestMedia() throws {
    let client = MusicPlaybackStub(access: .authorized)
    client.snapshot = .init(title: "Primera", artist: "Artista A", playback: .playing)
    let presenter = DrivingScreenPresenter(navigation: SimulatedNavigationProvider(), appleMusicClient: client, interval: 0)
    presenter.start()
    defer { presenter.reset() }
    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    let initial = try XCTUnwrap(frames.last)
    XCTAssertEqual(initial.lines[0].text, "350 m | Derecha")
    XCTAssertTrue(initial.lines[1].text.contains("Av. Plan"))
    XCTAssertEqual(initial.lines[2].text, "Primera")

    client.update(.init(title: "Segunda", artist: "Artista B", playback: .paused))
    XCTAssertEqual(presenter.media.playback, .paused)
    let changed = try XCTUnwrap(frames.last)
    XCTAssertEqual(changed.lines.prefix(2), initial.lines.prefix(2))
    XCTAssertEqual(changed.lines[2].text, "Segunda")
    XCTAssertEqual(changed.lines[3].text, "Artista B")

    presenter.disconnect()
    client.update(.init(title: "Una pista muy larga de prueba", artist: "Artista C", playback: .playing))
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    let restored = try XCTUnwrap(frames.last)
    XCTAssertEqual(restored.lines[3].text, "Artista C")
    XCTAssertTrue(restored.lines.allSatisfy { $0.text.utf16.count <= 18 })
    presenter.setLineLimit(22)
    XCTAssertEqual(presenter.lineLimit, 22)
    XCTAssertTrue(restored.lines[2].text.hasSuffix("..."))
    XCTAssertNotEqual(presenter.preview?.lines[2], restored.lines[2])
  }

  func testDeniedMusicAccessClearsMetadataAndDisablesCommands() async {
    let client = MusicPlaybackStub(access: .notDetermined)
    client.snapshot = .init(title: "Información privada", artist: "Artista")
    let presenter = DrivingScreenPresenter(appleMusicClient: client)
    await presenter.requestMusicAccess()

    XCTAssertEqual(presenter.musicAccess, .denied)
    XCTAssertFalse(presenter.hasAuthorizedMusic)
    XCTAssertNil(presenter.media.title)
    XCTAssertEqual(client.observationCount, 0)
    presenter.nextTrack()
    XCTAssertTrue(client.commands.isEmpty)

  }

  func testRuntimePresenterStartsWithRealNavigationAndAnEmptyAuthorizedMusicQueue() {
    let client = MusicPlaybackStub(access: .authorized)
    let presenter = DrivingScreenPresenter(appleMusicClient: client)
    XCTAssertEqual(presenter.navigation.status, .idle)
    XCTAssertEqual(presenter.liveNavigation.alternatives.count, 0)
    XCTAssertEqual(presenter.media, .init())
    XCTAssertEqual(client.observationCount, 1)
    presenter.togglePlayback()
    XCTAssertTrue(client.commands.isEmpty)

    client.update(.init(title: "Pista del sistema", playback: .playing))
    XCTAssertEqual(presenter.media.title, "Pista del sistema")
    client.update(.init())
    XCTAssertNil(presenter.media.title)
  }

  func testForegroundRefreshPicksUpPermissionAndSeeksOnlyFiniteSeekableTracks() async {
    let client = MusicPlaybackStub(access: .denied)
    let presenter = DrivingScreenPresenter(appleMusicClient: client)
    XCTAssertEqual(presenter.musicAccess, .denied)
    client.access = .authorized
    client.snapshot = .init(title: "Grabación", elapsed: 25, duration: 99, canSeek: true)
    presenter.setForeground(true)
    XCTAssertEqual(presenter.musicAccess, .authorized)
    presenter.appleMusic.seek(to: .nan)
    XCTAssertTrue(client.commands.isEmpty)
    presenter.appleMusic.seek(to: 200)
    for _ in 0..<20 where client.commands.isEmpty { await Task.yield() }
    XCTAssertEqual(client.commands, [.seek(99)])
  }

  func testSystemMusicAdapterCanBeReadWithoutPromptingForAuthorization() {
    let client = MusicKitSystemPlaybackClient()
    let snapshot = client.snapshot
    if client.access != .authorized {
      XCTAssertEqual(snapshot, NowPlayingState())
    }
  }

  func testAuthorizedControlsUseSystemPlayerAndReportErrors() async {
    let client = MusicPlaybackStub(access: .authorized)
    client.snapshot = .init(title: "Primera", artist: "Artista A", playback: .paused)
    let presenter = DrivingScreenPresenter(appleMusicClient: client)

    let played = expectation(description: "System player reports playing")
    let playback = presenter.$media
      .filter { $0.playback == .playing }.prefix(1).sink { _ in played.fulfill() }
    presenter.togglePlayback()
    await fulfillment(of: [played], timeout: 2)
    XCTAssertEqual(client.commands, [.toggle])
    playback.cancel()

    let failed = expectation(description: "System player reports a command failure")
    let error = presenter.$musicMessage.compactMap { $0 }.prefix(1).sink { _ in failed.fulfill() }
    client.shouldFail = true
    presenter.previousTrack()
    await fulfillment(of: [failed], timeout: 2)
    XCTAssertEqual(client.commands, [.toggle, .previous])
    error.cancel()
  }

  func testSDLMediaTypeDerivesLegacyMediaFlagWithoutChangingEmulator() {
    let media = SmartDeviceLinkSession.lifecycleConfiguration(for: .vehicle(appID: "1234"))
    XCTAssertEqual(media.appType, .media)
    XCTAssertTrue(media.isMedia)
    XCTAssertFalse(media.tcpDebugMode)
    let registration = SDLRegisterAppInterface(lifecycleConfiguration: media)
    XCTAssertEqual(registration.appHMIType, [.media])
    XCTAssertEqual(registration.isMediaApplication, NSNumber(value: true))
    let standard = SmartDeviceLinkSession.lifecycleConfiguration(for: .vehicle(appID: "1234", profile: .standard))
    XCTAssertFalse(standard.isMedia)
    let emulator = SmartDeviceLinkSession.lifecycleConfiguration(for: .emulator(host: "localhost", port: 12345))
    XCTAssertFalse(emulator.isMedia)
    XCTAssertTrue(emulator.tcpDebugMode)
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
    XCTAssertTrue(compact.lines[0].text.hasPrefix("350"))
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
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), now: { clock })
    presenter.setLineLimit(30)
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    presenter.flush()
    presenter.nextTrack()
    presenter.nextTrack()
    XCTAssertEqual(frames.count, 1)
    clock = 1
    presenter.flush()
    XCTAssertEqual(frames.count, 1)
    clock = 4
    presenter.flush()
    presenter.flush()
    XCTAssertEqual(frames.count, 2)
    XCTAssertTrue(frames.last?.lines[2].text.contains("Luces de la ciudad") == true)
    presenter.disconnect()
  }

  func testWaitsForForegroundAndPermissionAndRestoresOnReentry() {
    var frames: [DrivingFrame] = []
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), interval: 0)
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(.init(fields: activeDisplay.fields, hmi: .init(level: "BACKGROUND", context: "MAIN"), showAllowed: true))
    presenter.nextTrack()
    presenter.updateDisplay(.init(fields: activeDisplay.fields, hmi: .init(level: "FULL", context: "MAIN"), showAllowed: false))
    XCTAssertTrue(frames.isEmpty)
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames.count, 1)
    presenter.updateDisplay(.init(fields: activeDisplay.fields, hmi: .init(level: "BACKGROUND", context: "MAIN"), showAllowed: true))
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(frames.count, 2)
    XCTAssertEqual(frames.first, frames.last)
  }

  func testRPC42FullDispatchesFromWireMainInsteadOfTheUninitializedSDKGetter() throws {
    let notification = SDLOnHMIStatus()
    notification.parameters["hmiLevel"] = "FULL"
    notification.parameters["systemContext"] = "MAIN"
    notification.parameters["audioStreamingState"] = "NOT_AUDIBLE"
    let hmi = try XCTUnwrap(SmartDeviceLinkSession.drivingStatus(from: notification))
    XCTAssertEqual(hmi.context, "MAIN")
    let presenter = DrivingScreenPresenter(interval: 0)
    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }

    presenter.updateDisplay(.init(fields: activeDisplay.fields, hmi: hmi, showAllowed: true, isRPC42: true))

    XCTAssertEqual(frames.count, 1)
    XCTAssertEqual(frames.first?.lines.count, 4)
  }

  func testRPC42MissingContextRequiresKnownDistractionOffAndNoPriorBlockingContext() throws {
    let notification = SDLOnHMIStatus()
    notification.parameters["hmiLevel"] = "FULL"
    let hmi = try XCTUnwrap(SmartDeviceLinkSession.drivingStatus(from: notification))
    XCTAssertNil(hmi.context)
    var display = DrivingDisplay(fields: activeDisplay.fields, hmi: hmi, showAllowed: true, isRPC42: true)
    XCTAssertFalse(display.blockers.isEmpty)
    display.distraction = "DD_OFF"
    XCTAssertTrue(display.blockers.isEmpty)
    display.lastExplicitContext = "MENU"
    XCTAssertFalse(display.blockers.isEmpty)
    display.lastExplicitContext = nil
    display.distraction = "DD_ON"
    display.isRPC42 = false
    XCTAssertEqual(display.blockers.count, 2)
  }

  func testFullUnknownOrObscuredContextAndDistractionStillBlockShow() {
    for context in ["MENU", "VRSESSION", "ALERT", "HMI_OBSCURED", "UNRECOGNIZED"] {
      let display = DrivingDisplay(fields: activeDisplay.fields,
        hmi: .init(level: "FULL", context: context), showAllowed: false,
        isRPC42: true, distraction: "DD_ON")
      XCTAssertEqual(display.blockers.count, 3, context)
    }
    let display = DrivingDisplay(fields: activeDisplay.fields,
      hmi: .init(level: "FULL", context: "MAIN"), showAllowed: true,
      showTextPermissions: [.allowed, .allowed, .allowed, .allowed], isRPC42: true, distraction: "DD_ON")
    XCTAssertEqual(display.blockers, ["Restricción de distracción SDL: DD_ON"])
    XCTAssertTrue(display.passiveEligibility.contains("falta autorización de Ford"))
  }

  func testSDKPermissionNotificationDistinguishesDenialAndOmission() throws {
    let notification = SDLOnPermissionsChange()
    notification.parameters["permissionItem"] = [
      ["rpcName": "Show", "hmiPermissions": ["allowed": ["FULL"]],
       "parameterPermissions": ["allowed": ["mainField1"], "userDisallowed": ["mainField2"]]],
      ["rpcName": "ShowConstantTBT", "hmiPermissions": ["allowed": [], "userDisallowed": ["FULL"]]],
      ["rpcName": "UpdateTurnList", "hmiPermissions": ["allowed": ["LIMITED"]]]
    ]
    let result = SDLReportedPermissions.updates(from: notification)
    let show = try XCTUnwrap(result["Show"])
    XCTAssertEqual(show.hmi.evidence(for: "FULL"), .allowed)
    XCTAssertEqual(show.parameters.evidence(for: "mainField1"), .allowed)
    XCTAssertEqual(show.parameters.evidence(for: "mainField2"), .denied)
    XCTAssertEqual(show.parameters.evidence(for: "mainField3"), .notListed)
    XCTAssertEqual(result["ShowConstantTBT"]?.hmi.evidence(for: "FULL"), .denied)
    XCTAssertEqual(result["ShowConstantTBT"]?.parameters.evidence(for: "navigationText1"), .unknown)
    XCTAssertEqual(result["UpdateTurnList"]?.hmi.evidence(for: "FULL"), .notListed)
    XCTAssertNil(result["SendLocation"])
  }

  func testExplicitlyDeniedFieldsAreOmittedWithoutShiftingOtherFields() {
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider())
    var frame: DrivingFrame?
    presenter.connect { value, done in frame = value; done(nil) }
    defer { presenter.disconnect() }
    presenter.updateDisplay(.init(fields: activeDisplay.fields, hmi: activeDisplay.hmi, showAllowed: true,
                                  showTextPermissions: [.allowed, .denied, .unknown, .notListed]))
    XCTAssertEqual(frame?.lines.map(\.id), [1, 3, 4])
  }

  func testDisconnectRestoresLatestFrameAndIgnoresOldReply() {
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), interval: 0)
    presenter.setLineLimit(30)
    var oldReply: ((DrivingShowFailure?) -> Void)?
    presenter.connect { _, done in oldReply = done }
    presenter.updateDisplay(activeDisplay)
    presenter.disconnect()
    presenter.nextTrack()

    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    oldReply?(.init(message: "Respuesta antigua"))
    XCTAssertEqual(frames.count, 1)
    XCTAssertTrue(frames[0].lines[2].text.contains("Camino de regreso"))
    XCTAssertEqual(presenter.outputStatus, "Plantilla predeterminada de SYNC")
  }

  func testTransientShowRejectionDoesNotLatchDuringContinuousInput() {
    var clock: TimeInterval = 0
    var frames: [DrivingFrame] = []
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), now: { clock })
    presenter.setLineLimit(30)
    presenter.connect { frame, done in
      frames.append(frame)
      done(frames.count == 1
        ? .fromSDL(code: "TOO_MANY_PENDING_REQUESTS", receivedResponse: true) : nil)
    }
    presenter.updateDisplay(activeDisplay)
    presenter.nextTrack()
    clock = 1
    presenter.nextTrack()
    clock = 4
    presenter.flush()
    XCTAssertEqual(frames.count, 2)
    XCTAssertTrue(frames.last?.lines[2].text.contains("Luces de la") == true)
    presenter.disconnect()
  }

  func testMissingShowResponseRetriesNewestFrameAndIgnoresLateCompletion() async {
    var clock: TimeInterval = 0
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), interval: 0, responseTimeout: 0.01, now: { clock })
    presenter.setLineLimit(30)
    defer { presenter.disconnect() }
    var frames: [DrivingFrame] = []
    var completions: [(DrivingShowFailure?) -> Void] = []
    presenter.connect { frame, done in frames.append(frame); completions.append(done) }
    presenter.updateDisplay(activeDisplay)
    presenter.nextTrack()
    presenter.nextTrack()
    for _ in 0..<50 where presenter.showStatus.timedOut == 0 {
      try? await Task.sleep(for: .milliseconds(5))
    }
    XCTAssertEqual(presenter.showStatus.timedOut, 1)
    clock = 2
    presenter.flush()
    XCTAssertEqual(frames.count, 2)
    XCTAssertTrue(frames.last?.lines[2].text.contains("Luces de la ciudad") == true)
    completions.first?(nil)
    XCTAssertEqual(presenter.showStatus.accepted, 0)
    completions.last?(nil)
    XCTAssertEqual(presenter.showStatus.accepted, 1)
    XCTAssertNotNil(presenter.showStatus.lastAcceptedAt)
  }

  func testThrottledFrameFlushesWithoutFurtherProviderEvents() async {
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), interval: 0.04)
    defer { presenter.disconnect() }
    presenter.setLineLimit(30)
    var frames: [DrivingFrame] = []
    presenter.connect { frame, done in frames.append(frame); done(nil) }
    presenter.updateDisplay(activeDisplay)
    presenter.nextTrack()
    presenter.nextTrack()
    XCTAssertEqual(frames.count, 1)
    for _ in 0..<50 where frames.count == 1 {
      try? await Task.sleep(for: .milliseconds(5))
    }
    XCTAssertEqual(frames.count, 2)
    XCTAssertTrue(frames.last?.lines[2].text.contains("Luces de la ciudad") == true)
  }

  func testGraphicsAndTextShareShowCooldown() {
    var clock: TimeInterval = 0
    let presenter = DrivingScreenPresenter(now: { clock })
    defer { presenter.disconnect() }
    var frames = 0
    presenter.connect { _, done in frames += 1; done(nil) }
    presenter.updateDisplay(activeDisplay)
    XCTAssertTrue(presenter.suspendForGraphics())
    XCTAssertFalse(presenter.reserveGraphicsShow())
    clock = 4
    XCTAssertTrue(presenter.reserveGraphicsShow())
    XCTAssertFalse(presenter.reserveGraphicsShow())
    presenter.resumeAfterGraphics()
    XCTAssertEqual(frames, 1)
    clock = 8
    presenter.flush()
    XCTAssertEqual(frames, 2)
  }

  func testRejectionSuspendsTrafficUntilTheDisplayContextChanges() {
    let presenter = DrivingScreenPresenter(media: SimulatedNowPlayingProvider(), interval: 0)
    var calls = 0
    presenter.connect { _, done in
      calls += 1
      done(.init(message: "Show no se aplicó (DISALLOWED)."))
    }
    presenter.updateDisplay(activeDisplay)
    presenter.nextTrack()
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(calls, 1)
    XCTAssertTrue(presenter.outputStatus.contains("DISALLOWED"))
    presenter.updateDisplay(.init(fields: activeDisplay.fields, hmi: .init(level: "BACKGROUND", context: "MAIN"), showAllowed: true))
    presenter.updateDisplay(activeDisplay)
    XCTAssertEqual(calls, 2)
  }
}

@MainActor
final class MusicPlaybackStub: SystemPlaybackClient {
  var access: MusicAccess
  var snapshot = NowPlayingState()
  private(set) var commands: [MusicCommand] = []
  private(set) var observationCount = 0
  var shouldFail = false
  private var changed: (() -> Void)?

  init(access: MusicAccess) { self.access = access }
  func requestAccess() async { if access == .notDetermined { access = .denied } }
  func observe(_ changed: @escaping () -> Void) -> AnyCancellable {
    self.changed = changed
    observationCount += 1
    return AnyCancellable { [weak self] in self?.changed = nil }
  }
  func perform(_ command: MusicCommand) async throws {
    commands.append(command)
    if shouldFail { throw CocoaError(.featureUnsupported) }
    if command == .toggle { snapshot.playback = snapshot.playback == .playing ? .paused : .playing }
  }
  func update(_ snapshot: NowPlayingState) {
    self.snapshot = snapshot
    changed?()
  }
}

final class SimulatedNavigationProvider: NavigationProvider {
  nonisolated init() {}
  private let route: [(Maneuver, Int, String, String)] = [
    (.right, 350, "Gira a la derecha", "Av. Plan de Ayala"),
    (.straight, 1_250, "Sigue por la avenida", "Av. Universidad"),
    (.left, 200, "Gira a la izquierda", "C. del Bosque"),
    (.arrival, 100, "Llegarás al destino", "Parque Central")
  ]
  private var index = 0
  private var meters = 350
  private(set) var state = NavigationState(status: .idle, updatedAt: nil)

  func start() {
    guard state.status != .running else { return }
    if state.status == .arrived { reset() }
    publish(.running)
  }

  func pause() {
    guard state.status == .running else { return }
    publish(.paused)
  }

  func reset() {
    index = 0
    meters = route[0].1
    state = NavigationState(status: .idle, updatedAt: nil)
  }

  func advance() {
    guard state.status == .running else { return }
    meters = max(0, meters - 50)
    if meters > 0 {
      publish(.running)
    } else if index + 1 < route.count {
      index += 1
      meters = route[index].1
      publish(.running)
    } else {
      publish(.arrived)
    }
  }

  private func publish(_ status: RouteStatus) {
    let (maneuver, _, instruction, street) = route[index]
    state = NavigationState(
      status: status, maneuver: maneuver, meters: meters,
      instruction: status == .arrived ? "Llegaste al destino" : instruction,
      street: street, updatedAt: Date()
    )
  }
}

final class SimulatedNowPlayingProvider: NowPlayingProvider {
  nonisolated init() {}
  private let tracks = [
    ("Amanecer", "Horizonte"),
    ("Camino de regreso", "Estación Norte"),
    ("Luces de la ciudad", "Cielo Abierto")
  ]
  private var index = 0
  private var playback = NowPlayingState.Playback.paused
  private var elapsed: TimeInterval = 72
  private var sampledAt = ProcessInfo.processInfo.systemUptime

  var state: NowPlayingState {
    .init(title: tracks[index].0, artist: tracks[index].1, playback: playback,
          elapsed: elapsed, duration: 225, sampledAt: sampledAt)
  }

  func togglePlayback() {
    let time = ProcessInfo.processInfo.systemUptime
    if playback == .playing { elapsed += time - sampledAt }
    sampledAt = time
    playback = playback == .paused ? .playing : .paused
  }
  func next() { select((index + 1) % tracks.count) }
  func previous() { select((index + tracks.count - 1) % tracks.count) }

  private func select(_ index: Int) {
    self.index = index
    elapsed = 0
    sampledAt = ProcessInfo.processInfo.systemUptime
  }
}

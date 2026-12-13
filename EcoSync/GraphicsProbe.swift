import Combine
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import SmartDeviceLink
import UIKit

enum ProbeTemplate: String, CaseIterable, Identifiable {
  case graphicWithText = "GRAPHIC_WITH_TEXT"
  case textWithGraphic = "TEXT_WITH_GRAPHIC"
  case largeGraphic = "LARGE_GRAPHIC_ONLY"
  var id: Self { self }
}

enum ProbeGraphicObservation: String {
  case complete = "Flecha y marcas visibles"
  case partial = "Imagen parcial"
  case absent = "Imagen no visible"
}

enum ProbeImageFormat: String, CaseIterable, Identifiable {
  case png = "PNG"
  case bmp = "BMP"
  case jpeg = "JPEG"

  var id: Self { self }
  var advertisedName: String { "GRAPHIC_" + rawValue }
  var filenameExtension: String { rawValue.lowercased() }
  var fileType: SDLFileType {
    switch self {
    case .png: .PNG
    case .bmp: .BMP
    case .jpeg: .JPEG
    }
  }
  var contentType: UTType {
    switch self {
    case .png: .png
    case .bmp: .bmp
    case .jpeg: .jpeg
    }
  }

  func encode(_ bitmap: CGImage) -> Data? {
    let data = NSMutableData()
    guard let encoder = CGImageDestinationCreateWithData(data, contentType.identifier as CFString, 1, nil) else {
      return nil
    }
    let properties = self == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.90] as CFDictionary : nil
    CGImageDestinationAddImage(encoder, bitmap, properties)
    return CGImageDestinationFinalize(encoder) ? data as Data : nil
  }
}

struct ProbeGlyph: Hashable, Identifiable {
  let text: String
  var id: String { text }
  var codepoints: String {
    text.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
  }

  static let candidates = [
    "←", "↑", "→", "↰", "↱", "↖", "↗", "↶", "♪", "♫",
    "■", "□", "▪", "▫", "▲", "▼", "█", "▀", "▄", "▌", "▐", "▓", "▒", "░",
    "<", ">", "^", "|", "/", "\\", "+", "#", "<^", "^>", "U", "*"
  ].map { Self(text: $0) }

  func sample(in field: DrivingTextField) -> String? {
    let sample = "GLY [\(text)]"
    guard field.prepare(sample) == sample, sample.utf16.count <= field.width else { return nil }
    return sample
  }

  static func direction(_ maneuver: Maneuver, field: DrivingTextField, verified: Set<String>) -> String? {
    let options: [String]
    switch maneuver {
    case .left: options = ["←", "<"]
    case .right: options = ["→", ">"]
    case .straight: options = ["↑", "^"]
    case .slightLeft: options = ["↖", "<^"]
    case .slightRight: options = ["↗", "^>"]
    case .uTurn: options = ["↶", "U"]
    case .arrival: return nil
    }
    return options.first { verified.contains($0) && field.prepare($0) == $0 }
  }
}

/// Only synthetic characters are stored. The key describes layout fields, not an accessory or driver.
struct GlyphCalibrationStore {
  struct Calibration: Codable {
    var fields: [Int: Set<String>] = [:]
    var enabled = false
  }

  var defaults: UserDefaults = .standard
  private let key = "EcoSync.SYNC42.GlyphCalibration"

  static func scope(isMedia: Bool, fields: [DrivingTextField]) -> String {
    let layout = DrivingFrame.usableFields(fields).map { "\($0.number)-\($0.width)-\($0.encoding.rawValue)" }
    return ((isMedia ? ["MEDIA"] : ["DEFAULT"]) + layout).joined(separator: "_")
  }

  func load(_ scope: String) -> Calibration {
    guard let data = defaults.data(forKey: key),
          let all = try? JSONDecoder().decode([String: Calibration].self, from: data),
          var calibration = all[scope] else { return .init() }
    let candidates = Set(ProbeGlyph.candidates.map(\.text))
    calibration.fields = calibration.fields.filter { (1...4).contains($0.key) }
      .mapValues { $0.intersection(candidates) }
    return calibration
  }

  func save(_ calibration: Calibration, scope: String) {
    var all = defaults.data(forKey: key)
      .flatMap { try? JSONDecoder().decode([String: Calibration].self, from: $0) } ?? [:]
    all[scope] = calibration
    defaults.set(try? JSONEncoder().encode(all), forKey: key)
  }
}

enum TextProbeObservation {
  case glyph(ProbeGlyph, field: Int)
  case alignment

  var instruction: String {
    switch self {
    case .glyph(let glyph, let field): "Compara \(glyph.text) en mainField\(field)."
    case .alignment: "Compara los corchetes, la alineación y los espacios en los dos renglones."
    }
  }
}

enum ProbeIcon: String, CaseIterable, Identifiable {
  case left = "Izquierda"
  case right = "Derecha"
  case straight = "Recto"
  case uTurn = "Vuelta en U"
  case music = "Música"
  var id: Self { self }
}

enum DrivingIcon: String, CaseIterable {
  case left, right, straight, uTurn, music, slightLeft, slightRight, arrival, recenter

  init(_ probe: ProbeIcon) {
    switch probe {
    case .left: self = .left
    case .right: self = .right
    case .straight: self = .straight
    case .uTurn: self = .uTurn
    case .music: self = .music
    }
  }

  init(_ maneuver: Maneuver?) {
    switch maneuver {
    case .slightLeft: self = .slightLeft
    case .left: self = .left
    case .slightRight: self = .slightRight
    case .right: self = .right
    case .straight: self = .straight
    case .uTurn: self = .uTurn
    case .arrival: self = .arrival
    case nil: self = .recenter
    }
  }
}

enum ProbeArt {
  /// Registration dimensions describe another template. Use only the selected field's exact pixel size.
  static func calibration(size: CGSize, format: ProbeImageFormat) -> Data? {
    guard size.width >= 24, size.height >= 24, size.width <= 2_048, size.height <= 2_048,
          size.width.rounded() == size.width, size.height.rounded() == size.height,
          size.width * size.height <= 1_048_576 else { return nil }
    let image = render(size: size) { context in
      let h = size.height, w = size.width, mark = min(w, h) * 0.12
      let inset = max(2, mark * 0.20)
      context.setStrokeColor(UIColor.white.cgColor)
      context.setLineWidth(max(2, mark * 0.13))
      context.stroke(CGRect(x: inset, y: inset, width: w - 2 * inset, height: h - 2 * inset))
      for origin in [CGPoint(x: 2 * inset, y: 2 * inset), CGPoint(x: w - mark - 2 * inset, y: 2 * inset),
                     CGPoint(x: 2 * inset, y: h - mark - 2 * inset), CGPoint(x: w - mark - 2 * inset, y: h - mark - 2 * inset)] {
        for row in 0..<3 {
          for column in 0..<3 where (row + column) % 2 == 0 {
            let cell = mark / 3
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: origin.x + CGFloat(column) * cell, y: origin.y + CGFloat(row) * cell,
                                width: cell, height: cell))
          }
        }
      }
      context.setLineCap(.round)
      context.setLineJoin(.round)
      context.setLineWidth(max(3, min(w, h) * 0.085))
      stroke([(w * 0.74, h * 0.50), (w * 0.26, h * 0.50)], in: context)
      let head = min(w, h) * 0.16
      stroke([(w * 0.26 + head, h * 0.50 - head), (w * 0.26, h * 0.50),
              (w * 0.26 + head, h * 0.50 + head)], in: context)
    }
    guard let bitmap = image.cgImage, bitmap.width == Int(size.width), bitmap.height == Int(size.height) else { return nil }
    return format.encode(bitmap)
  }

  static func size(advertised: CGSize?, composite: Bool) -> CGSize {
    let fallback = composite ? CGSize(width: 192, height: 96) : CGSize(width: 64, height: 64)
    guard let advertised, advertised.width > 0, advertised.height > 0 else { return fallback }
    let scale = min(1, 320 / advertised.width, 192 / advertised.height)
    return CGSize(width: max(1, (advertised.width * scale).rounded(.down)),
                  height: max(1, (advertised.height * scale).rounded(.down)))
  }

  static func icon(_ icon: ProbeIcon, size: CGSize) -> UIImage {
    drivingIcon(DrivingIcon(icon), size: size)
  }

  static func drivingIcon(_ icon: DrivingIcon, size: CGSize) -> UIImage {
    render(size: size) { context in
      let scale = min(size.width, size.height) / 100
      context.translateBy(x: (size.width - 100 * scale) / 2, y: (size.height - 100 * scale) / 2)
      context.scaleBy(x: scale, y: scale)
      context.setStrokeColor(UIColor.white.cgColor)
      context.setFillColor(UIColor.white.cgColor)
      context.setLineWidth(8)
      context.setLineCap(.round)
      context.setLineJoin(.round)
      if icon == .music {
        context.fillEllipse(in: CGRect(x: 22, y: 63, width: 27, height: 19))
        context.fillEllipse(in: CGRect(x: 57, y: 54, width: 27, height: 19))
        stroke([(45, 72), (45, 27), (80, 18), (80, 63)], in: context)
        return
      }
      if icon == .uTurn {
        stroke([(75, 80), (75, 32), (63, 20), (37, 20), (25, 32), (25, 69)], in: context)
        stroke([(12, 55), (25, 69), (38, 55)], in: context)
        return
      }
      if icon == .arrival {
        stroke([(25, 82), (25, 22), (73, 22), (61, 39), (73, 56), (25, 56)], in: context)
        return
      }
      if icon == .recenter {
        context.strokeEllipse(in: CGRect(x: 24, y: 24, width: 52, height: 52))
        context.fillEllipse(in: CGRect(x: 43, y: 43, width: 14, height: 14))
        stroke([(50, 15), (50, 26)], in: context)
        stroke([(50, 74), (50, 85)], in: context)
        stroke([(15, 50), (26, 50)], in: context)
        stroke([(74, 50), (85, 50)], in: context)
        return
      }
      context.translateBy(x: 50, y: 50)
      let angle: CGFloat
      switch icon {
      case .left: angle = -.pi / 2
      case .right: angle = .pi / 2
      case .slightLeft: angle = -.pi / 4
      case .slightRight: angle = .pi / 4
      default: angle = 0
      }
      context.rotate(by: angle)
      context.translateBy(x: -50, y: -50)
      stroke([(50, 80), (50, 20)], in: context)
      stroke([(28, 42), (50, 20), (72, 42)], in: context)
    }
  }

  static func composite(_ lines: [String], size: CGSize) -> UIImage {
    render(size: size) { _ in
      let padding = min(size.width, size.height) * 0.07
      let row = (size.height - 2 * padding) / CGFloat(max(1, lines.count))
      let style = NSMutableParagraphStyle()
      style.lineBreakMode = .byTruncatingTail
      for (index, line) in lines.enumerated() {
        let attributes: [NSAttributedString.Key: Any] = [
          .font: UIFont.systemFont(ofSize: max(1, row * 0.78), weight: index == 0 ? .bold : .regular),
          .foregroundColor: UIColor.white, .paragraphStyle: style
        ]
        (line as NSString).draw(
          in: CGRect(x: padding, y: padding + CGFloat(index) * row,
                     width: size.width - 2 * padding, height: row),
          withAttributes: attributes
        )
      }
    }
  }

  static func dashboard(_ content: DrivingVisualContent, size: CGSize) -> UIImage {
    render(size: size) { context in
      let padding = size.height * 0.05
      let iconSide = min(size.height * 0.50, size.width * 0.26)
      let navX = iconSide + padding * 2
      drivingIcon(content.icon, size: CGSize(width: iconSide, height: iconSide))
        .draw(in: CGRect(x: padding, y: padding, width: iconSide, height: iconSide))
      func label(_ value: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, bold: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (value as NSString).draw(in: CGRect(x: x, y: y, width: width, height: height), withAttributes: [
          .font: UIFont.systemFont(ofSize: height * 0.77, weight: bold ? .bold : .regular),
          .foregroundColor: UIColor.white, .paragraphStyle: style
        ])
      }
      let topRow = size.height * 0.23
      label(content.navigation, x: navX, y: padding, width: size.width - navX - padding, height: topRow, bold: true)
      if let detail = content.detail {
        label(detail, x: navX, y: padding + topRow, width: size.width - navX - padding, height: topRow * 0.82)
      }
      let divider = size.height * 0.56
      context.setStrokeColor(UIColor.lightGray.cgColor)
      context.setLineWidth(1)
      stroke([(padding, divider), (size.width - padding, divider)], in: context)
      let note = size.height * 0.27
      let lowerX = note + 2 * padding
      let lowerRow = size.height * 0.17
      drivingIcon(.music, size: CGSize(width: note, height: note))
        .draw(in: CGRect(x: padding, y: divider + padding, width: note, height: note))
      let titleY = divider + padding
      label(content.title, x: lowerX, y: titleY, width: size.width - lowerX - padding, height: lowerRow, bold: true)
      let timeWidth = content.time.map {
        ($0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: lowerRow * 0.77)]).width + padding
      } ?? 0
      label(content.artist, x: lowerX, y: titleY + lowerRow,
            width: max(1, size.width - lowerX - timeWidth - padding), height: lowerRow)
      if let time = content.time {
        label(time, x: size.width - timeWidth, y: titleY + lowerRow, width: timeWidth, height: lowerRow)
      }
    }
  }

  private static func stroke(_ points: [(CGFloat, CGFloat)], in context: CGContext) {
    context.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
    context.strokePath()
  }

  private static func render(size: CGSize, draw: (CGContext) -> Void) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
      renderer.cgContext.setFillColor(UIColor.black.cgColor)
      renderer.cgContext.fill(CGRect(origin: .zero, size: size))
      draw(renderer.cgContext)
    }
  }
}

struct ParkedGraphicTrial {
  enum Phase: Equatable {
    case idle, selectingLayout, uploading, readyToShow, sending, awaitingObservation, ended
  }

  private(set) var phase = Phase.idle
  private(set) var ticket = UUID()
  private(set) var filename: String?
  private(set) var mayNeedLayoutRecovery = false
  private(set) var layoutIsUnknown = false

  mutating func begin() -> UUID {
    ticket = UUID()
    phase = .selectingLayout
    filename = nil
    return ticket
  }

  mutating func layoutFinished(ticket: UUID, accepted: Bool, receivedResponse: Bool) -> Bool {
    guard self.ticket == ticket, phase == .selectingLayout else { return false }
    if accepted || !receivedResponse { mayNeedLayoutRecovery = true }
    layoutIsUnknown = !receivedResponse
    phase = accepted ? .uploading : .ended
    return true
  }

  mutating func uploadFinished(ticket: UUID, filename: String?) -> Bool {
    guard self.ticket == ticket, phase == .uploading else { return false }
    self.filename = filename
    phase = filename == nil ? .ended : .readyToShow
    return true
  }

  mutating func beginShow() -> String? {
    guard phase == .readyToShow || phase == .awaitingObservation, let filename else { return nil }
    phase = .sending
    return filename
  }

  mutating func showFinished(ticket: UUID, accepted: Bool) -> Bool {
    guard self.ticket == ticket, phase == .sending else { return false }
    phase = accepted ? .awaitingObservation : .readyToShow
    return true
  }
}

private struct ProbeLayoutReply {
  let response: SDLResponseSnapshot
  let capabilities: SDLDisplaySnapshot?
  let receivedResponse: Bool
}

@MainActor
final class GraphicsProbe: ObservableObject {
  @Published private(set) var templates: [ProbeTemplate] = []
  @Published private(set) var layout: ProbeTemplate?
  @Published private(set) var probeFormat: ProbeImageFormat?
  @Published private(set) var isBusy = false
  @Published private(set) var holdsDisplay = false
  @Published private(set) var trial = ParkedGraphicTrial()
  @Published private(set) var physicalObservation = "Sin observación"
  @Published private(set) var glyphObservation: TextProbeObservation?
  @Published private(set) var isGlyphProbeActive = false
  @Published private(set) var verifiedGlyphs: Set<String> = []
  @Published private(set) var glyphFallbackEnabled = false
  var glyphFields: [Int] { original.map { DrivingFrame.usableFields($0.textFields).map(\.number) } ?? [] }
  var canTestGlyphs: Bool { !glyphFields.isEmpty }
  var canTestAlignment: Bool { glyphFields.contains(1) && glyphFields.contains(2) }
  var activeLayoutDescription: String {
    if let layout { return layout.rawValue + " · prueba estacionada" }
    if let visualTemplate { return visualTemplate.rawValue + " · emulador" }
    if trial.layoutIsUnknown || visualRestoreRequired { return "Plantilla por restaurar" }
    return isGlyphProbeActive ? "Registro · prueba de texto" : "Registro · texto"
  }
  var allowsExperimentalVisualMode: Bool { visualConnectionMode == .emulator }

  var canUseGlyphFallback: Bool {
    visualConnectionMode == .vehicle && (calibration.fields[1]?.isEmpty == false || calibration.fields[3]?.isEmpty == false)
  }

  @Published private(set) var manualRecovery = "Sin sesión SDL"
  @Published private(set) var hasObservation = false
  @Published private(set) var capabilitySummary = "Sin datos de SYNC"
  @Published private(set) var status = "Conecta SYNC y abre EcoSync."

  @Published private(set) var visualTemplate: ProbeTemplate?
  @Published private(set) var visualOwnsDisplay = false
  @Published private(set) var visualFrameAccepted = false
  @Published private(set) var visualUploadStatus = "Sin carga"
  @Published private(set) var visualUploadMS: Int?
  @Published private(set) var visualReason = "Diseño de texto verificado"
  @Published private(set) var visualCanStart = false
  var recoverByRegistration: (() -> Bool)?
  var canRunParkedProbe: Bool { restoreLayout != nil || recoverByRegistration != nil }
  var visualLayoutLabel: String { visualTemplate?.rawValue ?? restoreLayout ?? "Texto de registro" }

  private enum VisualTransition { case next, text }
  private var visualTransition: VisualTransition?
  private var visualCandidates: [ProbeTemplate] = []
  private var preferredVisual: (template: ProbeTemplate, mode: ConnectionMode, isMedia: Bool)?
  private var visualConnectionMode: ConnectionMode?
  private var visualRestoreRequired = false
  private var visualIconCache: [DrivingIcon: SDLImage] = [:]
  private var visualSlot = 0
  private var visualRPC: UUID?
  private var visualDeadline: Task<Void, Never>?
  private var parkedDeadline: Task<Void, Never>?
  private var restoreRequested = false
  private let glyphStore = GlyphCalibrationStore()
  private var calibrationScope: String?
  private var calibration = GlyphCalibrationStore.Calibration()


  private weak var manager: SDLManager?
  private weak var driving: DrivingScreenPresenter?
  private var blockers: (() -> [String])?
  private var restorationBlockers: (() -> [String])?
  private var log: ((String) -> Void)?
  private var original: SDLDisplaySnapshot?
  private var current: SDLDisplaySnapshot?
  private var verifiedTemplates: [ConnectionMode: [Bool: Set<ProbeTemplate>]] = [:]
  private var restoreLayout: String?
  private var generation = UUID()
  private var showAt: TimeInterval?
  private var lastShow: String?
  private var textSendsAtProbeStart: Int?

  func attach(manager: SDLManager, driving: DrivingScreenPresenter?, mode: ConnectionMode,
              legacy: SDLDisplaySnapshot?, isRPC42: Bool, blockers: @escaping () -> [String],
              restorationBlockers: @escaping () -> [String], log: @escaping (String) -> Void) {
    detach()
    self.manager = manager
    visualConnectionMode = mode
    self.driving = driving
    self.blockers = blockers
    self.restorationBlockers = restorationBlockers
    self.log = log
    guard isRPC42, let capabilities = legacy else {
      status = "Esta prueba requiere capacidades de pantalla de RPC 4.2."
      return
    }
    original = capabilities
    if mode == .vehicle {
      let scope = GlyphCalibrationStore.scope(isMedia: manager.configuration.lifecycleConfig.isMedia,
                                              fields: capabilities.textFields)
      calibrationScope = scope
      calibration = glyphStore.load(scope)
      updateGlyphFallback()
      report("Pantalla de registro · campos=\(glyphFields) · gráficos de conducción desactivados en el Ford físico.")
    }
    let names = capabilities.templates
    templates = ProbeTemplate.allCases.filter { names.contains($0.rawValue) }
    restoreLayout = Self.advertisedRestore(in: names, isMedia: manager.configuration.lifecycleConfig.isMedia)
    manualRecovery = mode == .vehicle ? "Nuevo registro SDL con el mismo perfil"
      : restoreLayout.map { "Plantilla anunciada: " + $0 } ?? "Nuevo registro SDL con el mismo perfil"
    describe(capabilities)
    let options = visualOptions
    visualCanStart = canRunParkedProbe && !options.isEmpty
    if !visualCanStart {
      visualReason = "Confirma primero la flecha PNG del ensayo aislado en la pantalla del Ford"
    } else if let preferredVisual, preferredVisual.mode == mode,
              preferredVisual.isMedia == manager.configuration.lifecycleConfig.isMedia,
              options.contains(preferredVisual.template) {
      visualCandidates = Array(options.drop(while: { $0 != preferredVisual.template }))
      visualOwnsDisplay = true
      visualTransition = .next
      visualReason = "Restaurando diseño confirmado en esta sesión de la app"
    }
    status = templates.isEmpty ? "SYNC no anunció las plantillas de prueba." : "Elige una plantilla para preparar los PNG."
  }

  func detach() {
    generation = UUID()
    glyphObservation = nil
    isGlyphProbeActive = false
    verifiedGlyphs = []
    glyphFallbackEnabled = false
    calibration = .init()
    calibrationScope = nil
    parkedDeadline?.cancel()
    parkedDeadline = nil
    restoreRequested = false
    visualDeadline?.cancel()
    visualDeadline = nil
    visualRPC = nil
    visualTransition = nil
    visualCandidates = []
    visualConnectionMode = nil
    visualRestoreRequired = false
    visualIconCache = [:]
    visualSlot = 0
    visualTemplate = nil
    visualOwnsDisplay = false
    visualCanStart = false
    visualFrameAccepted = false
    visualUploadStatus = "Sin carga"
    visualUploadMS = nil
    visualReason = "Diseño de texto verificado"
    manager = nil
    driving = nil
    blockers = nil
    restorationBlockers = nil
    log = nil
    original = nil
    current = nil
    restoreLayout = nil
    templates = []
    layout = nil
    probeFormat = nil
    holdsDisplay = false
    isBusy = false
    trial = ParkedGraphicTrial()
    hasObservation = false
    showAt = nil
    lastShow = nil
    textSendsAtProbeStart = nil
    physicalObservation = "Sin observación"
    manualRecovery = "Sin sesión SDL"
    capabilitySummary = "Sin datos de SYNC"
    status = "Conecta SYNC y abre EcoSync."
  }

  static func advertisedRestore(in names: [String], isMedia: Bool) -> String? {
    let candidates = isMedia ? ["MEDIA", "DEFAULT"] : ["NON-MEDIA", "NON_MEDIA", "DEFAULT"]
    return candidates.first { names.contains($0) }
  }

  func prepare(_ template: ProbeTemplate, format: ProbeImageFormat) {
    guard canRunParkedProbe, !restoreRequested, !visualOwnsDisplay, !isGlyphProbeActive, !isBusy,
          !trial.layoutIsUnknown, templates.contains(template),
          let manager = permitted(rpc: .setDisplayLayout) else { return }
    guard manager.permissionManager.isRPCNameAllowed(.putFile), manager.permissionManager.isRPCNameAllowed(.show),
          fileManagerReady(manager) else {
      report("Prueba retenida: gestor de archivos o permisos PutFile y Show pendientes.")
      return
    }
    if !holdsDisplay {
      guard driving?.suspendForGraphics() == true else {
        report("Espera a que termine el Show de texto y vuelve a intentar.")
        return
      }
      holdsDisplay = true
      textSendsAtProbeStart = driving?.showStatus.sent
    }
    isBusy = true
    hasObservation = false
    physicalObservation = "Sin observación"
    let ticket = trial.begin()
    renewParkedDeadline()
    report("El presentador de conducción cede la pantalla para probar \(format.rawValue).")
    let operation = startVisualRPC(timeout: 12) { [weak self] in
      self?.layoutFinished(template, format: format, ticket: ticket, reply: nil)
    }
    changeLayout(template.rawValue, manager: manager) { [weak self] reply in
      guard let self, self.endVisualRPC(operation) else { return }
      self.layoutFinished(template, format: format, ticket: ticket, reply: reply)
    }
  }

  private func layoutFinished(_ template: ProbeTemplate, format: ProbeImageFormat, ticket: UUID, reply: ProbeLayoutReply?) {
    let accepted = reply?.response.accepted == true
    guard trial.layoutFinished(ticket: ticket, accepted: accepted, receivedResponse: reply?.receivedResponse == true) else { return }
    guard accepted else {
      isBusy = false
      if !trial.mayNeedLayoutRecovery { resumeText() }
      report(reply?.receivedResponse == true ? "Cambio de plantilla rechazado. No se envió la imagen."
             : "No llegó respuesta de plantilla.")
      if trial.mayNeedLayoutRecovery { requestParkedRestore("fallo al seleccionar plantilla") }
      return
    }
    layout = template
    if restoreRequested {
      _ = trial.uploadFinished(ticket: ticket, filename: nil)
      isBusy = false
      advanceParkedRestore()
      return
    }
    probeFormat = format
    current = reply?.capabilities
    if let current {
      describe(current)
      report("Capacidades devueltas por SetDisplayLayout · " + capabilitySummary)
    } else {
      capabilitySummary = "Sin capacidades de la plantilla seleccionada"
    }
    guard let current, current.imageTypes.contains("DYNAMIC"),
          current.graphicFormats.contains(format.advertisedName), let size = current.graphicSize else {
      _ = trial.uploadFinished(ticket: ticket, filename: nil)
      isBusy = false
      report("La respuesta de \(template.rawValue) no anuncia resolución y \(format.rawValue) dinámico. No se envió la imagen.")
      requestParkedRestore("formato o tamaño de plantilla no confirmado")
      return
    }
    uploadTestArrow(ticket: ticket, size: size, format: format)
  }

  private func uploadTestArrow(ticket: UUID, size: CGSize, format: ProbeImageFormat) {
    guard let manager = permitted(rpc: .putFile), fileManagerReady(manager),
          let data = ProbeArt.calibration(size: size, format: format) else {
      _ = trial.uploadFinished(ticket: ticket, filename: nil)
      isBusy = false
      report("No se pudo preparar la imagen con la resolución anunciada. No se sustituyó el tamaño.")
      requestParkedRestore("imagen incompatible con la capacidad anunciada")
      return
    }
    let name = "eco-cal-" + String(UUID().uuidString.prefix(8)).lowercased() + "." + format.filenameExtension
    let request = SDLPutFile(fileName: name, fileType: format.fileType, persistentFile: false)
    request.bulkData = data
    report("PutFile: \(name) · \(format.rawValue) opaco \(Int(size.width)) × \(Int(size.height)) px · \(data.count) B.")
    let started = ProcessInfo.processInfo.systemUptime
    let operation = startVisualRPC(timeout: 12) { [weak self] in
      self?.visualUploadMS = self?.elapsed(started)
      self?.finishTestUpload(ticket: ticket, filename: nil, detail: "PutFile sin respuesta. Show no enviado.")
    }
    manager.sendLogged(request: request, name: "PutFile", component: .graphics) { [weak self] originalRequest, reply, error in
      let response = SDLResponseSnapshot(reply, error: error)
      let available = (reply as? SDLPutFileResponse)?.spaceAvailable?.stringValue ?? "sin anuncio"
      let matches = (originalRequest as? SDLPutFile)?.sdlFileName == name
      DispatchQueue.main.async {
        guard let self, self.endVisualRPC(operation) else { return }
        let uploaded = response.accepted && matches ? name : nil
        self.visualUploadMS = self.elapsed(started)
        self.finishTestUpload(ticket: ticket, filename: uploaded,
                              detail: "PutFile: \(response.description) · archivo=\(name) · referencia correlacionada=\(matches) · almacenamiento=\(available) B · \(self.elapsed(started)) ms.")
      }
    }
  }

  private func finishTestUpload(ticket: UUID, filename: String?, detail: String) {
    guard trial.uploadFinished(ticket: ticket, filename: filename) else { return }
    isBusy = false
    visualUploadStatus = filename == nil ? "Carga fallida" : "Carga aceptada"
    report(detail + (filename == nil ? " Show no enviado." : " Pulsa Enviar flecha a SYNC."))
    if filename == nil { requestParkedRestore("carga gráfica sin confirmación") }
    else { advanceParkedRestore() }
  }

  func showTestArrow() {
    guard !restoreRequested, !isBusy, holdsDisplay, let layout, trial.filename != nil,
          let manager = permitted(rpc: .show) else { return }
    guard driving?.reserveGraphicsShow() == true else {
      report("Show retenido: espera cuatro segundos y verifica que la prueba conserva la pantalla.")
      return
    }
    guard let name = trial.beginShow() else { return }
    let ticket = trial.ticket
    let request = SDLShow()
    request.graphic = SDLImage(name: name, ofType: .dynamic, isTemplate: false)
    isBusy = true
    hasObservation = false
    let started = ProcessInfo.processInfo.systemUptime
    showAt = started
    renewParkedDeadline()
    lastShow = layout.rawValue + " / " + name
    report("Show mínimo · \(layout.rawValue) · graphic.value=\(name) · imageType=DYNAMIC · isTemplate=false · texto omitido.")
    let operation = startVisualRPC(timeout: 20) { [weak self] in
      self?.finishTestShow(ticket: ticket, accepted: false, message: "Show sin respuesta a tiempo.")
    }
    manager.sendLogged(request: request, name: "Show", component: .graphics) { [weak self] _, response, error in
      let reply = SDLResponseSnapshot(response, error: error)
      DispatchQueue.main.async {
        guard let self, self.endVisualRPC(operation) else { return }
        self.finishTestShow(ticket: ticket, accepted: reply.accepted,
                            message: "Show: \(reply.description) · \(self.elapsed(started)) ms.")
      }
    }
  }

  private func finishTestShow(ticket: UUID, accepted: Bool, message: String) {
    guard trial.showFinished(ticket: ticket, accepted: accepted) else { return }
    isBusy = false
    hasObservation = accepted
    report(message + " " + presenterOwnership + " "
           + (accepted ? "Confirma si la flecha se ve físicamente." : "Flecha sin aceptación."))
    if !accepted { requestParkedRestore("Show gráfico sin aceptación") }
    else { advanceParkedRestore() }
  }

  func observe(_ observation: ProbeGraphicObservation) {
    guard hasObservation, let layout, let showAt, let lastShow else { return }
    hasObservation = false
    let visible = observation == .complete
    physicalObservation = observation.rawValue + " según el usuario"
    if probeFormat == .png, let mode = visualConnectionMode, let manager {
      let isMedia = manager.configuration.lifecycleConfig.isMedia
      if visible {
        verifiedTemplates[mode, default: [:]][isMedia, default: []].insert(layout)
      } else {
        verifiedTemplates[mode, default: [:]][isMedia, default: []].remove(layout)
        if preferredVisual?.template == layout { preferredVisual = nil }
      }
      visualCanStart = canRunParkedProbe && !visualOptions.isEmpty
      visualReason = visualCanStart ? "Flecha confirmada. Disponible el diseño visual de la plantilla probada."
        : "Confirma una flecha visible para habilitar el diseño visual."
    }
    report("\(physicalObservation) · \(lastShow) · \(elapsed(showAt)) ms hasta la observación. " + presenterOwnership)
    if visualConnectionMode == .vehicle || !visible { requestParkedRestore("observación gráfica registrada") }
  }

  func testGlyph(_ glyph: ProbeGlyph, field number: Int) {
    guard let field = original?.textFields.first(where: { $0.number == number }) else { return }
    guard let sample = glyph.sample(in: field) else {
      report("Símbolo \(glyph.codepoints) omitido: codificación o ancho incompatible con mainField\(number).")
      return
    }
    sendTextProbe(samples: [number: sample], observation: .glyph(glyph, field: number))
  }

  func testTextAlignment() {
    let samples = [1: "|W W  X|", 2: "|I I  X|"]
    guard let fields = original?.textFields,
          samples.allSatisfy({ number, text in
            fields.contains { $0.number == number && text.utf16.count <= $0.width }
          }) else {
      report("La alineación requiere mainField1 y mainField2 con espacio para el patrón.")
      return
    }
    sendTextProbe(samples: samples, observation: .alignment)
  }

  private func sendTextProbe(samples: [Int: String], observation: TextProbeObservation) {
    guard !visualOwnsDisplay, !restoreRequested, layout == nil, !isBusy, glyphObservation == nil,
          let manager = permitted(rpc: .show), let driving, let fields = original?.textFields else { return }
    guard driving.canSendDiagnosticShow else {
      report("Espera cuatro segundos y la respuesta del Show anterior.")
      return
    }
    let request = SDLShow()
    for field in DrivingFrame.usableFields(fields) {
      let text = samples[field.number] ?? ""
      switch field.number {
      case 1: request.mainField1 = text
      case 2: request.mainField2 = text
      case 3: request.mainField3 = text
      case 4: request.mainField4 = text
      default: break
      }
    }
    let payload = EcoSyncSDLSerializedParameters(request)
    guard samples.allSatisfy({ payload["mainField\($0.key)"] as? String == $0.value }) else {
      report("La serialización del SDK cambió el patrón. Show omitido.")
      return
    }
    if !isGlyphProbeActive {
      guard driving.suspendForGraphics() else { return }
      isGlyphProbeActive = true
      holdsDisplay = true
    }
    guard driving.reserveGraphicsShow() else { return }
    isBusy = true
    renewParkedDeadline()
    let exact = DrivingFrame.usableFields(fields).map {
      "mainField\($0.number)=\(String(reflecting: payload["mainField\($0.number)"] as? String ?? ""))"
    }.joined(separator: " · ")
    report("Show de prueba · serialización SDK · \(exact)")
    let token = startVisualRPC(timeout: 20) { [weak self] in
      self?.isBusy = false
      self?.requestParkedRestore("Show de texto de prueba sin respuesta")
    }
    manager.sendLogged(request: request, name: "Show glifo", component: .graphics) { [weak self] original, response, error in
      let snapshot = SDLResponseSnapshot(response, error: error)
      let encoded = (original as? SDLShow).map(EcoSyncSDLSerializedParameters)
      let matches = samples.allSatisfy { encoded?["mainField\($0.key)"] as? String == $0.value }
      DispatchQueue.main.async {
        guard let self, self.endVisualRPC(token) else { return }
        self.isBusy = false
        self.report("Show de prueba \(snapshot.description) · texto correlacionado=\(matches).")
        if snapshot.accepted && matches && !self.restoreRequested {
          self.glyphObservation = observation
        } else {
          self.requestParkedRestore("prueba de texto sin confirmación")
        }
      }
    }
  }

  func observeGlyph(rendered: Bool) {
    guard let observation = glyphObservation, (blockers?() ?? ["Sin sesión"]).isEmpty else { return }
    glyphObservation = nil
    switch observation {
    case .glyph(let glyph, let field):
      if let scope = calibrationScope {
        if rendered { calibration.fields[field, default: []].insert(glyph.text) }
        else { calibration.fields[field]?.remove(glyph.text) }
        glyphStore.save(calibration, scope: scope)
        updateGlyphFallback()
      }
      report("Símbolo \(glyph.codepoints) en mainField\(field) · observación=\(rendered ? "visible y correcto" : "ausente o distinto").")
    case .alignment:
      report("Patrón de dos renglones · observación=\(rendered ? "extremos alineados y espacios visibles" : "desalineado, recortado o sin espacios").")
    }
    renewParkedDeadline()
  }

  func setGlyphFallback(_ enabled: Bool) {
    guard let scope = calibrationScope else { return }
    calibration.enabled = enabled && canUseGlyphFallback
    glyphStore.save(calibration, scope: scope)
    updateGlyphFallback()
  }

  private func updateGlyphFallback() {
    verifiedGlyphs = Set(calibration.fields.values.flatMap { $0 })
    glyphFallbackEnabled = calibration.enabled && canUseGlyphFallback
    driving?.useVerifiedGlyphs(glyphFallbackEnabled ? calibration.fields[1, default: []] : [],
                               music: glyphFallbackEnabled ? calibration.fields[3, default: []] : [])
  }

  func recordTextVisibility(_ count: Int) {
    guard !holdsDisplay, !visualOwnsDisplay, visualConnectionMode == .vehicle,
          (0...4).contains(count), (blockers?() ?? ["Sin sesión"]).isEmpty else { return }
    report("Texto de registro: observación física de \(count) renglones · anunciados=\(glyphFields) · Show del presentador aceptados=\(driving?.showStatus.accepted ?? 0).")
  }

  func finishGlyphProbe() {
    guard isGlyphProbeActive, !isBusy else { return }
    glyphObservation = nil
    isGlyphProbeActive = false
    resumeText()
  }

  func requestRegistrationText() {
    guard !isBusy, !holdsDisplay, !visualOwnsDisplay, restorationBlockers?().isEmpty == true else {
      report("El texto de registro requiere SYNC activo y DD_OFF.")
      return
    }
    restoreRegistrationDefault()
  }

  func requestParkedRestore(_ reason: String) {
    guard holdsDisplay else { return }
    if !restoreRequested { report("Volver a texto de registro: \(reason).") }
    restoreRequested = true
    advanceParkedRestore()
  }

  private func renewParkedDeadline() {
    parkedDeadline?.cancel()
    parkedDeadline = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(45)) } catch { return }
      self?.requestParkedRestore("venció el tiempo de la prueba estacionada")
    }
  }

  private func advanceParkedRestore() {
    guard restoreRequested, !isBusy, visualRPC == nil else { return }
    if isGlyphProbeActive { finishGlyphProbe() }
    else if holdsDisplay {
      guard restorationBlockers?().isEmpty == true else { return }
      restoreRequested = false
      restore()
    }
  }

  private var presenterOwnership: String {
    guard let driving, let before = textSendsAtProbeStart else { return "Sin datos de propiedad del presentador." }
    return "Presentador suspendido=\(driving.graphicsOwnsDisplay). Show del presentador durante la prueba=\(max(0, driving.showStatus.sent - before))."
  }

  func restore() {
    guard !visualOwnsDisplay, !isGlyphProbeActive, holdsDisplay, !isBusy else { return }
    guard trial.mayNeedLayoutRecovery else { resumeText(); return }
    guard restorationBlockers?().isEmpty == true else {
      report("Restauración pendiente hasta que SYNC permita una prueba estacionada.")
      return
    }
    guard visualConnectionMode != .vehicle, !trial.layoutIsUnknown, let restoreLayout,
          let manager = permitted(rpc: .setDisplayLayout) else {
      restoreRegistrationDefault()
      return
    }
    isBusy = true
    let operation = startVisualRPC(timeout: 12) { [weak self] in
      self?.isBusy = false
      self?.restoreRegistrationDefault()
    }
    changeLayout(restoreLayout, manager: manager) { [weak self] reply in
      guard let self, self.endVisualRPC(operation) else { return }
      self.isBusy = false
      if reply?.response.accepted == true, let original = self.original,
         reply?.capabilities?.textFields == original.textFields { self.resumeText() }
      else { self.restoreRegistrationDefault() }
    }
  }

  private func restoreRegistrationDefault() {
    preferredVisual = nil
    guard restorationBlockers?().isEmpty == true else {
      if visualOwnsDisplay { visualTransition = .text }
      report("Restauración pendiente hasta que SYNC permita una prueba estacionada.")
      return
    }
    report("Restauración: se cierra la sesión SDL y se repite el registro con el mismo perfil.")
    if recoverByRegistration?() != true {
      report("No se pudo iniciar el nuevo registro. Mantén EcoSync estacionado y reconecta.")
    }
  }

  private func changeLayout(_ name: String, manager: SDLManager, completion: @escaping (ProbeLayoutReply?) -> Void) {
    let token = generation
    let started = ProcessInfo.processInfo.systemUptime
    let request = SDLSetDisplayLayout(layout: name)
    report("SetDisplayLayout \(name) enviado.")
    manager.sendLogged(request: request, name: "SetDisplayLayout", component: .graphics) { [weak self] _, response, error in
      let capabilities = (response as? SDLSetDisplayLayoutResponse)?.displayCapabilities.map { SDLDisplaySnapshot(legacy: $0) }
      let result = ProbeLayoutReply(response: SDLResponseSnapshot(response, error: error),
                                    capabilities: capabilities, receivedResponse: response != nil)
      DispatchQueue.main.async {
        guard let self, token == self.generation else { return }
        self.report("SetDisplayLayout \(name): \(result.response.description) · \(self.elapsed(started)) ms.")
        completion(result)
      }
    }
  }

  private func upload(_ image: UIImage, manager: SDLManager, name: String, completion: @escaping (SDLImage?) -> Void) {
    guard fileManagerReady(manager), let png = image.pngData() else { completion(nil); return }
    let file = SDLFile(data: png, name: name, fileExtension: "png", persistent: false)
    file.overwrite = true
    let started = ProcessInfo.processInfo.systemUptime
    let token = generation
    PersistentLog.shared.record(.graphics, "Carga de PNG solicitada al gestor SDL.", context: ["bytes": Double(png.count)])
    manager.fileManager.upload(file: file) { [weak self] success, available, error in
      DispatchQueue.main.async {
        guard let self, token == self.generation else { return }
        let outcome = success ? "aceptado" : self.errorDescription(error)
        self.report("PutFile diseño · \(name) · PNG \(Int(image.size.width)) × \(Int(image.size.height)) · \(png.count) B: \(outcome) · \(self.elapsed(started)) ms · almacenamiento=\(available) B.")
        completion(success ? SDLImage(name: name, ofType: .dynamic, isTemplate: false) : nil)
      }
    }
  }

  private func resumeText() {
    parkedDeadline?.cancel()
    parkedDeadline = nil
    restoreRequested = false
    trial = ParkedGraphicTrial()
    current = nil
    layout = nil
    probeFormat = nil
    holdsDisplay = false
    hasObservation = false
    driving?.resumeAfterGraphics()
    report("Pantalla de texto reanudada.")
  }

  private func permitted(rpc: SDLRPCFunctionName) -> SDLManager? {
    guard let manager else { return nil }
    let reasons = blockers?() ?? ["Sesión SDL no disponible"]
    guard reasons.isEmpty else { report("Gráficos retenidos: \(reasons.joined(separator: " · "))."); return nil }
    guard manager.permissionManager.isRPCNameAllowed(rpc) else {
      report("\(rpc.rawValue.rawValue) sin permiso SDL."); return nil
    }
    return manager
  }

  private func fileManagerReady(_ manager: SDLManager) -> Bool {
    guard let fileManager = manager.fileManager as SDLFileManager? else {
      report("Gestor de archivos SDL no disponible.")
      return false
    }
    report("Gestor de archivos SDL · estado=\(fileManager.currentState) · suspendido=\(fileManager.suspended) · almacenamiento registrado=\(fileManager.bytesAvailable) B.")
    return fileManager.currentState == "Ready" && !fileManager.suspended
  }

  private func describe(_ capabilities: SDLDisplaySnapshot) {
    let dimensions = capabilities.graphicSize.map { "\(Int($0.width)) × \(Int($0.height)) px" } ?? "dimensiones sin anuncio"
    let formats = capabilities.graphicFormats.isEmpty ? "sin formatos" : capabilities.graphicFormats.joined(separator: ", ")
    let types = capabilities.imageTypes.joined(separator: " / ")
    capabilitySummary = "graphic: \(dimensions) · \(formats) · \(types)"
    let fields = DrivingFrame.usableFields(capabilities.textFields).map {
      "mainField\($0.number)=\($0.width) \($0.encoding.rawValue)"
    }
    let activeFields = fields.isEmpty ? "sin anuncio" : fields.joined(separator: ", ")
    log?("\(activeLayoutDescription) · \(capabilitySummary) · campos activos: \(activeFields).")
  }

  private func elapsed(_ start: TimeInterval) -> Int {
    Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
  }

  private func errorDescription(_ error: Error?) -> String {
    guard let error = error as NSError? else { return "sin respuesta aceptada" }
    return "Error SDK \(error.code)"
  }

  private func report(_ message: String) {
    status = message
    log?(message)
  }
}

extension GraphicsProbe {
  private var visualOptions: [ProbeTemplate] {
    guard let mode = visualConnectionMode, mode == .emulator, let manager else { return [] }
    let confirmed = verifiedTemplates[mode]?[manager.configuration.lifecycleConfig.isMedia] ?? []
    return [.largeGraphic, .graphicWithText, .textWithGraphic].filter { templates.contains($0) && confirmed.contains($0) }
  }

  func startVisual() {
    guard allowsExperimentalVisualMode, visualCanStart, !holdsDisplay, !visualOwnsDisplay, !isBusy,
          permitted(rpc: .setDisplayLayout) != nil, permitted(rpc: .putFile) != nil else { return }
    visualOwnsDisplay = true
    visualCandidates = visualOptions
    visualReason = "Preparando diseño anunciado por SYNC"
    visualTransition = .next
    advanceVisualTransition()
  }

  func confirmVisual() {
    guard visualFrameAccepted, let visualTemplate, let visualConnectionMode, let manager else { return }
    preferredVisual = (visualTemplate, visualConnectionMode, manager.configuration.lifecycleConfig.isMedia)
    visualReason = "Imagen confirmada por el usuario"
  }

  func recordVisualAcceptance(_ mode: DrivingVisualMode) {
    guard visualTransition == nil, let visualTemplate,
          mode == (visualTemplate == .largeGraphic ? .composite : .hybrid) else { return }
    visualFrameAccepted = true
  }

  func rejectVisual(_ reason: String = "Imagen sin confirmar en la pantalla") {
    guard visualOwnsDisplay, visualTransition == nil else { return }
    preferredVisual = nil
    visualReason = reason
    visualTransition = .next
    advanceVisualTransition()
  }

  func stopVisual() {
    guard visualOwnsDisplay else { return }
    preferredVisual = nil
    visualReason = "Diseño de texto solicitado"
    visualTransition = .text
    advanceVisualTransition()
  }

  func advanceVisualTransition() {
    advanceParkedRestore()
    guard let transition = visualTransition, !isBusy, visualRPC == nil, let manager, let driving else { return }
    let returning = transition == .text || visualCandidates.isEmpty
    let parkedDisplayAllowed = (returning ? restorationBlockers?() : blockers?())?.isEmpty == true
    if !parkedDisplayAllowed && (!returning || visualRestoreRequired) { return }
    let layoutAllowed = parkedDisplayAllowed && manager.permissionManager.isRPCNameAllowed(.setDisplayLayout)
    if returning, !visualRestoreRequired || restoreLayout == nil || !layoutAllowed {
      guard driving.suspendForGraphics() else { return }
      visualTransition = nil
      if visualRestoreRequired { restoreRegistrationDefault() } else { finishVisualTextRestore() }
      return
    }
    guard layoutAllowed, driving.suspendForGraphics() else { return }
    visualTransition = nil
    let target: ProbeTemplate?
    switch transition {
    case .next: target = visualCandidates.isEmpty ? nil : visualCandidates.removeFirst()
    case .text: target = nil
    }
    if target != nil, !manager.permissionManager.isRPCNameAllowed(.putFile) {
      visualReason = "PutFile sin permiso SDL"
      visualCandidates = []
      visualTransition = .text
      advanceVisualTransition()
      return
    }
    if target == nil, !visualRestoreRequired {
      finishVisualTextRestore()
      return
    }
    guard let name = target?.rawValue ?? restoreLayout else {
      restoreRegistrationDefault()
      return
    }
    isBusy = true
    visualFrameAccepted = false
    let token = startVisualRPC(timeout: 12) { [weak self] in
      self?.finishVisualLayout(target, response: nil)
    }
    changeLayout(name, manager: manager) { [weak self] response in
      guard let self, self.endVisualRPC(token) else { return }
      self.finishVisualLayout(target, response: response)
    }
  }

  private func finishVisualLayout(_ target: ProbeTemplate?, response: ProbeLayoutReply?) {
    isBusy = false
    guard let target else {
      if response?.response.accepted == true {
        finishVisualTextRestore()
      } else {
        visualTransition = nil
        restoreRegistrationDefault()
      }
      return
    }

    if response?.receivedResponse != true || response?.response.accepted == true { visualRestoreRequired = true }
    if response?.response.accepted == true, let caps = response?.capabilities,
       caps.supportsPNG {
      let fields = caps.textFields
      let composite = target == .largeGraphic
      let size = caps.graphicSize
      if composite ? DrivingVisualMode.compositeFits(size)
        : fields.filter({ $0.width >= 13 }).count >= 3 {
        current = caps
        visualIconCache = [:]
        visualTemplate = target
        visualReason = "Plantilla aceptada. Comprueba la imagen en el Ford."
        if visualTransition != nil {
          advanceVisualTransition()
          return
        }
        driving?.useVisualMode(composite ? .composite : .hybrid, fields: fields)
        driving?.resumeAfterGraphics()
        return
      }
    }
    visualReason = "SYNC no confirmó " + target.rawValue + " con los campos necesarios"
    // A missing response leaves the active layout unknown. Restore before trying more graphics.
    if response?.receivedResponse != true {
      visualCandidates = []
      visualTransition = nil
      restoreRegistrationDefault()
      return
    }
    visualTransition = .next
    advanceVisualTransition()
  }

  private func finishVisualTextRestore() {
    visualTemplate = nil
    visualFrameAccepted = false
    visualOwnsDisplay = false
    visualRestoreRequired = false
    visualIconCache = [:]
    current = nil
    driving?.useVisualMode(.text)
    driving?.resumeAfterGraphics()
  }

  func resolveVisual(_ artwork: DrivingArtwork, completion: @escaping (SDLImage?) -> Void) {
    guard visualRPC == nil, let manager = permitted(rpc: .putFile), visualTemplate != nil, let current else {
      completion(nil)
      return
    }
    let image: UIImage
    let name: String
    let icon: DrivingIcon?
    switch artwork {
    case .icon(let value):
      if let cached = visualIconCache[value] { completion(cached); return }
      image = ProbeArt.drivingIcon(value, size: ProbeArt.size(advertised: current.graphicSize, composite: false))
      name = "eco-driving-icon-" + value.rawValue
      icon = value
    case .panel(let content):
      image = ProbeArt.dashboard(content, size: ProbeArt.size(advertised: current.graphicSize, composite: true))
      visualSlot = (visualSlot + 1) % 3
      name = "eco-driving-panel-" + String(visualSlot)
      icon = nil
    }
    let started = ProcessInfo.processInfo.systemUptime
    visualUploadStatus = "Cargando PNG"
    let token = startVisualRPC(timeout: 4) { [weak self] in
      self?.visualUploadStatus = "Carga sin respuesta"
      self?.visualUploadMS = self?.elapsed(started)
      completion(nil)
    }
    upload(image, manager: manager, name: name) { [weak self] result in
      guard let self, self.endVisualRPC(token) else { return }
      self.visualUploadStatus = result == nil ? "Carga rechazada" : "Carga aceptada"
      self.visualUploadMS = self.elapsed(started)
      if let result, let icon { self.visualIconCache[icon] = result }
      completion(result)
    }
  }

  private func startVisualRPC(timeout: TimeInterval, expired: @escaping () -> Void) -> UUID {
    let token = UUID()
    visualRPC = token
    visualDeadline = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
      if self?.endVisualRPC(token) == true { expired() }
    }
    return token
  }

  private func endVisualRPC(_ token: UUID) -> Bool {
    guard visualRPC == token else { return false }
    visualRPC = nil
    visualDeadline?.cancel()
    visualDeadline = nil
    return true
  }
}

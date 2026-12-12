import Combine
import CoreGraphics
import SmartDeviceLink
import UIKit

enum ProbeTemplate: String, CaseIterable, Identifiable {
  case graphicWithText = "GRAPHIC_WITH_TEXT"
  case textWithGraphic = "TEXT_WITH_GRAPHIC"
  case largeGraphic = "LARGE_GRAPHIC_ONLY"
  var id: Self { self }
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

@MainActor
final class GraphicsProbe: ObservableObject {
  @Published private(set) var templates: [ProbeTemplate] = []
  @Published private(set) var layout: ProbeTemplate?
  @Published private(set) var isBusy = false
  @Published private(set) var holdsDisplay = false
  @Published private(set) var uploadedIcons: Set<ProbeIcon> = []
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

  private weak var manager: SDLManager?
  private weak var driving: DrivingScreenPresenter?
  private var blockers: (() -> [String])?
  private var log: ((String) -> Void)?
  private var original: SDLDisplayCapabilities?
  private var current: SDLDisplayCapabilities?
  private var restoreLayout: String?
  private var assets: [ProbeIcon: SDLImage] = [:]
  private var compositeRequest: (lines: [String], image: SDLImage)?
  private var generation = UUID()
  private var showAt: TimeInterval?
  private var lastShow: String?

  func attach(manager: SDLManager, driving: DrivingScreenPresenter?, mode: ConnectionMode,
              blockers: @escaping () -> [String], log: @escaping (String) -> Void) {
    detach()
    self.manager = manager
    visualConnectionMode = mode
    self.driving = driving
    self.blockers = blockers
    self.log = log
    guard let response = manager.registerResponse, let version = response.sdlMsgVersion,
          version.majorVersion.intValue == 4, version.minorVersion.intValue == 2,
          let capabilities = response.displayCapabilities else {
      status = "Esta prueba requiere capacidades de pantalla de RPC 4.2."
      return
    }
    original = capabilities
    let names = capabilities.templatesAvailable ?? []
    templates = ProbeTemplate.allCases.filter { names.contains($0.rawValue) }
    let baseline = manager.configuration.lifecycleConfig.isMedia ? "MEDIA" : "NON-MEDIA"
    restoreLayout = names.contains(baseline) ? baseline : names.first {
      $0 == "DEFAULT" || (baseline == "NON-MEDIA" && $0 == "NON_MEDIA")
    }
    describe(capabilities)
    let options = visualOptions
    visualCanStart = restoreLayout != nil && !options.isEmpty
    if !visualCanStart {
      visualReason = restoreLayout == nil ? "Sin plantilla anunciada para volver al texto"
        : "Sin plantilla compatible con PNG y campo graphic"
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
    log = nil
    original = nil
    current = nil
    restoreLayout = nil
    templates = []
    layout = nil
    holdsDisplay = false
    isBusy = false
    clearAssets()
    capabilitySummary = "Sin datos de SYNC"
    status = "Conecta SYNC y abre EcoSync."
  }

  func prepare(_ template: ProbeTemplate) {
    guard !visualOwnsDisplay, !isBusy, templates.contains(template),
          let manager = permitted(rpc: .setDisplayLayout) else { return }
    guard manager.permissionManager.isRPCNameAllowed(.putFile) else {
      report("PutFile sin permiso SDL."); return
    }
    if !holdsDisplay {
      guard driving?.suspendForGraphics() == true else {
        report("Espera a que termine el envío de texto y vuelve a intentar."); return
      }
      holdsDisplay = true
    }
    isBusy = true
    changeLayout(template.rawValue, manager: manager) { [weak self] response in
      guard let self else { return }
      guard response?.success.boolValue == true else {
        if response != nil, self.layout == nil { self.resumeText() }
        self.isBusy = false
        return
      }
      self.clearAssets()
      self.layout = template
      let reported = (response as? SDLSetDisplayLayoutResponse)?.displayCapabilities
      self.current = reported ?? self.original
      if reported == nil { self.report("SetDisplayLayout no devolvió capacidades. Se usan las del registro para el PNG.") }
      guard let current = self.current else { self.isBusy = false; return }
      self.describe(current)
      guard self.acceptsPNG(current) else {
        self.report("El campo graphic no anunció GRAPHIC_PNG."); self.isBusy = false; return
      }
      self.uploadIcons(ProbeIcon.allCases[...], size: ProbeArt.size(advertised: self.resolution(current), composite: false))
    }
  }

  func show(_ icon: ProbeIcon, withText: Bool) {
    guard !visualOwnsDisplay, !isBusy, let image = assets[icon] else { return }
    sendShow(image, label: icon.rawValue, withText: withText)
  }

  func showComposite() {
    guard !visualOwnsDisplay, !isBusy, layout != nil, let current, let driving else { return }
    guard acceptsPNG(current) else { report("El campo graphic no anunció GRAPHIC_PNG."); return }
    guard permitted(rpc: .show) != nil else { return }
    let navigation = driving.navigation
    let maneuver = [navigation.distance, navigation.maneuver?.rawValue].compactMap { $0 }.joined(separator: " | ")
    let lines = [
      maneuver.isEmpty ? navigation.status.rawValue : maneuver,
      (navigation.isSimulated ? "SIM " : "") + (navigation.street ?? "Sin calle"),
      (driving.mediaSource == .demo ? "Demo " : "") + (driving.media.title ?? "Sin pista"),
      driving.media.artist ?? "Sin artista"
    ]
    if let compositeRequest, compositeRequest.lines == lines {
      sendShow(compositeRequest.image, label: "Compuesto", withText: false)
      return
    }
    guard let manager = permitted(rpc: .putFile) else { return }
    let size = ProbeArt.size(advertised: resolution(current), composite: true)
    isBusy = true
    upload(ProbeArt.composite(lines, size: size), label: "Compuesto", manager: manager) { [weak self] image in
      guard let self else { return }
      self.isBusy = false
      guard let image else { return }
      self.compositeRequest = (lines, image)
      self.sendShow(image, label: "Compuesto", withText: false)
    }
  }

  func restore() {
    guard !visualOwnsDisplay, holdsDisplay, !isBusy else { return }
    guard let restoreLayout else {
      report("SYNC no anunció una plantilla de retorno. Desconecta y registra EcoSync de nuevo para volver al texto.")
      return
    }
    guard let manager = permitted(rpc: .setDisplayLayout) else { return }
    isBusy = true
    changeLayout(restoreLayout, manager: manager) { [weak self] response in
      guard let self else { return }
      self.isBusy = false
      if response?.success.boolValue == true { self.resumeText() }
    }
  }

  func observe(_ visible: Bool) {
    guard hasObservation, let showAt, let lastShow else { return }
    hasObservation = false
    report("Observación manual · \(lastShow): \(visible ? "visible" : "sin imagen visible") después de \(elapsed(showAt)) ms.")
  }

  private func changeLayout(_ name: String, manager: SDLManager, completion: @escaping (SDLRPCResponse?) -> Void) {
    let token = generation
    let started = ProcessInfo.processInfo.systemUptime
    let request = SDLSetDisplayLayout(layout: name)
    report("SetDisplayLayout \(name) enviado.")
    manager.send(request: request) { [weak self] _, response, error in
      DispatchQueue.main.async {
        guard let self, token == self.generation else { return }
        self.report("SetDisplayLayout \(name): \(self.result(response, error)) en \(self.elapsed(started)) ms.")
        completion(response)
      }
    }
  }

  private func uploadIcons(_ icons: ArraySlice<ProbeIcon>, size: CGSize) {
    guard let icon = icons.first else {
      isBusy = false
      report("Preparación terminada: \(assets.count) de \(ProbeIcon.allCases.count) PNG cargados.")
      return
    }
    guard let manager = permitted(rpc: .putFile) else { isBusy = false; return }
    upload(ProbeArt.icon(icon, size: size), label: icon.rawValue, manager: manager) { [weak self] image in
      guard let self else { return }
      if let image {
        self.assets[icon] = image
        self.uploadedIcons.insert(icon)
      }
      self.uploadIcons(icons.dropFirst(), size: size)
    }
  }

  private func upload(_ image: UIImage, label: String, manager: SDLManager, name fixedName: String? = nil,
                      overwrite: Bool = false, completion: @escaping (SDLImage?) -> Void) {
    let name = fixedName ?? "gfx-" + UUID().uuidString
    let artwork = SDLArtwork(image: image, name: name, persistent: false, as: .PNG)
    artwork.overwrite = overwrite
    let dimensions = "\(Int(image.size.width)) × \(Int(image.size.height))"
    let bytes = artwork.data.count
    let imageName = artwork.imageRPC.value
    let started = ProcessInfo.processInfo.systemUptime
    let token = generation
    manager.fileManager.upload(artwork: artwork) { [weak self] success, _, available, error in
      DispatchQueue.main.async {
        guard let self, token == self.generation else { return }
        let outcome = success ? "aceptado" : self.errorDescription(error)
        self.report("PutFile \(label) · PNG \(dimensions), \(bytes) B: \(outcome) en \(self.elapsed(started)) ms. Disponible: \(available) B.")
        completion(success ? SDLImage(name: imageName, isTemplate: false) : nil)
      }
    }
  }

  private func sendShow(_ image: SDLImage, label: String, withText: Bool) {
    guard let layout, let manager = permitted(rpc: .show) else { return }
    guard driving?.reserveGraphicsShow() == true else {
      report("Espera cuatro segundos entre solicitudes Show de texto o gráficos."); return
    }
    let request = SDLShow()
    request.graphic = image
    if layout != .largeGraphic {
      let advertised = current?.textFields ?? []
      let lines = withText ? driving?.preview?.lines ?? [] : []
      let values = Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0.text) })
      for field in advertised {
        let width = field.width.intValue
        let encoding: DrivingTextField.Encoding = field.characterSet == .utf8 ? .utf8
          : field.characterSet == .iso88591 ? .latin1 : .ascii
        func text(_ number: Int) -> String {
          DrivingTextField(number: number, width: width, encoding: encoding).fit(values[number] ?? "")
        }
        switch field.name {
        case .mainField1: request.mainField1 = text(1)
        case .mainField2: request.mainField2 = text(2)
        case .mainField3: request.mainField3 = text(3)
        case .mainField4: request.mainField4 = text(4)
        default: break
        }
      }
    }
    isBusy = true
    hasObservation = false
    let started = ProcessInfo.processInfo.systemUptime
    showAt = started
    lastShow = "\(layout.rawValue) / \(label)"
    let textCount = [request.mainField1, request.mainField2, request.mainField3, request.mainField4]
      .compactMap { $0 }.filter { !$0.isEmpty }.count
    report("Show \(layout.rawValue) / \(label) enviado con \(textCount) campos de texto.")
    let token = generation
    manager.send(request: request) { [weak self] _, response, error in
      DispatchQueue.main.async {
        guard let self, token == self.generation else { return }
        self.isBusy = false
        self.hasObservation = true
        self.report("Show \(layout.rawValue) / \(label): \(self.result(response, error)) en \(self.elapsed(started)) ms.")
      }
    }
  }

  private func resumeText() {
    clearAssets()
    current = nil
    layout = nil
    holdsDisplay = false
    driving?.resumeAfterGraphics()
    report("Pantalla de texto reanudada.")
  }

  private func clearAssets() {
    assets = [:]
    compositeRequest = nil
    uploadedIcons = []
    hasObservation = false
    showAt = nil
    lastShow = nil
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

  private func graphic(_ capabilities: SDLDisplayCapabilities) -> SDLImageField? {
    capabilities.imageFields?.first { $0.name == .graphic }
  }

  private func acceptsPNG(_ capabilities: SDLDisplayCapabilities) -> Bool {
    capabilities.graphicSupported.boolValue && (graphic(capabilities)?.imageTypeSupported.contains { $0.rawValue.rawValue == "GRAPHIC_PNG" } == true)
  }

  private func resolution(_ capabilities: SDLDisplayCapabilities) -> CGSize? {
    guard let resolution = graphic(capabilities)?.imageResolution else { return nil }
    return CGSize(width: resolution.resolutionWidth.intValue, height: resolution.resolutionHeight.intValue)
  }

  private func describe(_ capabilities: SDLDisplayCapabilities) {
    let dimensions = resolution(capabilities).map { "\(Int($0.width)) × \(Int($0.height)) px" } ?? "dimensiones sin anuncio"
    let formats = graphic(capabilities)?.imageTypeSupported.map { $0.rawValue.rawValue }.joined(separator: ", ") ?? "sin formatos"
    let types = capabilities.graphicSupported.boolValue ? "STATIC / DYNAMIC" : "DYNAMIC sin anuncio"
    capabilitySummary = "graphic: \(dimensions) · \(formats) · \(types)"
    log?(capabilitySummary)
  }

  private func elapsed(_ start: TimeInterval) -> Int {
    Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
  }

  private func result(_ response: SDLRPCResponse?, _ error: Error?) -> String {
    guard let response else { return errorDescription(error) }
    return "\(response.success.boolValue ? "aceptado" : "rechazado") (\(response.resultCode.rawValue.rawValue))"
  }

  private func errorDescription(_ error: Error?) -> String {
    guard let error = error as NSError? else { return "sin respuesta aceptada" }
    return "\(error.domain) \(error.code)"
  }

  private func report(_ message: String) {
    status = message
    log?(message)
  }
}

extension GraphicsProbe {
  private var visualOptions: [ProbeTemplate] {
    guard let original else { return [] }
    return DrivingVisualMode.candidates(templates: templates, pngSupported: acceptsPNG(original),
                                        size: resolution(original))
  }

  func startVisual() {
    guard visualCanStart, !holdsDisplay, !visualOwnsDisplay, !isBusy,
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
    guard let transition = visualTransition, !isBusy, visualRPC == nil,
          let manager, let driving, blockers?().isEmpty == true,
          manager.permissionManager.isRPCNameAllowed(.setDisplayLayout),
          driving.suspendForGraphics() else { return }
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
      visualReason = "Reconecta para recuperar la pantalla de texto"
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

  private func finishVisualLayout(_ target: ProbeTemplate?, response: SDLRPCResponse?) {
    isBusy = false
    guard let target else {
      if response?.success.boolValue == true {
        finishVisualTextRestore()
      } else {
        visualTransition = nil
        visualReason = "SYNC no confirmó el regreso a texto. Reconecta EcoSync."
      }
      return
    }

    if response == nil || response?.success.boolValue == true { visualRestoreRequired = true }
    if response?.success.boolValue == true, let caps = (response as? SDLSetDisplayLayoutResponse)?.displayCapabilities ?? original,
       acceptsPNG(caps) {
      let fields = SmartDeviceLinkSession.drivingFields(from: caps.textFields)
      let composite = target == .largeGraphic
      let size = resolution(caps)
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
    if response == nil { visualCandidates = [] }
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
      image = ProbeArt.drivingIcon(value, size: ProbeArt.size(advertised: resolution(current), composite: false))
      name = "eco-driving-icon-" + value.rawValue
      icon = value
    case .panel(let content):
      image = ProbeArt.dashboard(content, size: ProbeArt.size(advertised: resolution(current), composite: true))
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
    upload(image, label: "diseño visual", manager: manager, name: name, overwrite: true) { [weak self] result in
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

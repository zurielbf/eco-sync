import SwiftUI

extension EcoDesign {
  static let navy = Color(red: 0.05, green: 0.09, blue: 0.16)
  static let music = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
      ? UIColor(red: 1, green: 0.43, blue: 0.55, alpha: 1)
      : UIColor(red: 0.75, green: 0.12, blue: 0.30, alpha: 1)
  })
  static let compactGap: CGFloat = 10
}

extension View {
  @ViewBuilder func ecoGlass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
    if #available(iOS 26, *) {
      glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
    } else {
      background(.regularMaterial, in: shape)
    }
  }
}

struct EcoPressStyle: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.72 : 1)
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
  }
}

/// Original side profile with the compact SUV's high hood, upright hatch and rear spare-wheel cover.
struct EcoSportProfile: View {
  var body: some View {
    Canvas { canvas, size in
      let scale = min(size.width / 268, size.height / 112)
      var context = canvas
      context.translateBy(x: (size.width - 268 * scale) / 2, y: (size.height - 112 * scale) / 2)
      context.scaleBy(x: scale, y: scale)
      let ink = Color(red: 0.66, green: 0.79, blue: 0.94)
      let body = Path { path in
        path.move(to: .init(x: 16, y: 82))
        path.addQuadCurve(to: .init(x: 20, y: 59), control: .init(x: 14, y: 67))
        path.addQuadCurve(to: .init(x: 68, y: 49), control: .init(x: 32, y: 54))
        path.addQuadCurve(to: .init(x: 109, y: 25), control: .init(x: 87, y: 28))
        path.addQuadCurve(to: .init(x: 209, y: 25), control: .init(x: 164, y: 19))
        path.addQuadCurve(to: .init(x: 237, y: 49), control: .init(x: 225, y: 28))
        path.addLine(to: .init(x: 241, y: 57))
        path.addQuadCurve(to: .init(x: 256, y: 64), control: .init(x: 254, y: 56))
        path.addQuadCurve(to: .init(x: 254, y: 83), control: .init(x: 261, y: 75))
        path.addLine(to: .init(x: 244, y: 84))
        path.addLine(to: .init(x: 241, y: 90))
        path.addLine(to: .init(x: 19, y: 90))
        path.closeSubpath()
      }
      context.fill(body, with: .color(Color(red: 0.19, green: 0.36, blue: 0.59)))
      context.stroke(body, with: .color(ink), style: .init(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

      let glazing = Path { path in
        path.move(to: .init(x: 83, y: 51))
        path.addQuadCurve(to: .init(x: 119, y: 31), control: .init(x: 102, y: 32))
        path.addQuadCurve(to: .init(x: 204, y: 31), control: .init(x: 161, y: 27))
        path.addQuadCurve(to: .init(x: 222, y: 49), control: .init(x: 215, y: 35))
        path.addLine(to: .init(x: 83, y: 53))
        path.closeSubpath()
      }
      context.fill(glazing, with: .color(EcoDesign.navy))
      context.stroke(glazing, with: .color(ink.opacity(0.85)), lineWidth: 1.3)
      let details = Path { path in
        for (x, lower) in [(129.0, 131.0), (179, 180)] {
          path.move(to: .init(x: x, y: 31))
          path.addLine(to: .init(x: lower, y: 85))
        }
        path.move(to: .init(x: 27, y: 69))
        path.addQuadCurve(to: .init(x: 229, y: 62), control: .init(x: 105, y: 63))
        path.move(to: .init(x: 107, y: 22))
        path.addQuadCurve(to: .init(x: 200, y: 21), control: .init(x: 154, y: 15))
        path.move(to: .init(x: 116, y: 61))
        path.addLine(to: .init(x: 124, y: 61))
        path.move(to: .init(x: 164, y: 60))
        path.addLine(to: .init(x: 172, y: 60))
      }
      context.stroke(details, with: .color(ink.opacity(0.65)), style: .init(lineWidth: 1.35, lineCap: .round))
      context.fill(Path(roundedRect: CGRect(x: 20, y: 59, width: 29, height: 6), cornerRadius: 3),
                   with: .color(.white))
      context.fill(Path(roundedRect: CGRect(x: 224, y: 53, width: 15, height: 5), cornerRadius: 2.5),
                   with: .color(Color(red: 1, green: 0.45, blue: 0.51)))
      for x in [61.0, 207] {
        let tire = Path(ellipseIn: CGRect(x: x - 20, y: 69, width: 40, height: 40))
        let rim = Path(ellipseIn: CGRect(x: x - 12, y: 77, width: 24, height: 24))
        context.fill(tire, with: .color(EcoDesign.navy))
        context.stroke(tire, with: .color(ink), lineWidth: 1.5)
        context.stroke(rim, with: .color(ink.opacity(0.8)), lineWidth: 1.5)
        for step in 0..<5 {
          let angle = Double(step) * 2 * .pi / 5
          let spoke = Path { path in
            path.move(to: .init(x: x, y: 89))
            path.addLine(to: .init(x: x + 10 * cos(angle), y: 89 + 10 * sin(angle)))
          }
          context.stroke(spoke, with: .color(ink), lineWidth: 1.4)
        }
      }
    }
    .aspectRatio(268 / 112, contentMode: .fit)
    .accessibilityHidden(true)
  }
}

extension Maneuver {
  var pictogram: String {
    switch self {
    case .slightLeft: "arrow.up.left"
    case .left: "arrow.turn.up.left"
    case .slightRight: "arrow.up.right"
    case .right: "arrow.turn.up.right"
    case .straight: "arrow.up"
    case .arrival: "flag.checkered"
    case .uTurn: "arrow.uturn.down"
    }
  }
}

struct ManeuverHeadline: View {
  let state: NavigationState
  @ScaledMetric(relativeTo: .title) private var iconSize = 42.0

  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: state.maneuver?.pictogram ?? "location.fill")
        .font(.system(size: min(iconSize, 76), weight: .semibold))
        .foregroundStyle(EcoDesign.accent)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        if let distance = state.distance {
          Text(distance).font(.title.bold().monospacedDigit())
        }
        Text(state.instruction ?? state.maneuver?.rawValue ?? state.statusText)
          .font(.headline)
        if let street = state.street, street != state.instruction {
          Text(street).font(.subheadline).foregroundStyle(.secondary)
        }
      }
    }
    .accessibilityElement(children: .combine)
  }
}

struct RouteReadout: View {
  let eta: Date?
  let seconds: TimeInterval?
  let meters: Double?

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 18) { values }
      VStack(alignment: .leading, spacing: 9) { values }
    }
    .monospacedDigit()
  }

  @ViewBuilder private var values: some View {
    if let eta { metric("Llegada", value: eta.formatted(.dateTime.hour().minute())) }
    if let seconds { metric("Tiempo", value: Self.minutes(seconds)) }
    if let meters { metric("Distancia", value: Self.distance(meters)) }
  }

  private func metric(_ title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(value).font(.headline)
      Text(title).font(.caption).foregroundStyle(.secondary)
    }
    .fixedSize(horizontal: true, vertical: false)
    .accessibilityElement(children: .combine)
  }

  static func distance(_ meters: Double) -> String {
    if meters < 1_000 { return "\(Int(meters.rounded())) m" }
    return (meters / 1_000).formatted(.number.precision(.fractionLength(1))) + " km"
  }

  static func minutes(_ seconds: TimeInterval) -> String {
    "\(max(1, Int((seconds / 60).rounded(.up)))) min"
  }
}

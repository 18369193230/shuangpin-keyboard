import UIKit

/// Falling-particle styles for the keyboard backdrop, so the Liquid
/// Glass keycaps have something colorful to refract. All shapes are
/// drawn in code; no emoji, no image assets.
enum FallingLeavesStyle: String, CaseIterable {
    case maple
    case ginkgo
    case sakura
    case snow
    case willow

    var title: String {
        switch self {
        case .maple: return "枫叶"
        case .ginkgo: return "银杏"
        case .sakura: return "樱花"
        case .snow: return "雪花"
        case .willow: return "柳叶"
        }
    }

    /// Style persisted by the settings panel; maple is the default.
    static var saved: FallingLeavesStyle {
        let raw = UserDefaults.standard.string(forKey: "falling_leaves_style")
        return raw.flatMap(FallingLeavesStyle.init(rawValue:)) ?? .maple
    }

    fileprivate var colors: [UIColor] {
        switch self {
        case .maple:
            return [
                UIColor(red: 0.85, green: 0.25, blue: 0.12, alpha: 1),
                UIColor(red: 0.95, green: 0.48, blue: 0.10, alpha: 1),
                UIColor(red: 0.98, green: 0.72, blue: 0.16, alpha: 1),
                UIColor(red: 0.72, green: 0.16, blue: 0.10, alpha: 1),
            ]
        case .ginkgo:
            return [
                UIColor(red: 0.98, green: 0.78, blue: 0.16, alpha: 1),
                UIColor(red: 0.96, green: 0.68, blue: 0.10, alpha: 1),
                UIColor(red: 1.00, green: 0.85, blue: 0.30, alpha: 1),
                UIColor(red: 0.92, green: 0.60, blue: 0.12, alpha: 1),
            ]
        case .sakura:
            return [
                UIColor(red: 1.00, green: 0.72, blue: 0.82, alpha: 1),
                UIColor(red: 1.00, green: 0.62, blue: 0.76, alpha: 1),
                UIColor(red: 1.00, green: 0.82, blue: 0.88, alpha: 1),
                UIColor(red: 0.98, green: 0.55, blue: 0.70, alpha: 1),
            ]
        case .snow:
            // Near-white with an icy tint so flakes stay visible on the
            // light keyboard backdrop too.
            return [
                UIColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
                UIColor(red: 0.88, green: 0.94, blue: 1.00, alpha: 1),
                UIColor(red: 0.78, green: 0.88, blue: 1.00, alpha: 1),
                UIColor(red: 0.94, green: 0.97, blue: 1.00, alpha: 1),
            ]
        case .willow:
            return [
                UIColor(red: 0.30, green: 0.68, blue: 0.28, alpha: 1),
                UIColor(red: 0.42, green: 0.78, blue: 0.30, alpha: 1),
                UIColor(red: 0.20, green: 0.58, blue: 0.26, alpha: 1),
                UIColor(red: 0.55, green: 0.82, blue: 0.34, alpha: 1),
            ]
        }
    }

    /// Snow and petals drift slower than leaves.
    fileprivate var velocity: CGFloat {
        switch self {
        case .snow: return 50
        case .sakura: return 60
        case .maple, .ginkgo: return 75
        case .willow: return 85
        }
    }

    fileprivate var scale: CGFloat {
        switch self {
        case .snow: return 0.24
        case .sakura: return 0.27
        case .maple, .ginkgo, .willow: return 0.3
        }
    }
}

/// Decorative particles drifting down behind the keys. Pure
/// decoration: never intercepts touches.
final class FallingLeavesView: UIView {
    private let emitter = CAEmitterLayer()
    private(set) var style: FallingLeavesStyle
    private var isRunning = false

    override init(frame: CGRect) {
        style = .saved
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        emitter.emitterShape = .line
        emitter.renderMode = .unordered
        emitter.emitterCells = Self.makeCells(style: style)
        layer.addSublayer(emitter)
        stop()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        emitter.frame = bounds
        emitter.emitterPosition = CGPoint(x: bounds.midX, y: -24)
        emitter.emitterSize = CGSize(width: bounds.width, height: 1)
    }

    /// Swap the particle style; takes effect immediately when running
    /// (pre-rolled, so the new style is already mid-air).
    func setStyle(_ newStyle: FallingLeavesStyle) {
        guard newStyle != style else { return }
        style = newStyle
        emitter.emitterCells = Self.makeCells(style: style)
        if isRunning { start() }
    }

    func start() {
        isRunning = true
        isHidden = false
        emitter.birthRate = 1
        // Pre-roll so particles are already mid-air when the keyboard
        // opens instead of starting from an empty sky.
        emitter.beginTime = CACurrentMediaTime() - 6
    }

    func stop() {
        isRunning = false
        emitter.birthRate = 0
        isHidden = true
    }

    private static func makeCells(style: FallingLeavesStyle) -> [CAEmitterCell] {
        style.colors.map { color in
            let cell = CAEmitterCell()
            cell.contents = image(style: style, color: color)?.cgImage
            cell.birthRate = 0.42
            cell.lifetime = 6
            cell.lifetimeRange = 3
            cell.velocity = style.velocity
            cell.velocityRange = 10
            // Straight down, with a gentle sideways sway from the
            // emission spread, a light wind, plus a slow spin.
            cell.emissionLongitude = .pi / 2
            cell.emissionRange = 0.9
            cell.xAcceleration = 12
            cell.spin = 0.7
            cell.spinRange = 2.0
            cell.scale = style.scale
            cell.scaleRange = 0.1
            cell.alphaRange = 0.25
            cell.alphaSpeed = -0.04
            return cell
        }
    }

    private static func image(style: FallingLeavesStyle,
                              color: UIColor) -> UIImage? {
        switch style {
        case .maple: return mapleLeafImage(color: color)
        case .ginkgo: return ginkgoLeafImage(color: color)
        case .sakura: return sakuraImage(color: color)
        case .snow: return snowflakeImage(color: color)
        case .willow: return willowLeafImage(color: color)
        }
    }

    /// Maple leaf silhouette drawn from a symmetric lobed outline.
    private static func mapleLeafImage(color: UIColor) -> UIImage? {
        let size = CGSize(width: 36, height: 36)
        // Half-outline points (x, y) in unit space, mirrored for the
        // other side; stem at the bottom.
        let half: [(CGFloat, CGFloat)] = [
            (0.50, 0.02), (0.56, 0.20), (0.68, 0.10), (0.66, 0.28),
            (0.84, 0.24), (0.76, 0.40), (0.92, 0.44), (0.74, 0.56),
            (0.80, 0.72), (0.62, 0.64), (0.58, 0.82), (0.53, 0.74),
            (0.52, 0.98), (0.48, 0.98), (0.47, 0.74),
        ]
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let path = UIBezierPath()
            for (index, point) in half.enumerated() {
                let p = CGPoint(x: point.0 * size.width,
                                y: point.1 * size.height)
                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            for point in half.dropLast().reversed() {
                path.addLine(to: CGPoint(x: (1 - point.0) * size.width,
                                         y: point.1 * size.height))
            }
            path.close()
            color.withAlphaComponent(0.85).setFill()
            path.fill()
        }
    }

    /// Ginkgo leaf: golden fan with a center notch and a thin stem.
    private static func ginkgoLeafImage(color: UIColor) -> UIImage? {
        let size = CGSize(width: 36, height: 36)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let center = CGPoint(x: 18, y: 27)
            let radius: CGFloat = 16
            let path = UIBezierPath()
            // Fan outline sampled along the upper semicircle, dipping
            // in at the top center for the ginkgo notch.
            let steps = 24
            for step in 0...steps {
                let angle = CGFloat.pi
                    + CGFloat(step) / CGFloat(steps) * CGFloat.pi
                let notch = 1 - 0.22 * exp(-pow((angle - 1.5 * .pi) / 0.18, 2))
                let point = CGPoint(
                    x: center.x + radius * notch * cos(angle),
                    y: center.y + radius * notch * sin(angle))
                if step == 0 { path.move(to: point) }
                else { path.addLine(to: point) }
            }
            path.addLine(to: CGPoint(x: 19, y: 35))
            path.addLine(to: CGPoint(x: 17, y: 35))
            path.close()
            color.withAlphaComponent(0.88).setFill()
            path.fill()
        }
    }

    /// Sakura blossom: five rounded petals around a darker center.
    private static func sakuraImage(color: UIColor) -> UIImage? {
        let size = CGSize(width: 36, height: 36)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            cg.translateBy(x: 18, y: 18)
            color.withAlphaComponent(0.9).setFill()
            for petal in 0..<5 {
                cg.saveGState()
                cg.rotate(by: CGFloat(petal) * 2 * .pi / 5)
                let path = UIBezierPath()
                path.move(to: .zero)
                path.addQuadCurve(to: CGPoint(x: 0, y: -16),
                                  controlPoint: CGPoint(x: 7, y: -7))
                path.addQuadCurve(to: .zero,
                                  controlPoint: CGPoint(x: -7, y: -7))
                path.fill()
                cg.restoreGState()
            }
            UIColor(red: 0.92, green: 0.45, blue: 0.55, alpha: 0.9).setFill()
            UIBezierPath(ovalIn: CGRect(x: -2.5, y: -2.5,
                                        width: 5, height: 5)).fill()
        }
    }

    /// Snowflake: six arms with side branches, stroked.
    private static func snowflakeImage(color: UIColor) -> UIImage? {
        let size = CGSize(width: 36, height: 36)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            cg.translateBy(x: 18, y: 18)
            color.withAlphaComponent(0.95).setStroke()
            for arm in 0..<6 {
                cg.saveGState()
                cg.rotate(by: CGFloat(arm) * .pi / 3)
                let path = UIBezierPath()
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: 0, y: -16))
                // Two pairs of angled branches along the arm.
                for (y, length) in [(-9, 6), (-13, 4)] as [(CGFloat, CGFloat)] {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: length, y: y - length * 0.8))
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: -length, y: y - length * 0.8))
                }
                path.lineWidth = 2
                path.lineCapStyle = .round
                path.stroke()
                cg.restoreGState()
            }
        }
    }

    /// Willow leaf: one long slender blade with a center vein.
    private static func willowLeafImage(color: UIColor) -> UIImage? {
        let size = CGSize(width: 36, height: 36)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 15, y: 1))
            path.addQuadCurve(to: CGPoint(x: 21, y: 35),
                              controlPoint: CGPoint(x: 27, y: 16))
            path.addQuadCurve(to: CGPoint(x: 15, y: 1),
                              controlPoint: CGPoint(x: 11, y: 18))
            color.withAlphaComponent(0.88).setFill()
            path.fill()
            let vein = UIBezierPath()
            vein.move(to: CGPoint(x: 15.5, y: 3))
            vein.addQuadCurve(to: CGPoint(x: 20.5, y: 33),
                              controlPoint: CGPoint(x: 19, y: 17))
            color.withAlphaComponent(0.55).setStroke()
            vein.lineWidth = 1.2
            vein.stroke()
        }
    }
}

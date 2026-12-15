import UIKit

/// Cat styles for the paw-pat decoration. Vector-drawn in
/// code; no image assets bundled.
enum CatPawStyle: String, CaseIterable {
    case orange
    case black
    case white
    case calico
    case gray

    var title: String {
        switch self {
        case .orange: return "橘猫"
        case .black: return "黑猫"
        case .white: return "白猫"
        case .calico: return "三花"
        case .gray: return "灰猫"
        }
    }

    static var saved: CatPawStyle {
        CatPawStyle(rawValue: Settings.catPawStyle) ?? .orange
    }

    fileprivate struct Palette {
        let body: UIColor
        let muzzle: UIColor
        let earInner: UIColor
        let eye: UIColor
        let stripe: UIColor?
        let bowtie: UIColor
        /// Arm stroke. Separate from body: white/calico
        /// bodies are near-white and vanished into the
        /// white key faces as long white bars.
        let paw: UIColor
    }

    fileprivate var palette: Palette {
        switch self {
        case .orange:
            return Palette(
                body: UIColor(red: 0.96, green: 0.58, blue: 0.22, alpha: 1),
                muzzle: UIColor(red: 1.00, green: 0.90, blue: 0.78, alpha: 1),
                earInner: UIColor(red: 1.00, green: 0.72, blue: 0.72, alpha: 1),
                eye: UIColor(red: 0.25, green: 0.62, blue: 0.32, alpha: 1),
                stripe: UIColor(red: 0.82, green: 0.42, blue: 0.12, alpha: 1),
                bowtie: UIColor(red: 0.20, green: 0.55, blue: 0.85, alpha: 1),
                paw: UIColor(red: 0.93, green: 0.55, blue: 0.20, alpha: 1))
        case .black:
            return Palette(
                body: UIColor(red: 0.13, green: 0.13, blue: 0.16, alpha: 1),
                muzzle: UIColor(red: 0.24, green: 0.24, blue: 0.28, alpha: 1),
                earInner: UIColor(red: 0.95, green: 0.55, blue: 0.62, alpha: 1),
                eye: UIColor(red: 0.98, green: 0.85, blue: 0.20, alpha: 1),
                stripe: nil,
                bowtie: UIColor(red: 0.88, green: 0.22, blue: 0.28, alpha: 1),
                paw: UIColor(red: 0.16, green: 0.16, blue: 0.20, alpha: 1))
        case .white:
            return Palette(
                body: UIColor(red: 0.99, green: 0.98, blue: 0.97, alpha: 1),
                muzzle: UIColor(red: 1.00, green: 0.92, blue: 0.92, alpha: 1),
                earInner: UIColor(red: 1.00, green: 0.68, blue: 0.76, alpha: 1),
                eye: UIColor(red: 0.30, green: 0.58, blue: 0.92, alpha: 1),
                stripe: nil,
                bowtie: UIColor(red: 0.98, green: 0.55, blue: 0.72, alpha: 1),
                paw: UIColor(red: 0.88, green: 0.76, blue: 0.80, alpha: 1))
        case .calico:
            return Palette(
                body: UIColor(red: 0.99, green: 0.97, blue: 0.93, alpha: 1),
                muzzle: UIColor(red: 1.00, green: 0.94, blue: 0.88, alpha: 1),
                earInner: UIColor(red: 1.00, green: 0.70, blue: 0.74, alpha: 1),
                eye: UIColor(red: 0.35, green: 0.28, blue: 0.20, alpha: 1),
                stripe: nil,
                bowtie: UIColor(red: 0.95, green: 0.62, blue: 0.18, alpha: 1),
                paw: UIColor(red: 0.90, green: 0.72, blue: 0.58, alpha: 1))
        case .gray:
            return Palette(
                body: UIColor(red: 0.55, green: 0.58, blue: 0.64, alpha: 1),
                muzzle: UIColor(red: 0.86, green: 0.88, blue: 0.91, alpha: 1),
                earInner: UIColor(red: 0.96, green: 0.68, blue: 0.72, alpha: 1),
                eye: UIColor(red: 0.95, green: 0.68, blue: 0.18, alpha: 1),
                stripe: UIColor(red: 0.40, green: 0.43, blue: 0.49, alpha: 1),
                bowtie: UIColor(red: 0.55, green: 0.35, blue: 0.85, alpha: 1),
                paw: UIColor(red: 0.52, green: 0.55, blue: 0.62, alpha: 1))
        }
    }
}

/// One cat perched on the keyboard's top edge, front paws
/// dangling over the top row. Every key press stretches one
/// arm out to pat that key (pink flash under the paw), then
/// retracts. Pure decoration: never intercepts touches,
/// never blocks typing.
///
/// Memory-first (user rule: fun feature, must not bloat
/// memory): the whole static cat head is ONE small rendered
/// image (50x38pt, reused, released on stop); the moving
/// parts are four CAShapeLayers total (two dangling arms,
/// one pat arm, one key flash) and three reused animation
/// objects. No display link, no timers while idle, no
/// per-press view/layer allocation -- a pat only swaps
/// paths/values on the existing layers. stop() releases
/// the image and every layer.
final class CatPawView: UIView {
    private(set) var style: CatPawStyle = .orange
    private var isRunning = false
    private var builtWidth: CGFloat = 0

    private let headView = UIImageView()
    private let highlightLayer = CAShapeLayer()
    private let leftArmLayer = CAShapeLayer()
    private let rightArmLayer = CAShapeLayer()
    private let patArmLayer = CAShapeLayer()
    private let patAnimation = CAKeyframeAnimation(keyPath: "path")
    private let flashAnimation = CAKeyframeAnimation(keyPath: "opacity")
    private let tiltAnimation = CABasicAnimation(
        keyPath: "transform.rotation.z")
    private var restoreWork: DispatchWorkItem?
    private var patGeneration = 0
    /// Current pat endpoint (model value), for redirecting
    /// mid-flight from the presentation position.
    private var patTarget: CGPoint = .zero

    // Geometry (shrunk ~40% on device feedback: the head
    // blocked the middle of the candidate strip and the
    // long pale dangling arms covered key faces): head
    // image 50x38 centered at the top, head center y=19
    // inside the 54pt top bar; dangling paw tips end at
    // y=43, still inside the top bar, clear of the keys.
    // Only the pat arm reaches down to the pressed key.
    private var centerX: CGFloat { bounds.width / 2 }
    private let headCenterY: CGFloat = 19
    private let headImageSize = CGSize(width: 50, height: 38)

    private func shoulder(side: CGFloat) -> CGPoint {
        CGPoint(x: centerX + side * 11, y: headCenterY + 10)
    }
    private func restingPaw(side: CGFloat) -> CGPoint {
        CGPoint(x: centerX + side * 10, y: headCenterY + 24)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true
        isHidden = true
        headView.isUserInteractionEnabled = false
        headView.alpha = 0.92
        let keyTimes: [NSNumber] = [0, 0.34, 0.52, 1]
        patAnimation.keyTimes = keyTimes
        patAnimation.duration = 0.42
        patAnimation.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeInEaseOut),
        ]
        flashAnimation.keyTimes = [0, 0.34, 0.6, 1]
        flashAnimation.values = [0, 0.40, 0.40, 0]
        flashAnimation.duration = 0.42
        tiltAnimation.duration = 0.14
        tiltAnimation.autoreverses = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if isRunning, bounds.width > 0,
           abs(bounds.width - builtWidth) > 1 {
            layoutCat()
        }
    }

    func start(style newStyle: CatPawStyle) {
        let styleChanged = newStyle != style
        style = newStyle
        isRunning = true
        isHidden = false
        if headView.image == nil || styleChanged {
            headView.image = Self.renderHead(style: style)
        }
        if headView.superview == nil {
            layer.addSublayer(highlightLayer)
            layer.addSublayer(leftArmLayer)
            layer.addSublayer(rightArmLayer)
            layer.addSublayer(patArmLayer)
            addSubview(headView)
        }
        if bounds.width > 0 { layoutCat() }
    }

    func stop() {
        isRunning = false
        restoreWork?.cancel()
        restoreWork = nil
        patGeneration += 1
        patArmLayer.removeAllAnimations()
        highlightLayer.removeAllAnimations()
        headView.layer.removeAllAnimations()
        headView.image = nil
        headView.removeFromSuperview()
        highlightLayer.removeFromSuperlayer()
        leftArmLayer.removeFromSuperlayer()
        rightArmLayer.removeFromSuperlayer()
        patArmLayer.removeFromSuperlayer()
        builtWidth = 0
        isHidden = true
    }

    private func layoutCat() {
        builtWidth = bounds.width
        let palette = style.palette
        headView.frame = CGRect(
            x: centerX - headImageSize.width / 2, y: 0,
            width: headImageSize.width,
            height: headImageSize.height)
        for (arm, side) in [(leftArmLayer, CGFloat(-1)),
                            (rightArmLayer, CGFloat(1))] {
            arm.path = armPath(from: shoulder(side: side),
                               to: restingPaw(side: side)).cgPath
            arm.fillColor = nil
            arm.strokeColor = palette.paw
                .withAlphaComponent(0.85).cgColor
            arm.lineWidth = 7
            arm.lineCap = .round
            arm.isHidden = false
        }
        patArmLayer.fillColor = nil
        patArmLayer.strokeColor = palette.paw
            .withAlphaComponent(0.9).cgColor
        patArmLayer.lineWidth = 8.5
        patArmLayer.lineCap = .round
        patArmLayer.isHidden = true
        highlightLayer.fillColor = UIColor(
            red: 1.0, green: 0.45, blue: 0.62, alpha: 1).cgColor
        highlightLayer.opacity = 0
    }

    // MARK: - Pat animation

    /// Stretch the nearer arm to `keyFrame` (this view's
    /// coordinates) and pat its center. Rapid presses
    /// redirect the same layers/animations; nothing queues.
    func pat(keyFrame: CGRect) {
        guard isRunning, bounds.width > 0 else { return }
        if abs(bounds.width - builtWidth) > 1 { layoutCat() }
        patGeneration += 1
        let generation = patGeneration
        restoreWork?.cancel()

        let target = CGPoint(x: keyFrame.midX, y: keyFrame.midY)
        let side: CGFloat = target.x < centerX ? -1 : 1
        let origin = shoulder(side: side)
        let rest = restingPaw(side: side)
        // Redirect from wherever the paw currently is: the
        // presentation path's endpoint is not readable, so
        // approximate with the last target while a pat is
        // still in flight, else the resting paw.
        let inFlight = patArmLayer.animation(forKey: "pat") != nil
        let start = inFlight ? patTarget : rest
        patTarget = target

        leftArmLayer.isHidden = side < 0
        rightArmLayer.isHidden = side > 0
        patArmLayer.isHidden = false

        patAnimation.values = [
            armPath(from: origin, to: start).cgPath,
            armPath(from: origin, to: target).cgPath,
            armPath(from: origin, to: target).cgPath,
            armPath(from: origin, to: rest).cgPath,
        ]
        patArmLayer.path = armPath(from: origin, to: rest).cgPath
        patArmLayer.removeAnimation(forKey: "pat")
        patArmLayer.add(patAnimation, forKey: "pat")

        highlightLayer.path = UIBezierPath(
            roundedRect: keyFrame.insetBy(dx: 1, dy: 1),
            cornerRadius: 11).cgPath
        highlightLayer.removeAnimation(forKey: "flash")
        highlightLayer.add(flashAnimation, forKey: "flash")

        tiltAnimation.fromValue = 0
        tiltAnimation.toValue = side * 0.07
        headView.layer.removeAnimation(forKey: "tilt")
        headView.layer.add(tiltAnimation, forKey: "tilt")

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.patGeneration == generation
            else { return }
            self.leftArmLayer.isHidden = false
            self.rightArmLayer.isHidden = false
            self.patArmLayer.isHidden = true
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + 0.42, execute: work)
    }

    private func armPath(from origin: CGPoint,
                         to paw: CGPoint) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: origin)
        let mid = CGPoint(x: (origin.x + paw.x) / 2,
                          y: (origin.y + paw.y) / 2 + 5)
        path.addQuadCurve(to: paw, controlPoint: mid)
        return path
    }

    // MARK: - Static head (rendered once per style)

    private static func renderHead(style: CatPawStyle) -> UIImage {
        // Drawn in the original 84x64 coordinate space,
        // scaled down to 50x38 (~40% smaller, and a
        // smaller bitmap: memory goes down, not up).
        let size = CGSize(width: 50, height: 38)
        let palette = style.palette
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { rendererContext in
            rendererContext.cgContext.scaleBy(
                x: size.width / 84, y: size.height / 64)
            let cx: CGFloat = 42
            let cy: CGFloat = 31
            func fill(_ path: UIBezierPath, _ color: UIColor) {
                color.setFill()
                path.fill()
            }
            func ellipse(_ rect: CGRect) -> UIBezierPath {
                UIBezierPath(ovalIn: rect)
            }
            // Ears.
            for side in [CGFloat(-1), CGFloat(1)] {
                let baseX = cx + side * 17
                let ear = UIBezierPath()
                ear.move(to: CGPoint(x: baseX - 10, y: cy - 14))
                ear.addLine(to: CGPoint(x: baseX + side * 3,
                                        y: cy - 30))
                ear.addLine(to: CGPoint(x: baseX + 11, y: cy - 12))
                ear.close()
                fill(ear, palette.body)
                let inner = UIBezierPath()
                inner.move(to: CGPoint(x: baseX - 5, y: cy - 15))
                inner.addLine(to: CGPoint(x: baseX + side * 2,
                                          y: cy - 25))
                inner.addLine(to: CGPoint(x: baseX + 6, y: cy - 13))
                inner.close()
                fill(inner, palette.earInner)
            }
            // Head.
            let headRect = CGRect(x: cx - 28, y: cy - 22.5,
                                  width: 56, height: 45)
            fill(ellipse(headRect), palette.body)
            // Calico patches, clipped to the head.
            if style == .calico {
                let ctx = UIGraphicsGetCurrentContext()
                ctx?.saveGState()
                ellipse(headRect).addClip()
                fill(ellipse(CGRect(x: cx - 30, y: cy - 26,
                                    width: 30, height: 26)),
                     UIColor(red: 0.96, green: 0.58,
                             blue: 0.22, alpha: 1))
                fill(ellipse(CGRect(x: cx + 8, y: cy - 24,
                                    width: 26, height: 22)),
                     UIColor(red: 0.20, green: 0.18,
                             blue: 0.20, alpha: 1))
                ctx?.restoreGState()
            }
            // Forehead stripes.
            if let stripe = palette.stripe {
                stripe.setStroke()
                for dx in [-9, 0, 9] as [CGFloat] {
                    let line = UIBezierPath()
                    line.lineWidth = 3
                    line.lineCapStyle = .round
                    line.move(to: CGPoint(x: cx + dx, y: cy - 20))
                    line.addLine(to: CGPoint(x: cx + dx,
                                             y: cy - 13))
                    line.stroke()
                }
            }
            // Muzzle, nose, mouth.
            fill(ellipse(CGRect(x: cx - 13, y: cy + 5,
                                width: 26, height: 15)),
                 palette.muzzle)
            let nose = UIBezierPath()
            nose.move(to: CGPoint(x: cx - 3.5, y: cy + 7))
            nose.addLine(to: CGPoint(x: cx + 3.5, y: cy + 7))
            nose.addLine(to: CGPoint(x: cx, y: cy + 11))
            nose.close()
            fill(nose, UIColor(red: 0.96, green: 0.45,
                               blue: 0.55, alpha: 1))
            let mouth = UIBezierPath()
            mouth.lineWidth = 1.4
            mouth.lineCapStyle = .round
            mouth.move(to: CGPoint(x: cx, y: cy + 11))
            mouth.addQuadCurve(
                to: CGPoint(x: cx - 5, y: cy + 14),
                controlPoint: CGPoint(x: cx - 2.5, y: cy + 14.5))
            mouth.move(to: CGPoint(x: cx, y: cy + 11))
            mouth.addQuadCurve(
                to: CGPoint(x: cx + 5, y: cy + 14),
                controlPoint: CGPoint(x: cx + 2.5, y: cy + 14.5))
            UIColor(white: 0.25, alpha: 0.7).setStroke()
            mouth.stroke()
            // Big eyes with vertical pupils.
            for side in [CGFloat(-1), CGFloat(1)] {
                let ex = cx + side * 13
                fill(ellipse(CGRect(x: ex - 6.5, y: cy - 9,
                                    width: 13, height: 15)),
                     palette.eye)
                fill(ellipse(CGRect(x: ex - 2, y: cy - 6.5,
                                    width: 4, height: 10)),
                     UIColor(white: 0.08, alpha: 1))
                fill(ellipse(CGRect(x: ex - 4.5, y: cy - 7.5,
                                    width: 3.4, height: 3.4)),
                     UIColor(white: 1, alpha: 0.95))
            }
            // Whiskers.
            UIColor(white: 0.45, alpha: 0.55).setStroke()
            for side in [CGFloat(-1), CGFloat(1)] {
                for dy in [CGFloat(6), CGFloat(10)] {
                    let line = UIBezierPath()
                    line.lineWidth = 1.1
                    line.lineCapStyle = .round
                    line.move(to: CGPoint(x: cx + side * 15,
                                          y: cy + dy))
                    line.addLine(to: CGPoint(
                        x: cx + side * 31,
                        y: cy + dy + (dy == 6 ? -2 : 2)))
                    line.stroke()
                }
            }
            // Bowtie under the chin.
            for side in [CGFloat(-1), CGFloat(1)] {
                let wing = UIBezierPath()
                wing.move(to: CGPoint(x: cx, y: cy + 21))
                wing.addLine(to: CGPoint(x: cx + side * 11,
                                         y: cy + 15.5))
                wing.addLine(to: CGPoint(x: cx + side * 11,
                                         y: cy + 26.5))
                wing.close()
                fill(wing, palette.bowtie)
            }
            fill(ellipse(CGRect(x: cx - 3.5, y: cy + 17.5,
                                width: 7, height: 7)),
                 palette.bowtie)
        }
    }
}

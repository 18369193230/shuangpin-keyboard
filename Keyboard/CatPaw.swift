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
/// one pat arm, one key flash) and reused animation
/// objects. No display link, no per-press view/layer
/// allocation -- a pat only swaps paths/values on the
/// existing layers. Idle ducking (below) reuses one mask
/// layer and one work item. stop() releases the image,
/// every layer and the mask.
///
/// Idle: 1.2s after the last press (or after appearing)
/// the cat ducks down behind the top edge -- a mask
/// shrinks to the top 13pt so only the ear tips and a
/// sliver of forehead peek out, arms fade with it. The
/// next press wakes it instantly (mask off, small pop)
/// and the pat proceeds in the same beat, so typing
/// never waits on the cat.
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
    /// Idle-duck mask: one reused layer, only attached
    /// while ducked/ducking. Its frame animates from the
    /// full bounds down to the ear strip.
    private let idleMask = CALayer()
    private let maskBoundsAnimation = CABasicAnimation(
        keyPath: "bounds")
    private let maskPositionAnimation = CABasicAnimation(
        keyPath: "position")
    private let duckAnimation = CABasicAnimation(
        keyPath: "transform.translation.y")
    private let fadeAnimation = CABasicAnimation(
        keyPath: "opacity")
    /// Pupils + highlights live on their own tiny layers
    /// (sublayers of the head image view, so duck/tilt
    /// carry them) instead of being baked into the head
    /// bitmap: a pat just translates the group toward
    /// the pressed key -- the cat watches your finger.
    /// No redraw, two small shape layers.
    private let pupilGroup = CALayer()
    private let pupilLayer = CAShapeLayer()
    private let highlightDotLayer = CAShapeLayer()
    private let gazeAnimation = CABasicAnimation(
        keyPath: "transform")
    private var gazeOffset: CGPoint = .zero
    private var restoreWork: DispatchWorkItem?
    private var idleWork: DispatchWorkItem?
    private var isDucked = false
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
    /// Ducked: mask keeps only this top strip visible --
    /// ear tips plus a sliver of forehead.
    private let earStripHeight: CGFloat = 13
    private let idleDelay: TimeInterval = 1.2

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
        gazeAnimation.duration = 0.18
        gazeAnimation.timingFunction = CAMediaTimingFunction(
            name: .easeOut)
        idleMask.backgroundColor = UIColor.black.cgColor
        for animation in [maskBoundsAnimation,
                          maskPositionAnimation,
                          duckAnimation, fadeAnimation] {
            animation.duration = 0.35
            animation.timingFunction = CAMediaTimingFunction(
                name: .easeInEaseOut)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if isRunning, bounds.width > 0,
           abs(bounds.width - builtWidth) > 1 {
            layoutCat()
            if isDucked {
                // Width changed mid-duck (rotation): snap
                // the mask to the new ear strip.
                idleMask.removeAllAnimations()
                idleMask.frame = CGRect(
                    x: 0, y: 0, width: bounds.width,
                    height: earStripHeight)
            }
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
            pupilGroup.addSublayer(pupilLayer)
            pupilGroup.addSublayer(highlightDotLayer)
            headView.layer.addSublayer(pupilGroup)
        }
        if bounds.width > 0 { layoutCat() }
        wake()
        scheduleIdle()
    }

    func stop() {
        isRunning = false
        restoreWork?.cancel()
        restoreWork = nil
        idleWork?.cancel()
        idleWork = nil
        patGeneration += 1
        patArmLayer.removeAllAnimations()
        highlightLayer.removeAllAnimations()
        headView.layer.removeAllAnimations()
        idleMask.removeAllAnimations()
        layer.mask = nil
        isDucked = false
        headView.transform = .identity
        leftArmLayer.opacity = 1
        rightArmLayer.opacity = 1
        pupilGroup.removeAllAnimations()
        pupilGroup.removeFromSuperlayer()
        pupilLayer.removeFromSuperlayer()
        highlightDotLayer.removeFromSuperlayer()
        pupilGroup.transform = CATransform3DIdentity
        gazeOffset = .zero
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
        layoutPupils()
    }

    /// Pupil/highlight paths in head-image coordinates
    /// (50x38), matching the iris positions renderHead
    /// draws in its 84x64 space. Static paths; only the
    /// group transform moves.
    private func layoutPupils() {
        let sx = headImageSize.width / 84
        let sy = headImageSize.height / 64
        let pupils = UIBezierPath()
        let dots = UIBezierPath()
        for side in [CGFloat(-1), CGFloat(1)] {
            let ex = 42 + side * 14
            pupils.append(UIBezierPath(ovalIn: CGRect(
                x: (ex - 4.6) * sx, y: (31 - 8) * sy,
                width: 9.2 * sx, height: 13 * sy)))
            dots.append(UIBezierPath(ovalIn: CGRect(
                x: (ex - 5.5) * sx, y: (31 - 8.5) * sy,
                width: 5 * sx, height: 5 * sy)))
            dots.append(UIBezierPath(ovalIn: CGRect(
                x: (ex + 1.5) * sx, y: (31 - 1) * sy,
                width: 2.6 * sx, height: 2.6 * sy)))
        }
        pupilLayer.path = pupils.cgPath
        pupilLayer.fillColor = UIColor(
            white: 0.08, alpha: 1).cgColor
        highlightDotLayer.path = dots.cgPath
        highlightDotLayer.fillColor = UIColor(
            white: 1, alpha: 0.95).cgColor
    }

    /// Slide the pupils toward the pressed key: left/
    /// right by horizontal distance, down by row depth,
    /// clamped so they stay inside the iris.
    private func lookAt(keyCenter: CGPoint) {
        let dx = max(-1, min(1,
            (keyCenter.x - centerX) / max(1, bounds.width / 2)))
            * 2.2
        let dy = max(0, min(1,
            (keyCenter.y - headCenterY) / 140)) * 1.8
        moveGaze(to: CGPoint(x: dx, y: dy), duration: 0.18)
    }

    private func moveGaze(to offset: CGPoint,
                          duration: TimeInterval) {
        gazeAnimation.duration = duration
        gazeAnimation.fromValue = NSValue(
            caTransform3D: CATransform3DMakeTranslation(
                gazeOffset.x, gazeOffset.y, 0))
        gazeAnimation.toValue = NSValue(
            caTransform3D: CATransform3DMakeTranslation(
                offset.x, offset.y, 0))
        gazeOffset = offset
        pupilGroup.transform = CATransform3DMakeTranslation(
            offset.x, offset.y, 0)
        pupilGroup.removeAnimation(forKey: "gaze")
        pupilGroup.add(gazeAnimation, forKey: "gaze")
    }

    // MARK: - Pat animation

    /// Stretch the nearer arm to `keyFrame` (this view's
    /// coordinates) and pat its center. Rapid presses
    /// redirect the same layers/animations; nothing queues.
    func pat(keyFrame: CGRect) {
        guard isRunning, bounds.width > 0 else { return }
        // Wake first, same beat: mask off instantly so
        // the pat arm is never clipped by the ear strip.
        wake()
        scheduleIdle()
        if abs(bounds.width - builtWidth) > 1 { layoutCat() }
        patGeneration += 1
        let generation = patGeneration
        restoreWork?.cancel()

        let target = CGPoint(x: keyFrame.midX, y: keyFrame.midY)
        lookAt(keyCenter: target)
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
            // Eyes drift back to center after the pat.
            self.moveGaze(to: .zero, duration: 0.3)
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + 0.42, execute: work)
    }

    // MARK: - Idle duck (ears only)

    /// One reused work item, re-armed on every press:
    /// 1.2s with no press and the cat ducks. No timer
    /// object, nothing allocated per press beyond the
    /// work item the restore path already uses.
    private func scheduleIdle() {
        idleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.duck()
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + idleDelay, execute: work)
    }

    private func duck() {
        guard isRunning, !isDucked, bounds.width > 0
        else { return }
        isDucked = true
        // Mask shrinks full-bounds -> ear strip; model
        // values land on the strip, animations run from
        // the full frame. Head sinks 3pt for the duck
        // feel, dangling arms fade out under the mask.
        let full = bounds
        let strip = CGRect(x: 0, y: 0, width: bounds.width,
                           height: earStripHeight)
        idleMask.frame = strip
        layer.mask = idleMask
        maskBoundsAnimation.fromValue = NSValue(
            cgRect: CGRect(origin: .zero, size: full.size))
        maskBoundsAnimation.toValue = NSValue(
            cgRect: CGRect(origin: .zero, size: strip.size))
        idleMask.removeAnimation(forKey: "duckBounds")
        idleMask.add(maskBoundsAnimation, forKey: "duckBounds")
        maskPositionAnimation.fromValue = NSValue(
            cgPoint: CGPoint(x: full.midX, y: full.midY))
        maskPositionAnimation.toValue = NSValue(
            cgPoint: CGPoint(x: strip.midX, y: strip.midY))
        idleMask.removeAnimation(forKey: "duckPosition")
        idleMask.add(maskPositionAnimation,
                     forKey: "duckPosition")
        headView.transform = CGAffineTransform(
            translationX: 0, y: 3)
        duckAnimation.fromValue = 0
        duckAnimation.toValue = 3
        headView.layer.removeAnimation(forKey: "duck")
        headView.layer.add(duckAnimation, forKey: "duck")
        fadeAnimation.fromValue = 1
        fadeAnimation.toValue = 0
        for arm in [leftArmLayer, rightArmLayer] {
            arm.opacity = 0
            arm.removeAnimation(forKey: "duckFade")
            arm.add(fadeAnimation, forKey: "duckFade")
        }
    }

    /// Instant wake: mask off, transforms/opacity reset,
    /// then a small pop (head rises 3pt) so it reads as
    /// the cat springing back up. Safe to call when not
    /// ducked -- it just cancels any pending duck.
    private func wake() {
        idleWork?.cancel()
        idleWork = nil
        guard isDucked else { return }
        isDucked = false
        idleMask.removeAllAnimations()
        layer.mask = nil
        leftArmLayer.removeAnimation(forKey: "duckFade")
        rightArmLayer.removeAnimation(forKey: "duckFade")
        leftArmLayer.opacity = 1
        rightArmLayer.opacity = 1
        headView.transform = .identity
        duckAnimation.fromValue = 3
        duckAnimation.toValue = 0
        duckAnimation.duration = 0.16
        headView.layer.removeAnimation(forKey: "duck")
        headView.layer.add(duckAnimation, forKey: "duck")
        duckAnimation.duration = 0.35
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
            // Q-style redraw (user: previous cat was
            // ugly): big round face filling the frame,
            // short stubby ears, huge glossy eyes,
            // blush, tiny omega mouth. Same 50x38
            // bitmap, so memory is unchanged.
            //
            // Short round ears, mostly tucked behind
            // the big head -- tips only just clear it,
            // which is also what peeks out when ducked.
            for side in [CGFloat(-1), CGFloat(1)] {
                let baseX = cx + side * 20
                let ear = UIBezierPath()
                ear.move(to: CGPoint(x: baseX - 11, y: cy - 12))
                ear.addQuadCurve(
                    to: CGPoint(x: baseX + side * 2, y: cy - 27),
                    controlPoint: CGPoint(x: baseX - 9,
                                          y: cy - 24))
                ear.addQuadCurve(
                    to: CGPoint(x: baseX + 12, y: cy - 10),
                    controlPoint: CGPoint(x: baseX + 9,
                                          y: cy - 22))
                ear.close()
                fill(ear, palette.body)
                let inner = UIBezierPath()
                inner.move(to: CGPoint(x: baseX - 5, y: cy - 13))
                inner.addQuadCurve(
                    to: CGPoint(x: baseX + side * 1, y: cy - 22),
                    controlPoint: CGPoint(x: baseX - 4,
                                          y: cy - 20))
                inner.addQuadCurve(
                    to: CGPoint(x: baseX + 6, y: cy - 12),
                    controlPoint: CGPoint(x: baseX + 5,
                                          y: cy - 18))
                inner.close()
                fill(inner, palette.earInner)
            }
            // Big round face with cheek puffs.
            let headRect = CGRect(x: cx - 32, y: cy - 21,
                                  width: 64, height: 44)
            fill(ellipse(headRect), palette.body)
            for side in [CGFloat(-1), CGFloat(1)] {
                fill(ellipse(CGRect(
                    x: cx + side * 24 - 11, y: cy + 2,
                    width: 22, height: 18)), palette.body)
            }
            // Calico patches, clipped to the head.
            if style == .calico {
                let ctx = UIGraphicsGetCurrentContext()
                ctx?.saveGState()
                ellipse(headRect).addClip()
                fill(ellipse(CGRect(x: cx - 34, y: cy - 25,
                                    width: 32, height: 26)),
                     UIColor(red: 0.96, green: 0.58,
                             blue: 0.22, alpha: 1))
                fill(ellipse(CGRect(x: cx + 10, y: cy - 23,
                                    width: 28, height: 22)),
                     UIColor(red: 0.20, green: 0.18,
                             blue: 0.20, alpha: 1))
                ctx?.restoreGState()
            }
            // Stubby forehead stripes.
            if let stripe = palette.stripe {
                stripe.setStroke()
                for dx in [-10, 0, 10] as [CGFloat] {
                    let line = UIBezierPath()
                    line.lineWidth = 3.6
                    line.lineCapStyle = .round
                    line.move(to: CGPoint(x: cx + dx, y: cy - 19))
                    line.addLine(to: CGPoint(x: cx + dx,
                                             y: cy - 14))
                    line.stroke()
                }
            }
            // Blush.
            for side in [CGFloat(-1), CGFloat(1)] {
                fill(ellipse(CGRect(
                    x: cx + side * 21 - 7, y: cy + 5,
                    width: 14, height: 8)),
                     UIColor(red: 1.0, green: 0.55,
                             blue: 0.62, alpha: 0.55))
            }
            // Muzzle puffs, tiny nose, omega mouth.
            for side in [CGFloat(-1), CGFloat(1)] {
                fill(ellipse(CGRect(
                    x: cx + side * 6 - 8, y: cy + 6,
                    width: 16, height: 12)), palette.muzzle)
            }
            fill(ellipse(CGRect(x: cx - 3, y: cy + 6.5,
                                width: 6, height: 4.4)),
                 UIColor(red: 0.96, green: 0.45,
                         blue: 0.55, alpha: 1))
            let mouth = UIBezierPath()
            mouth.lineWidth = 1.6
            mouth.lineCapStyle = .round
            mouth.move(to: CGPoint(x: cx - 6, y: cy + 12))
            mouth.addQuadCurve(
                to: CGPoint(x: cx, y: cy + 12),
                controlPoint: CGPoint(x: cx - 3, y: cy + 15.5))
            mouth.addQuadCurve(
                to: CGPoint(x: cx + 6, y: cy + 12),
                controlPoint: CGPoint(x: cx + 3, y: cy + 15.5))
            UIColor(white: 0.25, alpha: 0.75).setStroke()
            mouth.stroke()
            // Huge glossy eyes: iris + tiny upper lash
            // flick baked in; pupils/highlights are
            // separate layers (layoutPupils) so the gaze
            // can follow the pressed key.
            for side in [CGFloat(-1), CGFloat(1)] {
                let ex = cx + side * 14
                fill(ellipse(CGRect(x: ex - 8, y: cy - 11,
                                    width: 16, height: 18)),
                     palette.eye)
                let lash = UIBezierPath()
                lash.lineWidth = 2
                lash.lineCapStyle = .round
                lash.move(to: CGPoint(x: ex + side * 6,
                                      y: cy - 9))
                lash.addLine(to: CGPoint(x: ex + side * 9.5,
                                         y: cy - 12))
                UIColor(white: 0.15, alpha: 0.8).setStroke()
                lash.stroke()
            }
            // Short whiskers.
            UIColor(white: 0.45, alpha: 0.5).setStroke()
            for side in [CGFloat(-1), CGFloat(1)] {
                for dy in [CGFloat(7), CGFloat(11)] {
                    let line = UIBezierPath()
                    line.lineWidth = 1.1
                    line.lineCapStyle = .round
                    line.move(to: CGPoint(x: cx + side * 24,
                                          y: cy + dy))
                    line.addLine(to: CGPoint(
                        x: cx + side * 36,
                        y: cy + dy + (dy == 7 ? -1.5 : 1.5)))
                    line.stroke()
                }
            }
            // Small bowtie under the chin.
            for side in [CGFloat(-1), CGFloat(1)] {
                let wing = UIBezierPath()
                wing.move(to: CGPoint(x: cx, y: cy + 22))
                wing.addQuadCurve(
                    to: CGPoint(x: cx + side * 10, y: cy + 17),
                    controlPoint: CGPoint(x: cx + side * 6,
                                          y: cy + 17))
                wing.addQuadCurve(
                    to: CGPoint(x: cx + side * 10, y: cy + 27),
                    controlPoint: CGPoint(x: cx + side * 11,
                                          y: cy + 22))
                wing.addQuadCurve(
                    to: CGPoint(x: cx, y: cy + 22),
                    controlPoint: CGPoint(x: cx + side * 6,
                                          y: cy + 27))
                wing.close()
                fill(wing, palette.bowtie)
            }
            fill(ellipse(CGRect(x: cx - 3.2, y: cy + 18.8,
                                width: 6.4, height: 6.4)),
                 palette.bowtie)
        }
    }
}

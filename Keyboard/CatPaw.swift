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
                muzzle: UIColor(red: 0.98, green: 0.97, blue: 0.96, alpha: 1),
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
/// the cat sinks down behind the top key row (user:
/// hide behind the T/Y keys, not at the very top edge)
/// -- the head translates down 40pt while a mask clips
/// everything below y=57 (just above the top-row key
/// faces, under the 54pt top bar), so only the ear
/// tips and forehead peek out above T/Y and the rest
/// reads as hidden behind the keys. Arms fade with it.
/// The next press wakes it instantly (mask off, head
/// pops back up) and the pat proceeds in the same
/// beat, so typing never waits on the cat.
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
    /// Ducked: mask keeps only above this y visible --
    /// just above the top-row key faces (54pt top bar
    /// plus a hair), so the sunk head hides behind the
    /// T/Y keys with ears peeking over them.
    private let duckMaskHeight: CGFloat = 57
    /// How far the head sinks when ducked: ear tips land
    /// ~45pt, eyes below the mask line.
    private let duckSink: CGFloat = 40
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
                    height: duckMaskHeight)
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
            let ex = 42 + side * 15
            pupils.append(UIBezierPath(ovalIn: CGRect(
                x: (ex - 4.6) * sx, y: (35 - 6) * sy,
                width: 9.2 * sx, height: 12 * sy)))
            dots.append(UIBezierPath(ovalIn: CGRect(
                x: (ex - 4.8) * sx, y: (35 - 6.2) * sy,
                width: 5 * sx, height: 5 * sy)))
            dots.append(UIBezierPath(ovalIn: CGRect(
                x: (ex + 1.8) * sx, y: (35 + 2.2) * sy,
                width: 2.8 * sx, height: 2.8 * sy)))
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
        // Mask shrinks full-bounds -> above-the-keys
        // strip while the head sinks behind the top
        // row; model values land on the strip, animations
        // run from the full frame. Dangling arms fade
        // out (they would otherwise float over the bar).
        let full = bounds
        let strip = CGRect(x: 0, y: 0, width: bounds.width,
                           height: duckMaskHeight)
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
            translationX: 0, y: duckSink)
        duckAnimation.fromValue = 0
        duckAnimation.toValue = duckSink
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
    /// then the head pops back up from behind the keys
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
        duckAnimation.fromValue = duckSink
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
        // Drawn in an 84x64 coordinate space, scaled to
        // the 50x38 bitmap. Round soft style after the
        // reference video (user: previous Q redraw was
        // uglier): wide round face, small triangular
        // ears with pink inners, big round glossy eyes,
        // pale muzzle patch, blush, omega mouth, bowtie,
        // soft top highlight for a plush 3D feel.
        // Proportions verified on a local render of all
        // five styles before committing. Same bitmap
        // size, so memory is unchanged.
        let size = CGSize(width: 50, height: 38)
        let palette = style.palette
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { rendererContext in
            let ctx = rendererContext.cgContext
            ctx.scaleBy(x: size.width / 84,
                        y: size.height / 64)
            let cx: CGFloat = 42
            let cy: CGFloat = 36
            func fill(_ path: UIBezierPath, _ color: UIColor) {
                color.setFill()
                path.fill()
            }
            func ellipse(_ rect: CGRect) -> UIBezierPath {
                UIBezierPath(ovalIn: rect)
            }
            // Small triangular ears, pink inners.
            for side in [CGFloat(-1), CGFloat(1)] {
                let bx = cx + side * 23
                let ear = UIBezierPath()
                ear.move(to: CGPoint(x: bx - 13, y: cy - 11))
                ear.addQuadCurve(
                    to: CGPoint(x: bx + side, y: cy - 27),
                    controlPoint: CGPoint(x: bx - 7,
                                          y: cy - 21))
                ear.addQuadCurve(
                    to: CGPoint(x: bx + 13, y: cy - 8),
                    controlPoint: CGPoint(x: bx + 8,
                                          y: cy - 19))
                ear.close()
                fill(ear, palette.body)
                let inner = UIBezierPath()
                inner.move(to: CGPoint(x: bx - 6, y: cy - 12))
                inner.addLine(to: CGPoint(x: bx + side * 1,
                                          y: cy - 23))
                inner.addLine(to: CGPoint(x: bx + 7,
                                          y: cy - 11))
                inner.close()
                fill(inner, palette.earInner)
            }
            // Wide round face, soft darker outline so
            // pale styles read on the light keyboard.
            let headRect = CGRect(x: cx - 32, y: cy - 24,
                                  width: 64, height: 49)
            fill(ellipse(headRect), palette.body)
            palette.body.withAlphaComponent(0.35).setStroke()
            let outline = ellipse(headRect)
            outline.lineWidth = 1.4
            outline.stroke()
            // Plush top highlight, clipped to the face.
            ctx.saveGState()
            ellipse(headRect).addClip()
            let highlight = ellipse(CGRect(
                x: cx - 26, y: cy - 23, width: 52,
                height: 25))
            UIColor(white: 1, alpha: 0.16).setFill()
            highlight.fill()
            // Calico patches.
            if style == .calico {
                fill(ellipse(CGRect(x: cx - 36, y: cy - 27,
                                    width: 34, height: 25)),
                     UIColor(red: 0.96, green: 0.58,
                             blue: 0.22, alpha: 1))
                fill(ellipse(CGRect(x: cx + 12, y: cy - 25,
                                    width: 26, height: 21)),
                     UIColor(red: 0.20, green: 0.18,
                             blue: 0.20, alpha: 1))
            }
            ctx.restoreGState()
            // Forehead stripes (orange/gray).
            if let stripe = palette.stripe {
                for dx in [-11, 0, 11] as [CGFloat] {
                    fill(ellipse(CGRect(
                        x: cx + dx - 1.7, y: cy - 23.7,
                        width: 3.4, height: 9.4)),
                         stripe.withAlphaComponent(0.8))
                }
            }
            // Pale muzzle patch + blush.
            fill(ellipse(CGRect(x: cx - 17, y: cy + 6,
                                width: 34, height: 18)),
                 palette.muzzle.withAlphaComponent(0.92))
            for side in [CGFloat(-1), CGFloat(1)] {
                fill(ellipse(CGRect(
                    x: cx + side * 24 - 7, y: cy + 5,
                    width: 14, height: 7)),
                     UIColor(red: 1.0, green: 0.55,
                             blue: 0.62, alpha: 0.45))
            }
            // Big round eyes: iris ring baked in,
            // pupils/highlights are separate layers
            // (layoutPupils) so gaze follows the key.
            for side in [CGFloat(-1), CGFloat(1)] {
                let ex = cx + side * 15
                fill(ellipse(CGRect(x: ex - 8, y: cy - 9,
                                    width: 16, height: 16)),
                     palette.eye)
            }
            // Tiny nose + omega mouth.
            fill(ellipse(CGRect(x: cx - 3, y: cy + 8,
                                width: 6, height: 4)),
                 UIColor(red: 0.96, green: 0.45,
                         blue: 0.55, alpha: 1))
            let mouth = UIBezierPath()
            mouth.lineWidth = 1.5
            mouth.lineCapStyle = .round
            mouth.move(to: CGPoint(x: cx - 9.2, y: cy + 12.5))
            mouth.addQuadCurve(
                to: CGPoint(x: cx, y: cy + 12.5),
                controlPoint: CGPoint(x: cx - 4.6,
                                      y: cy + 17))
            mouth.addQuadCurve(
                to: CGPoint(x: cx + 9.2, y: cy + 12.5),
                controlPoint: CGPoint(x: cx + 4.6,
                                      y: cy + 17))
            UIColor(red: 0.35, green: 0.24, blue: 0.24,
                    alpha: 0.85).setStroke()
            mouth.stroke()
            // Thin whiskers.
            UIColor(white: 0.47, alpha: 0.5).setStroke()
            for side in [CGFloat(-1), CGFloat(1)] {
                for (dy, tilt) in [(CGFloat(8), CGFloat(-2)),
                                   (CGFloat(12), CGFloat(1))] {
                    let line = UIBezierPath()
                    line.lineWidth = 1.0
                    line.lineCapStyle = .round
                    line.move(to: CGPoint(x: cx + side * 25,
                                          y: cy + dy))
                    line.addLine(to: CGPoint(
                        x: cx + side * 37, y: cy + dy + tilt))
                    line.stroke()
                }
            }
            // Bowtie overlapping the chin.
            for side in [CGFloat(-1), CGFloat(1)] {
                let wing = UIBezierPath()
                wing.move(to: CGPoint(x: cx, y: cy + 23))
                wing.addLine(to: CGPoint(x: cx + side * 11,
                                         y: cy + 18))
                wing.addLine(to: CGPoint(x: cx + side * 11,
                                         y: cy + 28))
                wing.close()
                fill(wing, palette.bowtie)
            }
            fill(ellipse(CGRect(x: cx - 3.4, y: cy + 19.6,
                                width: 6.8, height: 6.8)),
                 palette.bowtie)
        }
    }
}

import UIKit

/// Cat styles for the paw-pat decoration. Head artwork
/// is user-supplied (five heads cut from one sheet,
/// background keyed out, bundled as cat-<style>.png at
/// 151x150px); pupils are code layers over the painted
/// irises so the gaze can follow the pressed key.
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
                body: UIColor(red: 0.98, green: 0.67, blue: 0.35, alpha: 1),
                muzzle: UIColor(red: 1.00, green: 0.90, blue: 0.78, alpha: 1),
                earInner: UIColor(red: 1.00, green: 0.72, blue: 0.72, alpha: 1),
                eye: UIColor(red: 0.25, green: 0.62, blue: 0.32, alpha: 1),
                stripe: UIColor(red: 0.82, green: 0.42, blue: 0.12, alpha: 1),
                bowtie: UIColor(red: 0.20, green: 0.55, blue: 0.85, alpha: 1),
                paw: UIColor(red: 0.93, green: 0.55, blue: 0.20, alpha: 1))
        case .black:
            return Palette(
                body: UIColor(red: 0.24, green: 0.24, blue: 0.28, alpha: 1),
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
                body: UIColor(red: 0.69, green: 0.72, blue: 0.78, alpha: 1),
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
/// memory): the whole static cat head is ONE small bundled
/// image (48x48pt display, reused, released on stop); the moving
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
    /// Pink paw pads (main pad + toe beans), one layer
    /// per arm; the arm shape itself is a filled tapered
    /// path ending in a round paw ball. Opaque (user:
    /// stick-like translucent arms looked bad).
    private let leftPadLayer = CAShapeLayer()
    private let rightPadLayer = CAShapeLayer()
    private let patPadLayer = CAShapeLayer()
    private let patAnimation = CAKeyframeAnimation(keyPath: "path")
    private let padAnimation = CAKeyframeAnimation(keyPath: "path")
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
    private let headCenterY: CGFloat = 24
    private let headImageSize = CGSize(width: 48, height: 48)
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
        headView.alpha = 1
        let keyTimes: [NSNumber] = [0, 0.34, 0.52, 1]
        patAnimation.keyTimes = keyTimes
        patAnimation.duration = 0.42
        padAnimation.keyTimes = keyTimes
        padAnimation.duration = 0.42
        patAnimation.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeInEaseOut),
        ]
        padAnimation.timingFunctions =
            patAnimation.timingFunctions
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
            headView.image = Self.loadHead(style: style)
        }
        if headView.superview == nil {
            layer.addSublayer(highlightLayer)
            layer.addSublayer(leftArmLayer)
            layer.addSublayer(rightArmLayer)
            layer.addSublayer(patArmLayer)
            layer.addSublayer(leftPadLayer)
            layer.addSublayer(rightPadLayer)
            layer.addSublayer(patPadLayer)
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
        patPadLayer.removeAllAnimations()
        highlightLayer.removeAllAnimations()
        headView.layer.removeAllAnimations()
        idleMask.removeAllAnimations()
        layer.mask = nil
        isDucked = false
        headView.transform = .identity
        leftArmLayer.opacity = 1
        rightArmLayer.opacity = 1
        leftPadLayer.opacity = 1
        rightPadLayer.opacity = 1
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
        leftPadLayer.removeFromSuperlayer()
        rightPadLayer.removeFromSuperlayer()
        patPadLayer.removeFromSuperlayer()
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
        let padColor = UIColor(red: 1.0, green: 0.62,
                               blue: 0.70, alpha: 1).cgColor
        for (arm, pad, side) in [
            (leftArmLayer, leftPadLayer, CGFloat(-1)),
            (rightArmLayer, rightPadLayer, CGFloat(1))] {
            arm.path = armPath(from: shoulder(side: side),
                               to: restingPaw(side: side)).cgPath
            arm.fillColor = palette.paw.cgColor
            arm.strokeColor = nil
            arm.isHidden = false
            pad.path = padPath(at: restingPaw(side: side)).cgPath
            pad.fillColor = padColor
            pad.strokeColor = nil
            pad.isHidden = false
        }
        patArmLayer.fillColor = palette.paw.cgColor
        patArmLayer.strokeColor = nil
        patArmLayer.isHidden = true
        patPadLayer.fillColor = padColor
        patPadLayer.strokeColor = nil
        patPadLayer.isHidden = true
        highlightLayer.fillColor = UIColor(
            red: 1.0, green: 0.45, blue: 0.62, alpha: 1).cgColor
        highlightLayer.opacity = 0
        layoutPupils()
    }

    /// Pupil/highlight paths in head-image coordinates
    /// (48x48). Iris centers/radius measured on the
    /// supplied sheet (all five heads share geometry):
    /// centers at x fractions 61/218 and 156/218, y
    /// 120/217, iris radius 15.5/218 of the width.
    /// Static paths; only the group transform moves.
    private func layoutPupils() {
        let w = headImageSize.width
        let h = headImageSize.height
        let irisR = 15.5 / 218 * w
        let pupils = UIBezierPath()
        let dots = UIBezierPath()
        for fx in [CGFloat(61) / 218, CGFloat(156) / 218] {
            let ex = fx * w
            let ey = 120.0 / 217 * h
            let pr = irisR * 0.48
            pupils.append(UIBezierPath(ovalIn: CGRect(
                x: ex - pr, y: ey - pr * 1.15,
                width: pr * 2, height: pr * 2.3)))
            dots.append(UIBezierPath(ovalIn: CGRect(
                x: ex - pr * 0.45, y: ey - pr * 0.75,
                width: pr * 0.4, height: pr * 0.4)))
        }
        pupilLayer.path = pupils.cgPath
        pupilLayer.fillColor = UIColor(
            red: 0.14, green: 0.12, blue: 0.13, alpha: 1).cgColor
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
            * 1.2
        let dy = max(0, min(1,
            (keyCenter.y - headCenterY) / 140)) * 1.0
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
        leftPadLayer.isHidden = side < 0
        rightPadLayer.isHidden = side > 0
        patArmLayer.isHidden = false
        patPadLayer.isHidden = false

        patAnimation.values = [
            armPath(from: origin, to: start).cgPath,
            armPath(from: origin, to: target).cgPath,
            armPath(from: origin, to: target).cgPath,
            armPath(from: origin, to: rest).cgPath,
        ]
        patArmLayer.path = armPath(from: origin, to: rest).cgPath
        patArmLayer.removeAnimation(forKey: "pat")
        patArmLayer.add(patAnimation, forKey: "pat")
        padAnimation.values = [
            padPath(at: start).cgPath,
            padPath(at: target).cgPath,
            padPath(at: target).cgPath,
            padPath(at: rest).cgPath,
        ]
        patPadLayer.path = padPath(at: rest).cgPath
        patPadLayer.removeAnimation(forKey: "pat")
        patPadLayer.add(padAnimation, forKey: "pat")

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
            self.leftPadLayer.isHidden = false
            self.rightPadLayer.isHidden = false
            self.patArmLayer.isHidden = true
            self.patPadLayer.isHidden = true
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
        for arm in [leftArmLayer, rightArmLayer,
                    leftPadLayer, rightPadLayer] {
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
        for arm in [leftArmLayer, rightArmLayer,
                    leftPadLayer, rightPadLayer] {
            arm.removeAnimation(forKey: "duckFade")
            arm.opacity = 1
        }
        headView.transform = .identity
        duckAnimation.fromValue = duckSink
        duckAnimation.toValue = 0
        duckAnimation.duration = 0.16
        headView.layer.removeAnimation(forKey: "duck")
        headView.layer.add(duckAnimation, forKey: "duck")
        duckAnimation.duration = 0.35
    }

    /// Filled tapered arm: thick at the shoulder,
    /// narrowing toward a round paw ball at the tip.
    /// (A uniform-width stroke read as a stick on
    /// device.) Opaque fill, no stroke.
    private func armPath(from origin: CGPoint,
                         to paw: CGPoint) -> UIBezierPath {
        let dx = paw.x - origin.x
        let dy = paw.y - origin.y
        let length = max(1, hypot(dx, dy))
        let nx = -dy / length
        let ny = dx / length
        let shoulderHalf: CGFloat = 6
        let pawHalf: CGFloat = 4.2
        // Straight tapered sides, no sagging control
        // point: the old +5 mid bend folded absurdly on
        // long horizontal reaches (user feedback).
        let path = UIBezierPath()
        path.move(to: CGPoint(
            x: origin.x + nx * shoulderHalf,
            y: origin.y + ny * shoulderHalf))
        path.addLine(
            to: CGPoint(x: paw.x + nx * pawHalf,
                        y: paw.y + ny * pawHalf))
        path.addQuadCurve(
            to: CGPoint(x: paw.x - nx * pawHalf,
                        y: paw.y - ny * pawHalf),
            controlPoint: CGPoint(x: paw.x + dx / length * 5,
                                  y: paw.y + dy / length * 5))
        path.addLine(
            to: CGPoint(x: origin.x - nx * shoulderHalf,
                        y: origin.y - ny * shoulderHalf))
        path.close()
        // Round paw ball at the tip.
        path.append(UIBezierPath(ovalIn: CGRect(
            x: paw.x - 6, y: paw.y - 6, width: 12,
            height: 12)))
        return path
    }

    /// Pink pads on the paw ball: one main pad plus
    /// three toe beans above it.
    private func padPath(at paw: CGPoint) -> UIBezierPath {
        let path = UIBezierPath(ovalIn: CGRect(
            x: paw.x - 3.2, y: paw.y - 0.5, width: 6.4,
            height: 5))
        for dx in [CGFloat(-4), 0, 4] {
            path.append(UIBezierPath(ovalIn: CGRect(
                x: paw.x + dx - 1.5, y: paw.y - 5.5,
                width: 3, height: 3.6)))
        }
        return path
    }

    // MARK: - Static head (user-supplied artwork)

    private static func loadHead(style: CatPawStyle) -> UIImage? {
        UIImage(named: "cat-\(style.rawValue)")
    }
}

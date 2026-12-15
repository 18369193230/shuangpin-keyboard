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
        // No separate arm color: arm, ball hand and tail
        // all fill with `body` and share the body's dark
        // outline. A darker arm + cream ball read as
        // separate parts stuck on (user: hand and body
        // each living their own life); the dark outline
        // is what keeps a white arm readable on white
        // keys, same as the head artwork.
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
                bowtie: UIColor(red: 0.20, green: 0.55, blue: 0.85, alpha: 1))
        case .black:
            return Palette(
                body: UIColor(red: 0.24, green: 0.24, blue: 0.28, alpha: 1),
                muzzle: UIColor(red: 0.98, green: 0.97, blue: 0.96, alpha: 1),
                earInner: UIColor(red: 0.95, green: 0.55, blue: 0.62, alpha: 1),
                eye: UIColor(red: 0.98, green: 0.85, blue: 0.20, alpha: 1),
                stripe: nil,
                bowtie: UIColor(red: 0.88, green: 0.22, blue: 0.28, alpha: 1))
        case .white:
            return Palette(
                body: UIColor(red: 0.99, green: 0.98, blue: 0.97, alpha: 1),
                muzzle: UIColor(red: 1.00, green: 0.92, blue: 0.92, alpha: 1),
                earInner: UIColor(red: 1.00, green: 0.68, blue: 0.76, alpha: 1),
                eye: UIColor(red: 0.30, green: 0.58, blue: 0.92, alpha: 1),
                stripe: nil,
                bowtie: UIColor(red: 0.98, green: 0.55, blue: 0.72, alpha: 1))
        case .calico:
            return Palette(
                body: UIColor(red: 0.99, green: 0.97, blue: 0.93, alpha: 1),
                muzzle: UIColor(red: 1.00, green: 0.94, blue: 0.88, alpha: 1),
                earInner: UIColor(red: 1.00, green: 0.70, blue: 0.74, alpha: 1),
                eye: UIColor(red: 0.35, green: 0.28, blue: 0.20, alpha: 1),
                stripe: nil,
                bowtie: UIColor(red: 0.95, green: 0.62, blue: 0.18, alpha: 1))
        case .gray:
            return Palette(
                body: UIColor(red: 0.69, green: 0.72, blue: 0.78, alpha: 1),
                muzzle: UIColor(red: 0.86, green: 0.88, blue: 0.91, alpha: 1),
                earInner: UIColor(red: 0.96, green: 0.68, blue: 0.72, alpha: 1),
                eye: UIColor(red: 0.95, green: 0.68, blue: 0.18, alpha: 1),
                stripe: UIColor(red: 0.40, green: 0.43, blue: 0.49, alpha: 1),
                bowtie: UIColor(red: 0.55, green: 0.35, blue: 0.85, alpha: 1))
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
    /// Round loaf body under the head (user: head with
    /// only legs under it looked creepy). Three static
    /// shape layers -- tail curl, body, chest patch --
    /// paths set in layoutCat, sunk with the head when
    /// ducking, released on stop. Arms grow out of the
    /// body's sides, not out of the chin.
    private let tailOutlineLayer = CAShapeLayer()
    private let tailLayer = CAShapeLayer()
    private let bodyLayer = CAShapeLayer()
    private let chestLayer = CAShapeLayer()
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
    /// Fluffy texture: a lighter sheen band along the
    /// arm plus short fur strokes angled back toward
    /// the shoulder. The arm outline itself is scalloped
    /// (irregular tufts) and outlined in a darker shade;
    /// a smooth tapered fill read as a stick on device
    /// (user feedback). Two extra tiny shape layers per
    /// arm, paths swapped like the arm's, no allocation
    /// per press beyond the path objects already made.
    private let leftSheenLayer = CAShapeLayer()
    private let rightSheenLayer = CAShapeLayer()
    private let patSheenLayer = CAShapeLayer()
    private let leftFurLayer = CAShapeLayer()
    private let rightFurLayer = CAShapeLayer()
    private let patFurLayer = CAShapeLayer()
    private let patAnimation = CAKeyframeAnimation(keyPath: "path")
    private let padAnimation = CAKeyframeAnimation(keyPath: "path")
    private let sheenAnimation = CAKeyframeAnimation(keyPath: "path")
    private let furAnimation = CAKeyframeAnimation(keyPath: "path")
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

    /// Shoulder origin sits INSIDE the body ellipse and
    /// the arm layers draw under body+chest, so the arm
    /// emerges from behind the body silhouette instead
    /// of starting as a flat-capped stub on top of it.
    /// Resting ball lands on the belly front (pad layers
    /// draw over the chest), like paws held in front.
    private func shoulder(side: CGFloat) -> CGPoint {
        CGPoint(x: centerX + side * 14, y: headCenterY + 22)
    }
    private func restingPaw(side: CGFloat) -> CGPoint {
        CGPoint(x: centerX + side * 15, y: headCenterY + 32)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true
        isHidden = true
        headView.isUserInteractionEnabled = false
        headView.alpha = 1
        // Rigid telescoping, no whip: short total time,
        // straight-line reach with a plain easeOut (no
        // overshoot/spring anywhere), brief hold on the
        // key, plain easeIn retract. The centerline is
        // straight in every keyframe path, so the arm
        // only extends/retracts along its own axis --
        // it never bends or swings (user: whip-like
        // flailing looked wrong, want a stiff arm).
        let keyTimes: [NSNumber] = [0, 0.4, 0.58, 1]
        patAnimation.keyTimes = keyTimes
        patAnimation.duration = 0.3
        padAnimation.keyTimes = keyTimes
        padAnimation.duration = 0.3
        patAnimation.timingFunctions = [
            CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(name: .easeIn),
        ]
        padAnimation.timingFunctions =
            patAnimation.timingFunctions
        for animation in [sheenAnimation, furAnimation] {
            animation.keyTimes = keyTimes
            animation.duration = 0.3
            animation.timingFunctions =
                patAnimation.timingFunctions
        }
        flashAnimation.keyTimes = [0, 0.4, 0.62, 1]
        flashAnimation.values = [0, 0.40, 0.40, 0]
        flashAnimation.duration = 0.3
        tiltAnimation.duration = 0.1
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
            // Order is the cohesion trick: halo/arm/sheen
            // UNDER tail+body+chest (shoulder tucked
            // behind the body outline), ball hands OVER
            // the chest (resting paws on the belly, pat
            // ball on the key).
            layer.addSublayer(highlightLayer)
            layer.addSublayer(leftFurLayer)
            layer.addSublayer(rightFurLayer)
            layer.addSublayer(patFurLayer)
            layer.addSublayer(leftArmLayer)
            layer.addSublayer(rightArmLayer)
            layer.addSublayer(patArmLayer)
            layer.addSublayer(leftSheenLayer)
            layer.addSublayer(rightSheenLayer)
            layer.addSublayer(patSheenLayer)
            layer.addSublayer(tailOutlineLayer)
            layer.addSublayer(tailLayer)
            layer.addSublayer(bodyLayer)
            layer.addSublayer(chestLayer)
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
        patSheenLayer.removeAllAnimations()
        patFurLayer.removeAllAnimations()
        highlightLayer.removeAllAnimations()
        headView.layer.removeAllAnimations()
        idleMask.removeAllAnimations()
        layer.mask = nil
        isDucked = false
        headView.transform = .identity
        for armLayer in [leftArmLayer, rightArmLayer,
                         leftPadLayer, rightPadLayer,
                         leftSheenLayer, rightSheenLayer,
                         leftFurLayer, rightFurLayer] {
            armLayer.opacity = 1
        }
        pupilGroup.removeAllAnimations()
        pupilGroup.removeFromSuperlayer()
        pupilLayer.removeFromSuperlayer()
        highlightDotLayer.removeFromSuperlayer()
        pupilGroup.transform = CATransform3DIdentity
        gazeOffset = .zero
        for bodyPart in [tailOutlineLayer, tailLayer,
                         bodyLayer, chestLayer] {
            bodyPart.removeAllAnimations()
            bodyPart.transform = CATransform3DIdentity
            bodyPart.removeFromSuperlayer()
        }
        headView.image = nil
        headView.removeFromSuperview()
        highlightLayer.removeFromSuperlayer()
        leftArmLayer.removeFromSuperlayer()
        rightArmLayer.removeFromSuperlayer()
        patArmLayer.removeFromSuperlayer()
        leftPadLayer.removeFromSuperlayer()
        rightPadLayer.removeFromSuperlayer()
        patPadLayer.removeFromSuperlayer()
        leftSheenLayer.removeFromSuperlayer()
        rightSheenLayer.removeFromSuperlayer()
        patSheenLayer.removeFromSuperlayer()
        leftFurLayer.removeFromSuperlayer()
        rightFurLayer.removeFromSuperlayer()
        patFurLayer.removeFromSuperlayer()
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
        layoutBody(palette: palette)
        for (arm, pad, sheen, fur, side) in [
            (leftArmLayer, leftPadLayer, leftSheenLayer,
             leftFurLayer, CGFloat(-1)),
            (rightArmLayer, rightPadLayer, rightSheenLayer,
             rightFurLayer, CGFloat(1))] {
            styleArm(arm, sheen: sheen, fur: fur,
                     palette: palette)
            arm.path = armPath(from: shoulder(side: side),
                               to: restingPaw(side: side)).cgPath
            sheen.path = sheenPath(
                from: shoulder(side: side),
                to: restingPaw(side: side)).cgPath
            fur.path = furPath(from: shoulder(side: side),
                               to: restingPaw(side: side)).cgPath
            arm.isHidden = false
            sheen.isHidden = false
            fur.isHidden = false
            // Resting ball bigger than the short arm's
            // width scale: paws on the belly should read
            // at the same size as the pat ball.
            pad.path = padPath(at: restingPaw(side: side),
                               scale: 0.85).cgPath
            pad.fillColor = palette.body.cgColor
            pad.strokeColor = UIColor(red: 0.23, green: 0.16,
                                      blue: 0.13,
                                      alpha: 1).cgColor
            pad.lineWidth = 1.6
            pad.isHidden = false
        }
        styleArm(patArmLayer, sheen: patSheenLayer,
                 fur: patFurLayer, palette: palette)
        patArmLayer.isHidden = true
        patSheenLayer.isHidden = true
        patFurLayer.isHidden = true
        patPadLayer.fillColor = palette.body.cgColor
        patPadLayer.strokeColor = UIColor(
            red: 0.23, green: 0.16, blue: 0.13,
            alpha: 1).cgColor
        patPadLayer.lineWidth = 1.6
        patPadLayer.isHidden = true
        highlightLayer.fillColor = UIColor(
            red: 1.0, green: 0.45, blue: 0.62, alpha: 1).cgColor
        highlightLayer.opacity = 0
        layoutPupils()
    }

    /// Loaf body tucked under the chin: a wide round
    /// ellipse (56x28, y 32...60) in the style's body
    /// color with the artwork's dark outline, a pale
    /// chest patch, and a tail curling up the right
    /// side (dark under-stroke + body-color stroke).
    /// Static paths; ducking sinks them with the head.
    private func layoutBody(palette: CatPawStyle.Palette) {
        let outline = UIColor(red: 0.23, green: 0.16,
                              blue: 0.13, alpha: 1)
        bodyLayer.path = UIBezierPath(ovalIn: CGRect(
            x: centerX - 28, y: 32, width: 56,
            height: 28)).cgPath
        bodyLayer.fillColor = palette.body.cgColor
        bodyLayer.strokeColor = outline.cgColor
        bodyLayer.lineWidth = 1.8
        chestLayer.path = UIBezierPath(ovalIn: CGRect(
            x: centerX - 13, y: 40, width: 26,
            height: 20)).cgPath
        chestLayer.fillColor = palette.muzzle.cgColor
        chestLayer.strokeColor = nil
        let tail = UIBezierPath()
        tail.addArc(withCenter: CGPoint(x: centerX + 24,
                                        y: 50),
                    radius: 8, startAngle: -1.35,
                    endAngle: 2.6, clockwise: true)
        tailOutlineLayer.path = tail.cgPath
        tailOutlineLayer.fillColor = nil
        tailOutlineLayer.strokeColor = outline.cgColor
        tailOutlineLayer.lineWidth = 7.5
        tailOutlineLayer.lineCap = .round
        tailLayer.path = tail.cgPath
        tailLayer.fillColor = nil
        tailLayer.strokeColor = palette.body.cgColor
        tailLayer.lineWidth = 5
        tailLayer.lineCap = .round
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
        leftSheenLayer.isHidden = side < 0
        rightSheenLayer.isHidden = side > 0
        leftFurLayer.isHidden = side < 0
        rightFurLayer.isHidden = side > 0
        patArmLayer.isHidden = false
        patPadLayer.isHidden = false
        patSheenLayer.isHidden = false
        patFurLayer.isHidden = false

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
            padPath(at: rest, scale: 0.85).cgPath,
        ]
        patPadLayer.path = padPath(at: rest,
                                   scale: 0.85).cgPath
        patPadLayer.removeAnimation(forKey: "pat")
        patPadLayer.add(padAnimation, forKey: "pat")
        sheenAnimation.values = [
            sheenPath(from: origin, to: start).cgPath,
            sheenPath(from: origin, to: target).cgPath,
            sheenPath(from: origin, to: target).cgPath,
            sheenPath(from: origin, to: rest).cgPath,
        ]
        patSheenLayer.path = sheenPath(from: origin,
                                       to: rest).cgPath
        patSheenLayer.removeAnimation(forKey: "pat")
        patSheenLayer.add(sheenAnimation, forKey: "pat")
        furAnimation.values = [
            furPath(from: origin, to: start).cgPath,
            furPath(from: origin, to: target).cgPath,
            furPath(from: origin, to: target).cgPath,
            furPath(from: origin, to: rest).cgPath,
        ]
        patFurLayer.path = furPath(from: origin,
                                   to: rest).cgPath
        patFurLayer.removeAnimation(forKey: "pat")
        patFurLayer.add(furAnimation, forKey: "pat")

        highlightLayer.path = UIBezierPath(
            roundedRect: keyFrame.insetBy(dx: 1, dy: 1),
            cornerRadius: 11).cgPath
        highlightLayer.removeAnimation(forKey: "flash")
        highlightLayer.add(flashAnimation, forKey: "flash")

        tiltAnimation.fromValue = 0
        tiltAnimation.toValue = side * 0.03
        headView.layer.removeAnimation(forKey: "tilt")
        headView.layer.add(tiltAnimation, forKey: "tilt")

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.patGeneration == generation
            else { return }
            self.leftArmLayer.isHidden = false
            self.rightArmLayer.isHidden = false
            self.leftPadLayer.isHidden = false
            self.rightPadLayer.isHidden = false
            self.leftSheenLayer.isHidden = false
            self.rightSheenLayer.isHidden = false
            self.leftFurLayer.isHidden = false
            self.rightFurLayer.isHidden = false
            self.patArmLayer.isHidden = true
            self.patPadLayer.isHidden = true
            self.patSheenLayer.isHidden = true
            self.patFurLayer.isHidden = true
            // Eyes drift back to center after the pat.
            self.moveGaze(to: .zero, duration: 0.3)
        }
        restoreWork = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + 0.3, execute: work)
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
        for bodyPart in [tailOutlineLayer, tailLayer,
                         bodyLayer, chestLayer] {
            bodyPart.transform = CATransform3DMakeTranslation(
                0, duckSink, 0)
            bodyPart.removeAnimation(forKey: "duck")
            bodyPart.add(duckAnimation, forKey: "duck")
        }
        fadeAnimation.fromValue = 1
        fadeAnimation.toValue = 0
        for arm in [leftArmLayer, rightArmLayer,
                    leftPadLayer, rightPadLayer,
                    leftSheenLayer, rightSheenLayer,
                    leftFurLayer, rightFurLayer] {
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
                    leftPadLayer, rightPadLayer,
                    leftSheenLayer, rightSheenLayer,
                    leftFurLayer, rightFurLayer] {
            arm.removeAnimation(forKey: "duckFade")
            arm.opacity = 1
        }
        headView.transform = .identity
        duckAnimation.fromValue = duckSink
        duckAnimation.toValue = 0
        duckAnimation.duration = 0.16
        headView.layer.removeAnimation(forKey: "duck")
        headView.layer.add(duckAnimation, forKey: "duck")
        for bodyPart in [tailOutlineLayer, tailLayer,
                         bodyLayer, chestLayer] {
            bodyPart.transform = CATransform3DIdentity
            bodyPart.removeAnimation(forKey: "duck")
            bodyPart.add(duckAnimation, forKey: "duck")
        }
        duckAnimation.duration = 0.35
    }

    /// Colors for one arm trio: base fill with a darker
    /// outline (the head artwork has a dark outline; an
    /// unoutlined arm read as a flat stick), a lighter
    /// sheen band, darker fur strokes. All opaque.
    private func styleArm(_ arm: CAShapeLayer,
                          sheen: CAShapeLayer,
                          fur: CAShapeLayer,
                          palette: CatPawStyle.Palette) {
        arm.fillColor = palette.body.cgColor
        arm.strokeColor = UIColor(red: 0.23, green: 0.16,
                                  blue: 0.13, alpha: 1).cgColor
        arm.lineWidth = 1.6
        arm.lineJoin = .round
        sheen.fillColor = Self.shade(palette.body,
                                     by: 1.18).cgColor
        sheen.strokeColor = nil
        sheen.opacity = 0.35
        // Soft downy halo, not stubble -- and no shadow:
        // the blurred shadow read as a black smudge
        // around the arm on device (user). Just a wider
        // pale copy under the arm, low alpha, no shadow
        // at all; softness from the sheen + pale edge.
        let halo = Self.shade(palette.body, by: 1.3)
        fur.fillColor = halo.withAlphaComponent(0.18).cgColor
        fur.strokeColor = nil
        fur.shadowOpacity = 0
        fur.shadowRadius = 0
    }

    /// Multiply (by < 1) or lift toward white (by > 1)
    /// an opaque color, keeping it opaque.
    private static func shade(_ color: UIColor,
                              by factor: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0
        var b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func lift(_ v: CGFloat) -> CGFloat {
            factor <= 1 ? v * factor
                : min(1, v + (1 - v) * (factor - 1))
        }
        return UIColor(red: lift(r), green: lift(g),
                       blue: lift(b), alpha: 1)
    }

    /// Shared arm frame: unit direction, normal, and a
    /// width scale so the short dangling arm stays
    /// in proportion with a long reach.
    private func armFrame(from origin: CGPoint,
                          to paw: CGPoint)
        -> (ux: CGFloat, uy: CGFloat, nx: CGFloat,
            ny: CGFloat, length: CGFloat, scale: CGFloat) {
        let dx = paw.x - origin.x
        let dy = paw.y - origin.y
        let length = max(1, hypot(dx, dy))
        return (dx / length, dy / length,
                -dy / length, dx / length, length,
                min(1, max(0.55, length / 90)))
    }

    /// Real foreleg proportions (user: slender, small
    /// round paw, nothing exaggerated; fluffy means
    /// soft down, not stubble; edge is one smooth curve
    /// with no bumps -- softness comes from the sheen
    /// gradient and feathered halo, never from outline
    /// undulation): ~10pt at the shoulder tapering to
    /// ~7pt at the wrist, straight centerline.
    private func armPath(from origin: CGPoint,
                         to paw: CGPoint,
                         inflate: CGFloat = 0) -> UIBezierPath {
        let f = armFrame(from: origin, to: paw)
        func edgePoint(_ t: CGFloat,
                       side: CGFloat) -> CGPoint {
            // Wrist flares into the ball hand over the
            // last fifth so arm and ball merge instead
            // of a thin wrist meeting a round ball.
            let flare = t > 0.8
                ? pow((t - 0.8) / 0.2, 2) * 1.5 : 0
            let w = (5.5 * (1 - t) + 4.2 * t + flare)
                * f.scale + inflate
            return CGPoint(
                x: origin.x + (paw.x - origin.x) * t
                    + f.nx * side * w,
                y: origin.y + (paw.y - origin.y) * t
                    + f.ny * side * w)
        }
        var points: [CGPoint] = []
        for i in 0...8 {
            points.append(edgePoint(CGFloat(i) / 8, side: 1))
        }
        let baseAngle = atan2(f.ny, f.nx)
        for i in 1...24 {
            let angle = baseAngle
                - CGFloat(i) / 24 * .pi
            let r = 6.2 * f.scale + inflate
            points.append(CGPoint(
                x: paw.x + cos(angle) * r,
                y: paw.y + sin(angle) * r))
        }
        for i in stride(from: 8, through: 0, by: -1) {
            points.append(edgePoint(CGFloat(i) / 8, side: -1))
        }
        let path = UIBezierPath()
        path.move(to: points[0])
        for i in 1..<points.count {
            let mid = CGPoint(
                x: (points[i - 1].x + points[i].x) / 2,
                y: (points[i - 1].y + points[i].y) / 2)
            path.addQuadCurve(to: mid,
                              controlPoint: points[i - 1])
        }
        path.close()
        return path
    }

    /// Lighter band along the upper side of the arm:
    /// fake gradient/volume so the fill is not flat.
    private func sheenPath(from origin: CGPoint,
                           to paw: CGPoint) -> UIBezierPath {
        let f = armFrame(from: origin, to: paw)
        func point(_ rawT: CGFloat,
                   side: CGFloat) -> CGPoint {
            // Inset + tapered ends: a flat-ended band on
            // the short resting arm read as a rectangle
            // sticker on the body.
            let t = 0.08 + 0.84 * rawT
            let taper = 0.2 + 0.8 * sin(.pi * rawT)
            let w = (2.4 * (1 - t) + 1.8 * t) * f.scale
                * taper
            let cx = origin.x + (paw.x - origin.x) * t
                + f.nx * 1.5 * f.scale
            let cy = origin.y + (paw.y - origin.y) * t
                + f.ny * 1.5 * f.scale
            return CGPoint(x: cx + f.nx * side * w,
                           y: cy + f.ny * side * w)
        }
        let path = UIBezierPath()
        let steps = 24
        path.move(to: point(0, side: 1))
        for i in 1...steps {
            path.addLine(to: point(CGFloat(i) / CGFloat(steps),
                                   side: 1))
        }
        for i in stride(from: steps, through: 0, by: -1) {
            path.addLine(to: point(CGFloat(i) / CGFloat(steps),
                                   side: -1))
        }
        path.close()
        return path
    }

    /// Downy halo outline: the arm shape inflated a
    /// touch, drawn pale and feathered under the arm.
    /// Same structure as armPath so keyframe
    /// interpolation stays in sync.
    private func furPath(from origin: CGPoint,
                         to paw: CGPoint) -> UIBezierPath {
        let f = armFrame(from: origin, to: paw)
        return armPath(from: origin, to: paw,
                       inflate: 1.6 * f.scale)
    }

    /// Doraemon-style ball hand (user): a plain round
    /// ball, no fingers, no toe beans, dark outline --
    /// drawn on the old pad layers over the arm's end.
    private func padPath(at paw: CGPoint,
                         scale: CGFloat = 1) -> UIBezierPath {
        let r = 6.2 * scale
        return UIBezierPath(ovalIn: CGRect(
            x: paw.x - r, y: paw.y - r,
            width: r * 2, height: r * 2))
    }

    // MARK: - Static head (user-supplied artwork)

    private static func loadHead(style: CatPawStyle) -> UIImage? {
        UIImage(named: "cat-\(style.rawValue)")
    }
}

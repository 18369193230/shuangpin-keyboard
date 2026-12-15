import UIKit

/// Cat styles for the paw-pat decoration. Whole-cat
/// artwork is user-supplied (five cats, head plus a
/// small trapezoid body with no legs, cut from one
/// sheet, background keyed out, bundled as
/// cat-<style>.png at 150x156px);
/// pupils are code layers over the painted irises so
/// the gaze can follow the pressed key. The pat arm is
/// likewise user-supplied artwork (five long arms cut
/// from one sheet, arm-<style>.png at 48x303px): the
/// shaft slice stretches, the paw-tip slice does not,
/// and the whole arm rotates from the shoulder toward
/// the pressed key. Code-drawn arms kept reading as
/// sticks/balls (user), so no code arm remains.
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

    /// Arm/body fill sampled from the supplied
    /// artwork, for the shoulder blend shapes.
    var armColor: UIColor {
        switch self {
        case .orange, .calico:
            return UIColor(red: 1.0, green: 171.0 / 255,
                           blue: 81.0 / 255, alpha: 1)
        case .black:
            return UIColor(red: 52.0 / 255, green: 50.0 / 255,
                           blue: 61.0 / 255, alpha: 1)
        case .white:
            return UIColor(red: 254.0 / 255, green: 253.0 / 255,
                           blue: 248.0 / 255, alpha: 1)
        case .gray:
            return UIColor(red: 174.0 / 255, green: 180.0 / 255,
                           blue: 196.0 / 255, alpha: 1)
        }
    }

    static var saved: CatPawStyle {
        CatPawStyle(rawValue: Settings.catPawStyle) ?? .orange
    }
}

/// One cat perched on the keyboard's top edge, front paws
/// dangling over the top row. Every key press stretches one
/// arm out to pat that key (pink flash under the paw), then
/// retracts. Pure decoration: never intercepts touches,
/// never blocks typing.
///
/// Memory-first (user rule: fun feature, must not bloat
/// memory): the whole static cat is ONE small bundled
/// image (48x50pt display, reused, released on stop) and
/// the pat arm is one more small image shown through two
/// layers (shaft + paw tip); plus one key flash and
/// reused animation objects. No display link, no per-press view/layer
/// allocation -- a pat only swaps paths/values on the
/// existing layers. Idle ducking (below) reuses one
/// clipping container view and one work item. stop()
/// releases the image, every layer and the container.
///
/// Idle: 1.2s after the last press (or after appearing)
/// the cat sinks down behind the top key row (user:
/// hide behind the T/Y keys, not at the very top edge)
/// -- the whole cat sinks down 40pt at a constant
/// speed behind a FIXED clip line at y=57 (just above
/// the top-row key faces, under the 54pt top bar), so
/// bell, chin, mouth, nose and eyes submerge behind
/// the keys one after another and only the ear tips
/// and forehead peek out above T/Y (user 2026-12-15).
/// The clip height must NOT animate: shrinking it
/// from full bounds compressed every part's crossing
/// into the last 10% of the animation, so the body
/// vanished almost in one frame (user video). Arms
/// fade with it. The next press wakes it (head rises
/// back through the same clip line) and the pat
/// proceeds in the same beat, so typing never waits
/// on the cat.
final class CatPawView: UIView {
    private(set) var style: CatPawStyle = .orange
    private var isRunning = false
    private var builtWidth: CGFloat = 0

    private let headView = UIImageView()
    private let highlightLayer = CAShapeLayer()
    /// Resting arms: short front legs stay visible in
    /// FRONT of the belly at both its sides (user
    /// 2026-12-15: after a pat the hand must not
    /// vanish, it shortens and stops beside the body;
    /// and legs do not go behind the belly -- with
    /// the arm layers under the cat image only the
    /// paw tips peeked out below the body). The pat
    /// arm is the supplied arm image in two slices of
    /// the same bitmap: shaft (straight middle
    /// section, stretches along its length) and paw
    /// tip (bottom 30%, the pale sock paw, never
    /// stretched, so the paw and toe lines keep
    /// their shape). Both rotate rigidly from the
    /// shoulder -- no bending, no whip (user).
    private let patArmLayer = CALayer()
    /// The pat shaft draws BEHIND the cat image, in
    /// its own container under the duck clip, so the
    /// arm grows out of the body silhouette: the
    /// shoulder origin sits inside the trapezoid and
    /// the body covers the shaft's flat root and its
    /// outline where they cross (user 2026-12-15:
    /// a rounded cap in front of the belly still
    /// read as pasted on, not one with the body).
    /// Only the part outside the silhouette shows,
    /// meeting the body's own outline. The paw tip
    /// and the resting legs stay in front (resting
    /// pose user-approved, unchanged). The container
    /// sinks/rises with the duck like armContainer.
    private let patShaftContainer = CALayer()
    /// Shoulder blend (user 2026-12-15: shaft behind
    /// the body alone still did not read as one with
    /// it -- the arm left the bottom corner as a
    /// constant-width stick cut by the body's own
    /// outline). A tapered wedge behind the body,
    /// root ~18pt wide inside the silhouette narrowing
    /// to the 8pt shaft over 30pt, same fill as the
    /// arm artwork with the dark outline only along
    /// its two sides, so the silhouette flows
    /// body -> shoulder -> arm with no notch. A small
    /// same-color ellipse in FRONT of the body at the
    /// exit point erases the body outline segment
    /// that used to cut across the arm. Resting pose
    /// untouched.
    private let shoulderWedgeLayer = CAShapeLayer()
    private let shoulderOutlineLayer = CAShapeLayer()
    private let shoulderPatchLayer = CAShapeLayer()
    private let patPawLayer = CALayer()
    /// Resting short arms, index 0 = left, 1 = right,
    /// same two-slice artwork as the pat arm. The
    /// patting side's resting pair hides while its pat
    /// arm is out and returns when it retracts, so a
    /// hand is always parked beside the body.
    /// Arms live in one container whose translation
    /// follows the head's duck sink/wake rise, so a
    /// pat starting while ducked emerges with the
    /// body instead of flying in from beside where
    /// the body is not (user 2026-12-15).
    private let armContainer = CALayer()
    private let restArmLayers = [CALayer(), CALayer()]
    private let restPawLayers = [CALayer(), CALayer()]
    private var patSide: CGFloat?
    private let armLengthAnimation = CAKeyframeAnimation(
        keyPath: "bounds.size.height")
    private let armAngleAnimation = CAKeyframeAnimation(
        keyPath: "transform.rotation.z")
    private let pawPositionAnimation = CAKeyframeAnimation(
        keyPath: "position")
    private let pawAngleAnimation = CAKeyframeAnimation(
        keyPath: "transform.rotation.z")
    private let wedgeTransformAnimation = CAKeyframeAnimation(
        keyPath: "transform")
    private let patchPositionAnimation = CAKeyframeAnimation(
        keyPath: "position")
    private let patchAngleAnimation = CAKeyframeAnimation(
        keyPath: "transform.rotation.z")
    private let flashAnimation = CAKeyframeAnimation(keyPath: "opacity")
    /// Idle-duck clip: one reused container holding the
    /// head view, permanently clipped at the ear strip
    /// (the resting cat, y 0-50, fits inside it). Only
    /// the head's translation animates, at constant
    /// speed, so parts submerge one by one.
    private let duckClipView = UIView()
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

    // Geometry: whole-cat image 48x50 centered at the
    // top, inside the 54pt top bar, trapezoid body
    // bottom at y=50 clear of the keys. Only the pat
    // arm reaches down to the pressed key.
    private var centerX: CGFloat { bounds.width / 2 }
    private let headCenterY: CGFloat = 27
    private let headImageSize = CGSize(width: 48, height: 50)
    /// Ducked: clip keeps only above this y visible --
    /// just above the top-row key faces (54pt top bar
    /// plus a hair), so the sunk head hides behind the
    /// T/Y keys with ears peeking over them.
    private let duckMaskHeight: CGFloat = 57
    /// How far the head sinks when ducked: ear tips land
    /// ~45pt, eyes below the clip line.
    private let duckSink: CGFloat = 40
    private let idleDelay: TimeInterval = 1.2
    /// Pat arm display width (user: paw not so thick,
    /// thinned from 11); paw slice height/width ratio
    /// from the artwork (bottom 30%: 0.30*303px over
    /// 48px). Cropping the slice at the sock paw
    /// (pale fur starts ~72% down the arm image)
    /// keeps its top off the chin/collar now that
    /// the arms draw in front of the body.
    private let armWidth: CGFloat = 8
    private let pawAspect: CGFloat = 0.30 * 303 / 48
    /// Resting paw display height: shorter than the
    /// pat paw so the parked leg reads as a short
    /// front leg on the belly, top at the collar,
    /// tip just over the keyboard edge.
    private let restPawHeight: CGFloat = 12

    /// Shoulder sits on the trapezoid body front
    /// (body spans x offsets about +-11.4pt at its
    /// y=50 bottom); resting paw parks at the body's
    /// bottom corner, half over the belly and half
    /// beside it, tip at y~54 over the keyboard
    /// edge -- a front leg in front of the belly,
    /// not hidden behind it (user 2026-12-15).
    private func shoulder(side: CGFloat) -> CGPoint {
        CGPoint(x: centerX + side * 9, y: 44)
    }
    /// Pat shoulder: deep inside the trapezoid
    /// (half-width ~10.5pt at y=42-46) than the
    /// resting shoulder, so the whole shaft root
    /// hides behind the body and the arm emerges
    /// through the silhouette edge -- one with the
    /// body, no root outline on the belly.
    private func patShoulder(side: CGFloat) -> CGPoint {
        CGPoint(x: centerX + side * 6, y: 42.5)
    }
    private func restingPaw(side: CGFloat) -> CGPoint {
        CGPoint(x: centerX + side * 12.5, y: 52)
    }
    /// Parked shaft length: shoulder to resting paw
    /// is ~8.7pt; the shaft runs into the paw slice
    /// so no gap opens at the join.
    private let restShaftLength: CGFloat = 9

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
        for animation in [armLengthAnimation,
                          armAngleAnimation,
                          pawPositionAnimation,
                          pawAngleAnimation,
                          wedgeTransformAnimation,
                          patchPositionAnimation,
                          patchAngleAnimation] {
            animation.keyTimes = keyTimes
            animation.duration = 0.3
            animation.timingFunctions = [
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(name: .linear),
                CAMediaTimingFunction(name: .easeIn),
            ]
        }
        flashAnimation.keyTimes = [0, 0.4, 0.62, 1]
        flashAnimation.values = [0, 0.40, 0.40, 0]
        flashAnimation.duration = 0.3
        gazeAnimation.duration = 0.18
        gazeAnimation.timingFunction = CAMediaTimingFunction(
            name: .easeOut)
        duckClipView.isUserInteractionEnabled = false
        duckClipView.backgroundColor = .clear
        duckClipView.clipsToBounds = true
        fadeAnimation.duration = 0.6
        fadeAnimation.timingFunction = CAMediaTimingFunction(
            name: .easeInEaseOut)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if isRunning, bounds.width > 0,
           abs(bounds.width - builtWidth) > 1 {
            layoutCat()
            // Width changed (rotation): clip strip
            // follows the new width; height never moves.
            duckClipView.frame = CGRect(
                x: 0, y: 0, width: bounds.width,
                height: duckMaskHeight)
        }
    }

    func start(style newStyle: CatPawStyle) {
        let styleChanged = newStyle != style
        style = newStyle
        isRunning = true
        isHidden = false
        if headView.image == nil || styleChanged {
            headView.image = Self.loadHead(style: style)
            let arm = Self.loadArm(style: style)?.cgImage
            patArmLayer.contents = arm
            patPawLayer.contents = arm
            for layer in restArmLayers + restPawLayers {
                layer.contents = arm
            }
        }
        if headView.superview == nil {
            // Flash under everything, then the pat
            // shaft BEHIND the cat (shoulder hidden
            // in the body silhouette, arm grows out
            // of it), then the cat, then the resting
            // legs and paw tip IN FRONT of the body:
            // front legs over the belly sides, never
            // behind it (user 2026-12-15).
            layer.addSublayer(highlightLayer)
            patShaftContainer.addSublayer(patArmLayer)
            patShaftContainer.addSublayer(shoulderWedgeLayer)
            patShaftContainer.addSublayer(shoulderOutlineLayer)
            layer.addSublayer(patShaftContainer)
            armContainer.addSublayer(shoulderPatchLayer)
            for layer in restArmLayers + restPawLayers {
                armContainer.addSublayer(layer)
            }
            armContainer.addSublayer(patPawLayer)
            addSubview(duckClipView)
            duckClipView.addSubview(headView)
            layer.addSublayer(armContainer)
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
        patPawLayer.removeAllAnimations()
        for layer in [shoulderWedgeLayer,
                      shoulderOutlineLayer,
                      shoulderPatchLayer] {
            layer.removeAllAnimations()
            layer.opacity = 1
            layer.removeFromSuperlayer()
        }
        for layer in restArmLayers + restPawLayers {
            layer.removeAllAnimations()
            layer.opacity = 1
        }
        patSide = nil
        armContainer.removeAllAnimations()
        armContainer.transform = CATransform3DIdentity
        armContainer.removeFromSuperlayer()
        patShaftContainer.removeAllAnimations()
        patShaftContainer.transform = CATransform3DIdentity
        patShaftContainer.removeFromSuperlayer()
        highlightLayer.removeAllAnimations()
        headView.layer.removeAllAnimations()
        duckClipView.layer.removeAllAnimations()
        isDucked = false
        headView.transform = .identity
        patArmLayer.opacity = 1
        patPawLayer.opacity = 1
        pupilGroup.removeAllAnimations()
        pupilGroup.removeFromSuperlayer()
        pupilLayer.removeFromSuperlayer()
        highlightDotLayer.removeFromSuperlayer()
        pupilGroup.transform = CATransform3DIdentity
        gazeOffset = .zero
        headView.image = nil
        patArmLayer.contents = nil
        patPawLayer.contents = nil
        for layer in restArmLayers + restPawLayers {
            layer.contents = nil
            layer.removeFromSuperlayer()
        }
        headView.removeFromSuperview()
        duckClipView.removeFromSuperview()
        highlightLayer.removeFromSuperlayer()
        patArmLayer.removeFromSuperlayer()
        patPawLayer.removeFromSuperlayer()
        builtWidth = 0
        isHidden = true
    }

    private func layoutCat() {
        builtWidth = bounds.width
        duckClipView.frame = CGRect(
            x: 0, y: 0, width: bounds.width,
            height: duckMaskHeight)
        headView.frame = CGRect(
            x: centerX - headImageSize.width / 2, y: 0,
            width: headImageSize.width,
            height: headImageSize.height)
        // Arm image slices (unit rects of arm-<style>):
        // shaft is the straight section only (the rounded
        // top cap stretched into a pointed ellipse beside
        // the leg); paw tip is the sock paw and keeps
        // its shape.
        patArmLayer.contentsRect = CGRect(
            x: 0, y: 0.10, width: 1, height: 0.68)
        patArmLayer.contentsGravity = .resize
        patArmLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
        patArmLayer.isHidden = true
        // No shoulder cap: the shaft root sits behind
        // the body silhouette (patShaftContainer under
        // the cat image), so the flat cut never shows.
        patPawLayer.contentsRect = CGRect(
            x: 0, y: 0.70, width: 1, height: 0.30)
        patPawLayer.contentsGravity = .resize
        patPawLayer.anchorPoint = CGPoint(x: 0.5, y: 0.8)
        patPawLayer.bounds = CGRect(
            x: 0, y: 0, width: armWidth,
            height: armWidth * pawAspect)
        patPawLayer.isHidden = true
        layoutShoulderBlend()
        for layer in restArmLayers {
            layer.contentsRect = patArmLayer.contentsRect
            layer.contentsGravity = .resize
            layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        }
        for layer in restPawLayers {
            layer.contentsRect = patPawLayer.contentsRect
            layer.contentsGravity = .resize
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.8)
            layer.bounds = CGRect(
                x: 0, y: 0, width: armWidth,
                height: restPawHeight)
        }
        layoutRestingArms()
        highlightLayer.fillColor = UIColor(
            red: 1.0, green: 0.45, blue: 0.62, alpha: 1).cgColor
        highlightLayer.opacity = 0
        layoutPupils()
    }

    /// Static shoulder-blend paths, built once per
    /// layout: wedge local coords have the shoulder
    /// origin at (11, 10), root 8pt behind it inside
    /// the body, tapering 18pt -> 8pt over 30pt.
    private func layoutShoulderBlend() {
        let fill = style.armColor.cgColor
        let wedge = UIBezierPath()
        let outline = UIBezierPath()
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for i in 0...16 {
            let t = CGFloat(i) / 16
            let y = 2 + 38 * t
            let taper = pow(cos(t * .pi / 2), 1.4)
            let half = 4 + 5 * taper
            left.append(CGPoint(x: 11 - half, y: y))
            right.append(CGPoint(x: 11 + half, y: y))
        }
        wedge.move(to: left[0])
        for point in left.dropFirst() {
            wedge.addLine(to: point)
        }
        for point in right.reversed() {
            wedge.addLine(to: point)
        }
        wedge.close()
        outline.move(to: left[0])
        for point in left.dropFirst() {
            outline.addLine(to: point)
        }
        outline.move(to: right[0])
        for point in right.dropFirst() {
            outline.addLine(to: point)
        }
        for layer in [shoulderWedgeLayer,
                      shoulderOutlineLayer] {
            layer.bounds = CGRect(x: 0, y: 0,
                                  width: 22, height: 42)
            layer.anchorPoint = CGPoint(x: 0.5,
                                        y: 10.0 / 42)
            layer.isHidden = true
        }
        shoulderWedgeLayer.path = wedge.cgPath
        shoulderWedgeLayer.fillColor = fill
        shoulderOutlineLayer.path = outline.cgPath
        shoulderOutlineLayer.fillColor = nil
        shoulderOutlineLayer.strokeColor = UIColor(
            red: 40.0 / 255, green: 32.0 / 255,
            blue: 30.0 / 255, alpha: 1).cgColor
        shoulderOutlineLayer.lineWidth = 1.1
        shoulderOutlineLayer.lineCap = .round
        shoulderPatchLayer.bounds = CGRect(
            x: 0, y: 0, width: 9, height: 14)
        shoulderPatchLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        shoulderPatchLayer.path = UIBezierPath(
            ovalIn: shoulderPatchLayer.bounds).cgPath
        shoulderPatchLayer.fillColor = fill
        shoulderPatchLayer.isHidden = true
    }

    /// Park both short front legs in front of the
    /// belly sides: shoulder on the trapezoid front,
    /// paw at its bottom corner -- the pose a pat
    /// retracts to.
    private func layoutRestingArms() {
        for (index, side) in [CGFloat(-1), 1].enumerated() {
            let origin = shoulder(side: side)
            let rest = restingPaw(side: side)
            let dx = rest.x - origin.x
            let dy = rest.y - origin.y
            let angle = atan2(-dx, dy)
            let arm = restArmLayers[index]
            arm.position = origin
            arm.bounds = CGRect(
                x: 0, y: 0, width: armWidth,
                height: restShaftLength)
            arm.transform = CATransform3DMakeRotation(
                angle, 0, 0, 1)
            let paw = restPawLayers[index]
            paw.position = rest
            paw.transform = CATransform3DMakeRotation(
                angle, 0, 0, 1)
            let hidden = patSide == side
            arm.isHidden = hidden
            paw.isHidden = hidden
        }
    }

    /// Pupil/highlight paths in cat-image coordinates
    /// (48x50). Iris centers/radius measured on the
    /// supplied sheet (all five cats share geometry):
    /// centers at x fractions 51.5/188 and 135.5/188,
    /// y 103.5/195, iris radius 14/188 of the width.
    /// Static paths; only the group transform moves.
    private func layoutPupils() {
        let w = headImageSize.width
        let h = headImageSize.height
        let irisR = 14.0 / 188 * w
        let pupils = UIBezierPath()
        let dots = UIBezierPath()
        for fx in [CGFloat(51.5) / 188, CGFloat(135.5) / 188] {
            let ex = fx * w
            let ey = 103.5 / 195 * h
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
        // Wake first, same beat: head rises back through
        // the clip line while the pat proceeds.
        wake()
        scheduleIdle()
        if abs(bounds.width - builtWidth) > 1 { layoutCat() }
        patGeneration += 1
        let generation = patGeneration
        restoreWork?.cancel()

        let target = CGPoint(x: keyFrame.midX, y: keyFrame.midY)
        lookAt(keyCenter: target)
        let side: CGFloat = target.x < centerX ? -1 : 1
        let origin = patShoulder(side: side)
        let rest = restingPaw(side: side)
        // Redirect from wherever the paw currently is: the
        // presentation path's endpoint is not readable, so
        // approximate with the last target while a pat is
        // still in flight, else the resting paw.
        let inFlight = patArmLayer.animation(forKey: "patLength") != nil
        // Redirect from the paw's actual presentation
        // position, not the last target: mid-retract
        // the paw is near the body, and restarting
        // from the old key made the hand teleport out
        // and fly back in (user 2026-12-15).
        let start = inFlight
            ? (patPawLayer.presentation()?.position
                ?? patTarget)
            : rest
        patTarget = target

        patSide = side
        layoutRestingArms()
        patArmLayer.isHidden = false
        patPawLayer.isHidden = false
        shoulderWedgeLayer.isHidden = false
        shoulderOutlineLayer.isHidden = false
        shoulderPatchLayer.isHidden = false

        // Rigid arm: rotate from the shoulder to point
        // at the key, shaft length telescopes, paw tip
        // rides the endpoint unrotated-in-shape (same
        // rotation, fixed size). Angle from straight
        // down: rotation.z turns the down vector to
        // (-sin, cos), so theta = atan2(-dx, dy).
        func pose(_ point: CGPoint)
            -> (angle: CGFloat, length: CGFloat) {
            let dx = point.x - origin.x
            let dy = point.y - origin.y
            return (atan2(-dx, dy),
                    max(14, hypot(dx, dy)))
        }
        let startPose = pose(start)
        let targetPose = pose(target)
        let restPose = pose(rest)
        // Shaft runs a little into the paw slice so no
        // gap opens at the join; the paw slice's colored
        // top overlaps it in the same color.
        let pawH = armWidth * pawAspect
        // Retracted shaft length from the buried pat
        // shoulder to the resting paw (pose()'s 14pt
        // floor is for key targets, not the rest
        // pose): the visible stub outside the body
        // silhouette matches the resting leg it
        // swaps back to.
        let patRestLength = hypot(rest.x - origin.x,
                                  rest.y - origin.y)
            + pawH * 0.2
        patArmLayer.position = origin
        patArmLayer.bounds = CGRect(
            x: 0, y: 0, width: armWidth,
            height: patRestLength)
        patArmLayer.transform = CATransform3DMakeRotation(
            restPose.angle, 0, 0, 1)
        armLengthAnimation.values = [
            inFlight ? startPose.length + pawH * 0.2
                : patRestLength,
            targetPose.length + pawH * 0.2,
            targetPose.length + pawH * 0.2,
            patRestLength,
        ]
        patArmLayer.removeAnimation(forKey: "patLength")
        patArmLayer.add(armLengthAnimation,
                        forKey: "patLength")
        armAngleAnimation.values = [
            startPose.angle, targetPose.angle,
            targetPose.angle, restPose.angle,
        ]
        patArmLayer.removeAnimation(forKey: "patAngle")
        patArmLayer.add(armAngleAnimation,
                        forKey: "patAngle")
        patPawLayer.position = rest
        patPawLayer.transform = CATransform3DMakeRotation(
            restPose.angle, 0, 0, 1)
        pawPositionAnimation.values = [
            NSValue(cgPoint: start),
            NSValue(cgPoint: target),
            NSValue(cgPoint: target),
            NSValue(cgPoint: rest),
        ]
        patPawLayer.removeAnimation(forKey: "patPosition")
        patPawLayer.add(pawPositionAnimation,
                        forKey: "patPosition")
        pawAngleAnimation.values = armAngleAnimation.values
        patPawLayer.removeAnimation(forKey: "patAngle")
        patPawLayer.add(pawAngleAnimation,
                        forKey: "patAngle")
        // Shoulder wedge rides the same rotation; its
        // length scales with reach so a near key does
        // not get a 30pt shoulder blob over the key
        // face, and retracting shrinks it back into
        // the body. Patch center sits 9pt out along
        // the arm, covering the body outline crossing.
        func wedgeTransform(_ pose: (angle: CGFloat,
                                     length: CGFloat))
            -> NSValue {
            let scale = max(0.35, min(1, pose.length / 50))
            let transform = CATransform3DConcat(
                CATransform3DMakeScale(1, scale, 1),
                CATransform3DMakeRotation(
                    pose.angle, 0, 0, 1))
            return NSValue(caTransform3D: transform)
        }
        wedgeTransformAnimation.values = [
            wedgeTransform(startPose),
            wedgeTransform(targetPose),
            wedgeTransform(targetPose),
            wedgeTransform(restPose),
        ]
        for layer in [shoulderWedgeLayer,
                      shoulderOutlineLayer] {
            layer.position = origin
            layer.transform = CATransform3DConcat(
                CATransform3DMakeScale(
                    1, max(0.35, min(1,
                        restPose.length / 50)), 1),
                CATransform3DMakeRotation(
                    restPose.angle, 0, 0, 1))
            layer.removeAnimation(forKey: "patWedge")
            layer.add(wedgeTransformAnimation,
                      forKey: "patWedge")
        }
        func patchCenter(_ point: CGPoint) -> CGPoint {
            let dx = point.x - origin.x
            let dy = point.y - origin.y
            let length = max(1, hypot(dx, dy))
            return CGPoint(x: origin.x + dx / length * 9,
                           y: origin.y + dy / length * 9)
        }
        patchPositionAnimation.values = [
            NSValue(cgPoint: patchCenter(start)),
            NSValue(cgPoint: patchCenter(target)),
            NSValue(cgPoint: patchCenter(target)),
            NSValue(cgPoint: patchCenter(rest)),
        ]
        shoulderPatchLayer.position = patchCenter(rest)
        shoulderPatchLayer.transform =
            CATransform3DMakeRotation(restPose.angle, 0, 0, 1)
        shoulderPatchLayer.removeAnimation(
            forKey: "patPatchPosition")
        shoulderPatchLayer.add(patchPositionAnimation,
                               forKey: "patPatchPosition")
        patchAngleAnimation.values = armAngleAnimation.values
        shoulderPatchLayer.removeAnimation(
            forKey: "patPatchAngle")
        shoulderPatchLayer.add(patchAngleAnimation,
                               forKey: "patPatchAngle")

        highlightLayer.path = UIBezierPath(
            roundedRect: keyFrame.insetBy(dx: 1, dy: 1),
            cornerRadius: 11).cgPath
        highlightLayer.removeAnimation(forKey: "flash")
        highlightLayer.add(flashAnimation, forKey: "flash")

        // No head tilt: animating transform.rotation.z
        // on the head layer fights the duck/wake
        // translation in the same transform and the
        // cat jumped (user 2026-12-15). Gaze still
        // follows the key.

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.patGeneration == generation
            else { return }
            self.patArmLayer.isHidden = true
            self.patPawLayer.isHidden = true
            self.shoulderWedgeLayer.isHidden = true
            self.shoulderOutlineLayer.isHidden = true
            self.shoulderPatchLayer.isHidden = true
            // Hand shortens back beside the body, never
            // vanishes (user 2026-12-15).
            self.patSide = nil
            self.layoutRestingArms()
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
        // Constant-speed sink behind the FIXED clip
        // line: bell, chin, mouth, nose, eyes cross
        // y=57 one after another (user 2026-12-15).
        // Animating the clip height too compressed all
        // crossings into the animation's last frames.
        // Arms fade out over the same span.
        fadeAnimation.fromValue = 1
        fadeAnimation.toValue = 0
        for arm in [patArmLayer, patPawLayer,
                    shoulderWedgeLayer,
                    shoulderOutlineLayer,
                    shoulderPatchLayer]
            + restArmLayers + restPawLayers {
            arm.opacity = 0
            arm.removeAnimation(forKey: "duckFade")
            arm.add(fadeAnimation, forKey: "duckFade")
        }
        let sink = CABasicAnimation(
            keyPath: "transform.translation.y")
        sink.fromValue = armContainer.presentation()?
            .transform.m42 ?? 0
        sink.toValue = duckSink
        sink.duration = 0.6
        sink.timingFunction = CAMediaTimingFunction(
            name: .linear)
        // Both arm containers sink with the head:
        // resting legs/paw in front, pat shaft
        // behind the body.
        for container in [armContainer,
                          patShaftContainer] {
            container.transform =
                CATransform3DMakeTranslation(
                    0, duckSink, 0)
            container.removeAnimation(
                forKey: "duckSink")
            container.add(sink, forKey: "duckSink")
        }
        UIView.animate(
            withDuration: 0.6, delay: 0,
            options: [.curveLinear,
                      .beginFromCurrentState]) {
            self.headView.transform = CGAffineTransform(
                translationX: 0, y: self.duckSink)
        }
    }

    /// Wake: arm opacity reset, head rises back up
    /// through the fixed clip line (parts emerge in
    /// reverse order). Safe to call when not ducked --
    /// it just cancels any pending duck.
    private func wake() {
        idleWork?.cancel()
        idleWork = nil
        guard isDucked else { return }
        isDucked = false
        for arm in [patArmLayer, patPawLayer,
                    shoulderWedgeLayer,
                    shoulderOutlineLayer,
                    shoulderPatchLayer]
            + restArmLayers + restPawLayers {
            arm.removeAnimation(forKey: "duckFade")
            arm.opacity = 1
        }
        let rise = CABasicAnimation(
            keyPath: "transform.translation.y")
        rise.fromValue = armContainer.presentation()?
            .transform.m42 ?? duckSink
        rise.toValue = 0
        rise.duration = 0.25
        rise.timingFunction = CAMediaTimingFunction(
            name: .easeOut)
        for container in [armContainer,
                          patShaftContainer] {
            container.transform = CATransform3DIdentity
            container.removeAnimation(
                forKey: "duckSink")
            container.add(rise, forKey: "duckSink")
        }
        UIView.animate(
            withDuration: 0.25, delay: 0,
            options: [.curveEaseOut,
                      .beginFromCurrentState]) {
            self.headView.transform = .identity
        }
    }

    // MARK: - Static head (user-supplied artwork)

    private static func loadHead(style: CatPawStyle) -> UIImage? {
        UIImage(named: "cat-\(style.rawValue)")
    }

    private static func loadArm(style: CatPawStyle) -> UIImage? {
        UIImage(named: "arm-\(style.rawValue)")
    }
}

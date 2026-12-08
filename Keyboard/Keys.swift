import UIKit

/// A keyboard key: tap fires `onTap`, swipe up fires `onAlternate`,
/// long press fires `onLongPress` when set. Shows a popup preview while touched.
final class KeyButton: UIControl {
    var onTap: (() -> Void)?
    var onAlternate: (() -> Void)?
    var onLongPress: (() -> Void)?
    /// Drag support: sliding on any key (except delete) moves the cursor.
    var onDragBegan: (() -> Void)?
    var onDragChanged: ((CGPoint) -> Void)?
    var onDragEnded: (() -> Void)?
    /// Fired when the hold-to-slide gate opens (cursor control armed).
    var onDragArmed: (() -> Void)?
    /// Letter keys fire on touch-down like system keyboards, so fast
    /// rollover typing cannot lose letters waiting for touchesEnded.
    var firesOnTouchDown = false
    /// Undo a touch-down firing when the gesture turns into an
    /// alternate swipe, long press, or cursor drag instead.
    var onUndoTouchDown: (() -> Void)?
    var onTouchUp: (() -> Void)?

    var keyBackground: UIColor = .white {
        didSet { if !isHighlightedKey { backgroundColor = keyBackground } }
    }
    var highlightedBackground: UIColor = UIColor.systemGray2

    private let mainLabel = UILabel()
    private let altLabel = UILabel()
    private let hintLabel = UILabel()
    private var popup: UILabel?
    private var startPoint: CGPoint = .zero
    private var alternateFired = false
    private var touchDownFired = false
    private var longPressFired = false
    private var dragging = false
    private var dragArmed = false
    private var lastPoint: CGPoint = .zero
    private var dragArmTimer: Timer?
    private var longPressTimer: Timer?
    private var isHighlightedKey = false
    private weak var activeTouch: UITouch?

    init(title: String, alternate: String? = nil, hint: String? = nil, fontSize: CGFloat = 22, bold: Bool = false) {
        super.init(frame: .zero)
        isExclusiveTouch = false
        isMultipleTouchEnabled = true
        layer.cornerRadius = 6
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 1.5)
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 0.5
        backgroundColor = keyBackground

        mainLabel.text = title
        mainLabel.font = bold ? .systemFont(ofSize: fontSize, weight: .medium)
                              : .systemFont(ofSize: fontSize)
        mainLabel.textAlignment = .center
        mainLabel.isUserInteractionEnabled = false
        addSubview(mainLabel)

        altLabel.text = alternate
        altLabel.font = .systemFont(ofSize: 11)
        altLabel.textColor = .secondaryLabel
        altLabel.textAlignment = .center
        altLabel.isUserInteractionEnabled = false
        addSubview(altLabel)

        hintLabel.text = hint
        hintLabel.font = .systemFont(ofSize: 10)
        hintLabel.textColor = .secondaryLabel
        hintLabel.textAlignment = .center
        hintLabel.adjustsFontSizeToFitWidth = true
        hintLabel.minimumScaleFactor = 0.7
        hintLabel.isUserInteractionEnabled = false
        addSubview(hintLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setTitle(_ title: String) { mainLabel.text = title }
    func setTitleColor(_ color: UIColor) { mainLabel.textColor = color }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(
            roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        altLabel.frame = CGRect(x: 0, y: 2, width: bounds.width, height: 14)
        hintLabel.frame = CGRect(x: 1, y: bounds.height - 15, width: bounds.width - 2, height: 13)
        if altLabel.text != nil, hintLabel.text != nil {
            // Letter sits midway between the alternate symbol above and
            // the final hint below, so both gaps look equal.
            let centerY = (altLabel.frame.midY + hintLabel.frame.midY) / 2
            mainLabel.frame = CGRect(x: 0, y: centerY - 15,
                                     width: bounds.width, height: 30)
        } else {
            let top: CGFloat = altLabel.text == nil ? 0 : 6
            let bottom: CGFloat = hintLabel.text == nil ? 0 : 13
            mainLabel.frame = CGRect(x: 0, y: top, width: bounds.width,
                                     height: bounds.height - top - bottom)
        }
    }

    private func setHighlighted(_ highlighted: Bool) {
        isHighlightedKey = highlighted
        backgroundColor = highlighted ? highlightedBackground : keyBackground
        // Physical key travel: sink slightly and lose the drop shadow.
        transform = highlighted
            ? CGAffineTransform(scaleX: 0.96, y: 0.94) : .identity
        layer.shadowOpacity = highlighted ? 0.05 : 0.28
        layer.shadowOffset = CGSize(width: 0, height: highlighted ? 0.5 : 1.5)
    }

    private func showPopup() {
        guard let window, let title = mainLabel.text, title.count == 1 else { return }
        hidePopup()
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 34)
        label.textAlignment = .center
        label.backgroundColor = keyBackground
        label.layer.cornerRadius = 10
        label.layer.masksToBounds = true
        label.layer.borderColor = UIColor.systemGray4.cgColor
        label.layer.borderWidth = 0.5
        let frameInWindow = convert(bounds, to: window)
        label.frame = CGRect(x: frameInWindow.midX - 28, y: frameInWindow.minY - 58,
                             width: 56, height: 56)
        window.addSubview(label)
        popup = label
    }

    private func hidePopup() {
        popup?.removeFromSuperview()
        popup = nil
    }

    /// Slightly larger hit area than the visible key, like system
    /// keyboards: gaps between keys still register the nearest key.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -3, dy: -4).contains(point)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        // Force takeover: a stale touch must never wedge the key.
        longPressTimer?.invalidate()
        dragArmTimer?.invalidate()
        activeTouch = touch
        startPoint = touch.location(in: self)
        lastPoint = startPoint
        alternateFired = false
        touchDownFired = false
        longPressFired = false
        dragging = false
        dragArmed = false
        // Cursor sliding only arms after a 400ms hold, so normal typing
        // swipes do not move the cursor by accident.
        dragArmTimer?.invalidate()
        if onDragChanged != nil {
            dragArmTimer = Timer.scheduledTimer(
                withTimeInterval: 0.2, repeats: false) { [weak self] _ in
                guard let self, !self.alternateFired, !self.longPressFired
                else { return }
                self.dragArmed = true
                self.startPoint = self.lastPoint
                self.hidePopup()
                if self.touchDownFired {
                    self.touchDownFired = false
                    self.onUndoTouchDown?()
                }
                self.onDragArmed?()
            }
        }
        setHighlighted(true)
        showPopup()
        if firesOnTouchDown {
            touchDownFired = true
            onTap?()
        }
        if onLongPress != nil {
            longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                guard let self, !self.alternateFired else { return }
                self.longPressFired = true
                self.hidePopup()
                if self.touchDownFired {
                    self.touchDownFired = false
                    self.onUndoTouchDown?()
                }
                self.onLongPress?()
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch),
              !alternateFired, !longPressFired else { return }
        let touch = activeTouch
        let point = touch.location(in: self)
        lastPoint = point
        if onDragChanged != nil, dragArmed {
            let translation = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
            if !dragging {
                // A mostly-upward swipe on a key with an alternate keeps
                // firing the alternate; other directions slide the cursor.
                let upwardAlternate = onAlternate != nil
                    && translation.y < -10
                    && abs(translation.y) > abs(translation.x) * 1.5
                if !upwardAlternate, hypot(translation.x, translation.y) > 10 {
                    dragging = true
                    longPressTimer?.invalidate()
                    hidePopup()
                    onDragBegan?()
                }
            }
            if dragging {
                onDragChanged?(translation)
                return
            }
        }
        let dy = point.y - startPoint.y
        let dx = point.x - startPoint.x
        if dy < -55, abs(dy) > abs(dx) * 2, onAlternate != nil {
            alternateFired = true
            longPressTimer?.invalidate()
            hidePopup()
            if touchDownFired {
                touchDownFired = false
                onUndoTouchDown?()
            }
            onAlternate?()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let endedTouch = activeTouch ?? touches.first
        guard let activeTouch = endedTouch else {
            setHighlighted(false); hidePopup(); return
        }
        self.activeTouch = nil
        longPressTimer?.invalidate()
        dragArmTimer?.invalidate()
        setHighlighted(false)
        hidePopup()
        if dragging {
            dragging = false
            onDragEnded?()
        } else if !alternateFired && !longPressFired && !dragArmed && !touchDownFired {
            // Less sensitive tap: finger must lift inside the key and not
            // have wandered, so fast typing does not graze neighbour keys.
            do {
                let point = activeTouch.location(in: self)
                let moved = hypot(point.x - startPoint.x, point.y - startPoint.y)
                if bounds.insetBy(dx: -8, dy: -8).contains(point), moved <= 20 { onTap?() }
            }
        }
        dragArmed = false
        onTouchUp?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.activeTouch = nil
        longPressTimer?.invalidate()
        dragArmTimer?.invalidate()
        dragArmed = false
        setHighlighted(false)
        hidePopup()
        if dragging {
            dragging = false
            onDragEnded?()
        }
    }
}

/// Delete key with WeChat-style gestures:
/// tap deletes one, hold repeats with acceleration, swipe left deletes
/// char by char, and swiping back right (without lifting) restores them.
final class DeleteKey: UIControl {
    /// Delete one unit; return what was deleted so it can be restored.
    var onDeleteStep: (() -> String?)?
    var onRestoreStep: ((String) -> Void)?
    var onTouchEnded: (() -> Void)?
    var onDeleteParagraph: (() -> String?)?
    var onTapHaptic: (() -> Void)?

    var keyBackground: UIColor = UIColor.systemGray4 {
        didSet { if !isHighlightedKey { backgroundColor = keyBackground } }
    }

    private let label = UILabel()
    private var stack: [String] = []
    private var anchorX: CGFloat = 0
    private var anchorY: CGFloat = 0
    private var paragraphDeleted = false
    private var deletedCount = 0
    private var repeatTimer: Timer?
    private var repeatCount = 0
    private var isHighlightedKey = false
    private weak var activeTouch: UITouch?
    private let step: CGFloat = 16

    init() {
        super.init(frame: .zero)
        isExclusiveTouch = false
        layer.cornerRadius = 6
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 1.5)
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 0.5
        backgroundColor = keyBackground
        isMultipleTouchEnabled = true
        label.text = "⌫"
        label.font = .systemFont(ofSize: 22)
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(
            roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        label.frame = bounds
    }

    private func setHighlighted(_ highlighted: Bool) {
        isHighlightedKey = highlighted
        backgroundColor = highlighted ? UIColor.systemGray2 : keyBackground
        transform = highlighted
            ? CGAffineTransform(scaleX: 0.93, y: 0.90) : .identity
        layer.shadowOpacity = highlighted ? 0.05 : 0.28
        layer.shadowOffset = CGSize(width: 0, height: highlighted ? 0.5 : 1.5)
    }

    @discardableResult
    private func performDelete() -> Bool {
        guard let unit = onDeleteStep?() else { return false }
        stack.append(unit)
        return true
    }

    private func performRestore() {
        guard let unit = stack.popLast() else { return }
        onRestoreStep?(unit)
    }

    private func scheduleRepeat(delay: TimeInterval) {
        repeatTimer?.invalidate()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.performDelete() {
                self.deletedCount += 1
                self.anchorX += self.step
                self.repeatCount += 1
                let interval = max(0.04, 0.11 - Double(self.repeatCount) * 0.008)
                self.scheduleRepeat(delay: interval)
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        repeatTimer?.invalidate()
        activeTouch = touch
        stack = []
        deletedCount = 0
        repeatCount = 0
        anchorX = touch.location(in: superview).x
        anchorY = touch.location(in: superview).y
        paragraphDeleted = false
        setHighlighted(true)
        // Tap vibrates once; holding to repeat-delete stays silent.
        onTapHaptic?()
        if performDelete() {
            deletedCount = 1
        }
        scheduleRepeat(delay: 0.45)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let activeTouch, touches.contains(activeTouch) else { return }
        let y = activeTouch.location(in: superview).y
        // Swipe up deletes the whole paragraph; swipe back down undoes.
        if y - anchorY < -40, !paragraphDeleted {
            repeatTimer?.invalidate()
            if let unit = onDeleteParagraph?() {
                stack.append(unit)
                paragraphDeleted = true
            }
            return
        }
        if y - anchorY > 40, paragraphDeleted {
            performRestore()
            paragraphDeleted = false
            return
        }
        if paragraphDeleted { return }
        let x = activeTouch.location(in: superview).x
        if abs(x - anchorX) > 8 {
            repeatTimer?.invalidate()
            repeatTimer = nil
        }
        let target = max(0, 1 - Int(floor((x - anchorX) / step)))
        while deletedCount < target {
            performDelete()
            deletedCount += 1
        }
        while deletedCount > target {
            performRestore()
            deletedCount -= 1
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.activeTouch = nil
        repeatTimer?.invalidate()
        setHighlighted(false)
        onTouchEnded?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.activeTouch = nil
        repeatTimer?.invalidate()
        setHighlighted(false)
        onTouchEnded?()
    }
}

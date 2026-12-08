import UIKit

final class KeyboardViewController: UIInputViewController {
    private enum Panel { case letters, numbers, symbols, emoji, clipboard, calculator, settings }
    private enum DeletedUnit {
        case bufferLetter(Character)
        case text(String)
    }

    private var panel: Panel = .letters
    private var chineseMode = true
    private var shiftOn = false
    private var capsLock = false
    private var lastShiftTap: Date?
    private var buffer = ""
    private var candidates: [Candidate] = []
    private var deleteRestoreStack: [DeletedUnit] = []
    private var clipboardTimer: Timer?
    private var punctuationBarVisible = false
    private var markedTextActive = false
    private var cursorDragLast: CGPoint = .zero
    private var cursorDragRemainderX: CGFloat = 0
    private var cursorDragRemainderY: CGFloat = 0
    private var hapticIntensity: Double = {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: "haptic_intensity") == nil
            ? 0.6 : defaults.double(forKey: "haptic_intensity")
    }()

    private let topBar = UIView()
    private let toolbarStack = UIStackView()
    private let candidateContainer = UIStackView()
    private let candidateScroll = UIScrollView()
    private let candidateStack = UIStackView()
    private let contentView = UIView()
    private let deletePreviewLabel = UILabel()
    private let flashLabel = UILabel()

    private weak var shiftButton: KeyButton?
    private weak var toggleButton: KeyButton?
    private weak var spaceButton: KeyButton?
    private weak var returnButton: KeyButton?
    private weak var currentDeleteKey: DeleteKey?
    private weak var clipboardPanel: ClipboardPanelView?

    private var backgroundColor: UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? UIColor.systemGray6 : UIColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1) }
    }
    private var keyColor: UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? UIColor.systemGray4 : .white }
    }
    private var functionKeyColor: UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? UIColor.systemGray5 : UIColor(red: 0.67, green: 0.70, blue: 0.74, alpha: 1) }
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = backgroundColor
        let height = view.heightAnchor.constraint(equalToConstant: 302)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        setupTopBar()
        setupContent()
        setupOverlays()
        showPanel(.letters)
        refreshTopBar()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        ClipboardStore.shared.captureIfChanged(hasFullAccess: hasFullAccess)
        clipboardTimer?.invalidate()
        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            ClipboardStore.shared.captureIfChanged(hasFullAccess: self.hasFullAccess)
            if self.panel == .clipboard {
                self.clipboardPanel?.hasFullAccess = self.hasFullAccess
                self.clipboardPanel?.reload()
            }
        }
        updateReturnKeyTitle()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        clipboardTimer?.invalidate()
        clipboardTimer = nil
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateReturnKeyTitle()
    }

    // MARK: - Top bar

    private func setupTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 46)
        ])

        toolbarStack.axis = .horizontal
        toolbarStack.spacing = 18
        toolbarStack.alignment = .center
        toolbarStack.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(toolbarStack)
        NSLayoutConstraint.activate([
            toolbarStack.topAnchor.constraint(equalTo: topBar.topAnchor),
            toolbarStack.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            toolbarStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 16),
            toolbarStack.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -16)
        ])

        let globe = toolbarButton("🌐") { [weak self] in
            guard let self else { return }
            self.commitBuffer()
            self.advanceToNextInputMode()
        }
        let emoji = toolbarButton("😀") { [weak self] in self?.showPanel(.emoji) }
        let clipboard = toolbarButton("📋") { [weak self] in
            guard let self else { return }
            ClipboardStore.shared.captureIfChanged(hasFullAccess: self.hasFullAccess, force: true)
            self.showPanel(.clipboard)
        }
        let calculator = toolbarButton("🧮") { [weak self] in self?.showPanel(.calculator) }
        let settings = toolbarButton("⚙️") { [weak self] in self?.showPanel(.settings) }
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let dismiss = toolbarButton("⌄") { [weak self] in
            guard let self else { return }
            self.commitBuffer()
            self.dismissKeyboard()
        }
        [globe, emoji, clipboard, calculator, settings, spacer, dismiss].forEach {
            toolbarStack.addArrangedSubview($0)
        }

        candidateStack.axis = .horizontal
        candidateStack.spacing = 2
        candidateStack.alignment = .center
        candidateScroll.showsHorizontalScrollIndicator = false
        candidateScroll.addSubview(candidateStack)
        candidateStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            candidateStack.topAnchor.constraint(equalTo: candidateScroll.topAnchor),
            candidateStack.bottomAnchor.constraint(equalTo: candidateScroll.bottomAnchor),
            candidateStack.leadingAnchor.constraint(equalTo: candidateScroll.leadingAnchor),
            candidateStack.trailingAnchor.constraint(equalTo: candidateScroll.trailingAnchor),
            candidateStack.heightAnchor.constraint(equalTo: candidateScroll.heightAnchor)
        ])
        candidateContainer.axis = .horizontal
        candidateContainer.spacing = 8
        candidateContainer.alignment = .center
        candidateContainer.translatesAutoresizingMaskIntoConstraints = false
        candidateContainer.addArrangedSubview(candidateScroll)
        topBar.addSubview(candidateContainer)
        NSLayoutConstraint.activate([
            candidateContainer.topAnchor.constraint(equalTo: topBar.topAnchor),
            candidateContainer.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            candidateContainer.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 12),
            candidateContainer.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -8)
        ])
    }

    private func toolbarButton(_ title: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 22)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func refreshTopBar() {
        let composing = !buffer.isEmpty
        toolbarStack.isHidden = composing || punctuationBarVisible
        candidateContainer.isHidden = !composing && !punctuationBarVisible
        candidateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if punctuationBarVisible {
            for mark in ["。", "？", "！", "、", "；", "：", "…", "—", "《", "》", "「", "」", "（", "）"] {
                let button = candidateButton(title: mark)
                button.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    self.punctuationBarVisible = false
                    self.commitBuffer()
                    self.textDocumentProxy.insertText(mark)
                    self.refreshTopBar()
                }, for: .touchUpInside)
                candidateStack.addArrangedSubview(button)
            }
            candidateScroll.setContentOffset(.zero, animated: false)
            return
        }
        guard composing else { return }
        for (offset, candidate) in candidates.enumerated() {
            let button = candidateButton(title: candidate.text)
            if offset == 0 {
                button.setTitleColor(UIColor.systemGreen, for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 20, weight: .semibold)
            }
            button.tag = offset
            button.addTarget(self, action: #selector(candidateTapped(_:)), for: .touchUpInside)
            candidateStack.addArrangedSubview(button)
        }
        candidateScroll.setContentOffset(.zero, animated: false)
    }

    private func candidateButton(title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 20)
        button.setTitleColor(.label, for: .normal)
        button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        return button
    }

    @objc private func candidateTapped(_ sender: UIButton) {
        guard candidates.indices.contains(sender.tag) else { return }
        feedback()
        selectCandidate(candidates[sender.tag])
    }

    // MARK: - Content / panels

    private func setupContent() {
        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            contentView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            contentView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    private func setupOverlays() {
        deletePreviewLabel.font = .systemFont(ofSize: 15)
        deletePreviewLabel.textColor = .white
        deletePreviewLabel.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        deletePreviewLabel.layer.cornerRadius = 8
        deletePreviewLabel.layer.masksToBounds = true
        deletePreviewLabel.textAlignment = .center
        deletePreviewLabel.isHidden = true
        view.addSubview(deletePreviewLabel)

        flashLabel.font = .systemFont(ofSize: 15, weight: .medium)
        flashLabel.textColor = .white
        flashLabel.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        flashLabel.layer.cornerRadius = 8
        flashLabel.layer.masksToBounds = true
        flashLabel.textAlignment = .center
        flashLabel.isHidden = true
        view.addSubview(flashLabel)
    }

    private func flash(_ message: String) {
        flashLabel.text = message
        flashLabel.sizeToFit()
        let width = flashLabel.bounds.width + 28
        flashLabel.frame = CGRect(x: (view.bounds.width - width) / 2, y: 52, width: width, height: 34)
        flashLabel.isHidden = false
        flashLabel.alpha = 1
        UIView.animate(withDuration: 0.3, delay: 1.1, options: []) {
            self.flashLabel.alpha = 0
        } completion: { _ in
            self.flashLabel.isHidden = true
        }
    }

    private func showPanel(_ newPanel: Panel) {
        if newPanel != .letters { commitBuffer() }
        panel = newPanel
        contentView.subviews.forEach { $0.removeFromSuperview() }
        let built: UIView
        switch newPanel {
        case .letters: built = buildLetters()
        case .numbers: built = buildNumbers()
        case .symbols: built = makeSymbolPanel()
        case .emoji: built = buildPanelWithBottomBar(panelView: makeEmojiPanel())
        case .clipboard: built = buildPanelWithBottomBar(panelView: makeClipboardPanel())
        case .calculator: built = buildPanelWithBottomBar(panelView: makeCalculatorPanel())
        case .settings: built = buildPanelWithBottomBar(panelView: makeSettingsPanel())
        }
        built.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(built)
        NSLayoutConstraint.activate([
            built.topAnchor.constraint(equalTo: contentView.topAnchor),
            built.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            built.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            built.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])
        updateReturnKeyTitle()
        updateToggleTitles()
    }

    private func rowStack(_ views: [UIView], spacing: CGFloat = 6) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .horizontal
        stack.spacing = spacing
        stack.distribution = .fill
        return stack
    }

    private func verticalStack(_ rows: [UIView], spacing: CGFloat = 10) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = spacing
        stack.distribution = .fillEqually
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 4, left: 6, bottom: 6, right: 6)
        return stack
    }

    /// Natural-code final （韵母） shown under each main letter as a hint.
    private static let finalHints: [String: String] = [
        "Q": "iu", "W": "ia/ua", "E": "e", "R": "uan", "T": "üe",
        "Y": "ing/uai", "U": "u", "I": "i", "O": "uo", "P": "un",
        "A": "a", "S": "ong", "D": "iang", "F": "en", "G": "eng",
        "H": "ang", "J": "an", "K": "ao", "L": "ai",
        "Z": "ei", "X": "ie", "C": "iao", "V": "ü/ui", "B": "ou",
        "N": "in", "M": "ian"
    ]

    private func letterKey(_ letter: String, alternate: String?) -> KeyButton {
        let key = KeyButton(title: letter, alternate: alternate,
                            hint: Self.finalHints[letter])
        key.keyBackground = keyColor
        key.setTitleColor(.label)
        key.onTap = { [weak self] in self?.letterTapped(letter) }
        if let alternate {
            key.onAlternate = { [weak self] in
                guard let self else { return }
                self.feedback()
                self.commitBuffer()
                self.textDocumentProxy.insertText(alternate)
            }
        }
        return key
    }

    private func functionKey(_ title: String, fontSize: CGFloat = 17,
                             action: @escaping () -> Void) -> KeyButton {
        let key = KeyButton(title: title, fontSize: fontSize)
        key.keyBackground = functionKeyColor
        key.setTitleColor(.label)
        key.onTap = { [weak self] in
            self?.feedback()
            action()
        }
        return key
    }

    private func makeDeleteKey() -> DeleteKey {
        let key = DeleteKey()
        key.keyBackground = functionKeyColor
        key.onDeleteStep = { [weak self] in self?.deleteStep() }
        key.onRestoreStep = { [weak self] _ in self?.restoreStep() }
        key.onStackChanged = { [weak self] count, text in
            guard let self else { return }
            if count > 1, let deleteKey = self.currentDeleteKey {
                self.deletePreviewLabel.text = "已删：\(text)"
                self.deletePreviewLabel.sizeToFit()
                let width = min(self.deletePreviewLabel.bounds.width + 24, self.view.bounds.width - 24)
                let frame = deleteKey.convert(deleteKey.bounds, to: self.view)
                let x = min(max(12, frame.maxX - width), self.view.bounds.width - width - 12)
                self.deletePreviewLabel.frame = CGRect(x: x, y: frame.minY - 42, width: width, height: 34)
                self.deletePreviewLabel.isHidden = false
            } else {
                self.deletePreviewLabel.isHidden = true
            }
        }
        key.onTouchEnded = { [weak self] in
            self?.deletePreviewLabel.isHidden = true
            self?.deleteRestoreStack = []
        }
        currentDeleteKey = key
        return key
    }

    /// Space key: tap selects / inserts space, slide moves the cursor.
    private func makeSpaceKey(title: String) -> KeyButton {
        let space = KeyButton(title: title, fontSize: 15)
        space.keyBackground = keyColor
        space.setTitleColor(.secondaryLabel)
        space.onTap = { [weak self] in self?.spaceTapped() }
        space.onDragBegan = { [weak self] in
            guard let self else { return }
            self.commitBuffer()
            self.cursorDragLast = .zero
            self.cursorDragRemainderX = 0
            self.cursorDragRemainderY = 0
            self.spaceButton?.setTitle("◀ 光标 ▶")
            self.feedback(scale: 0.6)
        }
        space.onDragChanged = { [weak self] translation in
            self?.cursorDragged(translation)
        }
        space.onDragEnded = { [weak self] in
            guard let self else { return }
            if self.panel == .letters || self.panel == .numbers {
                self.updateToggleTitles()
            } else {
                self.spaceButton?.setTitle("空格")
            }
        }
        spaceButton = space
        return space
    }

    private func cursorDragged(_ translation: CGPoint) {
        let dx = translation.x - cursorDragLast.x + cursorDragRemainderX
        let dy = translation.y - cursorDragLast.y + cursorDragRemainderY
        cursorDragLast = translation
        let stepsX = Int(dx / 10)
        cursorDragRemainderX = dx - CGFloat(stepsX) * 10
        if stepsX != 0 {
            textDocumentProxy.adjustTextPosition(byCharacterOffset: stepsX)
            feedback(scale: 0.45)
        }
        let stepsY = Int(dy / 30)
        cursorDragRemainderY = dy - CGFloat(stepsY) * 30
        if stepsY != 0 {
            for _ in 0..<abs(stepsY) {
                moveCursorOneLine(down: stepsY > 0)
            }
            feedback(scale: 0.45)
        }
    }

    /// Approximate line movement from the visible document context.
    private func moveCursorOneLine(down: Bool) {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let column = before.split(separator: "\n", omittingEmptySubsequences: false)
            .last?.count ?? 0
        if down {
            let after = textDocumentProxy.documentContextAfterInput ?? ""
            let lines = after.split(separator: "\n", omittingEmptySubsequences: false)
            guard lines.count > 1 else {
                textDocumentProxy.adjustTextPosition(byCharacterOffset: after.count)
                return
            }
            let target = min(column, lines[1].count)
            textDocumentProxy.adjustTextPosition(
                byCharacterOffset: lines[0].count + 1 + target)
        } else {
            let lines = before.split(separator: "\n", omittingEmptySubsequences: false)
            guard lines.count > 1 else {
                textDocumentProxy.adjustTextPosition(byCharacterOffset: -column)
                return
            }
            let previousLength = lines[lines.count - 2].count
            let back = column + 1 + max(0, previousLength - min(column, previousLength))
            textDocumentProxy.adjustTextPosition(byCharacterOffset: -back)
        }
    }

    private func buildBottomRow(leftTitle: String, leftAction: @escaping () -> Void) -> UIStackView {
        let left = functionKey(leftTitle) { leftAction() }
        left.widthAnchor.constraint(equalToConstant: 72).isActive = true

        let comma = KeyButton(title: "，", alternate: "。", fontSize: 20)
        comma.keyBackground = keyColor
        comma.setTitleColor(.label)
        comma.widthAnchor.constraint(equalToConstant: 46).isActive = true
        comma.onTap = { [weak self] in
            guard let self else { return }
            self.feedback()
            self.commitBuffer()
            self.textDocumentProxy.insertText(self.chineseMode ? "，" : ",")
        }
        comma.onAlternate = { [weak self] in
            guard let self else { return }
            self.feedback()
            self.commitBuffer()
            self.textDocumentProxy.insertText("。")
        }
        comma.onLongPress = { [weak self] in
            self?.punctuationBarVisible = true
            self?.refreshTopBar()
        }

        let space = makeSpaceKey(title: chineseMode ? "双拼" : "English")

        let toggle = functionKey(chineseMode ? "双" : "英", fontSize: 16) { [weak self] in
            guard let self else { return }
            self.commitBuffer()
            self.chineseMode.toggle()
            self.updateToggleTitles()
        }
        toggle.widthAnchor.constraint(equalToConstant: 52).isActive = true
        toggleButton = toggle

        let returnKey = functionKey("换行", fontSize: 17) { [weak self] in
            self?.returnTapped()
        }
        returnKey.widthAnchor.constraint(equalToConstant: 84).isActive = true
        returnButton = returnKey

        return rowStack([left, comma, space, toggle, returnKey])
    }

    private func buildLetters() -> UIView {
        let row1Letters = Array("QWERTYUIOP").map { String($0) }
        let row1Alternates = Array("1234567890").map { String($0) }
        let row1 = rowStack(zip(row1Letters, row1Alternates).map { letterKey($0.0, alternate: $0.1) })
        row1.distribution = .fillEqually

        let row2Letters = Array("ASDFGHJKL").map { String($0) }
        let row2Alternates = ["-", "/", ":", ";", "(", ")", "~", "“", "”"]
        let leftSpacer = UIView()
        leftSpacer.widthAnchor.constraint(equalToConstant: 18).isActive = true
        let rightSpacer = UIView()
        rightSpacer.widthAnchor.constraint(equalToConstant: 18).isActive = true
        let row2 = rowStack([leftSpacer]
            + zip(row2Letters, row2Alternates).map { letterKey($0.0, alternate: $0.1) }
            + [rightSpacer])
        // Letter keys share width equally between the spacers.
        let row2Keys = row2.arrangedSubviews.dropFirst().dropLast()
        if let first = row2Keys.first {
            row2Keys.dropFirst().forEach {
                $0.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
            }
        }

        let shift = functionKey(shiftOn || capsLock ? "⇪" : "⇧", fontSize: 20) { [weak self] in
            self?.shiftTapped()
        }
        shift.widthAnchor.constraint(equalToConstant: 52).isActive = true
        shiftButton = shift
        let row3Letters = Array("ZXCVBNM").map { String($0) }
        let row3Alternates = ["@", "#", "¥", "、", "？", "！", "…"]
        let deleteKey = makeDeleteKey()
        deleteKey.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let row3 = rowStack([shift]
            + zip(row3Letters, row3Alternates).map { letterKey($0.0, alternate: $0.1) }
            + [deleteKey])
        let row3Keys = row3.arrangedSubviews.dropFirst().dropLast()
        if let first = row3Keys.first {
            row3Keys.dropFirst().forEach {
                $0.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
            }
        }

        let bottom = buildBottomRow(leftTitle: "123") { [weak self] in
            guard let self else { return }
            self.commitBuffer()
            self.showPanel(.numbers)
        }
        return verticalStack([row1, row2, row3, bottom])
    }

    /// Number pad in a nine-grid layout, with a symbol-page key.
    private func buildNumbers() -> UIView {
        func padKey(_ title: String, function: Bool = false,
                    action: @escaping () -> Void) -> KeyButton {
            let key = KeyButton(title: title, fontSize: function ? 17 : 24)
            key.keyBackground = function ? functionKeyColor : keyColor
            key.setTitleColor(.label)
            key.onTap = { [weak self] in
                self?.feedback()
                action()
            }
            return key
        }
        func insertKey(_ text: String) -> KeyButton {
            padKey(text) { [weak self] in
                guard let self else { return }
                self.commitBuffer()
                self.textDocumentProxy.insertText(text)
            }
        }
        func gridRow(_ digits: [String], right: UIView) -> UIStackView {
            let keys = digits.map { insertKey($0) }
            let row = rowStack(keys + [right])
            if let first = keys.first {
                keys.dropFirst().forEach {
                    $0.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
                }
            }
            right.widthAnchor.constraint(equalToConstant: 76).isActive = true
            return row
        }
        let deleteKey = makeDeleteKey()
        let row1 = gridRow(["1", "2", "3"], right: deleteKey)
        let row2 = gridRow(["4", "5", "6"], right: insertKey("-"))
        let row3 = gridRow(["7", "8", "9"], right: insertKey("+"))
        let symbolKey = padKey("符", function: true) { [weak self] in
            self?.showPanel(.symbols)
        }
        let row4 = rowStack([symbolKey, insertKey("0"), insertKey("."),
                             insertKey("=")])
        let row4Keys = Array(row4.arrangedSubviews.dropLast())
        if let first = row4Keys.first {
            row4Keys.dropFirst().forEach {
                $0.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
            }
        }
        row4.arrangedSubviews.last?.widthAnchor
            .constraint(equalToConstant: 76).isActive = true
        let bottom = buildBottomRow(leftTitle: "双拼") { [weak self] in
            self?.showPanel(.letters)
        }
        return verticalStack([row1, row2, row3, row4, bottom], spacing: 7)
    }

    private func buildPanelWithBottomBar(panelView: UIView) -> UIView {
        let back = functionKey("返回") { [weak self] in self?.showPanel(.letters) }
        back.widthAnchor.constraint(equalToConstant: 72).isActive = true
        let space = makeSpaceKey(title: "空格")
        let deleteKey = makeDeleteKey()
        deleteKey.widthAnchor.constraint(equalToConstant: 72).isActive = true
        let returnKey = functionKey("换行") { [weak self] in self?.returnTapped() }
        returnKey.widthAnchor.constraint(equalToConstant: 84).isActive = true
        returnButton = returnKey
        let bottom = rowStack([back, space, deleteKey, returnKey])
        bottom.heightAnchor.constraint(equalToConstant: 54).isActive = true

        let stack = UIStackView(arrangedSubviews: [panelView, bottom])
        stack.axis = .vertical
        stack.spacing = 8
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: 2, left: 6, bottom: 6, right: 6)
        return stack
    }

    private func makeEmojiPanel() -> UIView {
        let panelView = EmojiPanelView()
        panelView.onPick = { [weak self] emoji in
            guard let self else { return }
            self.feedback()
            self.commitBuffer()
            self.textDocumentProxy.insertText(emoji)
        }
        return panelView
    }

    private func makeClipboardPanel() -> UIView {
        let panelView = ClipboardPanelView()
        panelView.hasFullAccess = hasFullAccess
        panelView.onPick = { [weak self] text in
            guard let self else { return }
            self.commitBuffer()
            self.textDocumentProxy.insertText(text)
            ClipboardStore.shared.add(text)
            self.showPanel(.letters)
        }
        panelView.onPasteCurrent = { [weak self] in
            guard let self else { return }
            guard self.hasFullAccess else {
                self.flash("需要开启完全访问")
                return
            }
            if let text = UIPasteboard.general.string, !text.isEmpty {
                self.commitBuffer()
                self.textDocumentProxy.insertText(text)
                ClipboardStore.shared.add(text)
                self.showPanel(.letters)
            } else {
                self.flash("剪贴板是空的")
            }
        }
        panelView.onCopySelected = { [weak self] in
            guard let self else { return }
            guard self.hasFullAccess else {
                self.flash("需要开启完全访问")
                return
            }
            if let selected = self.textDocumentProxy.selectedText, !selected.isEmpty {
                UIPasteboard.general.string = selected
                ClipboardStore.shared.add(selected)
                panelView.reload()
                self.flash("已复制")
            } else {
                self.flash("先选中要复制的文字")
            }
        }
        clipboardPanel = panelView
        panelView.reload()
        return panelView
    }

    private func makeCalculatorPanel() -> UIView {
        let panelView = CalculatorPanelView()
        panelView.onInsert = { [weak self] text in
            guard let self else { return }
            self.commitBuffer()
            self.textDocumentProxy.insertText(text)
            self.showPanel(.letters)
        }
        return panelView
    }

    private func makeSymbolPanel() -> UIView {
        let panelView = SymbolPanelView()
        panelView.onPick = { [weak self] symbol in
            guard let self else { return }
            self.feedback()
            self.commitBuffer()
            self.textDocumentProxy.insertText(symbol)
            // Paired brackets: leave the cursor between the pair.
            let pairs = ["（）", "【】", "《》", "〈〉", "「」", "『』",
                         "〔〕", "〖〗", "［］", "｛｝", "()", "[]", "{}",
                         "<>", "\"\"", "''", "“”", "‘’"]
            if pairs.contains(symbol) {
                self.textDocumentProxy.adjustTextPosition(byCharacterOffset: -1)
            }
        }
        panelView.onBack = { [weak self] in self?.showPanel(.letters) }
        panelView.onNumbers = { [weak self] in self?.showPanel(.numbers) }
        panelView.onDelete = { [weak self] in _ = self?.deleteStep() }
        return panelView
    }

    private func makeSettingsPanel() -> UIView {
        let panelView = SettingsPanelView(intensity: hapticIntensity, hasFullAccess: hasFullAccess)
        panelView.onIntensityChanged = { [weak self] value in
            guard let self else { return }
            self.hapticIntensity = value
            UserDefaults.standard.set(value, forKey: "haptic_intensity")
            self.feedback()
        }
        return panelView
    }

    // MARK: - Input actions

    /// Haptic feedback only, no keyboard sound. Intensity is adjustable
    /// in the settings panel; 0 turns it off. Needs Full Access on iOS.
    private func feedback(scale: Double = 1) {
        guard hasFullAccess, hapticIntensity > 0.01 else { return }
        let style: UIImpactFeedbackGenerator.FeedbackStyle =
            hapticIntensity < 0.34 ? .light : (hapticIntensity < 0.67 ? .medium : .heavy)
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred(intensity: CGFloat(min(1, hapticIntensity * scale)))
    }

    private func letterTapped(_ letter: String) {
        feedback()
        if chineseMode && !shiftOn && !capsLock {
            if buffer.count < 24 {
                buffer += letter.lowercased()
                refreshCandidates()
            }
        } else {
            commitBuffer()
            let text = (shiftOn || capsLock) ? letter : letter.lowercased()
            textDocumentProxy.insertText(text)
            if shiftOn && !capsLock {
                shiftOn = false
                shiftButton?.setTitle("⇧")
            }
        }
    }

    private func shiftTapped() {
        let now = Date()
        if let last = lastShiftTap, now.timeIntervalSince(last) < 0.35 {
            capsLock.toggle()
            shiftOn = false
        } else {
            if capsLock {
                capsLock = false
            } else {
                shiftOn.toggle()
            }
        }
        lastShiftTap = now
        shiftButton?.setTitle(shiftOn || capsLock ? "⇪" : "⇧")
    }

    private func spaceTapped() {
        feedback()
        if !buffer.isEmpty {
            if let first = candidates.first {
                selectCandidate(first)
            } else {
                insertRawBuffer()
            }
        } else {
            textDocumentProxy.insertText(" ")
        }
    }

    private func returnTapped() {
        if !buffer.isEmpty {
            insertRawBuffer()
        } else {
            textDocumentProxy.insertText("\n")
        }
    }

    private func refreshCandidates() {
        candidates = Engine.shared.candidates(for: buffer)
        updateMarkedText()
        refreshTopBar()
    }

    /// Show the composing pinyin in the host text field as full pinyin
    /// (marked text), e.g. typing nihk displays nihao in the input box.
    private func updateMarkedText() {
        if buffer.isEmpty {
            if markedTextActive {
                textDocumentProxy.setMarkedText(
                    "", selectedRange: NSRange(location: 0, length: 0))
                markedTextActive = false
            }
        } else {
            let display = PinyinDisplay.fullPinyin(for: buffer)
            textDocumentProxy.setMarkedText(
                display,
                selectedRange: NSRange(location: display.utf16.count, length: 0))
            markedTextActive = true
        }
    }

    /// Commit the buffer as displayed full pinyin, replacing marked text.
    private func insertRawBuffer() {
        textDocumentProxy.insertText(PinyinDisplay.fullPinyin(for: buffer))
        markedTextActive = false
        buffer = ""
        refreshCandidates()
    }

    private func selectCandidate(_ candidate: Candidate) {
        textDocumentProxy.insertText(candidate.text)
        markedTextActive = false
        Engine.shared.learn(candidate.text)
        buffer = String(buffer.dropFirst(candidate.consumed))
        refreshCandidates()
    }

    /// Commit any composing buffer (best candidate, or raw letters).
    private func commitBuffer() {
        while !buffer.isEmpty {
            if let first = candidates.first {
                selectCandidate(first)
            } else {
                insertRawBuffer()
            }
        }
    }

    private func deleteStep() -> String? {
        feedback()
        if !buffer.isEmpty {
            let letter = buffer.removeLast()
            deleteRestoreStack.append(.bufferLetter(letter))
            refreshCandidates()
            return String(letter)
        }
        if let selected = textDocumentProxy.selectedText, !selected.isEmpty {
            textDocumentProxy.deleteBackward()
            deleteRestoreStack.append(.text(selected))
            return selected
        }
        if let before = textDocumentProxy.documentContextBeforeInput,
           let last = before.last {
            textDocumentProxy.deleteBackward()
            deleteRestoreStack.append(.text(String(last)))
            return String(last)
        }
        // No context available (some apps hide it): delete anyway,
        // but this unit cannot be restored.
        textDocumentProxy.deleteBackward()
        return nil
    }

    private func restoreStep() {
        guard let unit = deleteRestoreStack.popLast() else { return }
        feedback(scale: 0.7)
        switch unit {
        case .bufferLetter(let letter):
            buffer.append(letter)
            refreshCandidates()
        case .text(let text):
            textDocumentProxy.insertText(text)
        }
    }

    private func updateToggleTitles() {
        toggleButton?.setTitle(chineseMode ? "双" : "英")
        if panel == .letters || panel == .numbers {
            spaceButton?.setTitle(chineseMode ? "双拼" : "English")
        }
    }

    private func updateReturnKeyTitle() {
        let title: String
        switch textDocumentProxy.returnKeyType {
        case .send: title = "发送"
        case .go: title = "前往"
        case .search: title = "搜索"
        case .done: title = "完成"
        case .next: title = "下一项"
        case .join: title = "加入"
        case .route: title = "路线"
        case .continue: title = "继续"
        default: title = "换行"
        }
        returnButton?.setTitle(title)
    }
}


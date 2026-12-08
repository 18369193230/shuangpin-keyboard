import UIKit

// MARK: - Emoji panel

final class EmojiPanelView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var onPick: ((String) -> Void)?

    private let emojis: [String] = Array(
        "😀😁😂🤣😊😍😘😎🤔😴😭😱🥺😤😡👍👎👏🙏💪👌✌️🤝🫡❤️💔💯🔥✨🎉🎂🍺🍜🍚🍎🍌🐶🐱🐼🌸🌹🌞🌙⭐⚡☔❄️🚗✈️🏠📱💻⌚🎵🎮⚽🏀💰🧧📌📎✂️🔑💡📚✏️✅❌❓❗💤👀👂👃👄🧠🦶👋🤚🖐️✋🖖👈👉👆👇☝️✊👊🤛🤜🤞🤟🤘👊🫶🙌👐🤲🤏🫰🤙💅🤳💃🕺👯🧖🏃🚶🧎🧍👫👬👭💑💏👨‍👩‍👧😺😸😹😻😼😽🙀😿😾🙈🙉🙊🐵🐒🦍🐕🐩🐺🦊🦝🐈🐈‍⬛🦁🐯🐅🐆🐴🫎🫏🐎🦄🦓🦌🦬🐮🐂🐃🐄🐷🐖🐗🐽🐏🐑🐐🐪🐫🦙🦒🐘🦣🦏🦛🐭🐁🐀🐹🐰🐇🐿️🦫🦔🦇🐻🐻‍❄️🐨🐾🦃🐔🐓🐣🐤🐥🐦🐧🕊️🦅🦆🦢🦉🦤🪶🦩🦚🦜🐸🐊🐢🦎🐍🐲🐉🦕🦖🐳🐋🐬🦭🐟🐠🐡🦈🐙🐚🪸🪼🦀🦞🦐🦑🐌🦋🐛🐜🐝🪲🐞🦗🕷️🦂🦟🪰🪱🦠💐🌷🪷🪻🌺🌻🌼🌱🪴🌲🌳🌴🌵🌾🌿☘️🍀🍁🍂🍃🪹🪺🍄🍇🍈🍉🍊🍋🍋‍🟩🍍🥭🍎🍏🍐🍑🍒🍓🫐🥝🍅🫒🥥🥑🍆🥔🥕🌽🌶️🫑🥒🥬🥦🧄🧅🥜🫘🌰🫚🫛🍄‍🟫🍞🥐🥖🫓🥨🥯🥞🧇🧀🍖🍗🥩🥓🍔🍟🍕🌭🥪🌮🌯🫔🥙🧆🥚🍳🥘🍲🫕🥣🥗🍿🧈🧂🥫🍱🍘🍙🍚🍛🍜🍝🍠🍢🍣🍤🍥🥮🍡🥟🥠🥡🦪🍦🍧🍨🍩🍪🎂🍰🧁🥧🍫🍬🍭🍮🍯🍼🥛☕🫖🍵🍶🍾🍷🍸🍹🍺🍻🥂🥃🫗🥤🧋🧃🧉🧊🥢🍽️🍴🥄🔪🏺"
    ).map { String($0) }

    private var collectionView: UICollectionView!

    override init(frame: CGRect) {
        super.init(frame: frame)
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 46, height: 46)
        layout.minimumInteritemSpacing = 2
        layout.minimumLineSpacing = 2
        layout.sectionInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "emoji")
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        emojis.count
    }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emoji", for: indexPath)
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        let label = UILabel(frame: cell.contentView.bounds)
        label.text = emojis[indexPath.item]
        label.font = .systemFont(ofSize: 30)
        label.textAlignment = .center
        cell.contentView.addSubview(label)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        onPick?(emojis[indexPath.item])
    }
}

// MARK: - Clipboard panel

final class ClipboardPanelView: UIView, UITableViewDataSource, UITableViewDelegate {
    var onPick: ((String) -> Void)?
    var onPasteCurrent: (() -> Void)?
    var onCopySelected: (() -> Void)?

    private let tableView = UITableView()
    private let emptyLabel = UILabel()
    var hasFullAccess = false

    override init(frame: CGRect) {
        super.init(frame: frame)

        let pasteButton = makeHeaderButton("粘贴当前")
        pasteButton.addTarget(self, action: #selector(pasteCurrentTapped), for: .touchUpInside)
        let copyButton = makeHeaderButton("复制选中")
        copyButton.addTarget(self, action: #selector(copySelectedTapped), for: .touchUpInside)
        let clearButton = makeHeaderButton("清空历史")
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [pasteButton, copyButton, clearButton])
        header.axis = .horizontal
        header.spacing = 10
        header.distribution = .fillEqually
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "clip")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tableView)

        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.font = .systemFont(ofSize: 15)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            header.heightAnchor.constraint(equalToConstant: 36),
            tableView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            tableView.bottomAnchor.constraint(equalTo: bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 20),
            emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func makeHeaderButton(_ title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        button.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor.systemGray5 : .white
        }
        button.layer.cornerRadius = 8
        return button
    }

    func reload() {
        tableView.reloadData()
        let empty = ClipboardStore.shared.items.isEmpty
        tableView.isHidden = empty
        emptyLabel.isHidden = !empty
        emptyLabel.text = hasFullAccess
            ? "暂无剪贴板历史\n复制内容后打开键盘会自动收进来"
            : "需要开启「完全访问」才能读取剪贴板\n设置 → 通用 → 键盘 → 键盘 → 自然双拼"
    }

    @objc private func pasteCurrentTapped() { onPasteCurrent?() }
    @objc private func copySelectedTapped() { onCopySelected?() }
    @objc private func clearTapped() {
        ClipboardStore.shared.clear()
        reload()
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        ClipboardStore.shared.items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "clip", for: indexPath)
        let item = ClipboardStore.shared.items[indexPath.row]
        var config = cell.defaultContentConfiguration()
        config.text = item.text
        config.textProperties.numberOfLines = 2
        config.textProperties.font = .systemFont(ofSize: 15)
        cell.contentConfiguration = config
        cell.backgroundColor = .clear
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        onPick?(ClipboardStore.shared.items[indexPath.row].text)
    }

    func tableView(_ tableView: UITableView,
                   commit editingStyle: UITableViewCell.EditingStyle,
                   forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            ClipboardStore.shared.remove(at: indexPath.row)
            reload()
        }
    }
}

// MARK: - Calculator panel

final class CalculatorPanelView: UIView {
    var onInsert: ((String) -> Void)?

    private let displayLabel = UILabel()
    private var expression = ""

    override init(frame: CGRect) {
        super.init(frame: frame)

        displayLabel.font = .systemFont(ofSize: 26, weight: .medium)
        displayLabel.textAlignment = .right
        displayLabel.adjustsFontSizeToFitWidth = true
        displayLabel.minimumScaleFactor = 0.5
        displayLabel.text = "0"
        displayLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(displayLabel)

        let rows: [[String]] = [
            ["AC", "(", ")", "÷"],
            ["7", "8", "9", "×"],
            ["4", "5", "6", "-"],
            ["1", "2", "3", "+"],
            ["0", ".", "⌫", "="]
        ]
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 6
        grid.distribution = .fillEqually
        grid.translatesAutoresizingMaskIntoConstraints = false
        for row in rows {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = 6
            rowStack.distribution = .fillEqually
            for title in row {
                let button = makeButton(title)
                button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
                rowStack.addArrangedSubview(button)
            }
            grid.addArrangedSubview(rowStack)
        }
        addSubview(grid)

        let insertResult = makeButton("上屏结果")
        insertResult.addTarget(self, action: #selector(insertResultTapped), for: .touchUpInside)
        let insertExpression = makeButton("上屏算式")
        insertExpression.addTarget(self, action: #selector(insertExpressionTapped), for: .touchUpInside)
        let side = UIStackView(arrangedSubviews: [insertResult, insertExpression])
        side.axis = .vertical
        side.spacing = 6
        side.distribution = .fillEqually
        side.translatesAutoresizingMaskIntoConstraints = false
        addSubview(side)

        NSLayoutConstraint.activate([
            displayLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            displayLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            displayLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            displayLabel.heightAnchor.constraint(equalToConstant: 40),
            grid.topAnchor.constraint(equalTo: displayLabel.bottomAnchor, constant: 6),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            side.topAnchor.constraint(equalTo: grid.topAnchor),
            side.bottomAnchor.constraint(equalTo: grid.bottomAnchor),
            side.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            side.leadingAnchor.constraint(equalTo: grid.trailingAnchor, constant: 6),
            side.widthAnchor.constraint(equalToConstant: 84)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func makeButton(_ title: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 19, weight: .medium)
        button.setTitleColor(.label, for: .normal)
        button.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor.systemGray5 : .white
        }
        button.layer.cornerRadius = 8
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.layer.shadowOpacity = 0.15
        button.layer.shadowRadius = 0
        return button
    }

    private func refreshDisplay() {
        if expression.isEmpty {
            displayLabel.text = "0"
        } else if let value = Calculator.evaluate(expression) {
            displayLabel.text = "\(expression) = \(Calculator.format(value))"
        } else {
            displayLabel.text = expression
        }
    }

    @objc private func keyTapped(_ sender: UIButton) {
        guard let title = sender.currentTitle else { return }
        switch title {
        case "AC":
            expression = ""
        case "⌫":
            if !expression.isEmpty { expression.removeLast() }
        case "=":
            if let value = Calculator.evaluate(expression) {
                expression = Calculator.format(value)
            }
        default:
            expression += title
        }
        refreshDisplay()
    }

    @objc private func insertResultTapped() {
        guard let value = Calculator.evaluate(expression) else { return }
        onInsert?(Calculator.format(value))
    }

    @objc private func insertExpressionTapped() {
        guard !expression.isEmpty else { return }
        if let value = Calculator.evaluate(expression) {
            onInsert?("\(expression)=\(Calculator.format(value))")
        } else {
            onInsert?(expression)
        }
    }
}

enum Calculator {
    static func format(_ value: Double) -> String {
        if value == value.rounded() && abs(value) < 1e15 {
            return String(Int64(value))
        }
        var text = String(format: "%.10f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    static func evaluate(_ expression: String) -> Double? {
        var parser = Parser(expression)
        guard let value = parser.parseExpression(), parser.atEnd else { return nil }
        return value
    }

    private struct Parser {
        private let chars: [Character]
        private var index = 0

        init(_ expression: String) {
            chars = Array(expression.replacingOccurrences(of: "×", with: "*")
                .replacingOccurrences(of: "÷", with: "/"))
        }

        var atEnd: Bool { index >= chars.count }

        private mutating func peek() -> Character? {
            index < chars.count ? chars[index] : nil
        }

        mutating func parseExpression() -> Double? {
            guard var value = parseTerm() else { return nil }
            while let op = peek(), op == "+" || op == "-" {
                index += 1
                guard let rhs = parseTerm() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }

        private mutating func parseTerm() -> Double? {
            guard var value = parseFactor() else { return nil }
            while let op = peek(), op == "*" || op == "/" || op == "%" {
                index += 1
                guard let rhs = parseFactor() else { return nil }
                if op == "*" { value *= rhs }
                else if op == "/" { if rhs == 0 { return nil }; value /= rhs }
                else { value = value.truncatingRemainder(dividingBy: rhs) }
            }
            return value
        }

        private mutating func parseFactor() -> Double? {
            if peek() == "-" {
                index += 1
                guard let value = parseFactor() else { return nil }
                return -value
            }
            if peek() == "(" {
                index += 1
                guard let value = parseExpression(), peek() == ")" else { return nil }
                index += 1
                return value
            }
            var number = ""
            var dotSeen = false
            while let ch = peek(), ch.isNumber || ch == "." {
                if ch == "." {
                    if dotSeen { return nil }
                    dotSeen = true
                }
                number.append(ch)
                index += 1
            }
            guard !number.isEmpty else { return nil }
            return Double(number)
        }
    }
}

// MARK: - Settings panel

final class SettingsPanelView: UIView {
    var onIntensityChanged: ((Double) -> Void)?

    private let slider = UISlider()
    private let valueLabel = UILabel()

    init(intensity: Double, hasFullAccess: Bool) {
        super.init(frame: .zero)

        let title = UILabel()
        title.text = "震动强度"
        title.font = .systemFont(ofSize: 18, weight: .semibold)

        valueLabel.font = .systemFont(ofSize: 16)
        valueLabel.textColor = .secondaryLabel
        valueLabel.textAlignment = .right

        let titleRow = UIStackView(arrangedSubviews: [title, valueLabel])
        titleRow.axis = .horizontal

        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.value = Float(intensity)
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)

        let scaleRow = UIStackView(arrangedSubviews: ["关", "轻", "中", "重"].map { text in
            let label = UILabel()
            label.text = text
            label.font = .systemFont(ofSize: 13)
            label.textColor = .secondaryLabel
            label.textAlignment = .center
            return label
        })
        scaleRow.axis = .horizontal
        scaleRow.distribution = .fillEqually

        let hint = UILabel()
        hint.numberOfLines = 0
        hint.font = .systemFont(ofSize: 14)
        hint.textColor = .secondaryLabel
        hint.text = hasFullAccess
            ? "拖动滑杆即时试震，拉到最左关闭。无键盘音效。"
            : "震动需要开启「完全访问」才生效：设置 → 通用 → 键盘 → 键盘 → 自然双拼。无键盘音效。"

        let stack = UIStackView(arrangedSubviews: [titleRow, slider, scaleRow, hint])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        ])
        updateValueLabel()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateValueLabel() {
        valueLabel.text = slider.value <= 0.01 ? "关闭" : "\(Int(slider.value * 100))%"
    }

    @objc private func sliderChanged() {
        updateValueLabel()
        onIntensityChanged?(Double(slider.value))
    }
}

// MARK: - Symbol panel (layout follows the reference screenshot)

final class SymbolPanelView: UIView {
    var onPick: ((String) -> Void)?
    var onBack: (() -> Void)?
    var onNumbers: (() -> Void)?
    var onDelete: (() -> Void)?

    private struct Category {
        let label: String
        let symbols: [String]
    }

    private var categories: [Category] {
        [
            Category(label: "🕘", symbols: recentSymbols),
            Category(label: "中", symbols: [
                "_", "—", ";", "#", "%", "&", "^", "*", "+", "=",
                "-", "/", ":", "~", "(", ")", "…", "@", "“", "”",
                "。", "，", "、", "？", "！", "."
            ]),
            Category(label: "英", symbols: [
                ",", ".", "?", "!", "'", "\"", ":", ";", "(", ")",
                "[", "]", "{", "}", "<", ">", "/", "\\", "|", "@",
                "#", "$", "%", "^", "&", "*", "-", "_", "+", "=",
                "~", "`"
            ]),
            Category(label: "《》", symbols: [
                "（）", "【】", "《》", "〈〉", "「」", "『』", "〔〕", "〖〗",
                "［］", "｛｝", "()", "[]", "{}", "<>", "\"\"", "''",
                "“”", "‘’", "(", ")", "[", "]", "{", "}", "<", ">"
            ]),
            Category(label: "$¥€", symbols: [
                "¥", "$", "€", "£", "¢", "₹", "₽", "₩", "₺", "₴",
                "₸", "₱", "฿", "₫", "₦", "₲", "₡", "₵", "₭", "₮",
                "₯", "₰", "₠", "₢", "₣", "₤", "₧", "₨", "₪", "¤"
            ]),
            Category(label: "±÷", symbols: [
                "+", "-", "×", "÷", "±", "∓", "=", "≠", "≈", "<",
                ">", "≤", "≥", "∞", "√", "∛", "∑", "∏", "∫", "∂",
                "∆", "∇", "π", "°", "‰", "%", "‱", "∝", "∈", "∉",
                "⊂", "⊃", "∪", "∩", "∧", "∨", "¬", "∀", "∃", "∅",
                "∴", "∵", "⊥", "∥", "∠", "′", "″", "℃", "℉"
            ]),
            Category(label: "①", symbols: [
                "①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "⑩",
                "⑪", "⑫", "⑬", "⑭", "⑮", "⑯", "⑰", "⑱", "⑲", "⑳",
                "⓪", "⑴", "⑵", "⑶", "⑷", "⑸", "⑹", "⑺", "⑻", "⑼",
                "Ⅰ", "Ⅱ", "Ⅲ", "Ⅳ", "Ⅴ", "Ⅵ", "Ⅶ", "Ⅷ", "Ⅸ", "Ⅹ"
            ]),
            Category(label: "ă", symbols: [
                "ā", "á", "ǎ", "à", "ē", "é", "ě", "è", "ī", "í",
                "ǐ", "ì", "ō", "ó", "ǒ", "ò", "ū", "ú", "ǔ", "ù",
                "ǖ", "ǘ", "ǚ", "ǜ", "ü", "ê", "ɑ", "ŋ", "ń", "ň",
                "ǹ", "ḿ", "ế", "ề", "ể", "ễ", "ệ"
            ]),
            Category(label: "あ", symbols: [
                "あ", "い", "う", "え", "お", "か", "き", "く", "け", "こ",
                "さ", "し", "す", "せ", "そ", "た", "ち", "つ", "て", "と",
                "な", "に", "ぬ", "ね", "の", "は", "ひ", "ふ", "へ", "ほ",
                "ま", "み", "む", "め", "も", "や", "ゆ", "よ", "ら", "り",
                "る", "れ", "ろ", "わ", "を", "ん", "ア", "イ", "ウ", "エ",
                "オ", "カ", "キ", "ク", "ケ", "コ", "サ", "シ", "ス", "セ",
                "ソ", "タ", "チ", "ツ", "テ", "ト", "ナ", "ニ", "ヌ", "ネ",
                "ノ", "ハ", "ヒ", "フ", "ヘ", "ホ", "マ", "ミ", "ム", "メ",
                "モ", "ヤ", "ユ", "ヨ", "ラ", "リ", "ル", "レ", "ロ", "ワ",
                "ヲ", "ン"
            ]),
            Category(label: "Ω", symbols: [
                "α", "β", "γ", "δ", "ε", "ζ", "η", "θ", "ι", "κ",
                "λ", "μ", "ν", "ξ", "ο", "π", "ρ", "σ", "τ", "υ",
                "φ", "χ", "ψ", "ω", "Α", "Β", "Γ", "Δ", "Ε", "Ζ",
                "Η", "Θ", "Ι", "Κ", "Λ", "Μ", "Ν", "Ξ", "Ο", "Π",
                "Ρ", "Σ", "Τ", "Υ", "Φ", "Χ", "Ψ", "Ω"
            ]),
            Category(label: "Ä", symbols: [
                "à", "á", "â", "ã", "ä", "å", "æ", "ç", "è", "é",
                "ê", "ë", "ì", "í", "î", "ï", "ñ", "ò", "ó", "ô",
                "õ", "ö", "ø", "œ", "ù", "ú", "û", "ü", "ý", "ÿ",
                "ß", "š", "ž", "À", "Á", "Â", "Ã", "Ä", "Å", "Æ",
                "Ç", "È", "É", "Ê", "Ë", "Ì", "Í", "Î", "Ï", "Ñ",
                "Ò", "Ó", "Ô", "Õ", "Ö", "Ø", "Œ", "Ù", "Ú", "Û",
                "Ü", "Ý", "Ÿ", "Š", "Ž"
            ]),
            Category(label: "ㄅ", symbols: [
                "ㄅ", "ㄆ", "ㄇ", "ㄈ", "ㄉ", "ㄊ", "ㄋ", "ㄌ", "ㄍ", "ㄎ",
                "ㄏ", "ㄐ", "ㄑ", "ㄒ", "ㄓ", "ㄔ", "ㄕ", "ㄖ", "ㄗ", "ㄘ",
                "ㄙ", "ㄚ", "ㄛ", "ㄜ", "ㄝ", "ㄞ", "ㄟ", "ㄠ", "ㄡ", "ㄢ",
                "ㄣ", "ㄤ", "ㄥ", "ㄦ"
            ]),
            Category(label: "★", symbols: [
                "★", "☆", "●", "○", "■", "□", "▲", "△", "◆", "◇",
                "♥", "♡", "♠", "♣", "♦", "♪", "♫", "☀", "☁", "☂",
                "☃", "⚡", "✓", "✔", "✕", "✖", "→", "←", "↑", "↓",
                "↔", "↕", "⇒", "⇔", "※", "§", "¶", "†", "‡", "•",
                "·", "‥", "…", "‾", "¯", "ˉ", "ˇ", "ˋ", "´", "¨"
            ])
        ]
    }

    private var selectedCategory = 1
    private let gridStack = UIStackView()
    private let gridScroll = UIScrollView()
    private var categoryButtons: [UIButton] = []

    private var recentSymbols: [String] {
        get {
            UserDefaults.standard.stringArray(forKey: "recent_symbols")
                ?? ["？", "。", "，", "！", "、", "：", "；", "…", "—", "·"]
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "recent_symbols")
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)

        // Quick strip, as in the screenshot.
        let quickSymbols = ["?", "“", "”", ":", "。", ".", "(", ")"]
        let quickRow = UIStackView()
        quickRow.axis = .horizontal
        quickRow.spacing = 4
        quickRow.distribution = .fillEqually
        for symbol in quickSymbols {
            let button = makeButton(symbol, boxed: false)
            button.addAction(UIAction { [weak self] _ in self?.pick(symbol) },
                             for: .touchUpInside)
            quickRow.addArrangedSubview(button)
        }
        let close = makeButton("×", boxed: false)
        close.addAction(UIAction { [weak self] _ in self?.onBack?() },
                        for: .touchUpInside)
        quickRow.addArrangedSubview(close)
        quickRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(quickRow)

        gridStack.axis = .vertical
        gridStack.spacing = 7
        gridStack.translatesAutoresizingMaskIntoConstraints = false
        gridScroll.addSubview(gridStack)
        gridScroll.translatesAutoresizingMaskIntoConstraints = false
        gridScroll.showsVerticalScrollIndicator = false
        addSubview(gridScroll)

        // Category bar: back, scrollable categories, delete.
        let back = UIButton(type: .system)
        back.setTitle("←", for: .normal)
        back.titleLabel?.font = .systemFont(ofSize: 20, weight: .semibold)
        back.setTitleColor(.white, for: .normal)
        back.backgroundColor = .systemGreen
        back.layer.cornerRadius = 8
        back.addAction(UIAction { [weak self] _ in self?.onBack?() },
                       for: .touchUpInside)
        back.translatesAutoresizingMaskIntoConstraints = false
        addSubview(back)

        let categoryScroll = UIScrollView()
        categoryScroll.showsHorizontalScrollIndicator = false
        categoryScroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(categoryScroll)
        let categoryStack = UIStackView()
        categoryStack.axis = .horizontal
        categoryStack.spacing = 4
        categoryStack.translatesAutoresizingMaskIntoConstraints = false
        categoryScroll.addSubview(categoryStack)
        for (index, category) in categories.enumerated() {
            let button = UIButton(type: .system)
            button.setTitle(category.label, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 17)
            button.setTitleColor(.label, for: .normal)
            button.layer.cornerRadius = 8
            button.tag = index
            button.addTarget(self, action: #selector(categoryTapped(_:)),
                             for: .touchUpInside)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
            categoryButtons.append(button)
            categoryStack.addArrangedSubview(button)
        }

        let delete = UIButton(type: .system)
        delete.setTitle("⌫", for: .normal)
        delete.titleLabel?.font = .systemFont(ofSize: 20)
        delete.setTitleColor(.label, for: .normal)
        delete.addAction(UIAction { [weak self] _ in self?.onDelete?() },
                         for: .touchUpInside)
        delete.translatesAutoresizingMaskIntoConstraints = false
        addSubview(delete)

        NSLayoutConstraint.activate([
            quickRow.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            quickRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            quickRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            quickRow.heightAnchor.constraint(equalToConstant: 36),

            gridScroll.topAnchor.constraint(equalTo: quickRow.bottomAnchor, constant: 6),
            gridScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            gridScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            gridStack.topAnchor.constraint(equalTo: gridScroll.topAnchor),
            gridStack.bottomAnchor.constraint(equalTo: gridScroll.bottomAnchor),
            gridStack.leadingAnchor.constraint(equalTo: gridScroll.leadingAnchor),
            gridStack.trailingAnchor.constraint(equalTo: gridScroll.trailingAnchor),
            gridStack.widthAnchor.constraint(equalTo: gridScroll.widthAnchor),

            back.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            back.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            back.widthAnchor.constraint(equalToConstant: 52),
            back.heightAnchor.constraint(equalToConstant: 42),
            gridScroll.bottomAnchor.constraint(equalTo: back.topAnchor, constant: -6),

            categoryScroll.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 6),
            categoryScroll.trailingAnchor.constraint(equalTo: delete.leadingAnchor, constant: -6),
            categoryScroll.topAnchor.constraint(equalTo: back.topAnchor),
            categoryScroll.bottomAnchor.constraint(equalTo: back.bottomAnchor),
            categoryStack.topAnchor.constraint(equalTo: categoryScroll.topAnchor),
            categoryStack.bottomAnchor.constraint(equalTo: categoryScroll.bottomAnchor),
            categoryStack.leadingAnchor.constraint(equalTo: categoryScroll.leadingAnchor),
            categoryStack.trailingAnchor.constraint(equalTo: categoryScroll.trailingAnchor),
            categoryStack.heightAnchor.constraint(equalTo: categoryScroll.heightAnchor),

            delete.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            delete.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            delete.widthAnchor.constraint(equalToConstant: 52),
            delete.heightAnchor.constraint(equalToConstant: 42)
        ])
        reloadGrid()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func makeButton(_ title: String, boxed: Bool = true) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 20)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.6
        button.setTitleColor(.label, for: .normal)
        if boxed {
            button.backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark ? UIColor.systemGray5 : .white
            }
            button.layer.cornerRadius = 6
            button.layer.shadowColor = UIColor.black.cgColor
            button.layer.shadowOffset = CGSize(width: 0, height: 1)
            button.layer.shadowOpacity = 0.15
            button.layer.shadowRadius = 0
        }
        return button
    }

    private func pick(_ symbol: String) {
        var recent = recentSymbols.filter { $0 != symbol }
        recent.insert(symbol, at: 0)
        recentSymbols = Array(recent.prefix(30))
        onPick?(symbol)
        if selectedCategory == 0 { reloadGrid() }
    }

    @objc private func categoryTapped(_ sender: UIButton) {
        selectedCategory = sender.tag
        reloadGrid()
    }

    private func reloadGrid() {
        for (index, button) in categoryButtons.enumerated() {
            button.backgroundColor = index == selectedCategory
                ? UIColor.systemGreen.withAlphaComponent(0.25) : .clear
        }
        gridStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let symbols = categories[selectedCategory].symbols
        let columns = 10
        var index = 0
        while index < symbols.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 6
            row.distribution = .fillEqually
            row.heightAnchor.constraint(equalToConstant: 48).isActive = true
            // Chinese category last row matches the screenshot:
            // 123 key, common punctuation, wide delete.
            if selectedCategory == 1, index == 20 {
                let numbers = makeButton("123")
                numbers.titleLabel?.font = .systemFont(ofSize: 16)
                numbers.backgroundColor = UIColor { traits in
                    traits.userInterfaceStyle == .dark
                        ? UIColor.systemGray4
                        : UIColor(red: 0.67, green: 0.70, blue: 0.74, alpha: 1)
                }
                numbers.addAction(UIAction { [weak self] _ in self?.onNumbers?() },
                                  for: .touchUpInside)
                row.addArrangedSubview(numbers)
                for symbol in symbols[index...] {
                    let button = makeButton(symbol)
                    button.addAction(UIAction { [weak self] _ in self?.pick(symbol) },
                                     for: .touchUpInside)
                    row.addArrangedSubview(button)
                }
                let delete = makeButton("⌫")
                delete.backgroundColor = UIColor { traits in
                    traits.userInterfaceStyle == .dark
                        ? UIColor.systemGray4
                        : UIColor(red: 0.67, green: 0.70, blue: 0.74, alpha: 1)
                }
                delete.addAction(UIAction { [weak self] _ in self?.onDelete?() },
                                 for: .touchUpInside)
                row.addArrangedSubview(delete)
                gridStack.addArrangedSubview(row)
                break
            }
            for symbol in symbols[index..<min(index + columns, symbols.count)] {
                let button = makeButton(symbol)
                button.addAction(UIAction { [weak self] _ in self?.pick(symbol) },
                                 for: .touchUpInside)
                row.addArrangedSubview(button)
            }
            // Pad short rows so key widths stay uniform.
            while row.arrangedSubviews.count < columns {
                row.addArrangedSubview(UIView())
            }
            gridStack.addArrangedSubview(row)
            index += columns
        }
        gridScroll.setContentOffset(.zero, animated: false)
    }
}

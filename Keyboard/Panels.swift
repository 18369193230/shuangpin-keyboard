import UIKit

// MARK: - Emoji panel

final class EmojiPanelView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var onPick: ((String) -> Void)?
    var onBack: (() -> Void)?
    var onDelete: (() -> Void)?

    private let categories: [(icon: String, title: String, emojis: [String])] = [
        ("clock", "最近使用", []),
        ("face.smiling", "表情符号与人物", Array("😀😁😂🤣😊😍😘😎🤔😴😭😱🥺😤😡🙂🙃😉😌😋😛😜🤪😝🤑🤗🤭🫢🫣🤫🤔🫡🤐🤨😐😑😶🫥😏😒🙄😬🤥🫨🙂‍↔️🙂‍↕️😌😔😪🤤😴😷🤒🤕🤢🤮🤧🥵🥶🥴😵🤯🤠🥳🥸😎🤓🧐😕🫤😟🙁☹️😮😯😲😳🥺🥹😦😧😨😰😥😢😭😱😖😣😞😓😩😫🥱😤😡😠🤬😈👿💀☠️💩🤡👹👺👻👽👾🤖😺😸😹😻😼😽🙀😿😾🙈🙉🙊").map { String($0) }),
        ("pawprint", "动物与自然", Array("🐶🐱🐭🐹🐰🦊🐻🐼🐨🐯🦁🐮🐷🐸🐵🙈🙉🙊🐒🐔🐧🐦🐤🦆🦅🦉🦇🐺🐗🐴🦄🐝🪱🐛🦋🐌🐞🐜🦟🦗🕷️🦂🐢🐍🦎🦖🦕🐙🦑🦐🦞🦀🐡🐠🐟🐬🐳🐋🦈🐊🐅🐆🦓🦍🦧🐘🦛🦏🐪🐫🦒🦘🦬🐃🐂🐄🐎🐖🐏🐑🦙🐐🦌🐕🐩🦮🐕‍🦺🐈🐈‍⬛🪶🐓🦃🦤🦚🦜🦢🦩🕊️🐇🦝🦨🦡🦦🦥🐁🐀🐿️🦔🌵🎄🌲🌳🌴🪵🌱🌿☘️🍀🎍🪴🎋🍃🍂🍁🍄🐚🪨🌾💐🌷🌹🥀🌺🌸🌼🌻").map { String($0) }),
        ("fork.knife", "食物与饮料", Array("🍏🍎🍐🍊🍋🍌🍉🍇🍓🫐🍈🍒🍑🥭🍍🥥🥝🍅🍆🥑🥦🥬🥒🌶️🫑🌽🥕🫒🧄🧅🥔🍠🥐🥯🍞🥖🥨🧀🥚🍳🧈🥞🧇🥓🥩🍗🍖🦴🌭🍔🍟🍕🫓🥪🥙🧆🌮🌯🫔🥗🥘🫕🥫🍝🍜🍲🍛🍣🍱🥟🦪🍤🍙🍚🍘🍥🥠🥮🍢🍡🍧🍨🍦🥧🧁🍰🎂🍮🍭🍬🍫🍿🍩🍪🌰🥜🍯🥛🍼🫖☕🍵🧃🥤🧋🍶🍺🍻🥂🍷🥃🍸🍹🧉🍾🧊🥄🍴🍽️🥣🥡🥢🧂").map { String($0) }),
        ("soccerball", "活动", Array("⚽🏀🏈⚾🥎🎾🏐🏉🥏🎱🪀🏓🏸🏒🏑🥍🏏🪃🥅⛳🪁🏹🎣🤿🥊🥋🎽🛹🛼🛷⛸️🥌🎿⛷️🏂🪂🏋️🤼🤸⛹️🤺🤾🏌️🏇🧘🏄🏊🚣🧗🚵🚴🏆🥇🥈🥉🏅🎖️🏵️🎗️🎫🎟️🎪🤹🎭🩰🎨🎬🎤🎧🎼🎹🥁🪘🎷🎺🪗🎸🪕🎻🎲♟️🎯🎳🎮🎰🧩").map { String($0) }),
        ("car", "旅行与地点", Array("🚗🚕🚙🚌🚎🏎️🚓🚑🚒🚐🛻🚚🚛🚜🦽🦼🛴🚲🛵🏍️🛺🚨🚔🚍🚘🚖🚡🚠🚟🚃🚋🚞🚝🚄🚅🚈🚂🚆🚇🚊🚉✈️🛫🛬🛩️💺🛰️🚀🛸🚁🛶⛵🚤🛥️🛳️⛴️🚢⚓🪝⛽🚧🚦🚥🗺️🗿🗽🗼🏰🏯🏟️🎡🎢🎠⛲⛱️🏖️🏝️🏜️🌋⛰️🏔️🗻🏕️⛺🏠🏡🏘️🏚️🏗️🏭🏢🏬🏣🏤🏥🏦🏨🏪🏫🏩💒🏛️⛪🕌🕍🛕🕋⛩️").map { String($0) }),
        ("lightbulb", "物品", Array("⌚📱📲💻⌨️🖥️🖨️🖱️🖲️🕹️🗜️💽💾💿📀📼📷📸📹🎥📽️🎞️📞☎️📟📠📺📻🎙️🎚️🎛️🧭⏱️⏲️⏰🕰️⌛⏳📡🔋🪫🔌💡🔦🕯️🪔🧯🛢️💸💵💴💶💷🪙💰💳💎⚖️🪜🧰🔧🔨⚒️🛠️⛏️🪚🔩⚙️🪤🧱⛓️🧲🔫💣🧨🪓🔪🗡️⚔️🛡️🚬⚰️🪦⚱️🏺🔮📿🧿💈⚗️🔭🔬🕳️🩹🩺💊💉🩸🧬🦠🧫🧪🌡️🧹🪠🧺🧻🚽🚰🚿🛁🛀🧼🪥🪒🧽🧴🛎️🔑🗝️🚪🪑🛋️🛏️🛌🧸🪆🖼️🪞🪟🛍️🛒🎁🎈🎏🎀🪄🪅🎊🎉🎎🏮🎐🧧✉️📩📨📧💌📥📤📦🏷️🪧📪📫📬📭📮📯📜📃📄📑🧾📊📈📉🗒️🗓️📆📅🗑️📇🗃️🗳️🗄️📋📁📂🗂️🗞️📰📓📔📒📕📗📘📙📚📖🔖🧷🔗📎🖇️📐📏🧮📌📍✂️🖊️🖋️✒️🖌️🖍️📝✏️🔍🔎🔏🔐🔒🔓").map { String($0) }),
        ("flag", "旗帜", Array("🏁🚩🎌🏴🏳️🏳️‍🌈🏳️‍⚧️🏴‍☠️🇨🇳🇭🇰🇲🇴🇹🇼🇯🇵🇰🇷🇺🇸🇬🇧🇫🇷🇩🇪🇮🇹🇪🇸🇵🇹🇷🇺🇨🇦🇦🇺🇳🇿🇮🇳🇧🇷🇲🇽🇦🇷🇨🇱🇵🇪🇨🇴🇻🇪🇿🇦🇪🇬🇳🇬🇰🇪🇲🇦🇹🇷🇸🇦🇦🇪🇮🇱🇮🇷🇮🇶🇵🇰🇧🇩🇹🇭🇻🇳🇮🇩🇲🇾🇸🇬🇵🇭🇲🇲🇰🇭🇱🇦🇳🇵🇱🇰🇦🇫🇰🇿🇺🇿🇲🇳🇨🇭🇦🇹🇧🇪🇳🇱🇱🇺🇮🇪🇩🇰🇳🇴🇸🇪🇫🇮🇮🇸🇵🇱🇨🇿🇸🇰🇭🇺🇷🇴🇧🇬🇬🇷🇭🇷🇷🇸🇺🇦🇧🇾🇱🇹🇱🇻🇪🇪").map { String($0) })
    ]

    private var selectedCategory = 1
    private var recents: [String] {
        get { UserDefaults.standard.stringArray(forKey: "recent_emojis") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "recent_emojis") }
    }
    private var currentEmojis: [String] {
        selectedCategory == 0 ? recents : categories[selectedCategory].emojis
    }

    private let titleLabel = UILabel()
    private var collectionView: UICollectionView!
    private var categoryButtons: [UIButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        PerfLog.livePanelViews += 1

        titleLabel.font = .systemFont(ofSize: 15)
        titleLabel.textColor = .secondaryLabel
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 2
        layout.minimumLineSpacing = 2
        layout.sectionInset = UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "emoji")
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(collectionView)

        // Bottom category bar, WeChat style: green back, categories, delete.
        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "arrow.left"), for: .normal)
        back.tintColor = .white
        back.backgroundColor = .systemGreen
        back.layer.cornerRadius = 10
        back.addAction(UIAction { [weak self] _ in self?.onBack?() },
                       for: .touchUpInside)
        back.widthAnchor.constraint(equalToConstant: 52).isActive = true

        let delete = UIButton(type: .system)
        delete.setImage(UIImage(systemName: "delete.left"), for: .normal)
        delete.tintColor = .secondaryLabel
        delete.addAction(UIAction { [weak self] _ in self?.onDelete?() },
                         for: .touchUpInside)
        delete.widthAnchor.constraint(equalToConstant: 52).isActive = true

        var barViews: [UIView] = [back]
        for (index, category) in categories.enumerated() {
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: category.icon), for: .normal)
            button.tag = index
            button.addAction(UIAction { [weak self] _ in
                self?.selectCategory(index)
            }, for: .touchUpInside)
            categoryButtons.append(button)
            barViews.append(button)
        }
        barViews.append(delete)
        let bar = UIStackView(arrangedSubviews: barViews)
        bar.axis = .horizontal
        bar.distribution = .fillEqually
        bar.spacing = 4
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.heightAnchor.constraint(equalToConstant: 22),
            collectionView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            collectionView.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -4),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            bar.heightAnchor.constraint(equalToConstant: 28)
        ])
        selectCategory(1)
    }

    deinit { PerfLog.livePanelViews -= 1 }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func selectCategory(_ index: Int) {
        selectedCategory = index
        titleLabel.text = categories[index].title
        for (i, button) in categoryButtons.enumerated() {
            button.tintColor = i == index ? .label : .tertiaryLabel
            button.backgroundColor = i == index
                ? UIColor(white: 1, alpha: 0.12) : .clear
            button.layer.cornerRadius = 17
        }
        collectionView.reloadData()
        collectionView.setContentOffset(.zero, animated: false)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        currentEmojis.count
    }

    func collectionView(_ collectionView: UICollectionView,
                        layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let width = (collectionView.bounds.width - 16 - 16) / 9
        return CGSize(width: width, height: width)
    }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emoji", for: indexPath)
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        let label = UILabel(frame: cell.contentView.bounds)
        label.text = currentEmojis[indexPath.item]
        label.font = .systemFont(ofSize: 30)
        label.textAlignment = .center
        cell.contentView.addSubview(label)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let emoji = currentEmojis[indexPath.item]
        var list = recents.filter { $0 != emoji }
        list.insert(emoji, at: 0)
        recents = Array(list.prefix(36))
        onPick?(emoji)
    }
}


/// One reusable chip in the word picker. Highlight is a
/// background swap only; reuse resets it so a recycled cell
/// never shows a stale selection.
private final class WordPickerCell: UICollectionViewCell {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 17)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        contentView.layer.cornerRadius = 6
        contentView.clipsToBounds = true
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        label.text = nil
        setHighlighted(false)
    }

    func configure(text: String, highlighted: Bool) {
        label.text = text
        setHighlighted(highlighted)
    }

    func setHighlighted(_ highlighted: Bool) {
        contentView.backgroundColor = highlighted
            ? UIColor.systemGreen.withAlphaComponent(0.35)
            : .clear
    }
}

// MARK: - Clipboard panel

final class ClipboardPanelView: UIView, UITableViewDataSource, UITableViewDelegate,
    UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var onPick: ((String) -> Void)?
    var onPickWord: ((String) -> Void)?
    var onBack: (() -> Void)?

    private let tableView = UITableView()
    private let emptyLabel = UILabel()
    private let segmented = UISegmentedControl(items: ["剪贴板", "常用语"])
    var hasFullAccess = false
    private var phrases: [String] {
        get { UserDefaults.standard.stringArray(forKey: "common_phrases") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "common_phrases") }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        PerfLog.livePanelViews += 1

        let backButton = UIButton(type: .system)
        backButton.setImage(UIImage(systemName: "chevron.up"), for: .normal)
        backButton.tintColor = .label
        backButton.backgroundColor = .systemGray5
        backButton.layer.cornerRadius = 19
        backButton.addAction(UIAction { [weak self] _ in self?.onBack?() },
                             for: .touchUpInside)

        segmented.selectedSegmentIndex = 0
        segmented.addTarget(self, action: #selector(segmentChanged),
                            for: .valueChanged)

        let moreButton = UIButton(type: .system)
        moreButton.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        moreButton.tintColor = .label
        moreButton.backgroundColor = .systemGray5
        moreButton.layer.cornerRadius = 19
        moreButton.menu = UIMenu(children: [
            UIAction(title: "清空剪贴板", image: UIImage(systemName: "trash"),
                     attributes: .destructive) { [weak self] _ in
                ClipboardStore.shared.clear()
                self?.reload()
            }
        ])
        moreButton.showsMenuAsPrimaryAction = true

        let headerSpacer1 = UIView()
        let headerSpacer2 = UIView()
        let header = UIStackView(arrangedSubviews: [
            backButton, headerSpacer1, segmented, headerSpacer2, moreButton])
        header.axis = .horizontal
        header.spacing = 12
        header.alignment = .center
        backButton.widthAnchor.constraint(equalToConstant: 38).isActive = true
        backButton.heightAnchor.constraint(equalToConstant: 38).isActive = true
        moreButton.widthAnchor.constraint(equalToConstant: 38).isActive = true
        moreButton.heightAnchor.constraint(equalToConstant: 38).isActive = true
        segmented.widthAnchor.constraint(equalToConstant: 230).isActive = true
        header.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)

        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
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
            header.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            header.heightAnchor.constraint(equalToConstant: 42),
            tableView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            tableView.bottomAnchor.constraint(equalTo: bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: trailingAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 16),
            emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            emptyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        ])
    }

    deinit { PerfLog.livePanelViews -= 1 }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func segmentChanged() { reload() }
    private var showingPhrases: Bool { segmented.selectedSegmentIndex == 1 }
    private var earlierExpanded = false

    // nil until the first reload runs, so a panel that opens on an
    // empty list still gets its empty-state label configured.
    private var lastSignature: String?
    func reload() {
        // The 1.5s capture timer calls this constantly; reloading
        // unconditionally recreated cells and snapped swiped cards
        // shut. Only reload when content actually changed.
        // The history carries a modification counter, so the 1.5s
        // timer no longer concatenates every item's text to find out
        // whether anything changed.
        // The signature always carries its segment (and, for the
        // clipboard, the full-access flag the empty text depends
        // on), so switching between two empty lists — or granting
        // full access — still refreshes the empty-state label.
        let signature: String
        if showingPhrases {
            let list = phrases
            signature = "p\(list.count)-\(list.first?.hashValue ?? 0)"
                + "-\(list.last?.hashValue ?? 0)"
        } else if ClipboardStore.shared.items.isEmpty {
            signature = hasFullAccess ? "c-empty" : "c-noaccess"
        } else {
            signature = "c\(ClipboardStore.shared.revision)"
        }
        guard signature != lastSignature else { return }
        lastSignature = signature
        tableView.reloadData()
        let empty = showingPhrases ? phrases.isEmpty
            : ClipboardStore.shared.items.isEmpty
        tableView.isHidden = empty
        emptyLabel.isHidden = !empty
        emptyLabel.text = showingPhrases
            ? "暂无常用语\n在剪贴板条目右侧菜单里可存为常用语"
            : (hasFullAccess
                ? "暂无剪贴板历史\n复制内容后打开键盘会自动收进来"
                : "需要开启「完全访问」才能读取剪贴板\n设置 → 通用 → 键盘 → 键盘 → 自然双拼")
    }

    // Sections by day, WeChat style.
    //
    // The today/yesterday/earlier split walks the whole history and
    // asks Calendar about every item, and the table's data source reads
    // sections several times per cell. Compute the split once per
    // (history revision, calendar day) and reuse it; the "N days ago"
    // title is still evaluated on every read, as before.
    // Index arrays into ClipboardStore.items, not copies of
    // the items themselves: the strings are shared either
    // way, but 5000 structs + three array buffers per panel
    // open is pointless churn in a memory-capped extension.
    private var groupsCache: (today: [Int],
                              yesterday: [Int],
                              earlier: [Int]) = ([], [], [])
    private var groupsCacheRevision = -1
    private var groupsCacheDayStart = Date.distantFuture
    private var groupsCacheDayEnd = Date.distantPast

    private var sectionGroups: (today: [Int],
                                yesterday: [Int],
                                earlier: [Int]) {
        let now = Date()
        let revision = ClipboardStore.shared.revision
        if revision == groupsCacheRevision,
           now >= groupsCacheDayStart, now < groupsCacheDayEnd {
            return groupsCache
        }
        let calendar = Calendar.current
        var today: [Int] = []
        var yesterday: [Int] = []
        var earlier: [Int] = []
        for (index, item) in ClipboardStore.shared.items.enumerated() {
            if calendar.isDateInToday(item.date) { today.append(index) }
            else if calendar.isDateInYesterday(item.date) {
                yesterday.append(index)
            } else { earlier.append(index) }
        }
        groupsCache = (today, yesterday, earlier)
        groupsCacheRevision = revision
        if let day = calendar.dateInterval(of: .day, for: now) {
            groupsCacheDayStart = day.start
            groupsCacheDayEnd = day.end
        } else {
            // No usable day window: never reuse.
            groupsCacheDayStart = .distantFuture
            groupsCacheDayEnd = .distantPast
        }
        return groupsCache
    }

    private var sections: [(title: String, indices: [Int])] {
        let calendar = Calendar.current
        let groups = sectionGroups
        var result: [(String, [Int])] = []
        if !groups.today.isEmpty { result.append(("今天", groups.today)) }
        if !groups.yesterday.isEmpty {
            result.append(("昨天", groups.yesterday))
        }
        if !groups.earlier.isEmpty {
            let firstEarlier = ClipboardStore.shared
                .items[groups.earlier[0]]
            let days = max(1, calendar.dateComponents(
                [.day], from: firstEarlier.date, to: Date()).day ?? 1)
            result.append(("以下为 \(days) 天前的内容", groups.earlier))
        }
        return result
    }

    private func itemText(section: Int, row: Int) -> String {
        let index = sections[section].indices[row]
        return ClipboardStore.shared.items[index].text
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        showingPhrases ? 1 : sections.count
    }

    func tableView(_ tableView: UITableView,
                   numberOfRowsInSection section: Int) -> Int {
        if showingPhrases { return phrases.count }
        // Older-than-yesterday items stay folded into a stack until tapped.
        if section == sections.count - 1,
           sections[section].title.hasPrefix("以下为"),
           !earlierExpanded {
            return 1
        }
        return sections[section].indices.count
    }

    private func isFoldedStack(_ indexPath: IndexPath) -> Bool {
        !showingPhrases && !earlierExpanded
            && indexPath.section == sections.count - 1
            && sections[indexPath.section].title.hasPrefix("以下为")
            && sections[indexPath.section].indices.count > 1
    }

    func tableView(_ tableView: UITableView,
                   viewForHeaderInSection section: Int) -> UIView? {
        guard !showingPhrases else { return nil }
        if sections[section].title == "今天" { return nil }
        let container = UIView()
        let label = UILabel()
        label.text = sections[section].title
        label.font = .systemFont(ofSize: 12)
        label.textColor = .tertiaryLabel
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        for side in [0, 1] {
            let line = UIView()
            line.backgroundColor = UIColor.separator
            line.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(line)
            NSLayoutConstraint.activate([
                line.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                line.heightAnchor.constraint(equalToConstant: 0.5),
                side == 0
                    ? line.leadingAnchor.constraint(
                        equalTo: container.leadingAnchor, constant: 40)
                    : line.trailingAnchor.constraint(
                        equalTo: container.trailingAnchor, constant: -40),
                side == 0
                    ? line.trailingAnchor.constraint(
                        equalTo: label.leadingAnchor, constant: -10)
                    : line.leadingAnchor.constraint(
                        equalTo: label.trailingAnchor, constant: 10)
            ])
        }
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        return container
    }

    func tableView(_ tableView: UITableView,
                   heightForHeaderInSection section: Int) -> CGFloat {
        if showingPhrases { return 0 }
        return sections[section].title == "今天" ? 6 : 30
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        50
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "clip", for: indexPath)
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        cell.backgroundColor = .clear
        cell.selectionStyle = .none

        let text = showingPhrases ? phrases[indexPath.row]
            : itemText(section: indexPath.section,
                       row: indexPath.row)

        if isFoldedStack(indexPath) {
            for offset in [10, 5] as [CGFloat] {
                let peek = UIView()
                peek.backgroundColor = UIColor { $0.userInterfaceStyle == .dark
                    ? UIColor(white: 1, alpha: 0.10)
                    : UIColor(white: 1, alpha: 0.45) }
                peek.layer.cornerRadius = 14
                peek.translatesAutoresizingMaskIntoConstraints = false
                cell.contentView.addSubview(peek)
                NSLayoutConstraint.activate([
                    peek.topAnchor.constraint(
                        equalTo: cell.contentView.topAnchor, constant: 4 + offset),
                    peek.bottomAnchor.constraint(
                        equalTo: cell.contentView.bottomAnchor, constant: -4 + offset),
                    peek.leadingAnchor.constraint(
                        equalTo: cell.contentView.leadingAnchor, constant: 12 + offset),
                    peek.trailingAnchor.constraint(
                        equalTo: cell.contentView.trailingAnchor, constant: -12 - offset)
                ])
            }
        }
        // Action buttons behind the card; tapping ⋮ slides the card
        // left to reveal them, same look as swiping left.
        if !showingPhrases, !isFoldedStack(indexPath) {
            let actions = UIStackView()
            actions.axis = .horizontal
            actions.spacing = 8
            actions.translatesAutoresizingMaskIntoConstraints = false
            let closeCard: () -> Void = { [weak cell] in
                guard let card = cell?.contentView.subviews
                    .first(where: { $0.tag == 99 }) else { return }
                card.tag = 98
                UIView.animate(withDuration: 0.25) { card.transform = .identity }
            }
            let specs: [(String, UIColor, () -> Void)] = [
                ("+ 常用语", .systemGray4, { [weak self] in
                    closeCard()
                    guard let self, !self.phrases.contains(text) else { return }
                    self.phrases = [text] + self.phrases
                    self.reload()
                }),
                ("选词", .systemGray4, { [weak self] in
                    closeCard()
                    self?.showWordPicker(text)
                }),
                ("删除", .systemRed, { [weak self] in
                    if let index = ClipboardStore.shared.items
                        .firstIndex(where: { $0.text == text }) {
                        ClipboardStore.shared.remove(at: index)
                    }
                    self?.reload()
                })
            ]
            for (title, color, handler) in specs {
                let button = UIButton(type: .system)
                button.setTitle(title, for: .normal)
                button.setTitleColor(title == "删除" ? .white : .label,
                                     for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 15)
                button.backgroundColor = color
                button.layer.cornerRadius = 14
                button.widthAnchor.constraint(equalToConstant: 68).isActive = true
                button.addAction(UIAction { _ in handler() },
                                 for: .touchUpInside)
                actions.addArrangedSubview(button)
            }
            cell.contentView.addSubview(actions)
            NSLayoutConstraint.activate([
                actions.topAnchor.constraint(
                    equalTo: cell.contentView.topAnchor, constant: 6),
                actions.bottomAnchor.constraint(
                    equalTo: cell.contentView.bottomAnchor, constant: -6),
                actions.trailingAnchor.constraint(
                    equalTo: cell.contentView.trailingAnchor, constant: -16)
            ])
        }
        let card = UIView()
        card.tag = 98
        card.backgroundColor = UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(white: 0.22, alpha: 1)
            : UIColor(white: 0.92, alpha: 1) }
        card.layer.cornerRadius = 16
        card.layer.borderWidth = 0.5
        card.layer.borderColor = UIColor(white: 1, alpha: 0.18).cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(card)
        if !showingPhrases {
            let pan = UIPanGestureRecognizer(
                target: self, action: #selector(cardPanned(_:)))
            pan.delegate = self
            pan.cancelsTouchesInView = true
            card.addGestureRecognizer(pan)
        }

        let label = UILabel()
        // Preview only: handing UILabel a multi-KB log makes
        // CoreText lay out the whole string for a one-line
        // truncated label, per visible cell. The full text
        // is untouched in the store and onPick inserts it.
        label.text = String(text.prefix(120))
            .replacingOccurrences(of: "\n", with: " ")
        label.font = .systemFont(ofSize: 16)
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(label)

        let more = UIButton(type: .system)
        more.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        more.tintColor = .secondaryLabel
        more.transform = CGAffineTransform(rotationAngle: .pi / 2)
        more.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(more)
        if showingPhrases {
            more.menu = UIMenu(children: [
                UIAction(title: "删除", image: UIImage(systemName: "trash"),
                         attributes: .destructive) { [weak self] _ in
                    guard let self else { return }
                    var list = self.phrases
                    list.removeAll { $0 == text }
                    self.phrases = list
                    self.reload()
                }
            ])
        } else {
            more.addAction(UIAction { [weak card] _ in
                guard let card else { return }
                let revealed = card.transform.tx != 0
                card.tag = revealed ? 98 : 99
                UIView.animate(withDuration: 0.25) {
                    card.transform = revealed
                        ? .identity
                        : CGAffineTransform(translationX: -228, y: 0)
                }
            }, for: .touchUpInside)
        }
        more.showsMenuAsPrimaryAction = showingPhrases

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 4),
            card.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -4),
            card.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 12),
            card.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            label.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: more.leadingAnchor, constant: -4),
            // Hit area fills the card's full height and right
            // edge; the ⋮ glyph stays visually centered in it.
            more.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            more.topAnchor.constraint(equalTo: card.topAnchor),
            more.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            more.widthAnchor.constraint(equalToConstant: 44)
        ])
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if isFoldedStack(indexPath) {
            earlierExpanded = true
            tableView.reloadData()
            return
        }
        if let card = tableView.cellForRow(at: indexPath)?
            .contentView.viewWithTag(99), card.transform.tx != 0 {
            card.tag = 98
            UIView.animate(withDuration: 0.25) { card.transform = .identity }
            return
        }
        let text = showingPhrases ? phrases[indexPath.row]
            : itemText(section: indexPath.section,
                       row: indexPath.row)
        onPick?(text)
    }
    // Swipe-left on a card: +常用语 / 选词 / 删除, WeChat style.
    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath)
        -> UISwipeActionsConfiguration? {
        return nil // custom card pan handles swipe-left
    }

    // 滑动选词: tokens as chips; drag across them, release to insert.
    //
    // Chips live in a UICollectionView with cell reuse: the
    // old build created one UILabel per token up front, so a
    // several-thousand-character entry materialized thousands
    // of labels (each with its own backing store) and could
    // jetsam the extension on open. Reuse keeps only the
    // visible chips alive; the token list itself (and the
    // measured widths) is all that scales with text length,
    // and no token-count limit is imposed.
    private func showWordPicker(_ text: String) {
        let tokens = Self.tokenize(text)
        guard !tokens.isEmpty else { return }
        let overlay = UIView()
        overlay.backgroundColor = UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(white: 0.08, alpha: 1) : UIColor(white: 0.96, alpha: 1) }
        overlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(overlay)

        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "chevron.up"), for: .normal)
        back.tintColor = .label
        back.backgroundColor = .systemGray5
        back.layer.cornerRadius = 19
        back.translatesAutoresizingMaskIntoConstraints = false
        // Weak capture: a strong one cycles
        // overlay -> back button -> action -> overlay and
        // leaks the whole picker on every open.
        back.addAction(UIAction { [weak self, weak overlay] _ in
            overlay?.removeFromSuperview()
            self?.clearWordPicker()
        }, for: .touchUpInside)
        overlay.addSubview(back)

        let title = UILabel()
        title.text = "滑动选词"
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(title)

        let card = UIView()
        card.backgroundColor = UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.10) : UIColor(white: 1, alpha: 0.7) }
        card.layer.cornerRadius = 16
        card.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(card)

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 6
        layout.sectionInset = UIEdgeInsets(
            top: 10, left: 10, bottom: 10, right: 10)
        let collection = UICollectionView(
            frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = .clear
        collection.dataSource = self
        collection.delegate = self
        collection.register(WordPickerCell.self,
                            forCellWithReuseIdentifier: "wordChip")
        collection.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(collection)

        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: topAnchor),
            overlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            back.topAnchor.constraint(equalTo: overlay.topAnchor, constant: 6),
            back.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 14),
            back.widthAnchor.constraint(equalToConstant: 38),
            back.heightAnchor.constraint(equalToConstant: 38),
            title.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            card.topAnchor.constraint(equalTo: back.bottomAnchor, constant: 12),
            card.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 12),
            card.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -12),
            card.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -12),
            collection.topAnchor.constraint(equalTo: card.topAnchor),
            collection.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: card.trailingAnchor)
        ])

        // Measured once per open; a width per token is 8
        // bytes, versus a label + backing store per token.
        let font = UIFont.systemFont(ofSize: 17)
        pickerTokens = tokens
        pickerWidths = tokens.map {
            ceil(($0 as NSString).size(
                withAttributes: [.font: font]).width) + 10
        }
        pickerOverlay = overlay
        pickerCollection = collection
        pickerStart = nil
        pickerEnd = nil
        collection.reloadData()
        let pan = UIPanGestureRecognizer(
            target: self, action: #selector(wordPickerPan(_:)))
        // No delegate: the card-pan delegate below gates
        // pans to horizontal-only, which would break
        // selection drags that start vertically. The old
        // overlay pan had no delegate either; it competes
        // with the collection's scroll pan the same way it
        // competed with the old scroll view's.
        overlay.addGestureRecognizer(pan)
    }

    private func clearWordPicker() {
        pickerOverlay = nil
        pickerCollection = nil
        pickerTokens = []
        pickerWidths = []
        pickerStart = nil
        pickerEnd = nil
    }

    private var pickerOverlay: UIView?
    private weak var pickerCollection: UICollectionView?
    private var pickerTokens: [String] = []
    private var pickerWidths: [CGFloat] = []
    private var pickerStart: Int?
    private var pickerEnd: Int?

    private var pickerRange: ClosedRange<Int>? {
        guard let s = pickerStart, let e = pickerEnd else {
            return nil
        }
        return min(s, e)...max(s, e)
    }

    func collectionView(_ collectionView: UICollectionView,
                        numberOfItemsInSection section: Int) -> Int {
        pickerTokens.count
    }

    func collectionView(_ collectionView: UICollectionView,
                        layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let maxWidth = collectionView.bounds.width - 20
        let width = indexPath.item < pickerWidths.count
            ? pickerWidths[indexPath.item] : 44
        return CGSize(width: min(width, max(44, maxWidth)),
                      height: 34)
    }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath)
        -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: "wordChip",
            for: indexPath) as! WordPickerCell
        cell.configure(
            text: pickerTokens[indexPath.item],
            highlighted: pickerRange?.contains(indexPath.item)
                ?? false)
        return cell
    }

    private func refreshPickerHighlight() {
        guard let collection = pickerCollection else { return }
        for cell in collection.visibleCells {
            guard let indexPath = collection.indexPath(for: cell),
                  let chip = cell as? WordPickerCell else {
                continue
            }
            chip.setHighlighted(
                pickerRange?.contains(indexPath.item) ?? false)
        }
    }

    @objc private func wordPickerPan(_ pan: UIPanGestureRecognizer) {
        guard let collection = pickerCollection else { return }
        let point = pan.location(in: collection)
        func indexAt() -> Int? {
            // Nearest chip within a small tolerance, as the
            // old frame hit-test inset chips by (-2, -3).
            if let indexPath = collection.indexPathForItem(at: point) {
                return indexPath.item
            }
            var best: (item: Int, distance: CGFloat)?
            for cell in collection.visibleCells {
                let frame = cell.frame.insetBy(dx: -2, dy: -3)
                guard frame.contains(point),
                      let indexPath = collection.indexPath(for: cell)
                else { continue }
                let dx = point.x - frame.midX
                let dy = point.y - frame.midY
                let distance = dx * dx + dy * dy
                if best == nil || distance < best!.distance {
                    best = (indexPath.item, distance)
                }
            }
            return best?.item
        }
        switch pan.state {
        case .began:
            pickerStart = indexAt()
            pickerEnd = pickerStart
            refreshPickerHighlight()
        case .changed:
            if let i = indexAt() { pickerEnd = i }
            refreshPickerHighlight()
        case .ended, .cancelled:
            if let range = pickerRange {
                let picked = pickerTokens[range].joined()
                onPickWord?(picked)
            }
        default:
            break
        }
    }

    private static func tokenize(_ text: String) -> [String] {
        // Word-boundary tokens that reassemble into the original text.
        let ns = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, text as CFString, CFRange(location: 0, length: ns.length),
            kCFStringTokenizerUnitWordBoundary, nil)
        var tokens: [String] = []
        var last = 0
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if range.location > last {
                tokens.append(ns.substring(
                    with: NSRange(location: last,
                                  length: range.location - last)))
            }
            tokens.append(ns.substring(
                with: NSRange(location: range.location, length: range.length)))
            last = range.location + range.length
        }
        if last < ns.length {
            tokens.append(ns.substring(from: last))
        }
        return tokens.filter { !$0.isEmpty }
    }
}


// MARK: - Calculator (candidate-bar expressions)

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
//
// Only keyboard height and haptics remain here; every other
// setting moved to the host app (shared via App Group).

final class SettingsPanelView: UIView {
    var onIntensityChanged: ((Double) -> Void)?
    var onIntensityCommitted: ((Double) -> Void)?
    var onCopyPerfLog: (() -> Void)?
    var onHeightChanged: ((Double) -> Void)?

    private let slider = UISlider()
    private let valueLabel = UILabel()

    init(intensity: Double, hasFullAccess: Bool) {
        super.init(frame: .zero)
        PerfLog.livePanelViews += 1

        let heightTitle = UILabel()
        heightTitle.text = "键盘高度"
        heightTitle.font = .systemFont(ofSize: 16, weight: .medium)
        let heightSlider = UISlider()
        heightSlider.minimumValue = 260
        heightSlider.maximumValue = 360
        let savedHeight = Settings.keyboardHeight
        heightSlider.value = Float(savedHeight > 0 ? savedHeight : 302)
        heightSlider.addAction(UIAction { [weak self] action in
            guard let slider = action.sender as? UISlider else { return }
            self?.onHeightChanged?(Double(slider.value))
        }, for: .valueChanged)
        heightSlider.addAction(UIAction { action in
            guard let slider = action.sender as? UISlider else { return }
            Settings.keyboardHeight = Double(slider.value)
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel])

        let title = UILabel()
        title.text = "震动强度"
        title.font = .systemFont(ofSize: 16, weight: .medium)
        valueLabel.font = .systemFont(ofSize: 15)
        valueLabel.textColor = .secondaryLabel
        valueLabel.textAlignment = .right
        let titleRow = UIStackView(arrangedSubviews: [title, valueLabel])
        titleRow.axis = .horizontal
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.value = Float(intensity)
        slider.addTarget(self, action: #selector(sliderChanged),
                         for: .valueChanged)
        // Persist only when the drag ends (same as the height
        // slider): writing the shared suite on every
        // valueChanged tick re-serializes the whole suite
        // plist -- bigram table included -- dozens of times
        // per drag, and the malloc arena keeps the peak.
        slider.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onIntensityCommitted?(Double(self.slider.value))
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel])

        let hint = UILabel()
        hint.text = "词库更新、大模型、云端候选、落叶等设置在「自然双拼」App 里"
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = .secondaryLabel
        hint.numberOfLines = 0

        // Clipboard import stays as a fallback entry (user
        // decision): config JSON copied from elsewhere can
        // still be imported here; the host app no longer
        // offers the copy action.
        let importStatus = UILabel()
        importStatus.font = .systemFont(ofSize: 13)
        importStatus.textColor = .secondaryLabel
        importStatus.numberOfLines = 0
        let importButton = UIButton(type: .system)
        importButton.setTitle("从剪贴板导入大模型配置", for: .normal)
        importButton.titleLabel?.font = .systemFont(ofSize: 14)
        importButton.contentHorizontalAlignment = .left
        importButton.addAction(UIAction { _ in
            if let text = UIPasteboard.general.string,
               LLMConfig.importJSON(text) {
                UIPasteboard.general.string = ""
                importStatus.text = "导入成功"
            } else {
                importStatus.text = "剪贴板里没有可导入的配置"
            }
        }, for: .touchUpInside)

        let perfButton = UIButton(type: .system)
        perfButton.setTitle("复制性能日志", for: .normal)
        perfButton.titleLabel?.font = .systemFont(ofSize: 14)
        perfButton.contentHorizontalAlignment = .left
        perfButton.addAction(UIAction { [weak self] _ in
            self?.onCopyPerfLog?()
            PerfLog.cacheLine = Engine.shared.cacheStats()
            UIPasteboard.general.string = PerfLog.summary()
        }, for: .touchUpInside)

        func group(_ name: String, _ views: [UIView]) -> UIStackView {
            let header = UILabel()
            header.text = name
            header.font = .systemFont(ofSize: 13, weight: .semibold)
            header.textColor = .secondaryLabel
            let body = UIStackView(arrangedSubviews: views)
            body.axis = .vertical
            body.spacing = 8
            body.isLayoutMarginsRelativeArrangement = true
            body.layoutMargins = UIEdgeInsets(
                top: 12, left: 14, bottom: 12, right: 14)
            body.backgroundColor = UIColor.label.withAlphaComponent(0.06)
            body.layer.cornerRadius = 14
            body.clipsToBounds = true
            let outer = UIStackView(arrangedSubviews: [header, body])
            outer.axis = .vertical
            outer.spacing = 6
            return outer
        }
        let stack = UIStackView(arrangedSubviews: [
            group("外观与手感", [heightTitle, heightSlider,
                                titleRow, slider]),
            group("大模型", [importButton, importStatus]),
            group("性能", [perfButton]),
            hint
        ])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.showsVerticalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.widthAnchor.constraint(
                equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])
        updateValueLabel()
    }

    deinit { PerfLog.livePanelViews -= 1 }
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateValueLabel() {
        valueLabel.text = slider.value <= 0.01
            ? "关闭" : "\(Int(slider.value * 100))%"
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
        PerfLog.livePanelViews += 1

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
            back.heightAnchor.constraint(equalToConstant: 28),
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
            delete.heightAnchor.constraint(equalToConstant: 28)
        ])
        reloadGrid()
    }

    deinit { PerfLog.livePanelViews -= 1 }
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

extension ClipboardPanelView: UIGestureRecognizerDelegate {
    @objc func cardPanned(_ gesture: UIPanGestureRecognizer) {
        guard let card = gesture.view else { return }
        let t = gesture.translation(in: card)
        switch gesture.state {
        case .changed:
            if abs(t.y) > abs(t.x) + 10 { return }
            let base: CGFloat = card.tag == 99 ? -228 : 0
            let x = min(0, max(-228, base + t.x))
            card.transform = CGAffineTransform(translationX: x, y: 0)
        case .ended, .cancelled:
            let open = card.transform.tx < -80
            card.tag = open ? 99 : 98
            UIView.animate(withDuration: 0.25) {
                card.transform = open
                    ? CGAffineTransform(translationX: -228, y: 0)
                    : .identity
            }
        default:
            break
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { false }

    /// The card pan is for horizontal swipe-to-reveal only.
    /// Without a direction gate it competed with the table's
    /// own vertical scroll pan on every card and won often
    /// enough to make up/down scrolling stutter and stick:
    /// the changed handler ignored vertical movement, but
    /// the gesture had already claimed the touch. Only begin
    /// when the movement is clearly horizontal; vertical
    /// drags belong to the table.
    override func gestureRecognizerShouldBegin(
        _ gestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer
        else { return true }
        let v = pan.velocity(in: pan.view)
        return abs(v.x) > abs(v.y)
    }
}

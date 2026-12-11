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

// MARK: - Clipboard panel

final class ClipboardPanelView: UIView, UITableViewDataSource, UITableViewDelegate {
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

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func segmentChanged() { reload() }
    private var showingPhrases: Bool { segmented.selectedSegmentIndex == 1 }
    private var earlierExpanded = false

    private var lastSignature = ""
    func reload() {
        // The 1.5s capture timer calls this constantly; reloading
        // unconditionally recreated cells and snapped swiped cards
        // shut. Only reload when content actually changed.
        // The history carries a modification counter, so the 1.5s
        // timer no longer concatenates every item's text to find out
        // whether anything changed.
        // An empty list keeps the empty signature, exactly as before.
        let signature: String
        if showingPhrases {
            let joined = phrases.joined(separator: "\u{1}")
            signature = joined.isEmpty ? "" : "p" + joined
        } else {
            signature = ClipboardStore.shared.items.isEmpty
                ? "" : "c\(ClipboardStore.shared.revision)"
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
    private var groupsCache: (today: [ClipboardItem],
                              yesterday: [ClipboardItem],
                              earlier: [ClipboardItem]) = ([], [], [])
    private var groupsCacheRevision = -1
    private var groupsCacheDayStart = Date.distantFuture
    private var groupsCacheDayEnd = Date.distantPast

    private var sectionGroups: (today: [ClipboardItem],
                                yesterday: [ClipboardItem],
                                earlier: [ClipboardItem]) {
        let now = Date()
        let revision = ClipboardStore.shared.revision
        if revision == groupsCacheRevision,
           now >= groupsCacheDayStart, now < groupsCacheDayEnd {
            return groupsCache
        }
        let calendar = Calendar.current
        var today: [ClipboardItem] = []
        var yesterday: [ClipboardItem] = []
        var earlier: [ClipboardItem] = []
        for item in ClipboardStore.shared.items {
            if calendar.isDateInToday(item.date) { today.append(item) }
            else if calendar.isDateInYesterday(item.date) { yesterday.append(item) }
            else { earlier.append(item) }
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

    private var sections: [(title: String, items: [ClipboardItem])] {
        let calendar = Calendar.current
        let groups = sectionGroups
        var result: [(String, [ClipboardItem])] = []
        if !groups.today.isEmpty { result.append(("今天", groups.today)) }
        if !groups.yesterday.isEmpty { result.append(("昨天", groups.yesterday)) }
        if !groups.earlier.isEmpty {
            let days = max(1, calendar.dateComponents(
                [.day], from: groups.earlier[0].date, to: Date()).day ?? 1)
            result.append(("以下为 \(days) 天前的内容", groups.earlier))
        }
        return result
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
        return sections[section].items.count
    }

    private func isFoldedStack(_ indexPath: IndexPath) -> Bool {
        !showingPhrases && !earlierExpanded
            && indexPath.section == sections.count - 1
            && sections[indexPath.section].title.hasPrefix("以下为")
            && sections[indexPath.section].items.count > 1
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
            : sections[indexPath.section].items[indexPath.row].text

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
        label.text = text.replacingOccurrences(of: "\n", with: " ")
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
            more.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            more.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            more.widthAnchor.constraint(equalToConstant: 32),
            more.heightAnchor.constraint(equalToConstant: 32)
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
            : sections[indexPath.section].items[indexPath.row].text
        onPick?(text)
    }
    // Swipe-left on a card: +常用语 / 选词 / 删除, WeChat style.
    func tableView(_ tableView: UITableView,
                   trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath)
        -> UISwipeActionsConfiguration? {
        return nil // custom card pan handles swipe-left
    }

    // 滑动选词: tokens as chips; drag across them, release to insert.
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
        back.addAction(UIAction { _ in overlay.removeFromSuperview() },
                       for: .touchUpInside)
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

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(scroll)
        let chipHost = UIView()
        scroll.addSubview(chipHost)

        var chips: [UILabel] = []
        for token in tokens {
            let chip = UILabel()
            chip.text = token
            chip.font = .systemFont(ofSize: 17)
            chip.textAlignment = .center
            chip.layer.cornerRadius = 6
            chip.clipsToBounds = true
            chipHost.addSubview(chip)
            chips.append(chip)
        }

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
            scroll.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])

        overlay.layoutIfNeeded()
        // Flow chips left to right, wrapping by measured width.
        let maxWidth = scroll.bounds.width
        var x: CGFloat = 0
        var y: CGFloat = 0
        let chipHeight: CGFloat = 34
        for chip in chips {
            let width = ceil((chip.text! as NSString).size(
                withAttributes: [.font: chip.font!]).width) + 10
            if x + width > maxWidth, x > 0 {
                x = 0
                y += chipHeight + 6
            }
            chip.frame = CGRect(x: x, y: y, width: width, height: chipHeight)
            x += width + 4
        }
        chipHost.frame = CGRect(x: 0, y: 0, width: maxWidth,
                                height: y + chipHeight)
        scroll.contentSize = chipHost.frame.size

        pickerOverlay = overlay
        pickerChips = chips
        pickerTokens = tokens
        pickerStart = nil
        pickerEnd = nil
        let pan = UIPanGestureRecognizer(
            target: self, action: #selector(wordPickerPan(_:)))
        overlay.addGestureRecognizer(pan)
    }

    private var pickerOverlay: UIView?
    private var pickerChips: [UILabel] = []
    private var pickerTokens: [String] = []
    private var pickerStart: Int?
    private var pickerEnd: Int?

    @objc private func wordPickerPan(_ pan: UIPanGestureRecognizer) {
        guard let overlay = pickerOverlay else { return }
        let point = pan.location(in: overlay)
        func indexAt() -> Int? {
            pickerChips.firstIndex {
                $0.convert($0.bounds, to: overlay)
                    .insetBy(dx: -2, dy: -3).contains(point)
            }
        }
        func highlight() {
            guard let s = pickerStart, let e = pickerEnd else { return }
            let range = min(s, e)...max(s, e)
            for (i, chip) in pickerChips.enumerated() {
                chip.backgroundColor = range.contains(i)
                    ? UIColor.systemGreen.withAlphaComponent(0.35) : .clear
            }
        }
        switch pan.state {
        case .began:
            pickerStart = indexAt()
            pickerEnd = pickerStart
            highlight()
        case .changed:
            if let i = indexAt() { pickerEnd = i }
            highlight()
        case .ended, .cancelled:
            if let s = pickerStart, let e = pickerEnd {
                let picked = pickerTokens[min(s, e)...max(s, e)].joined()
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

/// Button that fills left-to-right as a progress bar while its
/// work runs, with the percentage in the title.
final class ProgressButton: UIButton {
    private let fillView = UIView()
    private(set) var progress: Double = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        fillView.backgroundColor = UIColor.white.withAlphaComponent(0.35)
        fillView.isUserInteractionEnabled = false
        insertSubview(fillView, at: 0)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fillView.frame = CGRect(
            x: 0, y: 0,
            width: bounds.width * CGFloat(min(max(progress, 0), 1)),
            height: bounds.height)
        // Keep the title above the fill.
        if let titleLabel { bringSubviewToFront(titleLabel) }
    }

    func setProgress(_ value: Double) {
        progress = min(max(value, 0), 1)
        setTitle("导入中 \(Int(progress * 100))%", for: .normal)
        setTitle("导入中 \(Int(progress * 100))%", for: .disabled)
        setNeedsLayout()
    }

    func resetProgress() {
        progress = 0
        setNeedsLayout()
    }
}

// MARK: - Settings panel

final class SettingsPanelView: UIView {
    var onIntensityChanged: ((Double) -> Void)?
    var onHeightChanged: ((Double) -> Void)?
    var onLeavesChanged: ((Bool) -> Void)?
    var onLeavesStyleChanged: ((FallingLeavesStyle) -> Void)?
    var onWallpaperChanged: (() -> Void)?
    var onColorsChanged: (() -> Void)?

    private let slider = UISlider()
    private let valueLabel = UILabel()
    private let dictionaryStatusLabel = UILabel()
    private let checkUpdateButton = UIButton(type: .system)
    private let dictionaryStack = UIStackView()
    private let hasFullAccess: Bool
    private var catalog: [CloudDictionary] = []
    private var dictionaryButtons: [String: ProgressButton] = [:]
    private var importTimer: Timer?
    private var wasImporting = false

    init(intensity: Double, hasFullAccess: Bool) {
        self.hasFullAccess = hasFullAccess
        super.init(frame: .zero)

        let title = UILabel()
        title.text = "震动强度"
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        valueLabel.font = .systemFont(ofSize: 15)
        valueLabel.textColor = .secondaryLabel
        valueLabel.textAlignment = .right
        let titleRow = UIStackView(arrangedSubviews: [title, valueLabel])
        titleRow.axis = .horizontal

        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.value = Float(intensity)
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)

        let dictionaryTitle = UILabel()
        dictionaryTitle.text = "词库"
        dictionaryTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        dictionaryStatusLabel.font = .systemFont(ofSize: 14)
        dictionaryStatusLabel.textColor = .secondaryLabel
        dictionaryStatusLabel.textAlignment = .right
        checkUpdateButton.setTitle("检查更新", for: .normal)
        checkUpdateButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        checkUpdateButton.setTitleColor(.white, for: .normal)
        checkUpdateButton.backgroundColor = .systemGreen
        checkUpdateButton.layer.cornerRadius = 12
        checkUpdateButton.contentEdgeInsets = UIEdgeInsets(
            top: 4, left: 12, bottom: 4, right: 12)
        checkUpdateButton.addAction(UIAction { [weak self] _ in
            self?.checkForUpdates()
        }, for: .touchUpInside)
        let dictionaryRow = UIStackView(
            arrangedSubviews: [dictionaryTitle, dictionaryStatusLabel,
                               checkUpdateButton])
        dictionaryRow.axis = .horizontal
        dictionaryRow.spacing = 10
        dictionaryRow.alignment = .center

        dictionaryStack.axis = .vertical
        dictionaryStack.spacing = 6

        let llmTitle = UILabel()
        llmTitle.text = "大模型联想"
        llmTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        let llmStatus = UILabel()
        let llmConfig = LLMConfig.load()
        llmStatus.text = llmConfig.isReady
            ? "已开启 · \(llmConfig.model)" : "未开启，在 App 里配置"
        llmStatus.font = .systemFont(ofSize: 14)
        llmStatus.textColor = .secondaryLabel
        llmStatus.textAlignment = .right
        let llmRow = UIStackView(arrangedSubviews: [llmTitle, llmStatus])
        llmRow.axis = .horizontal
        let importButton = UIButton(type: .system)
        importButton.setTitle("从剪贴板导入大模型配置", for: .normal)
        importButton.titleLabel?.font = .systemFont(ofSize: 14)
        importButton.contentHorizontalAlignment = .left
        importButton.addAction(UIAction { _ in
            let text = UIPasteboard.general.string ?? ""
            if LLMConfig.importJSON(text) {
                // The exported JSON contains the API key; do not leave
                // it sitting on the system pasteboard after import.
                if UIPasteboard.general.string == text {
                    UIPasteboard.general.string = ""
                }
                let config = LLMConfig.load()
                llmStatus.text = config.isReady
                    ? "已开启 · \(config.model)" : "已导入，未开启"
            } else {
                llmStatus.text = "剪贴板里没有配置"
            }
        }, for: .touchUpInside)

        let heightTitle = UILabel()
        heightTitle.text = "键盘高度"
        heightTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        let heightSlider = UISlider()
        heightSlider.minimumValue = 260
        heightSlider.maximumValue = 360
        let savedHeight = UserDefaults.standard.double(forKey: "kb_height")
        heightSlider.value = Float(savedHeight > 0 ? savedHeight : 302)
        // Live height follows every tick; only the persistence waits
        // for the finger to lift (one write instead of one per tick).
        heightSlider.addAction(UIAction { [weak self] action in
            guard let slider = action.sender as? UISlider else { return }
            self?.onHeightChanged?(Double(slider.value))
        }, for: .valueChanged)
        heightSlider.addAction(UIAction { action in
            guard let slider = action.sender as? UISlider else { return }
            UserDefaults.standard.set(Double(slider.value), forKey: "kb_height")
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel])

        // Bulk import: paste text with one item per line (or separated
        // by a line of ---), each line becomes a clipboard entry.
        // Built for migrating a big clipboard from another keyboard:
        // tap each item into a note there, copy all, import here.
        let bulkButton = UIButton(type: .system)
        bulkButton.setTitle("从剪贴板批量导入（每行一条）", for: .normal)
        bulkButton.titleLabel?.font = .systemFont(ofSize: 14)
        bulkButton.contentHorizontalAlignment = .left
        bulkButton.addAction(UIAction { _ in
            let text = UIPasteboard.general.string ?? ""
            let separator = text.contains("\n---\n") ? "\n---\n" : "\n"
            let lines = text.components(separatedBy: separator)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else {
                bulkButton.setTitle("剪贴板是空的", for: .normal)
                return
            }
            ClipboardStore.shared.addMany(lines)
            bulkButton.setTitle("已导入 \(lines.count) 条", for: .normal)
        }, for: .touchUpInside)

        let leavesTitle = UILabel()
        leavesTitle.text = "落叶效果"
        leavesTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        let leavesSwitch = UISwitch()
        leavesSwitch.isOn = UserDefaults.standard.bool(forKey: "falling_leaves")
        // Style picker, only shown while the effect is on.
        let leavesStyleSegment = UISegmentedControl(
            items: FallingLeavesStyle.allCases.map(\.title))
        leavesStyleSegment.selectedSegmentIndex =
            FallingLeavesStyle.allCases.firstIndex(of: .saved) ?? 0
        leavesStyleSegment.isHidden = !leavesSwitch.isOn
        leavesStyleSegment.addAction(UIAction { [weak self] action in
            guard let segment = action.sender as? UISegmentedControl,
                  FallingLeavesStyle.allCases.indices
                    .contains(segment.selectedSegmentIndex) else { return }
            let style = FallingLeavesStyle
                .allCases[segment.selectedSegmentIndex]
            UserDefaults.standard.set(style.rawValue,
                                      forKey: "falling_leaves_style")
            self?.onLeavesStyleChanged?(style)
        }, for: .valueChanged)
        leavesSwitch.addAction(UIAction { [weak self] action in
            guard let toggle = action.sender as? UISwitch else { return }
            UserDefaults.standard.set(toggle.isOn, forKey: "falling_leaves")
            leavesStyleSegment.isHidden = !toggle.isOn
            self?.onLeavesChanged?(toggle.isOn)
        }, for: .valueChanged)
        let leavesRow = UIStackView(arrangedSubviews: [leavesTitle, leavesSwitch])
        leavesRow.axis = .horizontal
        leavesRow.alignment = .center

        // Background image: imported from the clipboard (App Group
        // does not work for this user). Pick the photo in the host
        // app, which copies it, then import here.
        let wallpaperTitle = UILabel()
        wallpaperTitle.text = "背景图"
        wallpaperTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        let wallpaperStatus = UILabel()
        wallpaperStatus.text = WallpaperStore.hasWallpaper ? "已设置" : "未设置"
        wallpaperStatus.font = .systemFont(ofSize: 14)
        wallpaperStatus.textColor = .secondaryLabel
        wallpaperStatus.textAlignment = .right
        let wallpaperRow = UIStackView(
            arrangedSubviews: [wallpaperTitle, wallpaperStatus])
        wallpaperRow.axis = .horizontal
        let wallpaperImport = UIButton(type: .system)
        wallpaperImport.setTitle("从剪贴板导入背景图", for: .normal)
        wallpaperImport.titleLabel?.font = .systemFont(ofSize: 14)
        wallpaperImport.contentHorizontalAlignment = .left
        wallpaperImport.addAction(UIAction { [weak self] _ in
            guard let self, self.hasFullAccess else {
                wallpaperStatus.text = "请先开启允许完全访问"
                return
            }
            switch WallpaperStore.importFromPasteboard() {
            case .success:
                wallpaperStatus.text = "已设置"
                self?.onWallpaperChanged?()
            case .noImage:
                wallpaperStatus.text = "剪贴板里没有图片"
            case .failed:
                wallpaperStatus.text = "图片导入失败，换一张试试"
            }
        }, for: .touchUpInside)
        let wallpaperRemove = UIButton(type: .system)
        wallpaperRemove.setTitle("移除背景图", for: .normal)
        wallpaperRemove.titleLabel?.font = .systemFont(ofSize: 14)
        wallpaperRemove.contentHorizontalAlignment = .left
        wallpaperRemove.addAction(UIAction { [weak self] _ in
            WallpaperStore.remove()
            wallpaperStatus.text = "未设置"
            self?.onWallpaperChanged?()
        }, for: .touchUpInside)
        let wallpaperOpacityTitle = UILabel()
        wallpaperOpacityTitle.text = "背景图浓度"
        wallpaperOpacityTitle.font = .systemFont(ofSize: 14)
        wallpaperOpacityTitle.textColor = .secondaryLabel
        let wallpaperOpacity = UISlider()
        wallpaperOpacity.minimumValue = 0.1
        wallpaperOpacity.maximumValue = 1
        wallpaperOpacity.value = Float(WallpaperStore.opacity)
        wallpaperOpacity.addAction(UIAction { [weak self] action in
            guard let slider = action.sender as? UISlider else { return }
            WallpaperStore.opacity = Double(slider.value)
            self?.onWallpaperChanged?()
        }, for: .valueChanged)

        // Color wheel rows: pinyin preview color, key symbol color.
        // The wheel itself is built lazily on first tap: generating
        // its image during panel construction made opening settings
        // visibly lag, especially on older phones.
        let colorTitle = UILabel()
        colorTitle.text = "颜色"
        colorTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        let stack = UIStackView()
        let colorReset = UIButton(type: .system)
        var wheel: ColorWheelView?
        var colorTarget: ((UIColor) -> Void)?
        func toggleWheel() {
            if let wheel {
                wheel.isHidden.toggle()
                return
            }
            let created = ColorWheelView()
            created.translatesAutoresizingMaskIntoConstraints = false
            created.heightAnchor.constraint(
                equalToConstant: 190).isActive = true
            created.onPick = { [weak self] color in
                colorTarget?(color)
                self?.onColorsChanged?()
            }
            wheel = created
            // Sit above the reset row, where it always was.
            let index = stack.arrangedSubviews
                .firstIndex(of: colorReset)
                ?? stack.arrangedSubviews.count
            stack.insertArrangedSubview(created, at: index)
        }
        func colorRow(
            _ title: String, current: @escaping () -> UIColor,
            apply: @escaping (UIColor) -> Void
        ) -> UIStackView {
            let label = UILabel()
            label.text = title
            label.font = .systemFont(ofSize: 14)
            let swatch = UIButton(type: .custom)
            swatch.backgroundColor = current()
            swatch.layer.cornerRadius = 12
            swatch.layer.borderWidth = 0.5
            swatch.layer.borderColor =
                UIColor.separator.cgColor
            swatch.widthAnchor.constraint(
                equalToConstant: 44).isActive = true
            swatch.heightAnchor.constraint(
                equalToConstant: 24).isActive = true
            swatch.addAction(UIAction { _ in
                colorTarget = { color in
                    apply(color)
                    swatch.backgroundColor = color
                }
                toggleWheel()
            }, for: .touchUpInside)
            let row = UIStackView(arrangedSubviews: [label, swatch])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = 10
            return row
        }
        let letterColorRow = colorRow(
            "字母/符号颜色", current: { KeyboardColors.letter },
            apply: { KeyboardColors.letter = $0 })
        let pinyinColorRow = colorRow(
            "拼音/首选候选颜色", current: { KeyboardColors.pinyin },
            apply: { KeyboardColors.pinyin = $0 })
        let candidateColorRow = colorRow(
            "候选字颜色", current: { KeyboardColors.candidate },
            apply: { KeyboardColors.candidate = $0 })
        colorReset.setTitle("恢复默认颜色", for: .normal)
        colorReset.titleLabel?.font = .systemFont(ofSize: 14)
        colorReset.contentHorizontalAlignment = .left
        colorReset.addAction(UIAction { [weak self] _ in
            KeyboardColors.reset()
            self?.onColorsChanged?()
        }, for: .touchUpInside)

        [
            titleRow, slider, leavesRow, leavesStyleSegment,
            wallpaperRow, wallpaperImport, wallpaperRemove,
            wallpaperOpacityTitle, wallpaperOpacity,
            colorTitle, letterColorRow, pinyinColorRow, candidateColorRow,
            colorReset,
            dictionaryRow, dictionaryStack,
            heightTitle, heightSlider, llmRow, importButton, bulkButton
        ].forEach { stack.addArrangedSubview($0) }
        stack.axis = .vertical
        stack.spacing = 8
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
        // Restore the last fetched catalog so returning from the
        // typing page shows the rows (and any import still running
        // in the background) instead of starting over.
        if !Engine.shared.lastCatalog.isEmpty {
            catalog = Engine.shared.lastCatalog
            reloadDictionaryRows()
        } else {
            dictionaryStatusLabel.text =
                Engine.shared.hasDictionary ? "" : "未导入"
            let hint = UILabel()
            hint.text = "点「检查更新」查看并导入云端词库更新"
            hint.font = .systemFont(ofSize: 14)
            hint.textColor = .secondaryLabel
            dictionaryStack.addArrangedSubview(hint)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        importTimer?.invalidate()
        importTimer = nil
        guard window != nil else { return }
        // Poll engine import state while settings is visible: the
        // import itself runs on the engine and keeps going on the
        // typing page; this only refreshes the button.
        wasImporting = Engine.shared.importingDictionaryID != nil
        importTimer = Timer.scheduledTimer(
            withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let id = Engine.shared.importingDictionaryID {
                self.wasImporting = true
                if let button = self.dictionaryButtons[id] {
                    button.isEnabled = false
                    button.backgroundColor = .systemGreen
                    button.setProgress(Engine.shared.importProgressValue)
                }
            } else if self.wasImporting {
                self.wasImporting = false
                self.reloadDictionaryRows()
            }
        }
    }

    private func updateValueLabel() {
        valueLabel.text = slider.value <= 0.01 ? "关闭" : "\(Int(slider.value * 100))%"
    }

    @objc private func sliderChanged() {
        updateValueLabel()
        onIntensityChanged?(Double(slider.value))
    }

    // MARK: Dictionary import

    /// Manual update check: fetch the catalog, then sequentially
    /// import/merge everything with a newer version — base dictionary
    /// updates first (only if already imported), then addon packs.
    private func checkForUpdates() {
        guard hasFullAccess else {
            dictionaryStatusLabel.text = "需开启完全访问"
            return
        }
        checkUpdateButton.isEnabled = false
        checkUpdateButton.setTitle("检查中…", for: .normal)
        dictionaryStatusLabel.text = ""
        Engine.shared.fetchCatalog { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.checkUpdateButton.isEnabled = true
                self.checkUpdateButton.setTitle("检查更新", for: .normal)
                self.dictionaryStatusLabel.text =
                    "读取失败：\(error.localizedDescription)"
            case .success(let dictionaries):
                self.catalog = dictionaries
                let pendingBases = dictionaries.filter {
                    !$0.isAddon
                        && Engine.shared.importedVersion($0) != nil
                        && Engine.shared.importedVersion($0) != $0.version
                }
                let pendingAddons = dictionaries.filter {
                    $0.isAddon
                        && Engine.shared.importedVersion($0) != $0.version
                }
                let pending = pendingBases + pendingAddons
                self.reloadDictionaryRows()
                guard !pending.isEmpty else {
                    self.checkUpdateButton.isEnabled = true
                    self.checkUpdateButton.setTitle("检查更新", for: .normal)
                    self.dictionaryStatusLabel.text = "已是最新"
                    return
                }
                var updated = 0
                var firstError: Error?
                func step(_ index: Int) {
                    guard index < pending.count else {
                        self.checkUpdateButton.isEnabled = true
                        self.checkUpdateButton.setTitle("检查更新", for: .normal)
                        self.reloadDictionaryRows()
                        self.dictionaryStatusLabel.text = firstError.map {
                            "更新失败：\($0.localizedDescription)"
                        } ?? "已更新 \(updated) 个词库"
                        return
                    }
                    self.dictionaryStatusLabel.text =
                        "更新中 \(index + 1)/\(pending.count)…"
                    Engine.shared.importDictionary(
                        pending[index],
                        progress: { [weak self] value in
                            self?.dictionaryStatusLabel.text =
                                "更新中 \(index + 1)/\(pending.count)"
                                + " · \(Int(value * 100))%"
                        }) { result in
                        switch result {
                        case .success: updated += 1
                        case .failure(let error):
                            if firstError == nil { firstError = error }
                        }
                        step(index + 1)
                    }
                }
                step(0)
            }
        }
    }

    private func reloadDictionaryRows() {
        dictionaryStatusLabel.text = Engine.shared.hasDictionary ? "" : "未导入"
        dictionaryButtons = [:]
        dictionaryStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for dictionary in catalog {
            let nameLabel = UILabel()
            nameLabel.text = dictionary.name
            nameLabel.font = .systemFont(ofSize: 15)
            let detailLabel = UILabel()
            let sizeText = dictionary.bytes < 1_048_576
                ? "\(dictionary.bytes / 1024)KB"
                : String(format: "%.0fMB",
                         Double(dictionary.bytes) / 1_048_576)
            detailLabel.text = String(
                format: "%@ · %@ · %d 条",
                dictionary.version, sizeText, dictionary.entries)
            detailLabel.font = .systemFont(ofSize: 12)
            detailLabel.textColor = .secondaryLabel
            let labels = UIStackView(arrangedSubviews: [nameLabel, detailLabel])
            labels.axis = .vertical
            labels.spacing = 1

            let button = ProgressButton(type: .system)
            let imported = Engine.shared.importedVersion(dictionary)
            // Addon packs take effect by merging into the base DB, so
            // "merged at this version" counts as active for them.
            let isActive = dictionary.isAddon
                ? (imported == dictionary.version
                   && Engine.shared.hasDictionary)
                : (Engine.shared.activeDictionaryID == dictionary.id
                   && Engine.shared.hasDictionary)
            if isActive && imported == dictionary.version {
                button.setTitle("已最新", for: .normal)
                button.isEnabled = false
            } else if isActive {
                // Bundled fallback in use, cloud copy not imported yet.
                button.setTitle("使用中", for: .normal)
                button.isEnabled = false
            } else if imported == dictionary.version {
                button.setTitle("使用", for: .normal)
            } else if imported != nil {
                button.setTitle("云更新", for: .normal)
            } else {
                button.setTitle("一键导入", for: .normal)
            }
            button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
            button.setTitleColor(.white, for: .normal)
            button.setTitleColor(.white, for: .disabled)
            button.backgroundColor = button.isEnabled
                ? .systemGreen : .systemGray
            button.layer.cornerRadius = 14
            button.contentEdgeInsets = UIEdgeInsets(
                top: 6, left: 14, bottom: 6, right: 14)
            if Engine.shared.importingDictionaryID == dictionary.id {
                button.isEnabled = false
                button.backgroundColor = .systemGreen
                button.setProgress(Engine.shared.importProgressValue)
            }
            dictionaryButtons[dictionary.id] = button
            button.addAction(UIAction { [weak self] _ in
                self?.importDictionary(dictionary, button: button)
            }, for: .touchUpInside)

            let row = UIStackView(arrangedSubviews: [labels, button])
            row.axis = .horizontal
            row.alignment = .center
            row.spacing = 10
            dictionaryStack.addArrangedSubview(row)
        }
    }

    private func importDictionary(
        _ dictionary: CloudDictionary, button: ProgressButton
    ) {
        button.isEnabled = false
        button.backgroundColor = .systemGreen
        button.setProgress(0)
        Engine.shared.importDictionary(dictionary, progress: { value in
            button.setProgress(value)
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.reloadDictionaryRows()
            case .failure(let error):
                button.isEnabled = true
                button.resetProgress()
                button.setTitle("重试", for: .normal)
                self.dictionaryStatusLabel.text = error.localizedDescription
            }
        }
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
}

// MARK: - Color wheel

/// Hue/saturation disc with a brightness slider; drag on the disc
/// to pick, continuous like a real color wheel.
final class ColorWheelView: UIView {
    var onPick: ((UIColor) -> Void)?
    private let wheelView = UIImageView()
    private let marker = UIView()
    private let brightness = UISlider()
    private var hue: CGFloat = 0.35
    private var saturation: CGFloat = 0.8

    override init(frame: CGRect) {
        super.init(frame: frame)
        wheelView.image = Self.sharedWheelImage
        wheelView.contentMode = .scaleAspectFit
        wheelView.isUserInteractionEnabled = true
        wheelView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(wheelView)
        marker.layer.borderWidth = 2
        marker.layer.borderColor = UIColor.white.cgColor
        marker.layer.cornerRadius = 9
        marker.isUserInteractionEnabled = false
        addSubview(marker)
        brightness.minimumValue = 0.15
        brightness.maximumValue = 1
        brightness.value = 1
        brightness.translatesAutoresizingMaskIntoConstraints = false
        brightness.addAction(UIAction { [weak self] _ in
            self?.emit()
        }, for: .valueChanged)
        addSubview(brightness)
        NSLayoutConstraint.activate([
            wheelView.topAnchor.constraint(equalTo: topAnchor),
            wheelView.centerXAnchor.constraint(equalTo: centerXAnchor),
            wheelView.widthAnchor.constraint(equalToConstant: 150),
            wheelView.heightAnchor.constraint(equalToConstant: 150),
            brightness.topAnchor.constraint(
                equalTo: wheelView.bottomAnchor, constant: 6),
            brightness.leadingAnchor.constraint(equalTo: leadingAnchor),
            brightness.trailingAnchor.constraint(
                equalTo: trailingAnchor),
        ])
        let pan = UIPanGestureRecognizer(
            target: self, action: #selector(handlePan(_:)))
        wheelView.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(
            target: self, action: #selector(handlePan(_:)))
        wheelView.addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handlePan(_ gesture: UIGestureRecognizer) {
        let point = gesture.location(in: wheelView)
        let center = CGPoint(x: wheelView.bounds.midX,
                             y: wheelView.bounds.midY)
        let dx = point.x - center.x
        let dy = point.y - center.y
        let radius = min(wheelView.bounds.width,
                         wheelView.bounds.height) / 2
        saturation = min(hypot(dx, dy) / radius, 1)
        var angle = atan2(dy, dx) / (2 * .pi)
        if angle < 0 { angle += 1 }
        hue = angle
        marker.frame = CGRect(
            x: wheelView.frame.minX + point.x - 9,
            y: wheelView.frame.minY + point.y - 9,
            width: 18, height: 18)
        emit()
    }

    private func emit() {
        onPick?(UIColor(hue: hue, saturation: saturation,
                        brightness: CGFloat(brightness.value),
                        alpha: 1))
    }

    /// Generated once per process, straight into a pixel buffer.
    /// The old version filled ~25k one-point rects through
    /// UIRectFill on every settings open, which is what made the
    /// panel lag on older phones.
    private static let sharedWheelImage = makeWheelImage(size: 360)

    private static func makeWheelImage(size: Int) -> UIImage {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let center = Double(size) / 2
        for y in 0..<size {
            for x in 0..<size {
                let dx = Double(x) - center
                let dy = Double(y) - center
                let saturation = hypot(dx, dy) / center
                guard saturation <= 1 else { continue }
                var hue = atan2(dy, dx) / (2 * .pi)
                if hue < 0 { hue += 1 }
                let chroma = saturation
                let second = chroma * (1 - abs(
                    (hue * 6).truncatingRemainder(dividingBy: 2) - 1))
                let match = 1 - chroma
                let (r, g, b): (Double, Double, Double)
                switch Int(hue * 6) % 6 {
                case 0: (r, g, b) = (chroma, second, 0)
                case 1: (r, g, b) = (second, chroma, 0)
                case 2: (r, g, b) = (0, chroma, second)
                case 3: (r, g, b) = (0, second, chroma)
                case 4: (r, g, b) = (second, 0, chroma)
                default: (r, g, b) = (chroma, 0, second)
                }
                let offset = (y * size + x) * 4
                pixels[offset] = UInt8((r + match) * 255)
                pixels[offset + 1] = UInt8((g + match) * 255)
                pixels[offset + 2] = UInt8((b + match) * 255)
                pixels[offset + 3] = 255
            }
        }
        guard let provider = CGDataProvider(
                data: Data(pixels) as CFData),
              let cgImage = CGImage(
                width: size, height: size,
                bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue:
                    CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil,
                shouldInterpolate: true, intent: .defaultIntent)
        else { return UIImage() }
        return UIImage(cgImage: cgImage, scale: 2, orientation: .up)
    }
}

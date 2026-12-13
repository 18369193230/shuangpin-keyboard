import SwiftUI
import UIKit

final class ViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: HomeView())
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
    }
}

// Home layout follows the WeChat IME home page: mint background,
// logo + name header, big group titles, two-column white cards
// (line icon, title, grey subtitle, chevron) pushing sub-pages.
private struct HomeView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var config = LLMConfig.load()
    @State private var testStatus = ""
    @State private var testing = false
    @State private var models: [String] = []
    @State private var fetchingModels = false
    @State private var modelStatus = ""
    @State private var testText = ""
    @State private var promptAlert: String?
    @State private var promptCopyStatus = ""
    @State private var cloudCandidates = Settings.cloudCandidates
    @State private var localRerank = Settings.localRerank
    @State private var fallingLeaves = Settings.fallingLeaves
    @State private var leavesStyle = Settings.fallingLeavesStyle
    @State private var requestStatus = ""

    private var pageBackground: Color {
        colorScheme == .dark
            ? Color(uiColor: .systemBackground)
            : Color(red: 0.90, green: 0.96, blue: 0.94)
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(uiColor: .secondarySystemBackground)
            : .white
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    groupTitle("功能")
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        NavigationLink {
                            testPage
                        } label: {
                            card(icon: "keyboard",
                                 title: "输入测试",
                                 subtitle: "点这里试键盘")
                        }
                        NavigationLink {
                            enablePage
                        } label: {
                            card(icon: "checkmark.circle",
                                 title: "启用说明",
                                 subtitle: "添加键盘与完全访问")
                        }
                    }
                    groupTitle("设置")
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        NavigationLink {
                            llmPage
                        } label: {
                            card(icon: "sparkles",
                                 title: "大模型",
                                 subtitle: llmSubtitle)
                        }
                        NavigationLink {
                            promptsPage
                        } label: {
                            card(icon: "text.bubble",
                                 title: "大模型提示词",
                                 subtitle: promptsCustomized
                                     ? "已自定义" : "默认")
                        }
                        NavigationLink {
                            keyboardSettingsPage
                        } label: {
                            card(icon: "slider.horizontal.3",
                                 title: "键盘设置",
                                 subtitle: "词库、云端、落叶")
                        }
                        NavigationLink {
                            aboutPage
                        } label: {
                            card(icon: "info.circle",
                                 title: "关于",
                                 subtitle: "功能清单")
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(pageBackground.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: config.enabled) { _ in save() }
            .onAppear {
                if config.associationPrompt.isEmpty {
                    config.associationPrompt =
                        LLMClient.defaultAssociationPrompt
                }
                if config.correctionPrompt.isEmpty {
                    config.correctionPrompt =
                        LLMClient.defaultCorrectionPrompt
                }
                if config.sentencePrompt.isEmpty {
                    config.sentencePrompt = LLMClient.defaultSentencePrompt
                }
            }
            .onDisappear { save() }
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.flexible(), spacing: 14),
         GridItem(.flexible(), spacing: 14)]
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("Logo")
                .resizable()
                .scaledToFill()
                .frame(width: 52, height: 52)
                .clipShape(Circle())
            Text("自然双拼")
                .font(.title2.bold())
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.top, 8)
    }

    private func groupTitle(_ text: String) -> some View {
        Text(text)
            .font(.title3.bold())
            .foregroundStyle(.primary)
    }

    private func card(icon: String, title: String,
                      subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.primary)
                .frame(height: 32, alignment: .leading)
            HStack(spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .padding(18)
        .background(cardBackground,
                    in: RoundedRectangle(cornerRadius: 20))
    }

    private var llmSubtitle: String {
        guard config.enabled else { return "未开启" }
        return config.model.isEmpty
            ? "已开启" : "已开启 · \(config.model)"
    }

    // MARK: - Sub-pages (existing forms, unchanged logic)

    private var testPage: some View {
        Form {
            Section("输入测试") {
                TextField("点这里测试输入", text: $testText)
                TextEditor(text: $testText)
                    .frame(minHeight: 90)
            }
        }
        .navigationTitle("输入测试")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var enablePage: some View {
        Form {
            Section("启用") {
                Label("设置 → 通用 → 键盘 → 键盘 → 添加新键盘，选「自然双拼」",
                      systemImage: "keyboard")
                Label("剪贴板、词库导入和大模型联想需要开启「完全访问」",
                      systemImage: "lock.open")
                Label("安装包不带词库，在「键盘设置」里点检查词库更新",
                      systemImage: "books.vertical")
            }
            .font(.subheadline)
        }
        .navigationTitle("启用说明")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var llmPage: some View {
        Form {
            Section {
                Toggle("大模型联想", isOn: $config.enabled)
                if config.enabled {
                    TextField("接口地址，如 https://api.deepseek.com/v1",
                              text: $config.baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField("API Key", text: $config.apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if models.isEmpty {
                        HStack {
                            Text("模型")
                            Spacer()
                            Text(config.model.isEmpty ? "未选择" : config.model)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Picker("模型", selection: $config.model) {
                            ForEach(models, id: \.self) { model in
                                Text(model).tag(model)
                            }
                        }
                        .onChange(of: config.model) { _ in save() }
                    }
                    Button {
                        save()
                        fetchModels()
                    } label: {
                        if fetchingModels {
                            ProgressView()
                        } else {
                            Text("获取模型列表")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(fetchingModels)
                    if !modelStatus.isEmpty {
                        Text(modelStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        save()
                        testConnection()
                    } label: {
                        if testing {
                            ProgressView()
                        } else {
                            Text("保存并测试连接")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                    .disabled(testing)
                    Button {
                        save()
                        // Plain string on purpose: this is the proven
                        // transfer path when App Group does not meet.
                        // The keyboard excludes this JSON from clipboard
                        // history and clears it after a successful import.
                        UIPasteboard.general.string = config.exportJSON()
                        testStatus = "配置已复制，去键盘齿轮里点「从剪贴板导入大模型配置」"
                    } label: {
                        Text("复制配置到键盘（App Group 不通时用）")
                    }
                    .buttonStyle(.bordered)
                    if !testStatus.isEmpty {
                        Text(testStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("开启后配置接口地址、Key 和模型，候选栏会出模型预测的下个词。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("大模型")
            } footer: {
                Text("上屏一个词后，键盘会把光标前最近一小段文字发给模型，候选栏出它预测的下个词。只发当前上下文，不发剪贴板。配置保存在本机，键盘通过 App Group 读取。")
            }
        }
        .navigationTitle("大模型")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { save() }
    }

    private var promptsPage: some View {
        Form {
            Section {
                promptEditor("联想提示词", text: $config.associationPrompt)
                promptEditor("纠错提示词", text: $config.correctionPrompt)
                promptEditor("整句提示词", text: $config.sentencePrompt)
                Button("保存提示词") {
                    let prompts = [config.associationPrompt,
                                   config.correctionPrompt,
                                   config.sentencePrompt]
                    if prompts.contains(where: {
                        $0.trimmingCharacters(
                            in: .whitespacesAndNewlines).isEmpty
                    }) {
                        promptAlert = "保存失败：提示词不能为空。"
                    } else {
                        save()
                        promptAlert = "已保存。App Group 不通时，点下面「复制配置到键盘」，再在键盘齿轮里导入。"
                    }
                }
                .buttonStyle(.borderedProminent)
                Button("恢复默认提示词") {
                    config.associationPrompt =
                        LLMClient.defaultAssociationPrompt
                    config.correctionPrompt =
                        LLMClient.defaultCorrectionPrompt
                    config.sentencePrompt =
                        LLMClient.defaultSentencePrompt
                    save()
                    promptAlert = "已恢复默认并保存。"
                }
                .foregroundStyle(.secondary)
                // Prompts live on their own page now, so the copy
                // action must be reachable here too, not only on
                // the 大模型 page.
                Button {
                    save()
                    UIPasteboard.general.string = config.exportJSON()
                    promptCopyStatus = "配置已复制，去键盘齿轮里点「从剪贴板导入大模型配置」"
                } label: {
                    Text("复制配置到键盘（App Group 不通时用）")
                }
                .buttonStyle(.bordered)
                if !promptCopyStatus.isEmpty {
                    Text(promptCopyStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("大模型提示词")
            } footer: {
                Text("改完保存即可，调优不用更新 App。输出格式的硬性限定内置在键盘里，改提示词不会破坏它。App Group 不通时，改完点「复制配置到键盘」，再在键盘齿轮里导入。")
            }
        }
        .navigationTitle("大模型提示词")
        .navigationBarTitleDisplayMode(.inline)
        .alert("提示", isPresented: Binding(
                get: { promptAlert != nil },
                set: { if !$0 { promptAlert = nil } })) {
                Button("确定", role: .cancel) { promptAlert = nil }
            } message: {
                Text(promptAlert ?? "")
            }
    }

    private var keyboardSettingsPage: some View {
        Form {
            Section {
                Button("检查词库更新") {
                    Settings.pendingDictionaryUpdate = true
                    requestStatus = "已记录，下次打开键盘时自动检查并导入"
                }
                Button("下载 / 更新本地大模型（约23MB）") {
                    Settings.pendingModelDownload = true
                    requestStatus = "已记录，下次打开键盘时自动下载"
                }
                Button("从剪贴板批量导入到剪贴板历史（每行一条）") {
                    let text = UIPasteboard.general.string ?? ""
                    let separator = text.contains("\n---\n")
                        ? "\n---\n" : "\n"
                    let lines = text.components(separatedBy: separator)
                        .map { $0.trimmingCharacters(
                            in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    if lines.isEmpty {
                        requestStatus = "剪贴板是空的"
                    } else {
                        Settings.pendingBulkImport = lines
                        requestStatus = "已记录 \(lines.count) 条，下次打开键盘时导入"
                    }
                }
                if !requestStatus.isEmpty {
                    Text(requestStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("词库与模型")
            } footer: {
                Text("词库和模型文件保存在键盘里，这里点完下次打开键盘自动执行。")
            }
            Section {
                Toggle("云端候选", isOn: $cloudCandidates)
                    .onChange(of: cloudCandidates) { value in
                        Settings.cloudCandidates = value
                    }
                Toggle("本地模型重排", isOn: $localRerank)
                    .onChange(of: localRerank) { value in
                        Settings.localRerank = value
                    }
            } header: {
                Text("候选")
            } footer: {
                Text("云端候选只发送当前拼音码；本地重排不发送任何数据。")
            }
            Section {
                Toggle("落叶效果", isOn: $fallingLeaves)
                    .onChange(of: fallingLeaves) { value in
                        Settings.fallingLeaves = value
                    }
                if fallingLeaves {
                    Picker("样式", selection: $leavesStyle) {
                        Text("枫叶").tag("maple")
                        Text("银杏").tag("ginkgo")
                        Text("樱花").tag("sakura")
                        Text("雪花").tag("snow")
                        Text("柳叶").tag("willow")
                        Text("混合").tag("mixed")
                    }
                    .onChange(of: leavesStyle) { value in
                        Settings.fallingLeavesStyle = value
                    }
                }
            } header: {
                Text("外观")
            } footer: {
                Text("键盘高度和震动强度在键盘齿轮里调。")
            }
        }
        .navigationTitle("键盘设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            Settings.refresh()
            cloudCandidates = Settings.cloudCandidates
            localRerank = Settings.localRerank
            fallingLeaves = Settings.fallingLeaves
            leavesStyle = Settings.fallingLeavesStyle
        }
    }

    private var aboutPage: some View {
        Form {
            Section("功能") {
                feature("自然码双拼连打选词，拼音在输入框以全拼展示", "textformat")
                feature("整个键盘滑动移光标，删除键左滑删、右滑恢复", "cursorarrow.motionlines")
                feature("剪贴板历史、表情、符号多分类", "doc.on.clipboard")
                feature("数字键盘输算式，候选栏直接出结果", "calculator")
                feature("震动强度可调，无键盘音效", "waveform")
            }
            .font(.subheadline)
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var promptsCustomized: Bool {
        config.associationPrompt != LLMClient.defaultAssociationPrompt
            || config.correctionPrompt != LLMClient.defaultCorrectionPrompt
            || config.sentencePrompt != LLMClient.defaultSentencePrompt
    }

    private func promptEditor(_ title: String,
                              text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium))
            TextEditor(text: text)
                .frame(minHeight: 110)
                .font(.footnote)
                .autocorrectionDisabled()
        }
    }

    private func feature(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
    }

    private func save() {
        config.save()
    }

    private func fetchModels() {
        fetchingModels = true
        modelStatus = "正在获取模型列表…"
        let snapshot = config
        Task {
            do {
                let fetched = try await LLMClient.fetchModels(config: snapshot)
                await MainActor.run {
                    fetchingModels = false
                    models = fetched
                    if !fetched.contains(config.model), let first = fetched.first {
                        config.model = first
                    }
                    save()
                    modelStatus = "已获取 \(fetched.count) 个模型，点上面选一个"
                }
            } catch {
                await MainActor.run {
                    fetchingModels = false
                    modelStatus = "获取失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func testConnection() {
        testing = true
        testStatus = "正在连接…"
        let snapshot = config
        Task {
            do {
                let suggestions = try await LLMClient.predict(
                    context: "我想去", config: snapshot)
                await MainActor.run {
                    testing = false
                    testStatus = "连接成功，联想示例：\(suggestions.joined(separator: "、"))"
                }
            } catch {
                await MainActor.run {
                    testing = false
                    testStatus = "连接失败：\(error.localizedDescription)"
                }
            }
        }
    }
}

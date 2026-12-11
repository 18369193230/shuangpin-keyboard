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

private struct HomeView: View {
    @State private var config = LLMConfig.load()
    @State private var testStatus = ""
    @State private var testing = false
    @State private var models: [String] = []
    @State private var fetchingModels = false
    @State private var modelStatus = ""
    @State private var testText = ""
    @State private var promptAlert: String?
    @State private var showEnable = false
    @State private var showPrompts = false
    @State private var showAbout = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        Image("Logo")
                            .resizable()
                            .scaledToFill()
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("自然双拼")
                                .font(.title2.bold())
                            Text("只支持自然码双拼的自用输入法")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    DisclosureGroup("启用说明", isExpanded: $showEnable) {
                        Label("设置 → 通用 → 键盘 → 键盘 → 添加新键盘，选「自然双拼」",
                              systemImage: "keyboard")
                        Label("剪贴板、词库导入和大模型联想需要开启「完全访问」",
                              systemImage: "lock.open")
                        Label("安装包不带词库，打开键盘点齿轮一键导入",
                              systemImage: "books.vertical")
                    }
                    .font(.subheadline)
                }

                Section("输入测试") {
                    TextField("点这里测试输入", text: $testText)
                    TextEditor(text: $testText)
                        .frame(minHeight: 90)
                }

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

                if config.enabled {
                Section {
                    DisclosureGroup(isExpanded: $showPrompts) {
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
                            promptAlert = "已保存。App Group 不通时，再点上面「复制配置到键盘」并在键盘里导入。"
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
                    } label: {
                        HStack {
                            Text("大模型提示词")
                            Spacer()
                            Text(promptsCustomized ? "已自定义" : "默认")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("改完保存即可，调优不用更新 App。输出格式的硬性限定内置在键盘里，改提示词不会破坏它。App Group 不通时，改完点上面「复制配置到键盘」，去键盘齿轮里导入。")
                }
                }

                Section {
                    DisclosureGroup("关于", isExpanded: $showAbout) {
                        feature("自然码双拼连打选词，拼音在输入框以全拼展示", "textformat")
                        feature("整个键盘滑动移光标，删除键左滑删、右滑恢复", "cursorarrow.motionlines")
                        feature("剪贴板历史、表情、符号多分类", "doc.on.clipboard")
                        feature("数字键盘输算式，候选栏直接出结果", "calculator")
                        feature("震动强度可调，无键盘音效", "waveform")
                    }
                    .font(.subheadline)
                }
            }
            .overlay {
                if let promptAlert {
                    ZStack {
                        Color.black.opacity(0.25)
                            .ignoresSafeArea()
                        VStack(spacing: 16) {
                            Text(promptAlert)
                                .font(.body)
                                .multilineTextAlignment(.center)
                            Button("确定") { self.promptAlert = nil }
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(.ultraThinMaterial,
                                            in: RoundedRectangle(
                                                cornerRadius: 14))
                        }
                        .padding(22)
                        .frame(maxWidth: 300)
                        .background(.ultraThinMaterial,
                                    in: RoundedRectangle(cornerRadius: 24))
                        .overlay {
                            RoundedRectangle(cornerRadius: 24)
                                .strokeBorder(.white.opacity(0.35),
                                              lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.2),
                                radius: 24, y: 8)
                        .padding(.horizontal, 32)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: promptAlert)
            .navigationTitle("自然双拼")
            .navigationBarTitleDisplayMode(.inline)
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

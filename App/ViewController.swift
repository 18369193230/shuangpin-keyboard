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

                Section("启用") {
                    Label("设置 → 通用 → 键盘 → 键盘 → 添加新键盘，选「自然双拼」",
                          systemImage: "keyboard")
                    Label("剪贴板、词库导入和大模型联想需要开启「完全访问」",
                          systemImage: "lock.open")
                    Label("安装包不带词库，打开键盘点齿轮一键导入",
                          systemImage: "books.vertical")
                }
                .font(.subheadline)

                DictionarySection()

                Section {
                    Toggle("大模型联想", isOn: $config.enabled)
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
                    .disabled(testing)
                    Button {
                        save()
                        UIPasteboard.general.string = config.exportJSON()
                        testStatus = "配置已复制，去键盘齿轮里点「从剪贴板导入大模型配置」"
                    } label: {
                        Text("复制配置到键盘（App Group 不通时用）")
                    }
                    if !testStatus.isEmpty {
                        Text(testStatus)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("大模型")
                } footer: {
                    Text("上屏一个词后，键盘会把光标前最近一小段文字发给模型，候选栏出它预测的下个词。只发当前上下文，不发剪贴板。配置保存在本机，键盘通过 App Group 读取。")
                }

                Section("输入测试") {
                    TextField("点这里测试输入", text: $testText)
                    TextEditor(text: $testText)
                        .frame(minHeight: 90)
                }

                Section("功能") {
                    feature("自然码双拼连打选词，拼音在输入框以全拼展示", "textformat")
                    feature("整个键盘滑动移光标，删除键左滑删、右滑恢复", "cursorarrow.motionlines")
                    feature("剪贴板历史、表情、符号多分类", "doc.on.clipboard")
                    feature("数字键盘输算式，候选栏直接出结果", "calculator")
                    feature("震动强度可调，无键盘音效", "waveform")
                }
                .font(.subheadline)
            }
            .navigationTitle("自然双拼")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: config.enabled) { _ in save() }
            .onDisappear { save() }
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

/// Dictionary import in the container app: downloads, verification,
/// patch merging and index building run here instead of inside the
/// memory-limited keyboard extension. Only possible when the App Group
/// really works (files land in the shared container); otherwise the
/// keyboard's own import (gear -> 检查更新) remains the fallback.
private struct DictionarySection: View {
    @State private var catalog: [CloudDictionary] = []
    @State private var status = ""
    @State private var busy = false
    @State private var refreshToken = 0

    var body: some View {
        Section {
            Text(SharedStore.statusText)
                .font(.footnote)
                .foregroundStyle(SharedStore.isGroupAvailable ? Color.secondary : Color.orange)
            if SharedStore.isGroupAvailable {
                Button {
                    loadCatalog()
                } label: {
                    if busy { ProgressView() } else { Text("获取云端词库列表") }
                }
                .disabled(busy)
                ForEach(catalog, id: \.id) { dictionary in
                    row(dictionary)
                }
            }
            if !status.isEmpty {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("词库")
        }
    }

    private func row(_ dictionary: CloudDictionary) -> some View {
        let imported = Engine.shared.importedVersion(dictionary)
        let upToDate = imported == dictionary.version
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(dictionary.name)
                Text("\(dictionary.version) · \(dictionary.entries) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(upToDate ? "已最新" : (imported == nil ? "导入" : "更新")) {
                importDictionary(dictionary)
            }
            .disabled(busy || upToDate)
        }
        .id("\(dictionary.id)-\(refreshToken)")
    }

    private func loadCatalog() {
        busy = true
        status = "正在读取词库目录…"
        Engine.shared.fetchCatalog { result in
            busy = false
            switch result {
            case .success(let dictionaries):
                // Base dictionaries first: addons merge into the base.
                catalog = dictionaries.filter { !$0.isAddon }
                    + dictionaries.filter { $0.isAddon }
                status = "共 \(dictionaries.count) 个词库"
            case .failure(let error):
                status = "读取失败：\(error.localizedDescription)"
            }
        }
    }

    private func importDictionary(_ dictionary: CloudDictionary) {
        busy = true
        status = "正在导入「\(dictionary.name)」…"
        Engine.shared.importDictionary(dictionary) { result in
            busy = false
            refreshToken += 1
            switch result {
            case .success:
                status = "「\(dictionary.name)」已导入，键盘下次弹出时生效"
            case .failure(let error):
                status = "导入失败：\(error.localizedDescription)"
            }
        }
    }
}

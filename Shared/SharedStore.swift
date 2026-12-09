import Foundation

/// App Group access shared by the container app and the keyboard.
///
/// Sideload re-signing frequently drops or renames the App Group, in
/// which case `containerURL(forSecurityApplicationGroupIdentifier:)` is
/// nil (or not writable) and `UserDefaults(suiteName:)` silently falls
/// back to per-process storage. Everything here probes the container
/// once and reports honestly whether the two processes can really
/// share files/settings, so callers can fall back and the UI can say so.
enum SharedStore {
    static var groupID: String { LLMConfig.groupID }

    /// Writable App Group container, or nil when the group is unusable.
    static let groupContainerURL: URL? = {
        guard let url = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: LLMConfig.groupID)
        else { return nil }
        let probe = url.appendingPathComponent(".shuangpin-probe")
        do {
            try Data("ok".utf8).write(to: probe, options: .atomic)
            return url
        } catch {
            return nil
        }
    }()

    static var isGroupAvailable: Bool { groupContainerURL != nil }

    /// Group defaults only when the container is really shared.
    static let groupDefaults: UserDefaults? =
        isGroupAvailable ? UserDefaults(suiteName: LLMConfig.groupID) : nil

    /// Shared value first (written by either process), else this
    /// process's own copy.
    static func object(forKey key: String) -> Any? {
        groupDefaults?.object(forKey: key)
            ?? UserDefaults.standard.object(forKey: key)
    }

    /// Written to both, so a later loss of the group keeps working.
    static func set(_ value: Any?, forKey key: String) {
        groupDefaults?.set(value, forKey: key)
        UserDefaults.standard.set(value, forKey: key)
    }

    static var statusText: String {
        isGroupAvailable
            ? "App Group 已连通：App 里导入的词库和配置，键盘会直接使用"
            : "App Group 未连通（侧载重签常见）：App 和键盘不共享文件。词库请在键盘齿轮里导入，大模型配置请用「从剪贴板导入」"
    }
}

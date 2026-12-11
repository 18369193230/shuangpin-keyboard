import Foundation
import UIKit

struct ClipboardItem: Codable {
    let text: String
    let date: Date
}

/// Clipboard history kept in the keyboard extension's own sandbox.
/// iOS only lets the keyboard read the pasteboard while it is on screen
/// (and only with Full Access), so capture happens on appearance,
/// on a timer while visible, and when the clipboard panel opens.
///
/// Main-thread only, except that the history file is decoded on a
/// background queue: until that finishes (a few ms after the keyboard
/// appears) the history is empty, and any change requested meanwhile
/// (add, addMany, clear) is queued and applied, in order, right after
/// the loaded history lands, so nothing is lost and the file is never
/// rewritten from a half-loaded state.
final class ClipboardStore {
    static let shared = ClipboardStore()

    private(set) var items: [ClipboardItem] = []
    /// Bumped on every change to items, so views can tell whether the
    /// history changed without comparing its contents.
    private(set) var revision = 0
    private var lastChangeCount: Int
    /// Pasteboard generation the user removed from the history (deleted
    /// the item that is the current pasteboard content, or cleared the
    /// history). Automatic capture, force included, skips it until the
    /// pasteboard changes, so the removed text does not come back when
    /// the panel reopens. Persisted so it survives extension restarts.
    private var suppressedChangeCount: Int?
    private static let suppressedKey = "clipboard_suppressed_change_count"
    private let fileURL: URL
    private let defaults = UserDefaults.standard
    private let maxItems = 1000

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("clipboard_history.json")
        lastChangeCount = defaults.integer(forKey: "clipboard_last_change_count")
        suppressedChangeCount = defaults.object(
            forKey: Self.suppressedKey) as? Int
    }

    private enum LoadState { case notStarted, loading, loaded }
    private var loadState = LoadState.notStarted
    /// Changes requested before the history finished loading.
    private var pendingOps: [() -> Void] = []
    private var loadCompletions: [() -> Void] = []
    private static let loadQueue =
        DispatchQueue(label: "shuangpin.clipboard-load", qos: .userInitiated)

    /// Start reading the history file in the background (once). The
    /// completion runs on the main thread once the history is in memory,
    /// right away if it already is.
    func loadIfNeeded(completion: (() -> Void)? = nil) {
        switch loadState {
        case .loaded:
            completion?()
        case .loading:
            if let completion { loadCompletions.append(completion) }
        case .notStarted:
            loadState = .loading
            if let completion { loadCompletions.append(completion) }
            let url = fileURL
            Self.loadQueue.async {
                var decoded: [ClipboardItem] = []
                if let data = try? Data(contentsOf: url),
                   let history = try? JSONDecoder()
                    .decode([ClipboardItem].self, from: data) {
                    decoded = history
                }
                DispatchQueue.main.async {
                    ClipboardStore.shared.finishLoad(decoded)
                }
            }
        }
    }

    private func finishLoad(_ history: [ClipboardItem]) {
        // Nothing touched items while loading: changes were queued.
        // Purge any exported LLM config captured by older versions:
        // it contains the API key and must not live in history.
        items = history.filter { !LLMConfig.isExportedConfig($0.text) }
        let purged = items.count != history.count
        loadState = .loaded
        revision &+= 1
        let ops = pendingOps
        pendingOps = []
        for op in ops { op() }
        let completions = loadCompletions
        loadCompletions = []
        for completion in completions { completion() }
        if purged { save() }
    }

    /// Run a change now if the history is loaded, otherwise queue it
    /// (starting the load if nothing did yet).
    private func whenLoaded(_ op: @escaping () -> Void) {
        if loadState == .loaded {
            op()
        } else {
            pendingOps.append(op)
            loadIfNeeded()
        }
    }

    /// Serial background queue: encoding up to 5000 history items
    /// on the main thread (capture timer / panel actions) hitched
    /// typing, worse as history grew.
    private static let saveQueue =
        DispatchQueue(label: "shuangpin.clipboard-save", qos: .utility)

    private func save() {
        let snapshot = items
        let count = lastChangeCount
        let url = fileURL
        defaults.set(count, forKey: "clipboard_last_change_count")
        // Never write the file from a not-yet-loaded (empty) history;
        // the queued changes save once the real history is in.
        guard loadState == .loaded else { return }
        Self.saveQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    /// Capture the current pasteboard if it changed since last seen.
    /// With `force`, capture even if the change count looks unchanged
    /// (first run, or the user explicitly opened the clipboard panel).
    func captureIfChanged(hasFullAccess: Bool, force: Bool = false) {
        guard hasFullAccess else { return }
        let pasteboard = UIPasteboard.general
        let count = pasteboard.changeCount
        if let suppressed = suppressedChangeCount {
            if count == suppressed { return }
            // The pasteboard changed since the removal: capture normally.
            suppressedChangeCount = nil
            defaults.removeObject(forKey: Self.suppressedKey)
        }
        guard force || count != lastChangeCount else { return }
        lastChangeCount = count
        // Respect the concealed/transient markers password managers set.
        let types = pasteboard.types
        if types.contains("org.nspasteboard.ConcealedType")
            || types.contains("org.nspasteboard.TransientType") {
            save()
            return
        }
        guard let text = pasteboard.string, !text.isEmpty,
              !LLMConfig.isExportedConfig(text) else {
            save()
            return
        }
        add(text)
    }

    func add(_ text: String) {
        guard !LLMConfig.isExportedConfig(text) else { return }
        // The pasteboard count belongs to this moment, not to when the
        // queued change eventually runs.
        let changeCount = UIPasteboard.general.changeCount
        whenLoaded { [self] in
            revision &+= 1
            items.removeAll { $0.text == text }
            items.insert(ClipboardItem(text: text, date: Date()), at: 0)
            if items.count > maxItems {
                items = Array(items.prefix(maxItems))
            }
            lastChangeCount = changeCount
            save()
        }
    }

    /// Add several texts at once, equivalent to calling add() for each
    /// text in order (later duplicates win, newest first, same cap), but
    /// the history is rewritten and saved a single time instead of once
    /// per line.
    func addMany(_ texts: [String]) {
        let texts = texts.filter { !LLMConfig.isExportedConfig($0) }
        guard !texts.isEmpty else { return }
        let changeCount = UIPasteboard.general.changeCount
        whenLoaded { [self] in
            applyAddMany(texts, changeCount: changeCount)
        }
    }

    private func applyAddMany(_ texts: [String], changeCount: Int) {
        revision &+= 1
        // Sequential add() leaves the last text added at the front, so
        // walk the input backwards and keep the first sighting of each.
        let now = Date()
        var seen = Set<String>()
        var added: [ClipboardItem] = []
        added.reserveCapacity(texts.count)
        for text in texts.reversed() where seen.insert(text).inserted {
            added.append(ClipboardItem(text: text, date: now))
        }
        items.removeAll { seen.contains($0.text) }
        items.insert(contentsOf: added, at: 0)
        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        lastChangeCount = changeCount
        save()
    }

    func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        let removed = items[index].text
        revision &+= 1
        items.remove(at: index)
        let pasteboard = UIPasteboard.general
        if pasteboard.string == removed {
            suppress(pasteboard.changeCount)
        }
        save()
    }

    private func suppress(_ changeCount: Int) {
        suppressedChangeCount = changeCount
        defaults.set(changeCount, forKey: Self.suppressedKey)
    }

    func clear() {
        // Whatever is on the pasteboard now was cleared with the rest:
        // reopening the panel must not capture it again.
        suppress(UIPasteboard.general.changeCount)
        whenLoaded { [self] in
            revision &+= 1
            items = []
            save()
        }
    }
}

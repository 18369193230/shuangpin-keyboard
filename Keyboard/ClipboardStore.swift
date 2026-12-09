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
final class ClipboardStore {
    static let shared = ClipboardStore()

    private(set) var items: [ClipboardItem] = []
    /// Bumped on every change to items, so views can tell whether the
    /// history changed without comparing its contents.
    private(set) var revision = 0
    private var lastChangeCount: Int
    private let fileURL: URL
    private let defaults = UserDefaults.standard
    private let maxItems = 5000

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("clipboard_history.json")
        lastChangeCount = defaults.integer(forKey: "clipboard_last_change_count")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: data) {
            items = decoded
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
        guard force || count != lastChangeCount else { return }
        lastChangeCount = count
        // Respect the concealed/transient markers password managers set.
        let types = pasteboard.types
        if types.contains("org.nspasteboard.ConcealedType")
            || types.contains("org.nspasteboard.TransientType") {
            save()
            return
        }
        guard let text = pasteboard.string, !text.isEmpty else {
            save()
            return
        }
        add(text)
    }

    func add(_ text: String) {
        revision &+= 1
        items.removeAll { $0.text == text }
        items.insert(ClipboardItem(text: text, date: Date()), at: 0)
        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        lastChangeCount = UIPasteboard.general.changeCount
        save()
    }

    /// Add several texts at once, equivalent to calling add() for each
    /// text in order (later duplicates win, newest first, same cap), but
    /// the history is rewritten and saved a single time instead of once
    /// per line.
    func addMany(_ texts: [String]) {
        guard !texts.isEmpty else { return }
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
        lastChangeCount = UIPasteboard.general.changeCount
        save()
    }

    func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        revision &+= 1
        items.remove(at: index)
        save()
    }

    func clear() {
        revision &+= 1
        items = []
        save()
    }
}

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
    /// Bumped on every mutation. Views compare this instead of joining
    /// every stored text into a signature string on each refresh.
    private(set) var version = 0
    private var lastChangeCount: Int
    private let fileURL: URL
    private let defaults = UserDefaults.standard
    private let maxItems = 5000
    /// Texts longer than this (UTF-16 units) are not kept in history:
    /// each one stays in memory and in every re-encode of the file.
    static let maxItemLength = 50_000
    private var saveWork: DispatchWorkItem?

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("clipboard_history.json")
        lastChangeCount = defaults.integer(forKey: "clipboard_last_change_count")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: data) {
            items = decoded
        }
    }

    /// Serial background queue for encoding/writing the history.
    private static let saveQueue =
        DispatchQueue(label: "shuangpin.clipboard-save", qos: .utility)

    /// Mark changed and write once after a short pause: a burst of
    /// mutations (bulk import, timer captures) costs one encode.
    private func save() {
        version += 1
        persistChangeCount()
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writeNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func persistChangeCount() {
        defaults.set(lastChangeCount, forKey: "clipboard_last_change_count")
    }

    /// Write pending changes now (keyboard going away).
    func flush() {
        if saveWork != nil { writeNow() }
    }

    private func writeNow() {
        saveWork?.cancel()
        saveWork = nil
        let snapshot = items
        let url = fileURL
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
            persistChangeCount()
            return
        }
        // hasStrings checks without reading the content.
        guard pasteboard.hasStrings,
              let text = pasteboard.string, !text.isEmpty else {
            persistChangeCount()
            return
        }
        add(text)
    }

    func add(_ text: String) {
        add(contentsOf: [text])
    }

    /// Add several texts with one dedupe pass and one save; the last
    /// one ends up on top, exactly as adding them one by one would.
    func add(contentsOf texts: [String]) {
        let accepted = texts.filter {
            !$0.isEmpty && $0.utf16.count <= Self.maxItemLength
        }
        guard !accepted.isEmpty else { return }
        var seen = Set<String>()
        var fresh: [ClipboardItem] = []
        let now = Date()
        for text in accepted.reversed() where seen.insert(text).inserted {
            fresh.append(ClipboardItem(text: text, date: now))
        }
        items.removeAll { seen.contains($0.text) }
        items.insert(contentsOf: fresh, at: 0)
        if items.count > maxItems {
            items.removeLast(items.count - maxItems)
        }
        lastChangeCount = UIPasteboard.general.changeCount
        save()
    }

    func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
        save()
    }

    func clear() {
        items = []
        save()
    }
}

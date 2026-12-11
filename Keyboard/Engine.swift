import Compression
import CryptoKit
import Foundation
import SQLite3

struct Candidate {
    let text: String
    /// How many typed letters selecting this candidate consumes.
    let consumed: Int
    let score: Int
    /// Pinyin code or abbreviation key this candidate was picked
    /// under, for phrase learning. Empty for raw-letter English.
    var engineCode: String = ""
}

/// One cloud dictionary in the catalog hosted at jtcdm.xyz/shuangpin/.
/// The app package ships without any dictionary; dictionaries are imported
/// on demand and can be maintained server-side without an app update.
struct CloudDictionary: Codable {
    let id: String
    let name: String
    let version: String
    let url: String
    let sha256: String
    let bytes: Int
    let entries: Int
    let description: String?
    /// nil/"base" = standalone dictionary DB; "addon" = small patch
    /// package merged into the active base dictionary (hot update).
    let kind: String?
    var isAddon: Bool { kind == "addon" }
    /// Optional gzip copy of the same DB. The extended dictionary
    /// is 80MB raw but 30MB gzipped; downloading the raw file in
    /// the keyboard extension stalls near the end and then gets
    /// the extension killed for memory. Older builds ignore these
    /// fields and keep using url/sha256 above.
    let gzipURL: String?
    let gzipSha256: String?
    let gzipBytes: Int?
    /// Incremental updates: small JSON patches chained from an older
    /// version to this one, so updating never re-downloads the full DB.
    let patches: [DictionaryPatch]?
}

struct DictionaryPatch: Codable {
    let from: String
    let to: String
    let url: String
    let sha256: String
    let bytes: Int
}

private struct PatchPayload: Codable {
    let from: String
    let to: String
    let upserts: [[String]]   // [code, word, score]
    let deletes: [[String]]   // [code, word]
}

private struct DictionaryCatalog: Codable {
    let dictionaries: [CloudDictionary]
}

/// Bounded memo cache keyed by string. When full it drops the oldest
/// half of its entries instead of being wiped completely, so a busy
/// session never falls off a cliff back to all-cold lookups. Purely a
/// memo: eviction can only cost time, never change a result.
private struct HalfEvictingCache<Value> {
    private var storage: [String: Value] = [:]
    /// Insertion order. May hold stale or duplicate keys (after
    /// removals); eviction and compaction tolerate that.
    private var order: [String] = []
    private let limit: Int

    init(limit: Int) { self.limit = limit }

    var count: Int { storage.count }

    subscript(key: String) -> Value? {
        get { storage[key] }
        set {
            guard let newValue else {
                storage.removeValue(forKey: key)
                return
            }
            if storage[key] == nil {
                if storage.count >= limit { evictOldestHalf() }
                order.append(key)
                if order.count > limit * 2 { compactOrder() }
            }
            storage[key] = newValue
        }
    }

    mutating func removeAll() {
        storage.removeAll()
        order.removeAll()
    }

    mutating func removeAll(where shouldRemove: (Value) -> Bool) {
        let doomed = storage.filter { shouldRemove($0.value) }.map { $0.key }
        for key in doomed { storage.removeValue(forKey: key) }
    }

    private mutating func evictOldestHalf() {
        let target = limit / 2
        var consumed = 0
        while storage.count > target, consumed < order.count {
            storage.removeValue(forKey: order[consumed])
            consumed += 1
        }
        order.removeFirst(consumed)
    }

    private mutating func compactOrder() {
        var seen = Set<String>()
        var kept: [String] = []
        for key in order.reversed()
        where storage[key] != nil && seen.insert(key).inserted {
            kept.append(key)
        }
        order = kept.reversed()
    }
}

final class Engine {
    static let shared = Engine()

    /// Serializes every touch of the SQLite connection, statement
    /// cache and learning tables. Candidate queries run off the main
    /// thread; learning and dictionary swaps stay on the main thread.
    /// Recursive so a public entry may call another public entry.
    private let access = NSRecursiveLock()

    private func locked<T>(_ work: () -> T) -> T {
        access.lock()
        defer { access.unlock() }
        return work()
    }

    private var db: OpaquePointer?
    private var userCounts: [String: Int] = [:]
    private var lastLearned: [String: Double] = [:]
    /// Phrases the user actually picked for an exact code
    /// (code -> text -> count). A picked sentence like 午安安 for
    /// wuanan is not a dictionary entry: learn() recorded the whole
    /// text, but no query ever boosted that whole text (beam rows
    /// are its constituent words), so picking it three times
    /// changed nothing. Remembering code -> picked text and
    /// injecting it for that code is what makes it stick.
    private var userPhrases: [String: [String: Int]] = [:]
    private var bigrams: [String: [String: Int]] = [:]
    private var pairWordCache = HalfEvictingCache<Bool>(limit: 500)
    private let userCountsURL: URL
    private let userPhrasesURL: URL
    private let dictsURL: URL

    static let catalogURL = URL(string: "https://jtcdm.xyz/fullpinyin/manifest.json")!

    var hasDictionary: Bool { locked { db != nil } }
    private(set) var isPreparingDictionary = false
    var onDictionaryReady: (() -> Void)? {
        didSet {
            if hasDictionary { onDictionaryReady?() }
        }
    }

    var activeDictionaryID: String? {
        UserDefaults.standard.string(forKey: "active_dict_id")
    }

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        userCountsURL = docs.appendingPathComponent("user_counts.json")
        userPhrasesURL = docs.appendingPathComponent("user_phrases.json")
        dictsURL = docs.appendingPathComponent("dicts", isDirectory: true)
        if let data = try? Data(contentsOf: userCountsURL),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            userCounts = decoded
        }
        if let data = try? Data(contentsOf: userPhrasesURL),
           let decoded = try? JSONDecoder()
               .decode([String: [String: Int]].self, from: data) {
            userPhrases = decoded
        }
        // One-time clear of learned data (2026-12-11, user
        // request): picks made while abbreviation learning
        // polluted full-pinyin candidates weighted the old
        // counts, which would skew retesting the fix.
        if !UserDefaults.standard.bool(
            forKey: "learning_reset_20261211") {
            UserDefaults.standard.set(
                true, forKey: "learning_reset_20261211")
            userCounts = [:]
            userPhrases = [:]
            UserDefaults.standard.removeObject(
                forKey: "user_last_learned")
            UserDefaults.standard.removeObject(
                forKey: "bigram_counts")
            if let data = try? JSONEncoder().encode(userCounts) {
                try? data.write(to: userCountsURL, options: .atomic)
            }
            if let data = try? JSONEncoder().encode(userPhrases) {
                try? data.write(to: userPhrasesURL, options: .atomic)
            }
        }
        // One-time migration: phrases learned before dual-write sit
        // kept). Pure CPU, no SQL.
        var migratedPhrases = false
        for (code, phrases) in userPhrases
        where !code.contains("?") && !code.contains("[") {
            guard let abbrKey = Self.abbreviationKey(forPinyin: code) else { continue }
            for (text, count) in phrases
            where (userPhrases[abbrKey]?[text] ?? 0) < count {
                userPhrases[abbrKey, default: [:]][text] = count
                migratedPhrases = true
            }
        }
        if migratedPhrases {
            // Same cap as learnPhrase: dual-write can double the
            // key count. Trim before the first persist so the file
            // does not sit at ~6000 until the next pick.
            if userPhrases.count > 3000 {
                let keep = userPhrases
                    .sorted { ($0.value.values.max() ?? 0)
                        > ($1.value.values.max() ?? 0) }
                    .prefix(2500)
                userPhrases = Dictionary(uniqueKeysWithValues:
                    keep.map { ($0.key, $0.value) })
            }
            if let data = try? JSONEncoder().encode(userPhrases) {
                try? data.write(to: userPhrasesURL, options: .atomic)
            }
        }
        // Cached in memory: userBoost runs per candidate row per
        // keystroke, reading UserDefaults there was a typing lag source.
        lastLearned = (UserDefaults.standard.dictionary(
            forKey: "user_last_learned") as? [String: Double]) ?? [:]
        // Bundled fallback dictionary: typing works immediately
        // after install, before any cloud import. Seed it into the
        // dicts folder once (no version recorded, so cloud import
        // build's dictionary file is never touched.
        // Drop a half-copied seed from a killed first launch.
        if let files = try? FileManager.default.contentsOfDirectory(
            at: dictsURL, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "tmp" {
                try? FileManager.default.removeItem(at: file)
            }
        }
        let bundledID = "fullpinyin-standard"
        let target = dictionaryURL(id: bundledID)
        // Reopen whichever full-pinyin dictionary was active (the
        // cloud full dictionary stays active across launches);
        // otherwise fall back to the seeded bundled standard.
        if let active = activeDictionaryID,
           active.hasPrefix("fullpinyin-"),
           FileManager.default.fileExists(
               atPath: dictionaryURL(id: active).path) {
            openDictionary(id: active)
        } else if FileManager.default.fileExists(atPath: target.path) {
            openDictionary(id: bundledID)
        } else if let bundled = Bundle.main.url(
            forResource: "bundled", withExtension: "db")
            ?? Bundle.allBundles.lazy.compactMap({
                $0.url(forResource: "bundled", withExtension: "db")
            }).first {
            // First launch: copying 25MB on the main thread froze
            // the keyboard. Copy in background; candidates show
            // a preparing placeholder until it lands.
            // Tests need the dictionary before the first assertion,
            // so seed synchronously under XCTest.
            let isTest = ProcessInfo.processInfo.environment[
                "XCTestConfigurationFilePath"] != nil
            if isTest {
                try? FileManager.default.createDirectory(
                    at: dictsURL, withIntermediateDirectories: true)
                if (try? FileManager.default.copyItem(
                    at: bundled, to: target)) != nil
                    || FileManager.default.fileExists(atPath: target.path) {
                    openDictionary(id: bundledID)
                }
            } else {
            isPreparingDictionary = true
            let dicts = dictsURL
            DispatchQueue.global(qos: .userInitiated).async {
                [weak self] in
                try? FileManager.default.createDirectory(
                    at: dicts, withIntermediateDirectories: true)
                let tmp = target.appendingPathExtension("tmp")
                try? FileManager.default.removeItem(at: tmp)
                if (try? FileManager.default.copyItem(
                    at: bundled, to: tmp)) == nil {
                    try? FileManager.default.removeItem(at: tmp)
                } else {
                    do {
                        if FileManager.default.fileExists(
                            atPath: target.path) {
                            _ = try FileManager.default
                                .replaceItemAt(
                                    target, withItemAt: tmp)
                        } else {
                            try FileManager.default.moveItem(
                                at: tmp, to: target)
                        }
                    } catch {
                        try? FileManager.default.removeItem(at: tmp)
                    }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPreparingDictionary = false
                    if FileManager.default.fileExists(
                        atPath: target.path) {
                        self.openDictionary(id: bundledID)
                    }
                    self.onDictionaryReady?()
                }
            }
            } // end non-test async seed
        }
    }

    // MARK: - Cloud dictionary import

    private func dictionaryURL(id: String) -> URL {
        dictsURL.appendingPathComponent("\(id).db")
    }

    func importedVersion(id: String) -> String? {
        let versions = UserDefaults.standard
            .dictionary(forKey: "dict_versions") as? [String: String]
        guard FileManager.default.fileExists(atPath: dictionaryURL(id: id).path)
        else { return nil }
        return versions?[id]
    }

    /// Addon packs merge into the base DB, so they have no own .db file.
    /// A recorded addon version only counts while it was merged into
    /// the CURRENT base id+version: replacing the base DB drops the
    /// merged rows, so the addon must become pending again instead of
    /// showing 已最新 forever. Older installs have no marker and will
    /// re-merge once (upserts/deletes are idempotent), then record it.
    func importedVersion(_ dictionary: CloudDictionary) -> String? {
        if dictionary.isAddon {
            let versions = UserDefaults.standard
                .dictionary(forKey: "dict_versions") as? [String: String]
            guard let version = versions?[dictionary.id],
                  let baseID = activeDictionaryID,
                  let baseVersion = versions?[baseID],
                  versions?[dictionary.id + "@base"]
                    == baseID + "|" + baseVersion
            else { return nil }
            return version
        }
        return importedVersion(id: dictionary.id)
    }

    @discardableResult
    private func openDictionary(id: String) -> Bool {
        let ok = locked { self.openDictionaryLocked(id: id) }
        // Outside the engine lock: clearMemos takes the FullPinyin
        // memo lock, and candidate queries hold that lock before
        // taking the engine lock. Reversing the order deadlocks.
        if ok { FullPinyin.clearMemos() }
        return ok
    }

    private func openDictionaryLocked(id: String) -> Bool {
        for stmt in stmtCache.values { sqlite3_finalize(stmt) }
        stmtCache.removeAll()
        queryCache.removeAll()
        pairWordCache.removeAll()
        assocCache.removeAll()
        pinyinCodeCache.removeAll()
        if let db { sqlite3_close(db) }
        db = nil
        let path = dictionaryURL(id: id).path
        Self.ensureWordIndex(atPath: path)
        var handle: OpaquePointer?
        guard FileManager.default.fileExists(atPath: path),
              sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK
        else {
            if let handle { sqlite3_close(handle) }
            return false
        }
        db = handle
        // Refuse them so the caller re-seeds the pinyin bundled db.
        var stmt: OpaquePointer?
        let ok = sqlite3_prepare_v2(
            handle, "SELECT initials FROM entries LIMIT 1",
            -1, &stmt, nil) == SQLITE_OK
        sqlite3_finalize(stmt)
        if !ok {
            sqlite3_close(handle)
            db = nil
            return false
        }
        UserDefaults.standard.set(id, forKey: "active_dict_id")
        return true
    }

    /// Associations and sentence learning look entries up by word, but
    /// shipped dictionaries only index code: those queries were full
    /// table scans (tens of ms) on every commit. And the shipped code
    /// index (code, score) does not cover word, so every candidate
    /// query paid a table lookup per row. Add both indexes to the
    /// imported DB once; later opens see them and skip.
    private static func ensureWordIndex(atPath path: String) {
        guard FileManager.default.fileExists(atPath: path) else { return }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE, nil)
                == SQLITE_OK, let handle else { return }
        defer { sqlite3_close(handle) }
        func indexExists(_ name: String) -> Bool {
            var stmt: OpaquePointer?
            var exists = false
            if sqlite3_prepare_v2(handle,
                "SELECT 1 FROM sqlite_master WHERE type='index' AND name=?",
                -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, name, -1,
                    unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                exists = sqlite3_step(stmt) == SQLITE_ROW
            }
            sqlite3_finalize(stmt)
            return exists
        }
        if !indexExists("idx_word") {
            sqlite3_exec(handle,
                "CREATE INDEX idx_word ON entries (word, score DESC)",
                nil, nil, nil)
        }
        if !indexExists("idx_code_word"),
           sqlite3_exec(handle,
               "CREATE INDEX idx_code_word "
                   + "ON entries (code, score DESC, word)",
               nil, nil, nil) == SQLITE_OK {
            // The covering index supersedes the shipped one.
            sqlite3_exec(handle, "DROP INDEX IF EXISTS idx_code",
                         nil, nil, nil)
        }
    }

    func fetchCatalog(completion: @escaping (Result<[CloudDictionary], Error>) -> Void) {
        var request = URLRequest(url: Self.catalogURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    completion(.failure(error))
                    return
                }
                guard let data,
                      let catalog = try? JSONDecoder()
                          .decode(DictionaryCatalog.self, from: data)
                else {
                    completion(.failure(EngineError.badCatalog))
                    return
                }
                // Addon packs merge into the base; new word packs
                // are incremental, never a full re-download.
                let dictionaries = catalog.dictionaries
                self.lastCatalog = dictionaries
                completion(.success(dictionaries))
            }
        }.resume()
    }

    /// Download (or reuse) a dictionary, verify it, and make it active.
    /// Import state lives on the engine, not the settings panel:
    /// leaving settings for the typing page must not stop the
    /// import, and coming back must show its progress again.
    private var importInProgress = false
    private(set) var importingDictionaryID: String?
    private(set) var importProgressValue: Double = 0
    private(set) var lastCatalog: [CloudDictionary] = []

    func importDictionary(
        _ dictionary: CloudDictionary,
        progress: ((Double) -> Void)? = nil,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let report: (Double) -> Void = { [weak self] value in
            let clamped = min(max(value, 0), 1)
            DispatchQueue.main.async {
                self?.importProgressValue = clamped
                progress?(clamped)
            }
        }
        // One import at a time: concurrent imports replace the same DB
        // file and close each other's handles.
        guard !importInProgress else {
            DispatchQueue.main.async {
                completion(.failure(EngineError.importBusy))
            }
            return
        }
        importInProgress = true
        importingDictionaryID = dictionary.id
        importProgressValue = 0
        let completion: (Result<Void, Error>) -> Void = { [weak self] result in
            self?.importInProgress = false
            self?.importingDictionaryID = nil
            completion(result)
        }
        if dictionary.isAddon {
            importAddon(dictionary, progress: report,
                        completion: completion)
            return
        }
        if importedVersion(id: dictionary.id) == dictionary.version,
           Self.isValidDictionary(at: dictionaryURL(id: dictionary.id)) {
            report(1)
            let ok = openDictionary(id: dictionary.id)
            DispatchQueue.main.async {
                completion(ok ? .success(()) : .failure(EngineError.badDictionary))
            }
            return
        }
        // Same version but the file is corrupt: fall through to a full
        // re-download (patch chain only from a valid local DB).
        // Incremental path: chain patches from the local version.
        if let local = importedVersion(id: dictionary.id),
           Self.isValidDictionary(at: dictionaryURL(id: dictionary.id)),
           let patches = dictionary.patches, !patches.isEmpty {
            var chain: [DictionaryPatch] = []
            var cursor = local
            var visited: Set<String> = [cursor]
            while cursor != dictionary.version, chain.count < 32,
                  let next = patches.first(where: { $0.from == cursor }),
                  !visited.contains(next.to) {
                chain.append(next)
                cursor = next.to
                visited.insert(cursor)
            }
            if cursor == dictionary.version, !chain.isEmpty {
                applyPatches(chain, dictionary: dictionary,
                             progress: report, completion: completion)
                return
            }
        }
        let gzipURL = dictionary.gzipURL.flatMap { URL(string: $0) }
        guard let url = gzipURL ?? URL(string: dictionary.url) else {
            completion(.failure(EngineError.badCatalog))
            return
        }
        let expectedSHA = (gzipURL != nil
            ? dictionary.gzipSha256 : nil) ?? dictionary.sha256
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 120
        var observation: NSKeyValueObservation?
        let task = URLSession.shared.downloadTask(
            with: request) { [weak self] tempURL, _, error in
            observation?.invalidate()
            guard let self else { return }
            let finish: (Result<Void, Error>) -> Void = { result in
                if case .success = result { report(1) }
                DispatchQueue.main.async { completion(result) }
            }
            if let error {
                finish(.failure(error))
                return
            }
            report(0.84)
            guard let tempURL,
                  Self.sha256(of: tempURL) == expectedSHA.lowercased()
            else {
                finish(.failure(EngineError.badDictionary))
                return
            }
            let stagingURL = self.dictsURL
                .appendingPathComponent("\(dictionary.id).staging.db")
            do {
                try FileManager.default.createDirectory(
                    at: self.dictsURL, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: stagingURL)
                if gzipURL != nil {
                    report(0.88)
                    guard Self.gunzip(tempURL, to: stagingURL) else {
                        finish(.failure(EngineError.badDictionary))
                        return
                    }
                } else {
                    // Move, not copy: copying an 80MB DB inside the
                    // extension is needless IO and page-cache churn.
                    do {
                        try FileManager.default.moveItem(
                            at: tempURL, to: stagingURL)
                    } catch {
                        try FileManager.default.copyItem(
                            at: tempURL, to: stagingURL)
                    }
                }
                guard Self.isValidDictionary(at: stagingURL) else {
                    finish(.failure(EngineError.badDictionary))
                    return
                }
                // Indexes ship prebuilt in the cloud DB; this only
                // backfills if a future dictionary lacks them.
                Self.ensureWordIndex(atPath: stagingURL.path)
            } catch {
                finish(.failure(error))
                return
            }
            report(0.96)
            self.swapInDictionary(
                stagingURL: stagingURL, id: dictionary.id,
                recordVersions: [dictionary.id: dictionary.version],
                completion: completion)
        }
        // Download is the long part: map it to 0...0.80, leaving
        // the rest for verification, decompression and the swap.
        observation = task.progress.observe(
            \.fractionCompleted, options: [.new]) { progress, _ in
            report(progress.fractionCompleted * 0.80)
        }
        task.resume()
    }


    /// Merge an addon patch package into the active base dictionary:
    /// download, verify sha256, apply upserts/deletes to a copy of the
    /// base DB, swap it in only after validation, then reopen.
    private func importAddon(
        _ dictionary: CloudDictionary,
        progress: @escaping (Double) -> Void,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let finish: (Result<Void, Error>) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
        }
        if importedVersion(dictionary) == dictionary.version, hasDictionary {
            finish(.success(()))
            return
        }
        guard let baseID = activeDictionaryID, hasDictionary,
              FileManager.default.fileExists(
                atPath: dictionaryURL(id: baseID).path) else {
            finish(.failure(EngineError.noBaseDictionary))
            return
        }
        // SQLite delta pack (gzip): merge rows into the base.
        if let gzip = dictionary.gzipURL, let url = URL(string: gzip) {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 120
            progress(0.2)
            URLSession.shared.downloadTask(with: request) {
                [weak self] tempURL, _, error in
                guard let self else { return }
                if let error { finish(.failure(error)); return }
                progress(0.7)
                guard let tempURL,
                      Self.sha256(of: tempURL)
                        == (dictionary.gzipSha256 ?? "").lowercased()
                else { finish(.failure(EngineError.badDictionary)); return }
                let addonURL = self.dictsURL.appendingPathComponent(
                    "\(dictionary.id).addon.db")
                try? FileManager.default.createDirectory(
                    at: self.dictsURL, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: addonURL)
                guard Self.gunzip(tempURL, to: addonURL),
                      Self.isValidDictionary(at: addonURL)
                else { finish(.failure(EngineError.badDictionary)); return }
                let workURL = self.dictsURL.appendingPathComponent(
                    "\(baseID).merging.db")
                do {
                    if FileManager.default.fileExists(atPath: workURL.path) {
                        try FileManager.default.removeItem(at: workURL)
                    }
                    try FileManager.default.copyItem(
                        at: self.dictionaryURL(id: baseID), to: workURL)
                } catch { finish(.failure(error)); return }
                guard Self.mergeAddon(addonURL, into: workURL),
                      Self.isValidDictionary(at: workURL)
                else {
                    try? FileManager.default.removeItem(at: workURL)
                    finish(.failure(EngineError.badDictionary)); return
                }
                try? FileManager.default.removeItem(at: addonURL)
                let baseVersion = UserDefaults.standard
                    .dictionary(forKey: "dict_versions")
                    .flatMap { ($0 as? [String: String])?[baseID] } ?? ""
                self.swapInDictionary(
                    stagingURL: workURL, id: baseID,
                    recordVersions: [
                        dictionary.id: dictionary.version,
                        dictionary.id + "@base":
                            baseID + "|" + baseVersion],
                    completion: completion)
            }.resume()
            return
        }
        guard let url = URL(string: dictionary.url) else {
            finish(.failure(EngineError.badCatalog))
            return
        }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60
        progress(0.3)
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            guard let self else { return }
            if let error {
                finish(.failure(error))
                return
            }
            progress(0.7)
            guard let data,
                  Self.sha256(of: data) == dictionary.sha256.lowercased(),
                  let payload = try? JSONDecoder()
                      .decode(PatchPayload.self, from: data),
                  payload.to == dictionary.version
            else {
                finish(.failure(EngineError.badDictionary))
                return
            }
            let workURL = self.dictsURL
                .appendingPathComponent("\(baseID).merging.db")
            do {
                try FileManager.default.createDirectory(
                    at: self.dictsURL, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: workURL.path) {
                    try FileManager.default.removeItem(at: workURL)
                }
                try FileManager.default.copyItem(
                    at: self.dictionaryURL(id: baseID), to: workURL)
            } catch {
                finish(.failure(error))
                return
            }
            guard Self.apply(payload, to: workURL),
                  Self.isValidDictionary(at: workURL) else {
                try? FileManager.default.removeItem(at: workURL)
                finish(.failure(EngineError.badDictionary))
                return
            }
            let baseVersion = UserDefaults.standard
                .dictionary(forKey: "dict_versions")
                .flatMap { ($0 as? [String: String])?[baseID] } ?? ""
            self.swapInDictionary(
                stagingURL: workURL, id: baseID,
                recordVersions: [
                    dictionary.id: dictionary.version,
                    dictionary.id + "@base": baseID + "|" + baseVersion],
                completion: completion)
        }.resume()
    }

    /// Download each patch in order and apply it to a copy of the local
    /// DB; only swap the copy in after the whole chain verifies.
    private func applyPatches(
        _ chain: [DictionaryPatch],
        dictionary: CloudDictionary,
        progress: @escaping (Double) -> Void,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let finish: (Result<Void, Error>) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
        }
        let workURL = dictsURL.appendingPathComponent("\(dictionary.id).patching.db")
        do {
            try FileManager.default.createDirectory(
                at: dictsURL, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: workURL.path) {
                try FileManager.default.removeItem(at: workURL)
            }
            try FileManager.default.copyItem(
                at: dictionaryURL(id: dictionary.id), to: workURL)
        } catch {
            finish(.failure(error))
            return
        }
        func step(_ index: Int) {
            progress(Double(index) / Double(max(chain.count, 1)) * 0.9)
            if index == chain.count {
                guard Self.isValidDictionary(at: workURL) else {
                    finish(.failure(EngineError.badDictionary))
                    return
                }
                Self.ensureWordIndex(atPath: workURL.path)
                swapInDictionary(
                    stagingURL: workURL, id: dictionary.id,
                    recordVersions: [dictionary.id: dictionary.version],
                    completion: completion)
                return
            }
            let patch = chain[index]
            guard let url = URL(string: patch.url) else {
                finish(.failure(EngineError.badCatalog))
                return
            }
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 60
            URLSession.shared.dataTask(with: request) { data, _, error in
                if let error {
                    finish(.failure(error))
                    return
                }
                guard let data,
                      Self.sha256(of: data) == patch.sha256.lowercased(),
                      let payload = try? JSONDecoder()
                          .decode(PatchPayload.self, from: data),
                      payload.from == patch.from, payload.to == patch.to,
                      Self.apply(payload, to: workURL)
                else {
                    finish(.failure(EngineError.badDictionary))
                    return
                }
                step(index + 1)
            }.resume()
        }
        step(0)
    }

    /// Merge a SQLite delta pack into a copy of the base DB:
    /// same code+word rows are replaced, new rows inserted.
    /// Existing base rows are untouched, so adding a pack never
    /// re-downloads or rebuilds what is already installed.
    private static func mergeAddon(_ addonURL: URL, into dbURL: URL) -> Bool {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &handle,
                              SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let handle else { return false }
        defer { sqlite3_close(handle) }
        let escaped = addonURL.path.replacingOccurrences(
            of: "'", with: "''")
        let sql = """
        ATTACH '\(escaped)' AS addon;
        BEGIN;
        DELETE FROM entries WHERE EXISTS (
            SELECT 1 FROM addon.entries a
            WHERE a.code = entries.code AND a.word = entries.word);
        INSERT INTO entries (code, word, score, initials, flat)
            SELECT code, word, score, initials, flat FROM addon.entries;
        COMMIT;
        DETACH addon;
        """
        return sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK
    }

    private static func apply(_ payload: PatchPayload, to dbURL: URL) -> Bool {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READWRITE, nil)
                == SQLITE_OK, let handle else { return false }
        defer { sqlite3_close(handle) }
        guard sqlite3_exec(handle, "BEGIN", nil, nil, nil) == SQLITE_OK
        else { return false }
        var deleteStmt: OpaquePointer?
        var insertStmt: OpaquePointer?
        let prepared = sqlite3_prepare_v2(handle,
            "DELETE FROM entries WHERE code=? AND word=?", -1, &deleteStmt, nil)
            == SQLITE_OK
            && sqlite3_prepare_v2(handle,
            "INSERT INTO entries (code, word, score) VALUES (?,?,?)",
            -1, &insertStmt, nil) == SQLITE_OK
        guard prepared, deleteStmt != nil, insertStmt != nil else {
            sqlite3_finalize(deleteStmt)
            sqlite3_finalize(insertStmt)
            sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
            return false
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func bindDelete(_ code: String, _ word: String) -> Bool {
            sqlite3_reset(deleteStmt)
            sqlite3_bind_text(deleteStmt, 1, code, -1, transient)
            sqlite3_bind_text(deleteStmt, 2, word, -1, transient)
            return sqlite3_step(deleteStmt) == SQLITE_DONE
        }
        var ok = true
        for row in payload.deletes {
            guard row.count == 2, bindDelete(row[0], row[1]) else {
                ok = false; break
            }
        }
        if ok {
            for row in payload.upserts {
                guard row.count == 3, let score = Int32(row[2]),
                      bindDelete(row[0], row[1]) else {
                    ok = false; break
                }
                sqlite3_reset(insertStmt)
                sqlite3_bind_text(insertStmt, 1, row[0], -1, transient)
                sqlite3_bind_text(insertStmt, 2, row[1], -1, transient)
                sqlite3_bind_int(insertStmt, 3, score)
                guard sqlite3_step(insertStmt) == SQLITE_DONE else {
                    ok = false; break
                }
            }
        }
        sqlite3_finalize(deleteStmt)
        sqlite3_finalize(insertStmt)
        guard ok else {
            sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
            return false
        }
        return sqlite3_exec(handle, "COMMIT", nil, nil, nil) == SQLITE_OK
    }

    private static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func sha256(of fileURL: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = autoreleasepool {
                handle.readData(ofLength: 1 << 20)
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Stream-decompress a gzip file to disk in 256KB chunks.
    /// The input is memory-mapped and the output never sits in
    /// memory whole: the extended dictionary expands to 80MB,
    /// which the extension cannot afford to hold.
    private static func gunzip(_ source: URL, to destination: URL) -> Bool {
        guard let data = try? Data(
                contentsOf: source, options: .mappedIfSafe),
              data.count > 18
        else { return false }
        // Parse the gzip header to find the deflate stream.
        let head = [UInt8](data.prefix(65_536))
        guard head[0] == 0x1f, head[1] == 0x8b, head[2] == 8
        else { return false }
        let flags = head[3]
        var offset = 10
        if flags & 0x04 != 0 {  // FEXTRA
            guard offset + 2 <= head.count else { return false }
            offset += 2 + Int(head[offset])
                + (Int(head[offset + 1]) << 8)
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {
            // FNAME / FCOMMENT: zero-terminated.
            while offset < head.count, head[offset] != 0 {
                offset += 1
            }
            offset += 1
        }
        if flags & 0x02 != 0 { offset += 2 }  // FHCRC
        guard offset < data.count - 8 else { return false }

        guard FileManager.default.createFile(
            atPath: destination.path, contents: nil),
              let output = try? FileHandle(forWritingTo: destination)
        else { return false }
        defer { try? output.close() }

        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!,
            dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
            src_size: 0, state: nil)
        guard compression_stream_init(
            &stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
            == COMPRESSION_STATUS_OK
        else { return false }
        defer { compression_stream_destroy(&stream) }

        var outBuffer = [UInt8](repeating: 0, count: 262_144)
        var success = false
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?
                    .assumingMemoryBound(to: UInt8.self)
            else { return }
            stream.src_ptr = base.advanced(by: offset)
            // Exclude the 8-byte CRC/size trailer.
            stream.src_size = data.count - offset - 8
            while true {
                var produced = 0
                var status = COMPRESSION_STATUS_ERROR
                outBuffer.withUnsafeMutableBufferPointer { buffer in
                    stream.dst_ptr = buffer.baseAddress!
                    stream.dst_size = buffer.count
                    status = compression_stream_process(
                        &stream,
                        Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    produced = buffer.count - stream.dst_size
                    if produced > 0 {
                        output.write(Data(
                            bytes: buffer.baseAddress!,
                            count: produced))
                    }
                }
                if status == COMPRESSION_STATUS_END {
                    success = true
                    return
                }
                guard status == COMPRESSION_STATUS_OK,
                      produced > 0 || stream.src_size > 0
                else { return }
            }
        }
        return success
    }

    private static func isValidDictionary(at fileURL: URL) -> Bool {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(fileURL.path, &handle,
                              SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let handle
        else { return false }
        defer { sqlite3_close(handle) }
        var stmt: OpaquePointer?
        // Existence check only: count(*) scans the whole index of
        // a 768k-row dictionary for no benefit.
        guard sqlite3_prepare_v2(handle,
                "SELECT 1 FROM entries LIMIT 1",
                -1, &stmt, nil) == SQLITE_OK,
              let stmt
        else { return false }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    /// Swap a validated staging DB in for `id` on the main thread,
    /// keeping the old file as backup until the new one opens. On any
    /// failure the old DB is restored and reopened, and no version is
    /// recorded. Versions are recorded only after a successful open.
    private func swapInDictionary(stagingURL: URL, id: String,
                                  recordVersions: [String: String],
                                  completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.main.async { [self] in
            // Hold access across close/swap/reopen so a background
            // candidate query cannot step the connection being
            // closed. clearMemos and completion run after unlock:
            // memoLock must never be taken while holding access.
            var result: Result<Void, Error> =
                .failure(EngineError.badDictionary)
            var reopened = false
            access.lock()
            let destination = dictionaryURL(id: id)
            let backupURL = dictsURL.appendingPathComponent("\(id).backup.db")
            for stmt in stmtCache.values { sqlite3_finalize(stmt) }
            stmtCache.removeAll()
                queryCache.removeAll()
                pairWordCache.removeAll()
                assocCache.removeAll()
            pinyinCodeCache.removeAll()
            if let db { sqlite3_close(db) }
            db = nil
            do {
                try FileManager.default.createDirectory(
                    at: dictsURL, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: backupURL)
                let hadOld = FileManager.default.fileExists(
                    atPath: destination.path)
                if hadOld {
                    try FileManager.default.moveItem(
                        at: destination, to: backupURL)
                }
                do {
                    try FileManager.default.moveItem(
                        at: stagingURL, to: destination)
                } catch {
                    if hadOld {
                        try? FileManager.default.moveItem(
                            at: backupURL, to: destination)
                    }
                    throw error
                }
                if !openDictionaryLocked(id: id) {
                    try? FileManager.default.removeItem(at: destination)
                    if hadOld {
                        try? FileManager.default.moveItem(
                            at: backupURL, to: destination)
                        reopened = openDictionaryLocked(id: id)
                    }
                    result = .failure(EngineError.badDictionary)
                } else {
                try? FileManager.default.removeItem(at: backupURL)
                var versions = UserDefaults.standard
                    .dictionary(forKey: "dict_versions") as? [String: String] ?? [:]
                for (key, value) in recordVersions { versions[key] = value }
                UserDefaults.standard.set(versions, forKey: "dict_versions")
                reopened = true
                result = .success(())
                }
            } catch {
                reopened = openDictionaryLocked(id: id)
                result = .failure(error)
            }
            access.unlock()
            // After unlock: memoLock must never be taken while holding access.
            if reopened { FullPinyin.clearMemos() }
            completion(result)
        }
    }

    enum EngineError: LocalizedError {
        case badCatalog
        case badDictionary
        case noBaseDictionary
        case importBusy

        var errorDescription: String? {
            switch self {
            case .badCatalog: return "词库目录读取失败"
            case .badDictionary: return "词库文件校验失败"
            case .noBaseDictionary: return "请先导入基础词库"
            case .importBusy: return "正在导入词库，请稍候"
            }
        }
    }

    // MARK: - Dictionary queries

    /// Drop memoization caches (memory warning). They rebuild lazily.
    /// Not called on keyboard hide any more: the dictionary-derived
    /// caches stay valid, and learning invalidates only what it affects.
    func clearCaches() {
        access.lock(); defer { access.unlock() }
        queryCache.removeAll()
        pairWordCache.removeAll()
        assocCache.removeAll()
        pinyinCodeCache.removeAll()
    }

    private var stmtCache: [String: OpaquePointer] = [:]
    /// Raw dictionary rows (pre user-boost) memoized by query: the beam
    /// search re-asks for the same codes many times
    /// per keystroke, and prefix scans sort thousands of rows.
    private var queryCache = HalfEvictingCache<[(String, Int)]>(limit: 800)
    /// word -> dictionary codes, for the read-time phrase filter.
    /// Dictionary-derived: dropped with the other caches on swap
    /// and memory warning. Only touched under access.
    private var pinyinCodeCache: [String: [String]] = [:]

    private func cachedRows(_ key: String,
                            _ fetch: () -> [(String, Int)]) -> [(String, Int)] {
        if let hit = queryCache[key] { return hit }
        let rows = fetch()
        queryCache[key] = rows
        return rows
    }

    private func queryRange(sql: String, lower: String, upper: String,
                            limit: Int) -> [(String, Int)] {
        guard let db else { return [] }
        let stmt: OpaquePointer?
        if let cached = stmtCache[sql] {
            stmt = cached
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        } else {
            var prepared: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK
            else { return [] }
            stmt = prepared
            stmtCache[sql] = prepared
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, lower, -1, transient)
        sqlite3_bind_text(stmt, 2, upper, -1, transient)
        sqlite3_bind_int(stmt, 3, Int32(limit))
        var rows: [(String, Int)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cText = sqlite3_column_text(stmt, 0) {
                rows.append((String(cString: cText), Int(sqlite3_column_int(stmt, 1))))
            }
        }
        return rows
    }

    private func query(sql: String, bind: String, limit: Int) -> [(String, Int)] {
        guard let db else { return [] }
        let stmt: OpaquePointer?
        if let cached = stmtCache[sql] {
            stmt = cached
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        } else {
            var prepared: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK
            else { return [] }
            stmt = prepared
            stmtCache[sql] = prepared
        }
        sqlite3_bind_text(stmt, 1, bind, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_int(stmt, 2, Int32(limit))
        var rows: [(String, Int)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cText = sqlite3_column_text(stmt, 0) {
                rows.append((String(cString: cText), Int(sqlite3_column_int(stmt, 1))))
            }
        }
        return rows
    }

    private func queryRows3(sql: String, a: String, b: String,
                            c: String, limit: Int) -> [(String, Int, String)] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK
        else { return [] }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, a, -1, transient)
        sqlite3_bind_text(stmt, 2, b, -1, transient)
        sqlite3_bind_text(stmt, 3, c, -1, transient)
        sqlite3_bind_int(stmt, 4, Int32(limit))
        var rows: [(String, Int, String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let w = sqlite3_column_text(stmt, 0),
               let code = sqlite3_column_text(stmt, 2) {
                rows.append((String(cString: w),
                             Int(sqlite3_column_int(stmt, 1)),
                             String(cString: code)))
            }
        }
        return rows
    }

    private func queryRows(sql: String, bind: String,
                           limit: Int) -> [(String, Int, String)] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK
        else { return [] }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, bind, -1, transient)
        sqlite3_bind_int(stmt, 2, Int32(limit))
        var rows: [(String, Int, String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let w = sqlite3_column_text(stmt, 0),
               let c = sqlite3_column_text(stmt, 2) {
                rows.append((String(cString: w),
                             Int(sqlite3_column_int(stmt, 1)),
                             String(cString: c)))
            }
        }
        return rows
    }

    private func exact(_ code: String, limit: Int) -> [(String, Int)] {
        cachedRows("e|\(code)|\(limit)") {
            query(sql: "SELECT word, score FROM entries WHERE code = ? ORDER BY score DESC LIMIT ?",
                  bind: code, limit: limit)
        }
    }

    /// Best raw dictionary score for an exact code. Used to rank
    /// segmentations: a parse that is a real word beats one that is
    /// not. 0 when the dictionary has no row or is not open.
    func bestExactScore(for code: String) -> Int {
        guard !code.isEmpty else { return 0 }
        return locked { exact(code, limit: 1).first?.1 ?? 0 }
    }

    /// Bumped on every learning change; FullPinyin's per-buffer
    /// memo keys on it so learned words take effect immediately.
    private(set) var learningGeneration = 0

    func learnBigram(previous: String, next: String) {
        access.lock(); defer { access.unlock() }
        learningGeneration += 1
        guard !previous.isEmpty, !next.isEmpty, previous != next else { return }
        var row = bigrams[previous] ?? [:]
        row[next, default: 0] += 1
        // Prune with hysteresis (48 -> 32, 2200 -> 1800): pruning
        // exactly at the cap re-sorted the whole table on every
        // commit once it filled up, which read as "gets laggier the
        // longer I type".
        if row.count > 48 {
            row = Dictionary(uniqueKeysWithValues:
                row.sorted { $0.value > $1.value }.prefix(32).map { ($0.key, $0.value) })
        }
        bigrams[previous] = row
        assocCache[previous] = nil
        if bigrams.count > 2200 {
            bigrams = Dictionary(uniqueKeysWithValues:
                bigrams.sorted { ($0.value.values.max() ?? 0) > ($1.value.values.max() ?? 0) }
                    .prefix(1800).map { ($0.key, $0.value) })
            // Many rows dropped at once: forget everything derived.
                assocCache.removeAll()
        }
        schedulePersist()
    }

    /// Instant next-word suggestions after `word` is committed:
    /// learned user bigrams first, then dictionary collocations
    /// (entries starting with the word, remainder suggested),
    /// then common function words as filler.
    func associations(after word: String) -> [String] {
        access.lock(); defer { access.unlock() }
        if let hit = assocCache[word] { return hit }
        let result = computeAssociations(after: word)
        assocCache[word] = result
        return result
    }

    /// Memo for associations(after:): the result depends only on the
    /// dictionary and bigrams[word], so it is dropped when the
    /// dictionary changes, when learnBigram touches that word's row,
    /// or on a memory warning.
    private var assocCache = HalfEvictingCache<[String]>(limit: 300)

    private func computeAssociations(after word: String) -> [String] {
        var result: [String] = []
        func add(_ text: String) {
            let t = text.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, t != word, !result.contains(t) { result.append(t) }
        }
        if let row = bigrams[word] {
            for (next, _) in row.sorted(by: { $0.value > $1.value })
                .prefix(8) { add(next) }
        }
        if !word.isEmpty, let db {
            let sql = """
                SELECT word, score FROM entries
                WHERE word >= ? AND word < ? AND word != ?
                ORDER BY score DESC LIMIT 60
                """
            let stmt: OpaquePointer?
            if let cached = stmtCache[sql] {
                stmt = cached
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
            } else {
                var prepared: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &prepared, nil)
                    == SQLITE_OK {
                    stmtCache[sql] = prepared
                }
                stmt = prepared
            }
            if let stmt {
                let transient = unsafeBitCast(
                    -1, to: sqlite3_destructor_type.self)
                sqlite3_bind_text(stmt, 1, word, -1, transient)
                sqlite3_bind_text(stmt, 2, word + "\u{10FFFF}", -1, transient)
                sqlite3_bind_text(stmt, 3, word, -1, transient)
                while sqlite3_step(stmt) == SQLITE_ROW, result.count < 14 {
                    if let cText = sqlite3_column_text(stmt, 0) {
                        let entry = String(cString: cText)
                        if entry.hasPrefix(word) {
                            add(String(entry.dropFirst(word.count)))
                        }
                    }
                }
                sqlite3_reset(stmt)
            }
        }
        for filler in ["的", "了", "是", "在", "和", "就", "也", "都", "不", "有"] {
            if result.count >= 10 { break }
            add(filler)
        }
        return Array(result.prefix(14))
    }

    /// Personal frequency on top of the imported dictionary:
    /// recently used words count full, older habits fade.
    /// Refreshed once per candidate computation; userBoost runs per
    /// row and Date() per row was pure overhead.
    private var boostNow: TimeInterval = 0

    private func userBoost(_ word: String) -> Int {
        let count = min(userCounts[word] ?? 0, 30)
        guard count > 0 else { return 0 }
        // One pick should visibly move a word up; two or three put
        // it first. Front-load the first picks (1400, then 700),
        // then taper so one accidental pick cannot pin a word.
        let base = min(count, 3) * 1400
            + min(max(0, count - 3), 7) * 700
            + max(0, count - 10) * 200
        let last = lastLearned[word] ?? 0
        let ageDays = (boostNow - last) / 86400
        let factor = ageDays < 7 ? 1.0 : (ageDays < 30 ? 0.6 : 0.3)
        return Int(Double(base) * factor)
    }

    /// Long-press a candidate to forget its personal frequency.
    func resetFrequency(_ word: String) {
        access.lock(); defer { access.unlock() }
        userCounts.removeValue(forKey: word)
        lastLearned.removeValue(forKey: word)
        for code in Array(userPhrases.keys) {
            userPhrases[code]?.removeValue(forKey: word)
            if userPhrases[code]?.isEmpty == true {
                userPhrases.removeValue(forKey: code)
            }
        }
        bigrams.removeValue(forKey: word)
        for previous in Array(bigrams.keys) {
            bigrams[previous]?.removeValue(forKey: word)
            if bigrams[previous]?.isEmpty == true {
                bigrams.removeValue(forKey: previous)
            }
        }
        assocCache.removeAll()
        persistNow()
    }

    private var persistWork: DispatchWorkItem?

    /// Learning fires several times per commit (word + sentence parts
    /// + bigram); writing JSON + two UserDefaults dictionaries each
    /// time blocked the main thread. Coalesce into one write.
    private func schedulePersist() {
        persistWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persistNow() }
        persistWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// Serial queue for learning-table persistence: encoding and
    /// writing the (ever-growing) tables on the main thread 1s after
    /// every pause was a recurring hitch that worsened with use.
    private static let persistQueue =
        DispatchQueue(label: "shuangpin.persist", qos: .utility)

    private func persistNow() {
        access.lock(); defer { access.unlock() }
        persistWork?.cancel()
        persistWork = nil
        pruneLearningTables()
        // Snapshot value types, then encode/write off the main thread.
        let learnedSnapshot = lastLearned
        let bigramSnapshot = bigrams
        let countsSnapshot = userCounts
        let phrasesSnapshot = userPhrases
        let countsURL = userCountsURL
        let phrasesURL = userPhrasesURL
        Self.persistQueue.async {
            UserDefaults.standard.set(
                learnedSnapshot, forKey: "user_last_learned")
            UserDefaults.standard.set(
                bigramSnapshot, forKey: "bigram_counts")
            if let data = try? JSONEncoder().encode(countsSnapshot) {
                try? data.write(to: countsURL, options: .atomic)
            }
            if let data = try? JSONEncoder().encode(phrasesSnapshot) {
                try? data.write(to: phrasesURL, options: .atomic)
            }
        }
    }

    /// userCounts/lastLearned grew without bound (every distinct
    /// word ever picked), inflating every persist and lookup table.
    /// Keep the 3000 most recently learned words.
    private func pruneLearningTables() {
        guard userCounts.count > 4000 else { return }
        let keep = Set(lastLearned
            .sorted { $0.value > $1.value }
            .prefix(3000).map { $0.key })
        userCounts = userCounts.filter { keep.contains($0.key) }
        lastLearned = lastLearned.filter { keep.contains($0.key) }
        // Pruned words lose their boost: cached results are stale.
    }

    /// Learn the words inside a committed sentence (greedy longest
    /// dictionary match), so sentence picks also train word frequency.
    func learnSentence(_ text: String) {
        access.lock(); defer { access.unlock() }
        learningGeneration += 1
        guard text.count >= 3 else { return }
        let chars = Array(text)
        var previousWord = ""
        var i = 0
        while i < chars.count {
            var matched: String?
            for length in stride(from: min(4, chars.count - i), through: 2, by: -1) {
                let word = String(chars[i..<(i + length)])
                let rows = cachedRows("w|\(word)") {
                    query(
                        sql: "SELECT word, score FROM entries "
                            + "WHERE word = ? LIMIT ?",
                        bind: word, limit: 1)
                }
                if !rows.isEmpty { matched = word; break }
            }
            if let matched {
                if matched != text { learn(matched) }
                // Train the pair too: beam context and association
                // both read bigrams, and a picked sentence is the
                // clearest signal its words belong together.
                if !previousWord.isEmpty {
                    learnBigram(previous: previousWord, next: matched)
                }
                previousWord = matched
                i += matched.count
            } else {
                previousWord = ""
                i += 1
            }
        }
    }

    func learn(_ word: String) {
        access.lock(); defer { access.unlock() }
        learningGeneration += 1
        userCounts[word, default: 0] += 1
        lastLearned[word] = Date().timeIntervalSince1970
        schedulePersist()
    }

    /// Remember that `text` was picked for exactly `code`, so the
    /// same code offers it first next time even when the text is a
    /// composed sentence with no dictionary entry of its own.
    // MARK: - Full-pinyin queries
    // code is space-separated syllables ("ni hao"). initials keeps
    // not used.

    func exactPinyin(_ code: String, limit: Int) -> [(String, Int)] {
        guard !code.isEmpty else { return [] }
        return locked {
            query(sql: "SELECT word, score FROM entries WHERE code = ? ORDER BY score DESC LIMIT ?",
                  bind: code, limit: limit)
        }
    }

    /// Words whose next syllable starts with `tail`. Ranked by
    /// dictionary score, not by spelling order.
    func completePinyin(prefix: String, tail: String,
                        limit: Int) -> [(String, Int)] {
        let start = prefix.isEmpty ? tail : prefix + " " + tail
        let end = start + "{"
        return locked {
            queryRange(sql: "SELECT word, score FROM entries WHERE code >= ? AND code < ? ORDER BY score DESC LIMIT ?",
                       lower: start, upper: end, limit: limit)
        }
    }

    func abbreviation(_ tokens: [String], limit: Int) -> [(String, Int)] {
        guard !tokens.isEmpty else { return [] }
        let full = tokens.joined(separator: " ")
        let flat = tokens.map { Self.flatInitial($0) }.joined(separator: " ")
        return locked {
            var best: [String: Int] = [:]
            for row in query(sql: "SELECT word, score FROM entries WHERE initials = ? ORDER BY score DESC LIMIT ?",
                             bind: full, limit: limit) {
                best[row.0] = max(best[row.0] ?? 0, row.1)
            }
            // Always query flat too: typed z/s may mean zh/sh,
            // whose initials column differs from the typed letters.
            if true {
                for row in query(sql: "SELECT word, score FROM entries WHERE flat = ? ORDER BY score DESC LIMIT ?",
                                 bind: flat, limit: limit) {
                    best[row.0] = max(best[row.0] ?? 0, row.1)
                }
            }
            if let phrase = Self.abbreviationPhrases[flat] {
                best[phrase] = 90_000
            }
            // v/u are typed for ü. No row has flat v or u, so a
            // bare v would be an empty candidate list. Offer the
            // ü syllables (nv/lv) instead of nothing.
            if best.isEmpty, tokens.count == 1,
               tokens[0] == "v" || tokens[0] == "u" {
                for code in ["nv", "lv"] {
                    for row in exact(code, limit: 12) where row.0.count == 1 {
                        best[row.0] = max(best[row.0] ?? 0, row.1)
                    }
                }
            }
            let boosts = Self.abbreviationBoosts[flat] ?? [:]
            return best.map { ($0.key, $0.value + (boosts[$0.key] ?? 0)) }
                .sorted { $0.1 > $1.1 }
                .prefix(limit).map { $0 }
        }
    }

    static func isAbbreviationKey(_ key: String) -> Bool {
        key.split(separator: " ").allSatisfy {
            $0.count == 1 || ["zh", "ch", "sh"].contains(String($0))
        }
    }

    /// Learned phrases for a pinyin code or abbreviation key,
    /// highest count first.
    func learnedPhrases(for key: String) -> [(String, Int)] {
        locked {
            (mergedPhrases(for: key) ?? [:])
                .sorted { $0.value > $1.value }
                .map { ($0.key, 100_000 + $0.value * 1000) }
        }
    }

    /// Mixed reading: some units are full syllables, the rest are
    /// initials. Matches dictionary rows whose initials fit and
    /// whose syllables match every full-syllable unit in place.
    /// Returns word, score and the dictionary pinyin code. The code
    /// is what learning stores; the unit text is not a pinyin code.
    func mixed(units: [(text: String, isSyllable: Bool)],
               limit: Int) -> [(String, Int, String)] {
        let flat = units.map {
            $0.isSyllable
                ? Self.abbreviationKey(forPinyin: $0.text) ?? $0.text
                : Self.flatInitial($0.text)
        }.joined(separator: " ")
        var leading: [String] = []
        for unit in units {
            if unit.isSyllable { leading.append(unit.text) }
            else { break }
        }
        let prefix = leading.joined(separator: " ")
        return locked {
            let rows: [(String, Int, String)]
            if prefix.isEmpty {
                // No leading syllable: push every determined
                // syllable into a GLOB so the database drops
                // mismatches instead of a flat slice cut at 200.
                // bu+c+yong -> flat 'b c y', code GLOB 'bu * yong'.
                let glob = units.map {
                    $0.isSyllable ? $0.text : "*"
                }.joined(separator: " ")
                rows = queryRows3(
                    sql: "SELECT word, score, code FROM entries WHERE flat = ? AND code GLOB ? AND ? = '' ORDER BY score DESC LIMIT ?",
                    a: flat, b: glob, c: "",
                    limit: max(limit * 4, 40))
            } else {
                let start = prefix + " "
                rows = queryRows3(
                    sql: "SELECT word, score, code FROM entries WHERE code >= ? AND code < ? AND flat = ? ORDER BY score DESC LIMIT ?",
                    a: start, b: start + "{", c: flat,
                    limit: max(limit * 10, 80))
            }
            var best: [String: (Int, String)] = [:]
            for row in rows {
                let syllables = row.2.split(separator: " ").map(String.init)
                guard syllables.count == units.count else { continue }
                var ok = true
                for (unit, syllable) in zip(units, syllables)
                where unit.isSyllable && unit.text != syllable {
                    ok = false; break
                }
                if ok, best[row.0] == nil || best[row.0]!.0 < row.1 {
                    best[row.0] = (row.1, row.2)
                }
            }
            return best.map { ($0.key, $0.value.0, $0.value.1) }
                .sorted { $0.1 > $1.1 }.prefix(limit).map { $0 }
        }
    }

    func pinyinSentences(_ code: String) -> [(String, Int)] {
        let syllables = code.split(separator: " ").map(String.init)
        guard syllables.count >= 2 else { return [] }
        return locked { beamSentences(syllables) }
    }

    func pinyinCodes(forWord word: String) -> [String] {
        locked { cachedPinyinCodes(word) }
    }

    private func cachedPinyinCodes(_ word: String) -> [String] {
        if let hit = pinyinCodeCache[word] { return hit }
        let codes = query(sql: "SELECT code, score FROM entries WHERE word = ? ORDER BY score DESC LIMIT ?",
                          bind: word, limit: 16).map { $0.0 }
        if pinyinCodeCache.count >= 256 { pinyinCodeCache.removeAll() }
        pinyinCodeCache[word] = codes
        return codes
    }

    private static func flatInitial(_ token: String) -> String {
        switch token {
        case "zh": return "z"
        case "ch": return "c"
        case "sh": return "s"
        default: return token
        }
    }

    /// Chat phrases keyed by flat initials.
    private static let abbreviationPhrases: [String: String] = [
        "x t": "系统", "w f l": "我服了", "s l m": "睡了吗",
        "d y x": "等一下", "n s s": "你说啥",
        "n z g s m": "你在干什么", "n z g m": "你在干嘛",
        "n z n": "你在哪", "w b z d": "我不知道",
        "m s m": "没什么", "z m l": "怎么了", "w s m": "为什么",
        "z m b": "怎么办", "w x n l": "我想你了",
        "c f l m": "吃饭了吗", "w a n": "我爱你",
        "d b q": "对不起", "m g x": "没关系",
        "m s d": "马上到", "w d l": "我到了", "n d l m": "你到了吗",
        "n h m": "你好吗", "x x n": "谢谢你",
    ]

    private static let abbreviationBoosts: [String: [String: Int]] = [
        "n h": ["你好": 800],
        "w m": ["我们": 400],
        "b j": ["北京": 400],
        "x x": ["谢谢": 200],
        "s m": ["什么": 400],
        "z m": ["怎么": 400],
        "k y": ["可以": 200],
        "m y": ["没有": 200],
    ]

    private func beamSentences(_ syllables: [String]) -> [(String, Int)] {
        let n = syllables.count
        var dp: [[(Int, String, String)]] = Array(repeating: [], count: n + 1)
        dp[0] = [(0, "", "")]
        var rowsBySpan: [String: [(String, Int)]] = [:]
        func rows(_ i: Int, _ length: Int) -> [(String, Int)] {
            let key = "\(i)|\(length)"
            if let hit = rowsBySpan[key] { return hit }
            let code = syllables[i..<(i + length)].joined(separator: " ")
            let got = exact(code, limit: 8).map {
                ($0.0, $0.1 + userBoost($0.0) - 8500
                    + min(max(0, $0.0.count - 1), 2) * 2000)
            }
            rowsBySpan[key] = got
            return got
        }
        for i in 0..<n {
            for length in 1...min(4, n - i) {
                let got = rows(i, length)
                for current in dp[i] {
                    for row in got {
                        dp[i + length].append((
                            current.0 + row.1, current.1 + row.0, row.0))
                    }
                }
            }
            if i + 1 <= n {
                dp[i + 1] = Array(dp[i + 1].sorted { $0.0 > $1.0 }.prefix(40))
            }
        }
        var seen = Set<String>()
        return dp[n].map { ($0.0 + userBoost($0.1), $0.1) }
            .sorted { $0.0 > $1.0 }
            .filter { !$0.1.isEmpty && seen.insert($0.1).inserted }
            .prefix(5).map { ($0.1, $0.0) }
    }

    /// Abbreviation key for a full-pinyin code: "ni hao" -> "n h".
    /// zh/ch/sh fold to z/c/s so both typings share one memory.
    static func abbreviationKey(forPinyin code: String) -> String? {
        let parts = code.split(separator: " ").map(String.init)
        guard parts.count >= 1, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        return parts.map { syllable in
            for digraph in ["zh", "ch", "sh"]
            where syllable.hasPrefix(digraph) {
                return String(digraph.first!)
            }
            return String(syllable.first!)
        }.joined(separator: " ")
    }


    /// Phrases learned under either key form (pinyin code or
    /// abbreviation key), merged taking the higher count, so
    /// nihao and nh share one memory.
    private func mergedPhrases(
        for key: String
    ) -> [String: Int]? {
        var merged = userPhrases[key] ?? [:]
        if !Self.isAbbreviationKey(key) {
            // Read-time filter for already-polluted exact keys:
            // a dictionary word learned under a code that is not
            // its own （牛逼 picked by abbreviation)
            // must not resurface. Sentences with no dictionary
            // code （午安安） stay.
            merged = merged.filter { text, _ in
                let codes = cachedPinyinCodes(text)
                return codes.isEmpty || codes.contains(key)
            }
        }
        let alternate: String?
        if Self.isAbbreviationKey(key) {
            alternate = nil
        } else {
            alternate = Self.abbreviationKey(forPinyin: key)
        }
        if let alternate, let phrases = userPhrases[alternate] {
            // The abbreviation key is lossy: only a word whose
            // own dictionary code is this exact code crosses over,
            // so nh-learned 你好 still leads nihao and nb-learned
            // 牛逼 does not lead nabian.
            for (text, count) in phrases {
                let codes = cachedPinyinCodes(text)
                guard codes.contains(key) else { continue }
                merged[text] = max(merged[text] ?? 0, count)
            }
        }
        return merged.isEmpty ? nil : merged
    }

    /// Whether a phrase may be stored under an exact code:
    /// dictionary words only under their own code, sentences
    /// with no dictionary entry anywhere.
    func canLearnPhrase(_ text: String,
                        underExactCode code: String) -> Bool {
        locked {
            let codes = cachedPinyinCodes(text)
            return codes.isEmpty || codes.contains(code)
        }
    }

    func learnPhrase(code: String, text: String) {
        access.lock(); defer { access.unlock() }
        learningGeneration += 1
        guard code.count >= 2, !text.isEmpty, text != code else { return }
        userPhrases[code, default: [:]][text, default: 0] += 1
        // Dual-write the other key form so full pinyin and
        // abbreviation picks recognize each other. Polyphonic
        // words get every dictionary code, not only the top one.
        if Self.isAbbreviationKey(code) {
            for pinyin in cachedPinyinCodes(text) {
                userPhrases[pinyin, default: [:]][text,
                    default: 0] += 1
            }
        } else if let abbrKey = Self.abbreviationKey(forPinyin: code) {
            userPhrases[abbrKey, default: [:]][text,
                default: 0] += 1
        }
        if let row = userPhrases[code], row.count > 10 {
            userPhrases[code] = Dictionary(uniqueKeysWithValues:
                row.sorted { $0.value > $1.value }.prefix(10)
                    .map { ($0.key, $0.value) })
        }
        if userPhrases.count > 3000 {
            let keep = userPhrases
                .sorted { ($0.value.values.max() ?? 0)
                    > ($1.value.values.max() ?? 0) }
                .prefix(2500)
            userPhrases = Dictionary(uniqueKeysWithValues:
                keep.map { ($0.key, $0.value) })
        }
        // FullPinyin memo keys on learningGeneration, bumped above.
        schedulePersist()
    }

    /// Flush debounced learning persistence now (keyboard going
    /// away): the 1s debounce otherwise loses the last picks if
    /// the extension process is reaped before it fires.
    func flushLearning() {
        access.lock(); defer { access.unlock() }
        if persistWork != nil { persistNow() }
    }
}

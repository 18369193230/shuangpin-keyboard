import Compression
import CryptoKit
import Foundation
import SQLite3

struct Candidate {
    let text: String
    /// How many typed letters selecting this candidate consumes.
    let consumed: Int
    let score: Int
    /// Natural-code code this candidate was picked under, for
    /// phrase learning. Empty for raw-letter English candidates.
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

/// A memoized candidate list plus everything its computation read from
/// the user's learning state, so learning a word only drops the entries
/// that could actually have changed (hash values; a collision can only
/// cause an unneeded recompute, never a stale result).
private struct CachedCandidates {
    let result: [Candidate]
    /// Words whose personal boost was consulted.
    let words: Set<Int>
    /// Previous words whose bigram row was consulted.
    let prevs: Set<Int>
    /// Codes whose learned phrases were consulted.
    let codes: Set<Int>
    /// Earliest time a consulted word's recency factor changes.
    let expiry: TimeInterval
}

/// Natural-code double pinyin engine backed by an imported SQLite dictionary.
/// Codes are two letters per syllable, so a buffer splits cleanly into pairs.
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
        // only under natural-code keys, invisible to abbreviation
        // pattern reads. Backfill pattern keys (max count, old keys
        // kept). Pure CPU, no SQL.
        var migratedPhrases = false
        for (code, phrases) in userPhrases
        where !code.contains("?") && !code.contains("[") {
            guard let pattern = Self.patternKey(
                forNaturalCode: code) else { continue }
            for (text, count) in phrases
            where (userPhrases[pattern]?[text] ?? 0) < count {
                userPhrases[pattern, default: [:]][text] = count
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
        // is still offered and replaces it); the double-pinyin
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
        candidateCache.removeAll()
        queryCache.removeAll()
        fuzzyCache.removeAll()
        pairWordCache.removeAll()
        shortPrefixCache.removeAll()
        assocCache.removeAll()
        naturalCodeCache.removeAll()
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
                // This branch has no addon packs (no adult dictionary).
                let dictionaries = catalog.dictionaries.filter { !$0.isAddon }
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
            candidateCache.removeAll()
            queryCache.removeAll()
            fuzzyCache.removeAll()
            pairWordCache.removeAll()
            shortPrefixCache.removeAll()
            assocCache.removeAll()
            naturalCodeCache.removeAll()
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
        candidateCache.removeAll()
        queryCache.removeAll()
        fuzzyCache.removeAll()
        pairWordCache.removeAll()
        assocCache.removeAll()
        naturalCodeCache.removeAll()
    }

    private var stmtCache: [String: OpaquePointer] = [:]
    /// Raw dictionary rows (pre user-boost) memoized by query: the beam
    /// search and fuzzy correction re-ask for the same codes many times
    /// per keystroke, and prefix scans sort thousands of rows.
    private var queryCache = HalfEvictingCache<[(String, Int)]>(limit: 800)
    /// word -> dictionary codes, for the read-time phrase filter.
    /// Dictionary-derived: dropped with the other caches on swap
    /// and memory warning. Only touched under access.
    private var naturalCodeCache: [String: [String]] = [:]

    private func cachedRows(_ key: String,
                            _ fetch: () -> [(String, Int)]) -> [(String, Int)] {
        if let hit = queryCache[key] { return hit }
        let rows = fetch()
        queryCache[key] = rows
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

    /// All single characters for the first syllable, for 单字 tab.
    func singleCharacters(for buffer: String) -> [Candidate] {
        access.lock(); defer { access.unlock() }
        let code = String(buffer.prefix(2))
        return exact(code, limit: 200)
            .filter { $0.0.count == 1 }
            .map { ($0.0, $0.1 + userBoost($0.0)) }
            .sorted { $0.1 > $1.1 }
            .map { Candidate(text: $0.0, consumed: 2, score: $0.1) }
    }

    /// Read-only: words for the buffer's leading 1-4 syllables (never
    /// the whole buffer), up to limit per prefix length, longest
    /// prefix first, personal boost applied like the strip's partial
    /// words. The strip's candidates(for:) keeps only 8 per length;
    /// the expanded panel's 全部 tab appends these so every single
    /// character of the first syllable shows. Does not change
    /// candidates(for:) or any cache it uses.
    func prefixPartialCandidates(for buffer: String, limit: Int) -> [Candidate] {
        access.lock(); defer { access.unlock() }
        let syllables = buffer.count / 2
        guard syllables >= 2 else { return [] }
        var result: [Candidate] = []
        for length in stride(from: min(4, syllables - 1), through: 1, by: -1) {
            let code = String(buffer.prefix(length * 2))
            let rows = exact(code, limit: limit)
                .map { ($0.0, $0.1 + userBoost($0.0)) }
                .sorted { $0.1 > $1.1 }
            for row in rows {
                result.append(Candidate(
                    text: row.0, consumed: length * 2, score: row.1))
            }
        }
        return result
    }


    // MARK: - Abbreviation （简拼） pattern candidates

    /// Rows whose code matches a GLOB pattern, e.g. "n?h?" for nh
    /// （你好） and "[zv]?[su]?" for zs （这是/只是/暂时…): one query
    /// covers every flat/retroflex reading of the initials, ranked
    /// together by score. codeLength is units * 2.
    private func patternRows(_ pattern: String, codeLength: Int,
                             limit: Int) -> [(String, Int)] {
        cachedRows("a|\(pattern)|\(limit)") {
            guard let db else { return [] }
            // Range-bound by the literal prefix so idx_code can
            // seek instead of scanning the whole dictionary
            // (768k rows on the extended dict made typing lag
            // on iPhone 13). Patterns starting with a class
            // ([zv]?) get two ranges via the first letters.
            let sql = """
                SELECT word, score FROM entries
                WHERE code >= ? AND code < ?
                  AND length(code) = ? AND code GLOB ?
                ORDER BY score DESC LIMIT ?
                """
            let stmt: OpaquePointer?
            if let cached = stmtCache[sql] {
                stmt = cached
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
            } else {
                var prepared: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil)
                        == SQLITE_OK else { return [] }
                stmt = prepared
                stmtCache[sql] = prepared
            }
            let transient = unsafeBitCast(
                -1, to: sqlite3_destructor_type.self)
            func runQuery(lower: String, upper: String)
                -> [(String, Int)] {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_text(stmt, 1, lower, -1, transient)
                sqlite3_bind_text(stmt, 2, upper, -1, transient)
                sqlite3_bind_int(stmt, 3, Int32(codeLength))
                sqlite3_bind_text(stmt, 4, pattern, -1, transient)
                sqlite3_bind_int(stmt, 5, Int32(limit))
                var rows: [(String, Int)] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let cText = sqlite3_column_text(stmt, 0) {
                        rows.append((String(cString: cText),
                                     Int(sqlite3_column_int(stmt, 1))))
                    }
                }
                return rows
            }
            var prefix = ""
            for ch in pattern {
                if ch == "?" || ch == "[" { break }
                prefix.append(ch)
            }
            if prefix.isEmpty, pattern.hasPrefix("["),
               let close = pattern.firstIndex(of: "]") {
                // Class first unit ([ci]?): one narrow range per
                // letter, merged. A single c...i range scanned
                // seven initials' rows.
                let letters = pattern[
                    pattern.index(after: pattern.startIndex)..<close]
                var best: [String: Int] = [:]
                for letter in letters {
                    let lower = String(letter)
                    let upper = String(UnicodeScalar(
                        letter.unicodeScalars.first!.value + 1)!)
                    for row in runQuery(lower: lower, upper: upper) {
                        best[row.0] = max(best[row.0] ?? 0, row.1)
                    }
                }
                return best.map { ($0.key, $0.value) }
                    .sorted { $0.1 > $1.1 }
                    .prefix(limit).map { $0 }
            }
            let upper = prefix.isEmpty ? "{" : prefix + "{"
            let rows = runQuery(lower: prefix, upper: upper)
            return rows
        }
    }

    /// Split a pattern into per-syllable units: an exact unit is
    /// two code letters ("ni"), an initial unit is a letter or a
    /// flat/retroflex class plus "?" ("n?", "[zv]?").
    static func patternUnits(_ pattern: String) -> [String] {
        var units: [String] = []
        var rest = Substring(pattern)
        while !rest.isEmpty {
            if rest.first == "[",
               let close = rest.firstIndex(of: "]") {
                let end = rest.index(after: close)
                let after = end < rest.endIndex
                    ? rest.index(after: end) : end
                units.append(String(rest[..<after]))
                rest = rest[after...]
            } else {
                units.append(String(rest.prefix(2)))
                rest = rest.dropFirst(2)
            }
        }
        return units
    }

    /// Candidates for an abbreviation/mixed pattern: one unit per
    /// syllable ("n?h?" = nh, "nihkm?" = nihao+m, "[zv]?[su]?" =
    /// zs with flat/retroflex mixed). Exact pattern words first,
    /// then a beam sentence over the units for long input, then
    /// partial words. Candidate.consumed counts units; the caller
    /// maps units back to typed letters. engineCode carries the
    /// pattern itself so phrase learning is keyed by the
    /// abbreviation typed.
    func patternCandidates(pattern: String,
                           includeSentences: Bool = true) -> [Candidate] {
        access.lock(); defer { access.unlock() }
        let unitStrings = Self.patternUnits(pattern)
        let units = unitStrings.count
        guard units >= 1 else { return [] }
        var result: [Candidate] = []
        var seen = Set<String>()
        func add(_ text: String, _ consumedUnits: Int, _ score: Int) {
            let key = "\(text)|\(consumedUnits)"
            guard seen.insert(key).inserted else { return }
            result.append(Candidate(
                text: text, consumed: consumedUnits, score: score,
                engineCode: unitStrings.prefix(consumedUnits).joined()))
        }
        func boosted(_ rows: [(String, Int)]) -> [(String, Int)] {
            rows.map { ($0.0, $0.1 + userBoost($0.0)) }
                .sorted { $0.1 > $1.1 }
        }
        trackCodes.insert(pattern.hashValue)
        if let phrases = mergedPhrases(for: pattern) {
            for (text, count) in phrases
                .sorted(by: { $0.value > $1.value }).prefix(3) {
                add(text, units, 100_000 + count)
            }
        }
        // A few chat-common phrases raw dictionary scores bury
        // under abbreviation collisions (nh: 女孩/你会 above 你好）.
        let boosts = Self.abbreviationBoosts[pattern] ?? [:]
        let exactRows = Array(
            boosted(patternRows(pattern, codeLength: units * 2,
                                limit: 60))
                .map { ($0.0, $0.1 + (boosts[$0.0] ?? 0)) }
                .sorted { $0.1 > $1.1 }
                .prefix(30))
        // Chat-common phrases first: behind ten exact rows they
        // were invisible (slm 睡了吗 under 所罗门/死了吗/...).
        for phrase in Self.abbreviationPhrases[pattern] ?? [] {
            add(phrase, units, 90_000)
        }
        // Five exact rows, then beam sentences, then the rest:
        // ten exact rows buried every sentence candidate.
        for row in exactRows.prefix(units >= 3 ? 5 : 30) {
            add(row.0, units, row.1)
        }
        if units >= 2, includeSentences {
            for sentence in patternSentences(pattern).prefix(5) {
                add(sentence.0, units, sentence.1)
            }
        }
        if units >= 3 {
            for row in exactRows.dropFirst(5) {
                add(row.0, units, row.1)
            }
        }
        if units >= 2 {
            for length in stride(
                from: min(4, units - 1), through: 1, by: -1) {
                let sub = unitStrings.prefix(length).joined()
                for row in boosted(patternRows(
                    sub, codeLength: length * 2, limit: 16)).prefix(8) {
                    add(row.0, length, row.1)
                }
            }
        }
        return Array(result.prefix(60))
    }

    private static let abbreviationPhrases: [String: [String]] = [
        "n?[zv]?g?[su]?m?": ["你在干什么"],
        "n?[zv]?g?m?": ["你在干嘛"],
        "n?z?n?l?": ["你在哪"],
        "w?b?[zv]?d?": ["我不知道"],
        "m?[su]?m?": ["没什么"],
        "[zv]?m?l?": ["怎么了"],
        "w?[su]?m?": ["为什么"],
        "[zv]?m?b?": ["怎么办"],
        "w?x?n?l?": ["我想你了"],
        "[ci]?f?l?m?": ["吃饭了吗"],
        "[su]?l?m?": ["睡了吗"],
        "w?a?n?": ["我爱你"],
        "d?b?q?": ["对不起"],
        "w?f?l?": ["我服了"],
        "m?g?x?": ["没关系"],
        "d?y?x?": ["等一下"],
        "m?[su]?d?": ["马上到"],
        "w?d?l?": ["我到了"],
        "n?d?l?m?": ["你到了吗"],
        "n?h?m?": ["你好吗"],
        "x?x?n?": ["谢谢你"],
        // niss (ni + s + s) and nss: 你说啥 is absent from the
        // standard dictionary and buried at rank ~15 even in the
        // extended one; beam segments （说啥/啥） are cut from the
        // pool, so importing the big dictionary does not fix it.
        "ni[su]?[su]?": ["你说啥"],
        "n?[su]?[su]?": ["你说啥"],
    ]

    private static let abbreviationBoosts: [String: [String: Int]] = [
        "n?h?": ["你好": 400],
        "x?x?": ["谢谢": 100],
        "x?t?": ["系统": 800],
        "[zv]?t?": ["昨天": 600],
        "l?[su]?": ["老师": 900],
        "j?[su]?": ["结束": 900],
        "d?n?": ["电脑": 400],
        "[su]?j?": ["手机": 400],
        "[zv]?d?l?": ["知道了": 800],
    ]

    /// Beam sentence over abbreviation units, mirroring
    /// bestSentences: word rows per segment length, pair bonuses
    /// for dictionary phrases and learned bigrams.
    private func patternSentences(
        _ pattern: String
    ) -> [(String, Int)] {
        let unitStrings = Self.patternUnits(pattern)
        let units = unitStrings.count
        // (capped score, text, last segment, raw score sum). The
        // cap flattens most segment scores to the same value, so
        // ties are broken by the uncapped sum instead of by
        // generation order.
        var dp: [[(Int, String, String, Int)]] = Array(
            repeating: [], count: units + 1)
        dp[0] = [(0, "", "", 0)]
        var pairMemo: [String: Int] = [:]
        for i in 0..<units {
            var rowsByLength: [Int: [(String, Int, Int)]] = [:]
            for length in 1...4 where i + length <= units {
                let sub = unitStrings[i..<(i + length)].joined()
                rowsByLength[length] = Array(
                    patternRows(sub, codeLength: length * 2, limit: 32)
                        .map { ($0.0, min($0.1, 5700)
                            + userBoost($0.0) - 8500, $0.1) }
                        .sorted {
                            if $0.1 != $1.1 { return $0.1 > $1.1 }
                            return $0.2 > $1.2
                        }.prefix(12))
            }
            for current in dp[i] {
                for length in 1...4 {
                    let j = i + length
                    if j > units { break }
                    for row in rowsByLength[length] ?? [] {
                        var bonus = 0
                        if !current.2.isEmpty {
                            let pairKey = current.2 + "\u{1}" + row.0
                            if let memo = pairMemo[pairKey] {
                                bonus = memo
                            } else {
                                if isDictionaryWord(current.2 + row.0) {
                                    bonus += 2500
                                }
                                trackPrevs.insert(current.2.hashValue)
                                if let count = bigrams[current.2]?[row.0] {
                                    bonus += min(count, 4) * 700
                                }
                                pairMemo[pairKey] = bonus
                            }
                        }
                        dp[j].append((current.0 + row.1 + bonus,
                                      current.1 + row.0, row.0,
                                      current.3 + row.2))
                    }
                }
            }
            if i + 1 <= units {
                dp[i + 1] = Array(dp[i + 1]
                    .sorted {
                        if $0.0 != $1.0 { return $0.0 > $1.0 }
                        return $0.3 > $1.3
                    }.prefix(40))
            }
        }
        var seen = Set<String>()
        return dp[units]
            .map { ($0.0 + userBoost($0.1), $0.1, $0.3) }
            .sorted {
                if $0.0 != $1.0 { return $0.0 > $1.0 }
                return $0.2 > $1.2
            }.filter {
                !$0.1.isEmpty && seen.insert($0.1).inserted
            }.prefix(5).map { ($0.1, $0.0) }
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

    /// Prefix scans for 1-2 letter codes touch the largest slices of the
    /// dictionary (every code starting with 'n', 'ni', ...) and are the
    /// most expensive queries, hit by the first letters of every new
    /// composition. There are at most a few hundred distinct keys and the
    /// rows are raw dictionary rows (no personal boost), so they are kept
    /// outside the bounded caches: clearCaches() leaves them alone and
    /// only a dictionary change (openDictionary) drops them.
    private var shortPrefixCache: [String: [(String, Int)]] = [:]

    private func prefix(_ code: String, limit: Int,
                        singleCharacterOnly: Bool = false) -> [(String, Int)] {
        if code.count <= 2 {
            let key = "\(code)|\(limit)|\(singleCharacterOnly)"
            if let hit = shortPrefixCache[key] { return hit }
            let rows = prefixUncached(code, limit: limit,
                                      singleCharacterOnly: singleCharacterOnly)
            shortPrefixCache[key] = rows
            return rows
        }
        return cachedRows("p|\(code)|\(limit)|\(singleCharacterOnly)") {
            prefixUncached(code, limit: limit,
                           singleCharacterOnly: singleCharacterOnly)
        }
    }

    private func prefixUncached(_ code: String, limit: Int,
                                singleCharacterOnly: Bool = false) -> [(String, Int)] {
        // Range scan on the code index: [code, code + "{") covers all completions.
        guard let db else { return [] }
        // The single-character variant filters in SQL, not after LIMIT:
        // high-scored multi-character addon words (aiye 爱液) would
        // otherwise fill the whole page and leave nothing to show.
        let sql = singleCharacterOnly ? """
            SELECT word, score FROM entries
            WHERE code >= ? AND code < ? AND code != ?
              AND length(code) = 2 AND length(word) = 1
            ORDER BY score DESC LIMIT ?
            """ : """
            SELECT word, score FROM entries
            WHERE code >= ? AND code < ? AND code != ?
            ORDER BY score DESC LIMIT ?
            """
        // Cached statement: prefix runs every keystroke, re-preparing
        // the SQL each time was wasted main-thread work.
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
        sqlite3_bind_text(stmt, 1, code, -1, transient)
        sqlite3_bind_text(stmt, 2, code + "{", -1, transient)
        sqlite3_bind_text(stmt, 3, code, -1, transient)
        sqlite3_bind_int(stmt, 4, Int32(limit))
        var rows: [(String, Int)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cText = sqlite3_column_text(stmt, 0) {
                rows.append((String(cString: cText), Int(sqlite3_column_int(stmt, 1))))
            }
        }
        return rows
    }

    // MARK: - Candidates

    private var candidateCache = HalfEvictingCache<CachedCandidates>(limit: 250)
    /// Bumped on every learning change; FullPinyin's per-buffer
    /// memo keys on it so learned words take effect immediately.
    private(set) var learningGeneration = 0
    private var fuzzyCache = HalfEvictingCache<[(String, Int)]>(limit: 250)

    // What the computation in flight has read from the learning state
    // (see CachedCandidates). Nested candidates(for:) calls (odd
    // buffers reuse the even prefix) fold their reads into the outer one.
    private var trackDepth = 0
    private var trackWords = Set<Int>()
    private var trackPrevs = Set<Int>()
    private var trackCodes = Set<Int>()
    private var trackExpiry = TimeInterval.infinity

    func candidates(for buffer: String) -> [Candidate] {
        access.lock(); defer { access.unlock() }
        let now = Date().timeIntervalSince1970
        if let cached = candidateCache[buffer] {
            // Still valid unless a consulted word's age bracket
            // (7d / 30d recency factor) has rolled over since.
            if now < cached.expiry {
                if trackDepth > 0 {
                    trackWords.formUnion(cached.words)
                    trackPrevs.formUnion(cached.prevs)
                    trackCodes.formUnion(cached.codes)
                    trackExpiry = min(trackExpiry, cached.expiry)
                }
                return cached.result
            }
            candidateCache[buffer] = nil
        }
        boostNow = now
        let outerWords = trackWords
        let outerPrevs = trackPrevs
        let outerCodes = trackCodes
        let outerExpiry = trackExpiry
        trackWords = []
        trackPrevs = []
        trackCodes = []
        trackExpiry = .infinity
        trackDepth += 1
        let result = computeCandidates(for: buffer)
        trackDepth -= 1
        let entry = CachedCandidates(
            result: result, words: trackWords, prevs: trackPrevs,
            codes: trackCodes, expiry: trackExpiry)
        candidateCache[buffer] = entry
        if trackDepth > 0 {
            trackWords = outerWords.union(entry.words)
            trackPrevs = outerPrevs.union(entry.prevs)
            trackCodes = outerCodes.union(entry.codes)
            trackExpiry = min(outerExpiry, entry.expiry)
        } else {
            trackWords = []
            trackPrevs = []
            trackCodes = []
            trackExpiry = .infinity
        }
        return result
    }

    private func computeCandidates(for buffer: String) -> [Candidate] {
        guard !buffer.isEmpty else { return [] }
        var result: [Candidate] = []
        var seen = Set<String>()
        func add(_ text: String, _ consumed: Int, _ score: Int) {
            let key = "\(text)|\(consumed)"
            guard !seen.contains(key) else { return }
            seen.insert(key)
            result.append(Candidate(text: text, consumed: consumed, score: score))
        }
        func boosted(_ rows: [(String, Int)]) -> [(String, Int)] {
            rows.map { ($0.0, $0.1 + userBoost($0.0)) }
                .sorted { $0.1 > $1.1 }
        }

        // What the user picked for this exact code before comes
        // first: it is the strongest signal there is, and for a
        // picked sentence that is not a dictionary entry it is the
        // only path by which the pick can ever resurface.
        trackCodes.insert(buffer.hashValue)
        if let phrases = mergedPhrases(for: buffer) {
            for (text, count) in phrases
                .sorted(by: { $0.value > $1.value }).prefix(3) {
                add(text, buffer.count, 100_000 + count)
            }
        }

        let syllables = buffer.count / 2
        if buffer.count % 2 == 0 {
            let exactRows = Array(boosted(exact(buffer, limit: 60)).prefix(30))
            // Adjacent-key typo correction (nihj / nihl -> 你好). Fuzzy
            // rows get NO personal-frequency boost and are capped below
            // the best exact match: a frequently picked 和 (he) must
            // never outrank the exact 呢 for ne.
            var fuzzyRows = fuzzy(buffer)
            if let bestExact = exactRows.first?.1 {
                fuzzyRows = fuzzyRows.map { ($0.0, min($0.1, bestExact - 1)) }
            }
            let sentences = syllables >= 2 ? bestSentences(buffer) : []
            if syllables >= 3 {
                // Exact whole words first, then beam sentences, then
                // typo corrections. Putting sentences first let a
                // beam-assembled 级不住 outrank the dictionary's exact
                // 记不住 (4218) for jibuvu: a segmentation guess must
                // never beat a word the dictionary has verbatim for
                // the exact code typed. Fuzzy rows likewise stay
                // behind the exact sentence (see dmha below).
                for row in exactRows.prefix(10) {
                    add(row.0, buffer.count, row.1)
                }
                for sentence in sentences.prefix(5) {
                    add(sentence.0, buffer.count, sentence.1)
                }
                for row in exactRows.dropFirst(10) {
                    add(row.0, buffer.count, row.1)
                }
                for row in fuzzyRows { add(row.0, buffer.count, row.1) }
            } else {
                // Two syllables: exact whole words first, then the
                // exact sentence, then typo corrections. Merging
                // fuzzy rows into the whole-word list put them ahead
                // of the sentence: dmha has no exact whole word, so
                // the correction dmhw 电话 topped the list and the
                // exact 点哈 sat behind every correction. A guessed
                // typo must never outrank what was actually typed.
                for row in exactRows { add(row.0, buffer.count, row.1) }
                if let sentence = sentences.first {
                    add(sentence.0, buffer.count, sentence.1)
                }
                for row in fuzzyRows { add(row.0, buffer.count, row.1) }
            }
            // Partial words: choose the first word, keep the rest composing.
            if syllables >= 2 {
                for length in stride(from: min(4, syllables - 1), through: 1, by: -1) {
                    let code = String(buffer.prefix(length * 2))
                    for row in boosted(exact(code, limit: 16)).prefix(8) {
                        add(row.0, length * 2, row.1)
                    }
                }
            }
        }
        // Odd length: one letter into the next syllable. Candidates for
        // the completed part must still show (long sentences went blank
        // here), plus corrected whole words.
        if buffer.count % 2 == 1, buffer.count >= 3 {
            let evenPart = String(buffer.dropLast())
            // Predictive sentence completions: best sentence so far plus
            // the likely next single character starting with the letter
            // just typed (nihk + a -> 你好啊). Only single characters:
            // a lone letter has not committed to a syllable, and the
            // generic prefix scan lets high-scored multi-character
            // addon words in (a -> 爱液 from aiye, nihka -> 你好爱液).
            // Exact prefix completions first: dierg -> 第二个 is a
            // dictionary word whose code starts with the buffer;
            // the predictive sentence+char below assembled 地儿个
            // and buried it.
            for row in boosted(prefix(buffer, limit: 60)).prefix(10) {
                add(row.0, buffer.count, row.1)
            }
            if evenPart.count >= 2, let sentence = bestSentence(evenPart),
               let initial = buffer.last {
                var added = 0
                for row in boosted(prefix(String(initial), limit: 60,
                                          singleCharacterOnly: true)) {
                    guard row.0.count == 1, added < 8 else { continue }
                    add(sentence.0 + row.0, buffer.count + 1,
                        sentence.1 + row.1)
                    added += 1
                }
            }
            for candidate in candidates(for: evenPart) {
                add(candidate.text, candidate.consumed, candidate.score)
            }
            for row in fuzzy(buffer) {
                add(row.0, buffer.count, row.1)
            }
        }
        // Completions for an unfinished buffer. A single letter has
        // not committed to a syllable yet, so only offer the single
        // characters of its two-code syllables (a -> 啊/按/爱), never
        // multi-character words that merely start with that letter
        // (a -> 爱液 from aiye).
        for row in boosted(prefix(buffer, limit: 60,
                                  singleCharacterOnly: buffer.count == 1))
            .prefix(30) {
            add(row.0, buffer.count, row.1)
        }
        // Mixed Chinese/English: offer the raw letters as a visible
        // candidate, so English is one tap away without switching
        // mode. It used to be appended after exact+fuzzy+partial+
        // prefix rows (60+ of them) and then cut by prefix(60) /
        // the strip's 20 buttons, so it effectively never appeared.
        // Insert it near the front instead: second for a common
        // English word (hello/ok/app...), fifth otherwise. Space
        // still picks the Chinese first candidate.
        if buffer.count >= 3 || Self.commonEnglish.contains(buffer),
           !result.contains(where: {
               $0.text == buffer && $0.consumed == buffer.count
           }) {
            let index = Self.commonEnglish.contains(buffer)
                ? min(1, result.count) : min(4, result.count)
            result.insert(
                Candidate(text: buffer, consumed: buffer.count, score: 0),
                at: index)
        }
        // Chinese prefix + English word at the end (hfnice -> 很nice).
        // Only added, never replacing anything: it ranks second, so
        // space still commits the usual first candidate. Once picked,
        // learnPhrase puts it first for this exact code.
        let mixed = mixedCandidates(buffer).filter {
            !seen.contains("\($0.text)|\($0.consumed)")
        }
        if !mixed.isEmpty {
            result.insert(contentsOf: mixed, at: min(1, result.count))
        }
        return Array(result.prefix(60))
    }

    /// hfnice -> 很nice. The buffer splits at an even point into a
    /// 1-3 syllable prefix that is a real dictionary word and a tail
    /// of at least 3 letters that is exactly an English word-list
    /// entry (no completion: hfnic gives nothing). Consumes the whole
    /// buffer. At most 2, best prefix score first. The word list is
    /// checked first, so a split costs a SQL query only on a hit.
    private func mixedCandidates(_ buffer: String) -> [Candidate] {
        let chars = Array(buffer)
        guard chars.count >= 5 else { return [] }
        var found: [Candidate] = []
        var split = 2
        while split <= 6, chars.count - split >= 3 {
            if let english = EnglishWordList.shared.lookup(
                String(chars[split...])),
               let best = exact(String(chars[..<split]), limit: 8)
                .map({ ($0.0, $0.1 + userBoost($0.0)) })
                .max(by: { $0.1 < $1.1 }) {
                found.append(Candidate(
                    text: best.0 + english, consumed: chars.count,
                    score: best.1))
            }
            split += 2
        }
        return Array(found.sorted { $0.score > $1.score }.prefix(2))
    }

    /// Common English words for mixed input: when the buffer is
    /// one of these, the raw letters rank second (visible, one
    /// tap) instead of fifth. Space still commits Chinese first,
    /// so a buffer that is also a valid double-pinyin code keeps
    /// its Chinese behaviour.
    private static let commonEnglish: Set<String> = [
        "ok", "hi", "ai", "id", "ip", "tv", "pc", "app", "web",
        "wifi", "hello", "world", "iphone", "android", "google",
        "apple", "yes", "no", "thanks", "thank", "please", "sorry",
        "good", "great", "love", "happy", "time", "today",
        "tomorrow", "name", "user", "data", "code", "test",
        "work", "home", "life", "day", "night", "morning",
        "email", "phone", "video", "music", "photo", "file",
        "link", "text", "word", "book", "food", "coffee",
        "money", "price", "free", "new", "hot", "cool", "fun",
        "play", "game", "team", "city", "china", "english",
        "chinese", "online", "update", "download", "upload",
        "login", "password", "account", "message", "chat",
        "group", "friend", "family", "school", "company",
        "project", "system", "design", "market", "health",
    ]

    /// QWERTY neighbours of each letter key, for typo correction.
    private static let neighbours: [Character: [Character]] = {
        let rows: [(String, Double)] = [("qwertyuiop", 0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.0)]
        var positions: [Character: (Double, Double)] = [:]
        for (rowIndex, row) in rows.enumerated() {
            for (column, letter) in row.0.enumerated() {
                positions[letter] = (Double(column) + row.1, Double(rowIndex))
            }
        }
        var map: [Character: [Character]] = [:]
        for (letter, pos) in positions {
            map[letter] = positions.compactMap { other, otherPos in
                guard other != letter else { return nil }
                let dx = abs(pos.0 - otherPos.0)
                let dy = abs(pos.1 - otherPos.1)
                return (dy == 0 && dx <= 1.01) || (dy == 1 && dx <= 0.76) ? other : nil
            }
        }
        return map
    }()

    /// Whole-buffer candidates from replacing one letter with a neighbouring
    /// key (one typo), score penalised so exact matches normally win.
    private func fuzzy(_ buffer: String) -> [(String, Int)] {
        if let hit = fuzzyCache[buffer] { return hit }
        let result = fuzzyUncached(buffer)
        fuzzyCache[buffer] = result
        return result
    }

    private func fuzzyUncached(_ buffer: String) -> [(String, Int)] {
        let chars = Array(buffer)
        var variants = Set<String>()
        // Adjacent-key substitution (nihj / nihl for nihk).
        for index in chars.indices {
            for neighbour in Self.neighbours[chars[index]] ?? [] {
                var variant = chars
                variant[index] = neighbour
                variants.insert(String(variant))
            }
        }
        // Transposed letters (nhik for nihk).
        if chars.count >= 2 {
            for index in 0..<(chars.count - 1) {
                var variant = chars
                variant.swapAt(index, index + 1)
                variants.insert(String(variant))
            }
        }
        // One extra letter typed (nihkk / niuhk): delete one.
        if chars.count >= 3, (chars.count - 1) % 2 == 0 {
            for index in chars.indices {
                var variant = chars
                variant.remove(at: index)
                variants.insert(String(variant))
            }
        }
        variants.remove(buffer)
        var best: [String: Int] = [:]
        for variant in variants {
            for row in exact(variant, limit: 3) {
                let score = row.1 - 2600
                if best[row.0] == nil || score > best[row.0]! {
                    best[row.0] = score
                }
            }
        }
        return best.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }.prefix(20).map { $0 }
    }

    /// Beam-search segmentation: keep several paths per position so
    /// a slightly lower-frequency word can still win in context
    /// (白日依山尽 beats 百日一闪进 only as a whole).
    /// Is `word` a dictionary entry? Beam context bonus asks this
    /// for adjacent word pairs -- up to ~1000 pair checks per
    /// keystroke across beam paths. It must NOT go through
    /// queryCache: pair entries flooded that 800-entry cache,
    /// evicting the exact-code rows the beam itself needs, so
    /// every keystroke re-ran SQL for both (typing lag since the
    /// pair bonus landed). Separate bounded cache instead.
    private var pairWordCache = HalfEvictingCache<Bool>(limit: 4000)
    private func isDictionaryWord(_ word: String) -> Bool {
        if let hit = pairWordCache[word] { return hit }
        let found = !query(
            sql: "SELECT word, score FROM entries "
                + "WHERE word = ? LIMIT ?",
            bind: word, limit: 1).isEmpty
        pairWordCache[word] = found
        return found
    }

    private func bestSentences(_ buffer: String) -> [(String, Int)] {
        let syllables = buffer.count / 2
        // State carries the last word: adjacent-word context is
        // what separates homophone segmentations the raw scores
        // cannot (下班回家 vs 下半回家, where an addon-inflated
        // 下半 outscores 下班 on its own).
        var dp: [[(Int, String, String)]] = Array(
            repeating: [], count: syllables + 1)
        dp[0] = [(0, "", "")]
        let chars = Array(buffer)
        // Pair-bonus memo for this call: dozens of beam paths share
        // the same last word, so the same pair was re-checked (and
        // re-concatenated) for every path.
        var pairMemo: [String: Int] = [:]
        for i in 0..<syllables {
            // Rows per word length are path-independent: fetch once,
            // not once per beam path (was up to 40x redundant queries).
            var rowsByLength: [Int: [(String, Int)]] = [:]
            for length in 1...4 where i + length <= syllables {
                let code = String(chars[(i * 2)..<((i + length) * 2)])
                // Boost once per row, not once per beam path per row.
                // Multi-character dictionary words lose to high
                // frequency singles: 午安 is 3013, 无+安 is
                // 6620+5991, and the extra -8500 on the second
                // single is not enough (wuanan came out 无安安).
                // 2000 per extra character closes that gap without
                // touching beam width or pair checks. Word-vs-word
                // order is unchanged (both sides get the bonus).
                rowsByLength[length] = Array(exact(code, limit: 16)
                    .map { ($0.0, $0.1 + userBoost($0.0) - 8500
                            + max(0, $0.0.count - 1) * 2000) }
                    .sorted { $0.1 > $1.1 }.prefix(8))
            }
            for current in dp[i] {
                for length in 1...4 {
                    let j = i + length
                    if j > syllables { break }
                    for row in rowsByLength[length] ?? [] {
                        var bonus = 0
                        if !current.2.isEmpty {
                            let pairKey = current.2 + "\u{1}" + row.0
                            if let memo = pairMemo[pairKey] {
                                bonus = memo
                            } else {
                                // The pair itself is a dictionary
                                // phrase (offline: 2500 lifted a
                                // 47-sentence common set 43 -> 44
                                // first-place, larger values started
                                // breaking other rows).
                                if isDictionaryWord(current.2 + row.0) {
                                    bonus += 2500
                                }
                                // Pairs the user actually committed
                                // together before.
                                trackPrevs.insert(current.2.hashValue)
                                if let count = bigrams[current.2]?[row.0] {
                                    bonus += min(count, 4) * 700
                                }
                                pairMemo[pairKey] = bonus
                            }
                        }
                        dp[j].append((current.0 + row.1 + bonus,
                                      current.1 + row.0, row.0))
                    }
                }
            }
            if i + 1 <= syllables {
                dp[i + 1] = Array(dp[i + 1]
                    .sorted { $0.0 > $1.0 }.prefix(40))
            }
        }
        var seen = Set<String>()
        // The whole sentence text also carries its own learned
        // count (learn() records the picked candidate verbatim);
        // without this term that count was recorded but never read.
        return dp[syllables]
            .map { ($0.0 + userBoost($0.1), $0.1) }
            .sorted { $0.0 > $1.0 }.filter {
                !$0.1.isEmpty && seen.insert($0.1).inserted
            }.prefix(8).map { ($0.1, $0.0) }
    }

    private func bestSentence(_ buffer: String) -> (String, Int)? {
        bestSentences(buffer).first
    }

    // MARK: - Learning


    // MARK: - Local association (primary; LLM only supplements)

    /// Loaded once and kept in memory: reading/writing the whole
    /// bigram dictionary in UserDefaults on every commit was a
    /// per-word hitch. Persistence is debounced (see schedulePersist).
    private lazy var bigrams: [String: [String: Int]] =
        (UserDefaults.standard.dictionary(forKey: "bigram_counts")
            as? [String: [String: Int]]) ?? [:]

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
        candidateCache.removeAll()
        assocCache[previous] = nil
        if bigrams.count > 2200 {
            bigrams = Dictionary(uniqueKeysWithValues:
                bigrams.sorted { ($0.value.values.max() ?? 0) > ($1.value.values.max() ?? 0) }
                    .prefix(1800).map { ($0.key, $0.value) })
            // Many rows dropped at once: forget everything derived.
            candidateCache.removeAll()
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
        if trackDepth > 0 { trackWords.insert(word.hashValue) }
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
        if trackDepth > 0 {
            // The factor below changes when the word turns 7 / 30
            // days old; a cached result must not outlive that.
            if ageDays < 7 {
                trackExpiry = min(trackExpiry, last + 7 * 86400)
            } else if ageDays < 30 {
                trackExpiry = min(trackExpiry, last + 30 * 86400)
            }
        }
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
        candidateCache.removeAll()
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
        candidateCache.removeAll()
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
        candidateCache.removeAll()
        schedulePersist()
    }

    /// Remember that `text` was picked for exactly `code`, so the
    /// same code offers it first next time even when the text is a
    /// composed sentence with no dictionary entry of its own.
    /// Pattern key for a natural code: initials of each syllable
    /// pair, flat/retroflex merged (nihk -> n?h?).
    static func patternKey(forNaturalCode code: String) -> String? {
        let chars = Array(code)
        guard chars.count >= 2, chars.count % 2 == 0,
              chars.allSatisfy({ $0.isLetter }) else { return nil }
        var pattern = ""
        for index in stride(from: 0, to: chars.count, by: 2) {
            switch chars[index] {
            case "z": pattern += "[zv]?"
            case "c": pattern += "[ci]?"
            case "s": pattern += "[su]?"
            default: pattern += "\(chars[index])?"
            }
        }
        return pattern
    }

    /// Phrases learned under either key form (natural code or
    /// abbreviation pattern), merged taking the higher count, so
    /// nihao and nh share one memory. Dual-write keeps both keys
    /// populated; reads never scan the whole table. Old keys stay
    /// readable; a pick under the other form fills the missing key.
    private func mergedPhrases(
        for key: String
    ) -> [String: Int]? {
        var merged = userPhrases[key] ?? [:]
        if !key.contains("?") && !key.contains("[") {
            // Read-time filter for already-polluted exact keys:
            // a dictionary word learned under a code that is not
            // its own (nabm -> 牛逼 from picking it in nabian)
            // must not resurface. Sentences with no dictionary
            // code （午安安） stay.
            merged = merged.filter { text, _ in
                let codes = naturalCodes(forWord: text)
                return codes.isEmpty || codes.contains(key)
            }
        }
        let alternate: String?
        if key.contains("?") || key.contains("[") {
            // No reverse index. Dual-write stores the phrase under
            // this pattern key; do not scan every natural-code key.
            alternate = nil
        } else {
            alternate = Self.patternKey(forNaturalCode: key)
        }
        if let alternate, let phrases = userPhrases[alternate] {
            // The pattern key is lossy: n?b? holds every word
            // picked by abbreviation nb （牛逼/你别/你把）. Reading
            // it back for every code with those initials put 牛逼
            // ahead of 那边 for nabian (nabm). Only a word whose
            // own dictionary code is this exact code crosses over,
            // so nh-learned 你好 still leads nihao. A sentence with
            // no dictionary entry stays on the exact code it was
            // picked under (already in userPhrases[key]); length
            // matching is not enough, that is what let 牛逼 leak.
            for (text, count) in phrases {
                let codes = naturalCodes(forWord: text)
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
            let codes = naturalCodes(forWord: text)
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
        if code.contains("?") || code.contains("[") {
            for natural in naturalCodes(forWord: text) {
                userPhrases[natural, default: [:]][text,
                    default: 0] += 1
            }
        } else if let pattern = Self.patternKey(
            forNaturalCode: code) {
            userPhrases[pattern, default: [:]][text,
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
        // Learning is not on the keystroke path. Drop the whole
        // candidate cache so both key forms (natural code and
        // pattern) take effect, not only the key that was written.
        candidateCache.removeAll()
        schedulePersist()
    }

    /// Every natural code the dictionary has for this word, highest
    /// score first. Polyphonic entries need all of them: the
    /// read-time filter keeps a phrase when any of its codes is
    /// the typed key. 16 covers the widest single character in
    /// the bundled dictionary (8 dropped the 9th reading).
    private func naturalCodes(forWord word: String) -> [String] {
        if let hit = naturalCodeCache[word] { return hit }
        let codes = query(sql: "SELECT code, score FROM entries WHERE word = ? "
              + "ORDER BY score DESC LIMIT ?",
              bind: word, limit: 16).map { $0.0 }
        // Do not cache the empty result of a not-yet-open
        // dictionary; a word genuinely absent still caches.
        if db != nil {
            if naturalCodeCache.count >= 256 {
                naturalCodeCache.removeAll()
            }
            naturalCodeCache[word] = codes
        }
        return codes
    }

    /// Flush debounced learning persistence now (keyboard going
    /// away): the 1s debounce otherwise loses the last picks if
    /// the extension process is reaped before it fires.
    func flushLearning() {
        access.lock(); defer { access.unlock() }
        if persistWork != nil { persistNow() }
    }
}

/// Decodes natural-code double pinyin codes back to full pinyin for display
/// in the host text field (marked text), e.g. "nihk" -> "nihao".
enum PinyinDisplay {
    // Zero-initial syllables, classic and final-key spellings.
    private static let zeroInitial: [String: String] = [
        "aa": "a", "ai": "ai", "al": "ai", "an": "an", "aj": "an",
        "ah": "ang", "ao": "ao", "ak": "ao",
        "ee": "e", "ei": "ei", "ez": "ei", "en": "en", "ef": "en",
        "eg": "eng", "er": "er",
        "oo": "o", "ou": "ou", "ob": "ou"
    ]

    static func fullPinyin(for buffer: String) -> String {
        let chars = Array(buffer)
        var result = ""
        var index = 0
        while index + 1 < chars.count {
            result += decodePair(chars[index], chars[index + 1])
            index += 2
        }
        if index < chars.count {
            result += initialName(chars[index])
        }
        return result
    }

    /// Marked-text preview of a double-pinyin buffer: complete
    /// syllables in full pinyin, a dangling initial as its pinyin
    /// letters (v -> zh, i -> ch, u -> sh), separated by spaces
    /// ("nihk" -> "ni hao", "erq" -> "er q"). If englishTailLetters
    /// is given, that many letters at the end are an English word and
    /// are shown as given in englishTail after a space
    /// ("hfnice" -> "hen nice"). Display only: fullPinyin is unchanged.
    static func preview(for buffer: String,
                        englishTailLetters: Int = 0,
                        englishTail: String = "") -> String {
        let chars = Array(buffer)
        let chineseCount = max(0, chars.count - englishTailLetters)
        var parts: [String] = []
        var index = 0
        while index + 1 < chineseCount {
            parts.append(decodePair(chars[index], chars[index + 1]))
            index += 2
        }
        if index < chineseCount {
            parts.append(initialName(chars[index]))
        }
        var result = parts.joined(separator: " ")
        if englishTailLetters > 0, !englishTail.isEmpty {
            result = result.isEmpty ? englishTail : result + " " + englishTail
        }
        return result
    }

    private static func initialName(_ key: Character) -> String {
        switch key {
        case "v": return "zh"
        case "i": return "ch"
        case "u": return "sh"
        default: return String(key)
        }
    }

    private static func decodePair(_ first: Character, _ second: Character) -> String {
        let pair = String([first, second])
        if let syllable = zeroInitial[pair] { return syllable }
        if "aeo".contains(first) { return pair }

        let initial = initialName(first)
        let final: String
        switch second {
        case "q": final = "iu"
        case "w":
            if initial == "y" { final = "a" }
            else if "jqx".contains(first) { final = "ia" }
            else { final = "ua" }
        case "e": final = "e"
        case "r": final = "uan"
        case "t": final = (first == "n" || first == "l") ? "üe" : "ue"
        case "y":
            final = ["g", "k", "h", "zh", "ch", "sh"].contains(initial) ? "uai" : "ing"
        case "u": final = "u"
        case "i": final = "i"
        case "o":
            if initial == "w" { final = "o" }
            else if "bpmf".contains(first) { final = "o" }
            else { final = "uo" }
        case "p": final = "un"
        case "a": final = "a"
        case "s": final = "jqx".contains(first) ? "iong" : "ong"
        case "d":
            final = "jqxnl".contains(first) ? "iang"
                : (initial == "y" ? "ang" : "uang")
        case "f": final = "en"
        case "g": final = "eng"
        case "h": final = "ang"
        case "j": final = "an"
        case "k": final = "ao"
        case "l": final = "ai"
        case "z": final = "ei"
        case "x": final = initial == "y" ? "e" : "ie"
        case "c": final = initial == "y" ? "ao" : "iao"
        case "v":
            if "jqxy".contains(first) { final = "u" }
            else if first == "n" || first == "l" { final = "ü" }
            else { final = "ui" }
        case "b": final = "ou"
        case "n": final = "in"
        case "m": final = "ian"
        default: final = String(second)
        }
        return initial + final
    }
}

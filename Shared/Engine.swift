import CryptoKit
import Foundation
import SQLite3

struct Candidate {
    let text: String
    /// How many code letters selecting this candidate consumes.
    let consumed: Int
    let score: Int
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

/// Natural-code double pinyin engine backed by an imported SQLite dictionary.
/// Codes are two letters per syllable, so a buffer splits cleanly into pairs.
final class Engine {
    static let shared = Engine()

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
    /// This process's own Documents/dicts (legacy / no App Group).
    private let dictsURL: URL
    /// App Group dicts folder when the group is really usable.
    private let groupDictsURL: URL?
    private var openedDictionaryStamp: String?
    private var indexBuildAttempted = Set<String>()
    private static let indexQueue =
        DispatchQueue(label: "shuangpin.dict-index", qos: .utility)

    static let catalogURL = URL(string: "https://jtcdm.xyz/shuangpin/manifest.json")!

    var hasDictionary: Bool { db != nil }

    var activeDictionaryID: String? {
        SharedStore.object(forKey: "active_dict_id") as? String
    }

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        userCountsURL = docs.appendingPathComponent("user_counts.json")
        userPhrasesURL = docs.appendingPathComponent("user_phrases.json")
        dictsURL = docs.appendingPathComponent("dicts", isDirectory: true)
        groupDictsURL = SharedStore.groupContainerURL?
            .appendingPathComponent("dicts", isDirectory: true)
        if let data = try? Data(contentsOf: userCountsURL),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            userCounts = decoded
        }
        if let data = try? Data(contentsOf: userPhrasesURL),
           let decoded = try? JSONDecoder()
               .decode([String: [String: Int]].self, from: data) {
            userPhrases = decoded
        }
        // Cached in memory: userBoost runs per candidate row per
        // keystroke, reading UserDefaults there was a typing lag source.
        lastLearned = (UserDefaults.standard.dictionary(
            forKey: "user_last_learned") as? [String: Double]) ?? [:]
        if let active = activeDictionaryID {
            openDictionary(id: active)
        }
    }

    // MARK: - Cloud dictionary import

    /// Where an imported dictionary lives: found in the App Group
    /// container (imported by the app or a group-enabled keyboard) or
    /// in this process's Documents; new imports go to the group when
    /// it is usable so the container app can import for the keyboard.
    private func dictionaryURL(id: String) -> URL {
        let name = "\(id).db"
        if let group = groupDictsURL {
            let url = group.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        let local = dictsURL.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: local.path) { return local }
        return writableDictsURL.appendingPathComponent(name)
    }

    private var writableDictsURL: URL { groupDictsURL ?? dictsURL }

    private static var importedVersions: [String: String]? {
        SharedStore.object(forKey: "dict_versions") as? [String: String]
    }

    private static func setImportedVersion(_ version: String, for id: String) {
        var versions = importedVersions ?? [:]
        versions[id] = version
        SharedStore.set(versions, forKey: "dict_versions")
    }

    func importedVersion(id: String) -> String? {
        let versions = Self.importedVersions
        guard FileManager.default.fileExists(atPath: dictionaryURL(id: id).path)
        else { return nil }
        return versions?[id]
    }

    /// Addon packs merge into the base DB, so they have no own .db file;
    /// their recorded version alone counts as imported.
    func importedVersion(_ dictionary: CloudDictionary) -> String? {
        if dictionary.isAddon {
            let versions = Self.importedVersions
            return versions?[dictionary.id]
        }
        return importedVersion(id: dictionary.id)
    }

    /// Open read-only on the calling (main) thread: cheap. Missing
    /// indexes are built once on a background queue (never on the
    /// main thread: CREATE INDEX on a large table took seconds and a
    /// lot of memory inside the keyboard extension), then reopened.
    @discardableResult
    private func openDictionary(id: String) -> Bool {
        closeDatabase()
        let path = dictionaryURL(id: id).path
        guard FileManager.default.fileExists(atPath: path) else { return false }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let handle else {
            if let handle { sqlite3_close(handle) }
            return false
        }
        db = handle
        openedDictionaryStamp = Self.stamp(id: id, path: path)
        SharedStore.set(id, forKey: "active_dict_id")
        if !Self.hasWordIndexes(handle), !indexBuildAttempted.contains(path) {
            indexBuildAttempted.insert(path)
            Self.indexQueue.async { [weak self] in
                Self.ensureWordIndex(atPath: path)
                DispatchQueue.main.async {
                    guard let self, self.activeDictionaryID == id else { return }
                    self.openDictionary(id: id)
                }
            }
        }
        return true
    }

    /// Finalize every cached statement before closing: sqlite3_close
    /// with live statements returns SQLITE_BUSY and leaks the handle.
    private func closeDatabase() {
        for stmt in stmtCache.values { sqlite3_finalize(stmt) }
        stmtCache.removeAll()
        candidateCache.removeAll()
        queryCache.removeAll()
        fuzzyCache.removeAll()
        pairWordCache.removeAll()
        if let db { sqlite3_close(db) }
        db = nil
        openedDictionaryStamp = nil
    }

    private static func stamp(id: String, path: String) -> String {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let modified = (attributes?[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        return "\(id)|\(path)|\(modified)|\(size)"
    }

    /// The container app may have imported or updated the dictionary
    /// in the shared container; pick that up when the keyboard appears.
    func reloadIfDictionaryChanged() {
        guard let id = activeDictionaryID else { return }
        let path = dictionaryURL(id: id).path
        guard FileManager.default.fileExists(atPath: path) else { return }
        if Self.stamp(id: id, path: path) != openedDictionaryStamp {
            openDictionary(id: id)
        }
    }

    private static func hasWordIndexes(_ handle: OpaquePointer) -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(handle,
            "SELECT count(*) FROM sqlite_master WHERE type='index' "
                + "AND name IN ('idx_word','idx_code_word')",
            -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return true }
        return sqlite3_column_int(stmt, 0) >= 2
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
        // Runs off the main thread while the keyboard may be reading:
        // wait for readers instead of failing, keep memory small.
        sqlite3_busy_timeout(handle, 5000)
        sqlite3_exec(handle, "PRAGMA cache_size=-2048", nil, nil, nil)
        sqlite3_exec(handle, "PRAGMA temp_store=FILE", nil, nil, nil)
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
        URLSession.shared.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async {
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
                completion(.success(catalog.dictionaries))
            }
        }.resume()
    }

    /// Download (or reuse) a dictionary, verify it, and make it active.
    func importDictionary(_ dictionary: CloudDictionary,
                          completion: @escaping (Result<Void, Error>) -> Void) {
        if dictionary.isAddon {
            importAddon(dictionary, completion: completion)
            return
        }
        if importedVersion(id: dictionary.id) == dictionary.version {
            let ok = openDictionary(id: dictionary.id)
            DispatchQueue.main.async {
                completion(ok ? .success(()) : .failure(EngineError.badDictionary))
            }
            return
        }
        // Incremental path: chain patches from the local version.
        if let local = importedVersion(id: dictionary.id),
           let patches = dictionary.patches, !patches.isEmpty {
            var chain: [DictionaryPatch] = []
            var cursor = local
            while cursor != dictionary.version,
                  let next = patches.first(where: { $0.from == cursor }) {
                chain.append(next)
                cursor = next.to
            }
            if cursor == dictionary.version, !chain.isEmpty {
                applyPatches(chain, dictionary: dictionary, completion: completion)
                return
            }
        }
        guard let url = URL(string: dictionary.url) else {
            completion(.failure(EngineError.badCatalog))
            return
        }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 120
        URLSession.shared.downloadTask(with: request) { [weak self] tempURL, _, error in
            guard let self else { return }
            let finish: (Result<Void, Error>) -> Void = { result in
                DispatchQueue.main.async { completion(result) }
            }
            if let error {
                finish(.failure(error))
                return
            }
            guard let tempURL,
                  Self.sha256(of: tempURL) == dictionary.sha256.lowercased(),
                  Self.isValidDictionary(at: tempURL)
            else {
                finish(.failure(EngineError.badDictionary))
                return
            }
            do {
                try FileManager.default.createDirectory(
                    at: self.writableDictsURL, withIntermediateDirectories: true)
                let destination = self.writableDictsURL
                    .appendingPathComponent("\(dictionary.id).db")
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: tempURL, to: destination)
                // Imported into the group: drop the old private copy so
                // lookups do not keep finding a stale duplicate.
                let legacy = self.dictsURL
                    .appendingPathComponent("\(dictionary.id).db")
                if legacy != destination,
                   FileManager.default.fileExists(atPath: legacy.path) {
                    try? FileManager.default.removeItem(at: legacy)
                }
                // Indexes now, on this background thread.
                Self.ensureWordIndex(atPath: destination.path)
            } catch {
                finish(.failure(error))
                return
            }
            Self.setImportedVersion(dictionary.version, for: dictionary.id)
            DispatchQueue.main.async {
                let ok = self.openDictionary(id: dictionary.id)
                completion(ok ? .success(()) : .failure(EngineError.badDictionary))
            }
        }.resume()
    }


    /// Merge an addon patch package into the active base dictionary:
    /// download, verify sha256, apply upserts/deletes to a copy of the
    /// base DB, swap it in only after validation, then reopen.
    private func importAddon(_ dictionary: CloudDictionary,
                             completion: @escaping (Result<Void, Error>) -> Void) {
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
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            guard let self else { return }
            if let error {
                finish(.failure(error))
                return
            }
            guard let data,
                  Self.sha256(of: data) == dictionary.sha256.lowercased(),
                  let payload = try? JSONDecoder()
                      .decode(PatchPayload.self, from: data),
                  payload.to == dictionary.version
            else {
                finish(.failure(EngineError.badDictionary))
                return
            }
            let baseDir = self.dictionaryURL(id: baseID)
                .deletingLastPathComponent()
            let workURL = baseDir
                .appendingPathComponent("\(baseID).merging.db")
            do {
                try FileManager.default.createDirectory(
                    at: baseDir, withIntermediateDirectories: true)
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
            Self.ensureWordIndex(atPath: workURL.path)
            DispatchQueue.main.async {
                do {
                    let destination = self.dictionaryURL(id: baseID)
                    self.closeDatabase()
                    if FileManager.default.fileExists(atPath: destination.path) {
                        try FileManager.default.removeItem(at: destination)
                    }
                    try FileManager.default.moveItem(at: workURL, to: destination)
                } catch {
                    _ = self.openDictionary(id: baseID)
                    finish(.failure(error))
                    return
                }
                Self.setImportedVersion(dictionary.version, for: dictionary.id)
                let ok = self.openDictionary(id: baseID)
                finish(ok ? .success(()) : .failure(EngineError.badDictionary))
            }
        }.resume()
    }

    /// Download each patch in order and apply it to a copy of the local
    /// DB; only swap the copy in after the whole chain verifies.
    private func applyPatches(_ chain: [DictionaryPatch],
                              dictionary: CloudDictionary,
                              completion: @escaping (Result<Void, Error>) -> Void) {
        let finish: (Result<Void, Error>) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
        }
        let baseDir = dictionaryURL(id: dictionary.id).deletingLastPathComponent()
        let workURL = baseDir.appendingPathComponent("\(dictionary.id).patching.db")
        do {
            try FileManager.default.createDirectory(
                at: baseDir, withIntermediateDirectories: true)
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
            if index == chain.count {
                guard Self.isValidDictionary(at: workURL) else {
                    finish(.failure(EngineError.badDictionary))
                    return
                }
                Self.ensureWordIndex(atPath: workURL.path)
                // Swap on the main thread: the database handle and the
                // statement cache are main-thread state.
                DispatchQueue.main.async {
                    let destination = self.dictionaryURL(id: dictionary.id)
                    self.closeDatabase()
                    do {
                        if FileManager.default.fileExists(atPath: destination.path) {
                            try FileManager.default.removeItem(at: destination)
                        }
                        try FileManager.default.moveItem(at: workURL, to: destination)
                    } catch {
                        _ = self.openDictionary(id: dictionary.id)
                        completion(.failure(error))
                        return
                    }
                    Self.setImportedVersion(dictionary.version, for: dictionary.id)
                    let ok = self.openDictionary(id: dictionary.id)
                    completion(ok ? .success(()) : .failure(EngineError.badDictionary))
                }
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
        sqlite3_exec(handle, "BEGIN", nil, nil, nil)
        var deleteStmt: OpaquePointer?
        var insertStmt: OpaquePointer?
        sqlite3_prepare_v2(handle,
            "DELETE FROM entries WHERE code=? AND word=?", -1, &deleteStmt, nil)
        sqlite3_prepare_v2(handle,
            "INSERT INTO entries (code, word, score) VALUES (?,?,?)",
            -1, &insertStmt, nil)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func bindDelete(_ code: String, _ word: String) {
            sqlite3_reset(deleteStmt)
            sqlite3_bind_text(deleteStmt, 1, code, -1, transient)
            sqlite3_bind_text(deleteStmt, 2, word, -1, transient)
            sqlite3_step(deleteStmt)
        }
        for row in payload.deletes where row.count == 2 {
            bindDelete(row[0], row[1])
        }
        for row in payload.upserts where row.count == 3 {
            bindDelete(row[0], row[1])
            sqlite3_reset(insertStmt)
            sqlite3_bind_text(insertStmt, 1, row[0], -1, transient)
            sqlite3_bind_text(insertStmt, 2, row[1], -1, transient)
            sqlite3_bind_int(insertStmt, 3, Int32(row[2]) ?? 0)
            sqlite3_step(insertStmt)
        }
        sqlite3_finalize(deleteStmt)
        sqlite3_finalize(insertStmt)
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
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func isValidDictionary(at fileURL: URL) -> Bool {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(fileURL.path, &handle,
                              SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let handle
        else { return false }
        defer { sqlite3_close(handle) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "SELECT count(*) FROM entries",
                                 -1, &stmt, nil) == SQLITE_OK,
              let stmt
        else { return false }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW
            && sqlite3_column_int(stmt, 0) > 0
    }

    enum EngineError: LocalizedError {
        case badCatalog
        case badDictionary
        case noBaseDictionary

        var errorDescription: String? {
            switch self {
            case .badCatalog: return "词库目录读取失败"
            case .badDictionary: return "词库文件校验失败"
            case .noBaseDictionary: return "请先导入基础词库"
            }
        }
    }

    // MARK: - Dictionary queries

    /// Drop memoization caches (keyboard hidden / memory warning).
    /// They rebuild lazily; keeping them across a long session only
    /// holds memory the extension cannot spare.
    func clearCaches() {
        candidateCache.removeAll()
        queryCache.removeAll()
        fuzzyCache.removeAll()
        pairWordCache.removeAll()
    }

    private var stmtCache: [String: OpaquePointer] = [:]
    /// Raw dictionary rows (pre user-boost) memoized by query: the beam
    /// search and fuzzy correction re-ask for the same codes many times
    /// per keystroke, and prefix scans sort thousands of rows.
    private var queryCache: [String: [(String, Int)]] = [:]

    private func cachedRows(_ key: String,
                            _ fetch: () -> [(String, Int)]) -> [(String, Int)] {
        if let hit = queryCache[key] { return hit }
        let rows = fetch()
        if queryCache.count > 800 { queryCache.removeAll() }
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
        let code = String(buffer.prefix(2))
        return exact(code, limit: 200)
            .filter { $0.0.count == 1 }
            .map { Candidate(text: $0.0, consumed: 2, score: $0.1) }
    }

    private func exact(_ code: String, limit: Int) -> [(String, Int)] {
        cachedRows("e|\(code)|\(limit)") {
            query(sql: "SELECT word, score FROM entries WHERE code = ? ORDER BY score DESC LIMIT ?",
                  bind: code, limit: limit)
        }
    }

    private func prefix(_ code: String, limit: Int,
                        singleCharacterOnly: Bool = false) -> [(String, Int)] {
        cachedRows("p|\(code)|\(limit)|\(singleCharacterOnly)") {
            prefixUncached(code, limit: limit,
                           singleCharacterOnly: singleCharacterOnly)
        }
    }

    private func prefixUncached(_ code: String, limit: Int,
                                singleCharacterOnly: Bool = false) -> [(String, Int)] {
        // Range scan on the code index: [code, code + "{") covers all completions.
        guard let db else { return [] }
        if singleCharacterOnly, code.count == 1 {
            return singleCharacterPrefix(code, limit: limit)
        }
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

    /// A lone letter: single characters of its 26 two-letter syllable
    /// codes. An IN list hits the code index for just those codes
    /// instead of range-scanning and sorting every entry starting
    /// with the letter on the first keystroke.
    private func singleCharacterPrefix(_ letter: String, limit: Int) -> [(String, Int)] {
        guard let db else { return [] }
        let seconds = "abcdefghijklmnopqrstuvwxyz".map { String($0) }
        let placeholders = Array(repeating: "?", count: seconds.count)
            .joined(separator: ",")
        let sql = "SELECT word, score FROM entries WHERE code IN ("
            + placeholders + ") AND length(word) = 1 ORDER BY score DESC LIMIT ?"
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
        for (index, second) in seconds.enumerated() {
            sqlite3_bind_text(stmt, Int32(index + 1), letter + second, -1, transient)
        }
        sqlite3_bind_int(stmt, Int32(seconds.count + 1), Int32(limit))
        var rows: [(String, Int)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cText = sqlite3_column_text(stmt, 0) {
                rows.append((String(cString: cText), Int(sqlite3_column_int(stmt, 1))))
            }
        }
        sqlite3_reset(stmt)
        return rows
    }

    /// Beam pair checks in batches: one IN query per 64 unknown words
    /// instead of one SQL round trip per pair.
    private func prefetchDictionaryWords(_ words: Set<String>) {
        guard let db, !words.isEmpty else { return }
        let batch = 64
        let sql = "SELECT word FROM entries WHERE word IN ("
            + Array(repeating: "?", count: batch).joined(separator: ",") + ")"
        let stmt: OpaquePointer?
        if let cached = stmtCache[sql] {
            stmt = cached
        } else {
            var prepared: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK
            else { return }
            stmt = prepared
            stmtCache[sql] = prepared
        }
        if pairWordCache.count + words.count > 4000 { pairWordCache.removeAll() }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let list = Array(words)
        var start = 0
        while start < list.count {
            let chunk = Array(list[start..<min(start + batch, list.count)])
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            for slot in 0..<batch {
                let word = chunk[slot < chunk.count ? slot : 0]
                sqlite3_bind_text(stmt, Int32(slot + 1), word, -1, transient)
            }
            for word in chunk { pairWordCache[word] = false }
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cText = sqlite3_column_text(stmt, 0) {
                    pairWordCache[String(cString: cText)] = true
                }
            }
            start += batch
        }
        sqlite3_reset(stmt)
    }

    // MARK: - Candidates

    private var candidateCache: [String: [Candidate]] = [:]
    private var fuzzyCache: [String: [(String, Int)]] = [:]

    func candidates(for buffer: String) -> [Candidate] {
        if let cached = candidateCache[buffer] { return cached }
        boostNow = Date().timeIntervalSince1970
        let result = computeCandidates(for: buffer)
        if candidateCache.count > 250 { candidateCache.removeAll() }
        candidateCache[buffer] = result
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
        if let phrases = userPhrases[buffer] {
            for (text, count) in phrases
                .sorted(by: { $0.value > $1.value }).prefix(3) {
                add(text, buffer.count, 100_000 + count)
            }
        }

        let syllables = buffer.count / 2
        if buffer.count % 2 == 0 {
            let exactRows = boosted(exact(buffer, limit: 30))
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
                for row in exactRows { add(row.0, buffer.count, row.1) }
                for sentence in sentences.prefix(3) {
                    add(sentence.0, buffer.count, sentence.1)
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
                    for row in boosted(exact(code, limit: 8)) {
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
        for row in boosted(prefix(buffer, limit: 30,
                                  singleCharacterOnly: buffer.count == 1)) {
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
        return Array(result.prefix(60))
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
        if fuzzyCache.count > 250 { fuzzyCache.removeAll() }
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
    private var pairWordCache: [String: Bool] = [:]
    private func isDictionaryWord(_ word: String) -> Bool {
        if let hit = pairWordCache[word] { return hit }
        let found = !query(
            sql: "SELECT word, score FROM entries "
                + "WHERE word = ? LIMIT ?",
            bind: word, limit: 1).isEmpty
        if pairWordCache.count > 4000 { pairWordCache.removeAll() }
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
        // Long buffers: narrower beam keeps per-keystroke work bounded
        // (short codes, where ranking cases live, keep the full 40).
        let beamWidth = syllables > 6 ? 24 : 40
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
                rowsByLength[length] = exact(code, limit: 8)
                    .map { ($0.0, $0.1 + userBoost($0.0) - 8500) }
            }
            var unknownPairs = Set<String>()
            for current in dp[i] where !current.2.isEmpty {
                for length in 1...4 where i + length <= syllables {
                    for row in rowsByLength[length] ?? [] {
                        let word = current.2 + row.0
                        if pairWordCache[word] == nil { unknownPairs.insert(word) }
                    }
                }
            }
            prefetchDictionaryWords(unknownPairs)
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
                    .sorted { $0.0 > $1.0 }.prefix(beamWidth))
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
            }.prefix(5).map { ($0.1, $0.0) }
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
        guard !previous.isEmpty, !next.isEmpty, previous != next else { return }
        // Mutate in place: copying the whole table (var all = bigrams)
        // on every commit forced a full copy-on-write duplicate.
        bigrams[previous, default: [:]][next, default: 0] += 1
        // Prune with hysteresis (48 -> 32, 2200 -> 1800).
        if let row = bigrams[previous], row.count > 48 {
            bigrams[previous] = Dictionary(uniqueKeysWithValues:
                row.sorted { $0.value > $1.value }.prefix(32)
                    .map { ($0.key, $0.value) })
        }
        if bigrams.count > 2200 {
            bigrams = Dictionary(uniqueKeysWithValues:
                bigrams.sorted { ($0.value.values.max() ?? 0) > ($1.value.values.max() ?? 0) }
                    .prefix(1800).map { ($0.key, $0.value) })
        }
        schedulePersist()
    }

    /// Instant next-word suggestions after `word` is committed:
    /// learned user bigrams first, then dictionary collocations
    /// (entries starting with the word, remainder suggested),
    /// then common function words as filler.
    func associations(after word: String) -> [String] {
        var result: [String] = []
        func add(_ text: String) {
            let t = text.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, t != word, !result.contains(t) { result.append(t) }
        }
        if let row = bigrams[word] {
            for (next, _) in row.sorted(by: { $0.value > $1.value }) { add(next) }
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
        userCounts.removeValue(forKey: word)
        lastLearned.removeValue(forKey: word)
        for code in Array(userPhrases.keys) {
            userPhrases[code]?.removeValue(forKey: word)
            if userPhrases[code]?.isEmpty == true {
                userPhrases.removeValue(forKey: code)
            }
        }
        candidateCache.removeAll()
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
    }

    /// Learn the words inside a committed sentence (greedy longest
    /// dictionary match), so sentence picks also train word frequency.
    func learnSentence(_ text: String) {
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
                i += 1
            }
        }
    }

    func learn(_ word: String) {
        userCounts[word, default: 0] += 1
        lastLearned[word] = Date().timeIntervalSince1970
        candidateCache.removeAll()
        schedulePersist()
    }

    /// Remember that `text` was picked for exactly `code`, so the
    /// same code offers it first next time even when the text is a
    /// composed sentence with no dictionary entry of its own.
    func learnPhrase(code: String, text: String) {
        guard code.count >= 2, !text.isEmpty, text != code else { return }
        userPhrases[code, default: [:]][text, default: 0] += 1
        candidateCache.removeAll()
        schedulePersist()
    }

    /// Flush debounced learning persistence now (keyboard going
    /// away): the 1s debounce otherwise loses the last picks if
    /// the extension process is reaped before it fires.
    func flushLearning() {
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

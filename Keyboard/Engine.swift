import CryptoKit
import Foundation
import SQLite3

extension Notification.Name {
    /// Posted (main queue) after the async overlay load in Engine
    /// init lands and dictionaryGeneration bumps. The generation
    /// alone only affects the next flush/tap/keystroke; without
    /// this, candidates already on screen stay computed against
    /// the pre-overlay dictionary until the user interacts.
    static let dictionaryOverlayLoaded =
        Notification.Name("shuangpin.dictionaryOverlayLoaded")
}

struct Candidate {
    let text: String
    /// How many code letters selecting this candidate consumes.
    let consumed: Int
    let score: Int
}

/// One cloud dictionary in the catalog hosted at jtcdm.xyz/fullpinyin/.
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

/// Local record of one addon pack merged into a base DB: the addon
/// rows themselves plus the base rows they displaced ("shadow").
/// Keeping both is what makes updates truly incremental:
/// - an addon update downloads only the patch between addon
///   versions; deleting an addon row restores its shadow base row
///   instead of deleting the word outright;
/// - a base patch only has to restore addon rows it touched and
///   refresh their shadows, the addon stays 已最新;
/// - a full base re-download re-merges these saved rows locally,
///   without downloading the addon package again.
/// Saved as dicts/<addonID>.addon.json, written only after the DB
/// swap that it describes has succeeded. Installs from before this
/// existed have no state file: their next addon update falls back
/// to one full addon download, which then creates the state.
private struct AddonState: Codable {
    var addonID: String
    /// Addon version `rows` represents.
    var version: String
    /// Base dictionary the rows/shadows were merged into.
    var baseID: String
    var baseVersion: String
    var rows: [[String]]    // [code, word, score] addon overlay
    var shadow: [[String]]  // [code, word, score] displaced base rows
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

    private var db: OpaquePointer?
    /// Hashes of addon overlay rows. Int, not String: 105k overlay
    /// keys as String is several MB in an extension; a hash set is
    /// about 1MB. A collision only mis-labels one row.
    private var addonHashes = Set<Int>()
    /// Shadow base frequency for overlay rows that displaced a base
    /// row. Missing means the addon word is new: frequency is the
    /// neutral floor below.
    private var addonFrequency = [Int: Int]()
    /// Neutral frequency for an addon word with no base row.
    /// Daily words cluster at 4200–5700; 4000 sits just under that
    /// floor so a new addon word can still appear, but does not
    /// outrank 记不住 (4218) on prefix or beam.
    private static let neutralFrequency = 4000
    /// One word boundary in beam scoring (frequency - boundary
    /// per word). This is a fitted constant, not a derived
    /// bound: a split path (f1+f2-boundary+bonuses, where each
    /// word can also carry up to +3400 codeBoost and up to
    /// 2600 of collocation/bigram bonus) competes against a
    /// long-word path whose frequency can be as low as the
    /// 4000 floor, so no single value makes splitting "never
    /// pay". 9500 was fitted on the merged dictionary with a
    /// 40-sentence sample (2026-12-11, local simulation):
    /// top-1 exact segmentation 10/40 at the old 4500 (which
    /// made diyigekw come out as 地一个夸, each extra word
    /// netting +2000-3000), 30/40 at 9500, diyigekw/diyipirf
    /// both start with 第一 at 9500. Known cost: it biases
    /// toward fewer, longer words — two daily words
    /// (5700+5700) lose to a 4200 long entry by 2300 — the
    /// same bias the old flat -8500 had, slightly stronger.
    private static let boundaryCost = 9500
    /// Collocation bonus per word boundary: a quarter of the
    /// pair entry's frequency, capped. Combined collocation +
    /// user-bigram bonus over a whole sentence is capped too,
    /// so overlapping pairs (地一 + 一个) cannot double-count
    /// their way past the boundary cost.
    private static let collocationCap = 1000
    private static let sentenceBonusCap = 2000
    /// Segment-correction penalty, same as whole-word fuzzy.
    /// Eval sweep (tools/eval_rank.py --inject, 129 inject
    /// samples syl3-6 plus 4 targeted exact>=5): 1500 recovers
    /// 93/129 but puts a corrected sentence in the clean top 5
    /// for 130/234 and drops clean top5 hits to 210; 4000
    /// recovers 60/129 with zero clean pollution; 2600
    /// recovers 78/129 (syl3 9/16, syl4 7/8), clean top1/top5
    /// unchanged at 171/215.
    private static let correctionPenalty = 2600
    /// Correction gates, both at the penalty: a corrected
    /// sentence trailing the clean reference by more than the
    /// penalty would lose even with the penalty refunded, so
    /// the typo hypothesis is not credible enough to displace
    /// anything. Merge gate: corrected sentences join the beam
    /// lane only when cleanBest - correctedBest <= this.
    /// Sweep 1000/1500/2000/2600/3000/none: clean
    /// corrected-in-top5 4/9/9/10/15/15 of 234, inject
    /// recovery 74/75/77/78/78/78 of 129 -- 2600 is the knee
    /// (pollution 15 -> 10, recovery unchanged).
    private static let correctionMergeGap = 2600
    /// Position-5 reserve gate: score gate against the weaker
    /// of the best clean sentence and exact #5 expressed on
    /// the sentence scale (stored score - boundaryCost). No
    /// exact-count hard gate: with 5+ exact rows the reserve
    /// may replace exact #5 (never index 0, a learned phrase,
    /// or a clean beam sentence; a disposable partial slot is
    /// preferred). Sweep 0..6000: targeted exact>=5 recovery
    /// 0/4 up to 1500, 1/4 at 2000-3000, 2/4 at 4000+, clean
    /// exact-#5 displacement 0/234 at every gap offline
    /// (exact>=5 at 3+ syllables is rare in the base
    /// dictionary, 4 codes; with addon packages an adult word
    /// at exact #5 can be displaced when this gate passes).
    /// 2600 keeps the penalty principle instead of fitting the
    /// 4 targeted samples. Unconditional reserve control:
    /// recovery 88/129, clean top5 215 -> 210,
    /// corrected-in-top5 218/234.
    private static let correctionReserveGap = 2600
    /// Daily band ceiling. Prefix fetches this band as a second
    /// page so addon stored scores (8100–9200) cannot fill LIMIT.
    private static let dailyScoreCeiling = 7000
    private var userCounts: [String: Int] = [:]
    /// Picks keyed by the code they were chosen under.
    /// Legacy userCounts is word-only and is applied on the exact
    /// lane only, so old learning is kept but cannot cross readings
    /// into beam.
    private var codeCounts: [String: [String: Int]] = [:]
    /// Last pick time per code-counted word (code -> word -> epoch),
    /// in its own file so fp_user_code_counts.json keeps its shape:
    /// counts recorded before this existed have no time and decay
    /// at the middle factor, like legacy phrases.
    private var codeCountTimes: [String: [String: Double]] = [:]
    private var lastLearned: [String: Double] = [:]
    /// Candidate search runs off the main thread. This lock is the
    /// thread boundary: every public method that touches db, caches
    /// or learning state takes it. Internal helpers assume it is held.
    private let accessLock = NSLock()
    /// Phrases the user actually picked for an exact code
    /// (code -> text -> count). A picked sentence like 午安安 for
    /// wuanan is not a dictionary entry: learn() recorded the whole
    /// text, but no query ever boosted that whole text (beam rows
    /// are its constituent words), so picking it three times
    /// changed nothing. Remembering code -> picked text and
    /// injecting it for that code is what makes it stick.
    private var userPhrases: [String: [String: Int]] = [:]
    /// Last pick time per learned phrase (code -> text -> epoch),
    /// kept in its own file so fp_user_phrases.json keeps its original
    /// [String: [String: Int]] shape: installs from before this
    /// existed simply have no times file, their phrases decode
    /// exactly as before and rank as oldest (time 0) at the
    /// middle decay factor, so a new pick outranks an equal-count
    /// legacy phrase but not a well-established one. Without times,
    /// one accidental pick pinned its text first forever and ties
    /// broke by dictionary iteration order.
    private var userPhraseTimes: [String: [String: Double]] = [:]
    private let userCountsURL: URL
    private let codeCountsURL: URL
    private let codeCountTimesURL: URL
    private let userPhrasesURL: URL
    private let userPhraseTimesURL: URL
    private let dictsURL: URL

    static let catalogURL = URL(string: "https://jtcdm.xyz/fullpinyin/manifest.json")!

    var hasDictionary: Bool {
        accessLock.lock()
        defer { accessLock.unlock() }
        return db != nil
    }

    /// Bumped whenever the open dictionary or its addon overlay
    /// changes, so the controller can tell whether its candidate
    /// list was computed against the current dictionary.
    private var dictionaryGenerationValue = 0
    var dictionaryGeneration: Int {
        accessLock.lock()
        defer { accessLock.unlock() }
        return dictionaryGenerationValue
    }

    var activeDictionaryID: String? {
        UserDefaults.standard.string(forKey: "active_dict_id_fullpinyin")
    }

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        userCountsURL = docs.appendingPathComponent("fp_user_counts.json")
        codeCountsURL = docs.appendingPathComponent("fp_user_code_counts.json")
        codeCountTimesURL = docs.appendingPathComponent(
            "fp_user_code_count_times.json")
        userPhrasesURL = docs.appendingPathComponent("fp_user_phrases.json")
        userPhraseTimesURL = docs.appendingPathComponent(
            "fp_user_phrase_times.json")
        dictsURL = docs.appendingPathComponent("dicts", isDirectory: true)
        if let data = try? Data(contentsOf: userCountsURL),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            userCounts = decoded
        }
        if let data = try? Data(contentsOf: codeCountsURL),
           let decoded = try? JSONDecoder()
               .decode([String: [String: Int]].self, from: data) {
            codeCounts = decoded
        }
        if let data = try? Data(contentsOf: codeCountTimesURL),
           let decoded = try? JSONDecoder()
               .decode([String: [String: Double]].self, from: data) {
            codeCountTimes = decoded
        }
        if let data = try? Data(contentsOf: userPhrasesURL),
           let decoded = try? JSONDecoder()
               .decode([String: [String: Int]].self, from: data) {
            userPhrases = decoded
        }
        if let data = try? Data(contentsOf: userPhraseTimesURL),
           let decoded = try? JSONDecoder()
               .decode([String: [String: Double]].self, from: data) {
            userPhraseTimes = decoded
        }
        // Cached in memory: userBoost runs per candidate row per
        // keystroke, reading UserDefaults there was a typing lag source.
        lastLearned = (UserDefaults.standard.dictionary(
            forKey: "user_last_learned") as? [String: Double]) ?? [:]
        if let active = activeDictionaryID {
            // Do not decode addon state synchronously in init:
            // candidates compute without overlay layering for the
            // first moments, then the index lands, caches drop
            // and generation bumps so the strip recomputes. With
            // the binary index this is milliseconds; the legacy
            // first-launch JSON decode happens off the main
            // thread instead of spiking memory during launch.
            openDictionaryUnlocked(id: active, reloadOverlay: false)
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                accessLock.lock()
                reloadAddonKeys()
                // Every overlay-dependent cache: candidates may
                // already have computed (and memoized) against
                // the pre-overlay dictionary in the first moments.
                candidateCache.removeAll()
                queryCache.removeAll()
                shortPrefixCache.removeAll()
                fuzzyCache.removeAll()
                fuzzyVariantCache.removeAll()
                pairWordCache.removeAll()
                pairFreqCache.removeAll()
                assocCache.removeAll()
                dictionaryGenerationValue &+= 1
                accessLock.unlock()
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: .dictionaryOverlayLoaded, object: nil)
                }
            }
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

    // MARK: - Addon overlay state

    private func addonStateURL(id: String) -> URL {
        dictsURL.appendingPathComponent("\(id).addon.json")
    }

    private func loadAddonState(id: String) -> AddonState? {
        guard let data = try? Data(contentsOf: addonStateURL(id: id)),
              let state = try? JSONDecoder().decode(AddonState.self, from: data),
              state.addonID == id,
              Self.rowDict(state.rows) != nil,
              Self.rowDict(state.shadow) != nil
        else { return nil }
        return state
    }

    private func allAddonStates() -> [AddonState] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dictsURL, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.lastPathComponent.hasSuffix(".addon.json") }
            .compactMap {
                loadAddonState(id: String(
                    $0.lastPathComponent.dropLast(".addon.json".count)))
            }
    }

    /// Best-effort write, but a failed one is detectable: the state
    /// then disagrees with dict_versions (see
    /// addonStateIsConsistent) and the next addon update treats it
    /// as untrusted and rebuilds it from one full addon download
    /// instead of silently trusting its shadows.
    private func saveAddonState(_ state: AddonState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(
            at: dictsURL, withIntermediateDirectories: true)
        try? data.write(to: addonStateURL(id: state.addonID),
                        options: .atomic)
    }

    private static func rowKey(_ code: String, _ word: String) -> String {
        code + "\u{1}" + word
    }

    /// [code, word, score] rows keyed by code+word; nil if any row
    /// is malformed, so a bad payload fails instead of half-applying.
    private static func rowDict(_ rows: [[String]]) -> [String: [String]]? {
        var dict: [String: [String]] = [:]
        for row in rows {
            guard row.count == 3, Int32(row[2]) != nil else { return nil }
            dict[rowKey(row[0], row[1])] = row
        }
        return dict
    }

    /// Current rows for `keys` in a DB file (missing key = no row).
    /// Used to capture shadow base rows before an overlay lands.
    private static func rows(in dbURL: URL,
                             keys: [String]) -> [String: [String]]? {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &handle,
                              SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let handle else { return nil }
        defer { sqlite3_close(handle) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle,
              "SELECT score FROM entries WHERE code=? AND word=?",
              -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var found: [String: [String]] = [:]
        for key in keys {
            let parts = key.split(separator: "\u{1}", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            sqlite3_reset(stmt)
            sqlite3_bind_text(stmt, 1, String(parts[0]), -1, transient)
            sqlite3_bind_text(stmt, 2, String(parts[1]), -1, transient)
            if sqlite3_step(stmt) == SQLITE_ROW {
                found[key] = [String(parts[0]), String(parts[1]),
                              String(sqlite3_column_int(stmt, 0))]
            }
        }
        return found
    }

    /// A state is only trusted when it agrees with dict_versions:
    /// the recorded addon version is the state's version and the
    /// "@base" marker names exactly the base the state says its
    /// rows/shadows were merged into. Anything else means a state
    /// write was lost (extension killed between the DB swap that
    /// recorded the versions and the state save, or the save
    /// failed), so the shadows may not describe the DB on disk.
    /// Untrusted states are never used for shadow capture or
    /// restore decisions; the addon is rebuilt from a full
    /// download instead (see downloadFullAddon).
    private func addonStateIsConsistent(
        _ state: AddonState, versions: [String: String]
    ) -> Bool {
        versions[state.addonID] == state.version
            && versions[state.addonID + "@base"]
                == state.baseID + "|" + state.baseVersion
    }

    private enum OverlayPresence { case present, absent, partial }

    /// Whether a DB file actually contains a state's overlay rows,
    /// verified row by row instead of inferred from the marker.
    /// The marker alone cannot tell: switching base A -> B -> A
    /// leaves the overlay in A's file while the marker names B,
    /// and a lost state save leaves the overlay in the DB while
    /// the marker has already moved. Assuming "marker mismatch
    /// means pure base" in those cases recaptures shadows from
    /// overlay rows, after which addon deletes restore the adult
    /// score and dropped words never leave. `.partial` (some rows
    /// present, some not) is an inconsistent DB: callers must not
    /// merge on top of it, they fall back to a full addon
    /// download that cleans the old rows out first. Nil = the DB
    /// could not be read.
    private func overlayPresence(of state: AddonState,
                                 in dbURL: URL) -> OverlayPresence? {
        guard let rows = Self.rowDict(state.rows) else { return nil }
        if rows.isEmpty { return .present }
        guard let found = Self.rows(in: dbURL, keys: Array(rows.keys))
        else { return nil }
        let matches = rows.filter { found[$0.key] == $0.value }.count
        if matches == rows.count { return .present }
        return matches == 0 ? .absent : .partial
    }

    /// Patch chain from `local` to the catalog version, or nil when
    /// no chain reaches it (caller then falls back to full download).
    private func patchChain(for dictionary: CloudDictionary,
                            from local: String) -> [DictionaryPatch]? {
        guard local != dictionary.version,
              let patches = dictionary.patches, !patches.isEmpty
        else { return nil }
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
        return cursor == dictionary.version && !chain.isEmpty ? chain : nil
    }

    /// Operations that merge `newRows` as the overlay of `state`
    /// into a DB copy, plus the resulting state. `overlayPresent`
    /// says whether the DB copy already contains the state's old
    /// rows (same base) or is a pure base DB (base just replaced):
    /// shadows are kept in the first case and recaptured from the
    /// DB copy in the second. Overlay rows removed by the new pack
    /// restore their shadow base row instead of vanishing.
    private func overlayMerge(state: AddonState,
                              newRows: [String: [String]],
                              version: String,
                              overlayPresent: Bool,
                              dbURL: URL)
        -> (payload: PatchPayload, state: AddonState)? {
        let oldRows = Self.rowDict(state.rows) ?? [:]
        let oldShadow = Self.rowDict(state.shadow) ?? [:]
        // Base rows under keys the overlay does not already cover.
        let uncovered = newRows.keys.filter { oldRows[$0] == nil || !overlayPresent }
        guard let baseRows = Self.rows(in: dbURL, keys: Array(uncovered))
        else { return nil }
        var shadow: [String: [String]] = [:]
        for key in newRows.keys {
            if overlayPresent, oldRows[key] != nil {
                if let row = oldShadow[key] { shadow[key] = row }
            } else if let row = baseRows[key] {
                shadow[key] = row
            }
        }
        var upserts: [[String]] = []
        var deletes: [[String]] = []
        for (key, row) in newRows
        where !overlayPresent || oldRows[key] != row {
            upserts.append(row)
        }
        if overlayPresent {
            for key in oldRows.keys where newRows[key] == nil {
                if let row = oldShadow[key] {
                    upserts.append(row)  // restore displaced base row
                } else {
                    deletes.append([oldRows[key]![0], oldRows[key]![1]])
                }
            }
        }
        var newState = state
        newState.version = version
        newState.rows = newRows.values.sorted { $0[0] + $0[1] < $1[0] + $1[1] }
        newState.shadow = shadow.values.sorted { $0[0] + $0[1] < $1[0] + $1[1] }
        return (PatchPayload(from: state.version, to: version,
                             upserts: upserts, deletes: deletes), newState)
    }

    @discardableResult
    private func openDictionary(id: String) -> Bool {
        accessLock.lock()
        defer { accessLock.unlock() }
        return openDictionaryUnlocked(id: id)
    }

    /// Caller must hold accessLock (init excepted: no other
    /// thread can reach the engine yet).
    @discardableResult
    private func openDictionaryUnlocked(id: String,
                                        reloadOverlay: Bool = true) -> Bool {
        for stmt in stmtCache.values { sqlite3_finalize(stmt) }
        stmtCache.removeAll()
        candidateCache.removeAll()
        queryCache.removeAll()
        fuzzyCache.removeAll()
        fuzzyVariantCache.removeAll()
        pairWordCache.removeAll()
        pairFreqCache.removeAll()
        shortPrefixCache.removeAll()
        assocCache.removeAll()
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
        // Pin SQLite page cache at its default 2000 KiB
        // (cache_size = -2000 is the SQLite default, not a
        // reduction below it): stated explicitly so a future
        // change is a deliberate memory/latency trade, given
        // the extension memory ceiling.
        sqlite3_exec(handle, "PRAGMA cache_size = -2000", nil, nil, nil)
        UserDefaults.standard.set(id, forKey: "active_dict_id_fullpinyin")
        if reloadOverlay { reloadAddonKeys() }
        dictionaryGenerationValue &+= 1
        return true
    }

    /// Stable 64-bit FNV-1a over the row key. String.hashValue is
    /// seeded per process, so it cannot be persisted; the overlay
    /// index below is written to disk and must hash identically
    /// across launches.
    private static func stableHash(_ key: String) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return Int(bitPattern: UInt(hash))
    }

    private var overlayIndexURL: URL {
        dictsURL.appendingPathComponent("overlay-index.bin")
    }

    /// Cheap fingerprint of everything reloadAddonKeys depends on:
    /// active base, recorded versions, and each addon state file's
    /// name/size/mtime. Stat only -- never decodes state JSON.
    private func overlayFingerprint() -> UInt64 {
        let versions = UserDefaults.standard
            .dictionary(forKey: "dict_versions") as? [String: String] ?? [:]
        var parts = ["active=" + (activeDictionaryID ?? "")]
        for key in versions.keys.sorted() {
            parts.append(key + "=" + (versions[key] ?? ""))
        }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dictsURL, includingPropertiesForKeys:
                [.fileSizeKey, .contentModificationDateKey])) ?? []
        for file in files
        where file.lastPathComponent.hasSuffix(".addon.json") {
            let values = try? file.resourceValues(
                forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values?.fileSize ?? -1
            let mtime = values?.contentModificationDate?
                .timeIntervalSince1970 ?? -1
            parts.append("\(file.lastPathComponent):\(size):\(mtime)")
        }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in parts.sorted().joined(separator: "|").utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return hash
    }

    /// Compact binary overlay index: header (magic, version,
    /// fingerprint, counts), sorted Int64 hashes, then
    /// (Int64 hash, Int32 frequency) pairs. ~104918 hashes +
    /// ~12851 pairs is about 1.0MB on disk and reads in
    /// milliseconds, versus fully JSON-decoding three addon
    /// state files (104918 rows, 20-40MB transient) on every
    /// extension launch -- the jetsam peak this replaces.
    private func loadOverlayIndex(fingerprint: UInt64)
        -> (Set<Int>, [Int: Int])? {
        guard let data = try? Data(contentsOf: overlayIndexURL),
              data.count >= 24 else { return nil }
        func u32(_ offset: Int) -> UInt32 {
            data.withUnsafeBytes {
                $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            }.littleEndian
        }
        func u64(_ offset: Int) -> UInt64 {
            data.withUnsafeBytes {
                $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
            }.littleEndian
        }
        guard u32(0) == 0x5650_4F53,  // magic, LE bytes "SOPV"
              u32(4) == 1,
              u64(8) == fingerprint else { return nil }
        let hashCount = Int(u32(16))
        let freqCount = Int(u32(20))
        guard hashCount >= 0, freqCount >= 0,
              data.count == 24 + hashCount * 8 + freqCount * 12
        else { return nil }
        var hashes = Set<Int>()
        hashes.reserveCapacity(hashCount)
        var offset = 24
        for _ in 0..<hashCount {
            hashes.insert(Int(bitPattern: UInt(u64(offset))))
            offset += 8
        }
        var frequency: [Int: Int] = [:]
        frequency.reserveCapacity(freqCount)
        for _ in 0..<freqCount {
            let hash = Int(bitPattern: UInt(u64(offset)))
            let score = Int(Int32(bitPattern: u32(offset + 8)))
            frequency[hash] = score
            offset += 12
        }
        return (hashes, frequency)
    }

    private func saveOverlayIndex(fingerprint: UInt64) {
        var data = Data()
        func append32(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func append64(_ value: UInt64) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        append32(0x5650_4F53)  // magic, LE bytes "SOPV"
        append32(1)
        append64(fingerprint)
        append32(UInt32(addonHashes.count))
        append32(UInt32(addonFrequency.count))
        for hash in addonHashes.sorted() {
            append64(UInt64(bitPattern: Int64(hash)))
        }
        for (hash, score) in addonFrequency.sorted(by: { $0.key < $1.key }) {
            append64(UInt64(bitPattern: Int64(hash)))
            append32(UInt32(bitPattern: Int32(score)))
        }
        try? FileManager.default.createDirectory(
            at: dictsURL, withIntermediateDirectories: true)
        try? data.write(to: overlayIndexURL, options: .atomic)
    }

    /// Rebuild overlay indexes from consistent addon state.
    /// Inconsistent states are ignored: the next update rebuilds
    /// them. Until then we do not relabel rows we cannot prove.
    /// Fast path reads the binary index when its fingerprint
    /// still matches; any mismatch (first launch after upgrade,
    /// addon import/update, corrupt index) falls back to decoding
    /// state JSON once and rewriting the index (self-healing).
    private func reloadAddonKeys() {
        let fingerprint = overlayFingerprint()
        if let (hashes, frequency) = loadOverlayIndex(
            fingerprint: fingerprint) {
            addonHashes = hashes
            addonFrequency = frequency
            return
        }
        let versions = UserDefaults.standard
            .dictionary(forKey: "dict_versions") as? [String: String] ?? [:]
        let active = activeDictionaryID
        var hashes = Set<Int>()
        var frequency: [Int: Int] = [:]
        for state in allAddonStates() {
            guard state.baseID == active,
                  addonStateIsConsistent(state, versions: versions)
            else { continue }
            let shadow = Self.rowDict(state.shadow) ?? [:]
            for row in state.rows where row.count >= 2 {
                let key = Self.rowKey(row[0], row[1])
                let hash = Self.stableHash(key)
                hashes.insert(hash)
                if let base = shadow[key], base.count >= 3,
                   let score = Int(base[2]) {
                    frequency[hash] = score
                }
            }
        }
        addonHashes = hashes
        addonFrequency = frequency
        saveOverlayIndex(fingerprint: fingerprint)
    }

    private func rowHash(_ code: String, _ word: String) -> Int {
        Self.stableHash(Self.rowKey(code, word))
    }

    private func isAddonRow(_ code: String, _ word: String) -> Bool {
        addonHashes.contains(rowHash(code, word))
    }

    /// Frequency lane. Addon stored scores are source priority, not
    /// frequency: use the displaced base row's score, or the neutral
    /// floor when the addon word is new. Exact full-code does not
    /// call this.
    private func frequencyScore(_ code: String, _ word: String, _ stored: Int) -> Int {
        let hash = rowHash(code, word)
        guard addonHashes.contains(hash) else { return stored }
        return addonFrequency[hash] ?? Self.neutralFrequency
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
    private var importInProgress = false

    func importDictionary(_ dictionary: CloudDictionary,
                          completion: @escaping (Result<Void, Error>) -> Void) {
        // One import at a time: concurrent imports replace the same DB
        // file and close each other's handles.
        accessLock.lock()
        let busy = importInProgress
        if !busy { importInProgress = true }
        accessLock.unlock()
        guard !busy else {
            DispatchQueue.main.async {
                completion(.failure(EngineError.importBusy))
            }
            return
        }
        let completion: (Result<Void, Error>) -> Void = { [weak self] result in
            if let self {
                self.accessLock.lock()
                self.importInProgress = false
                self.accessLock.unlock()
            }
            completion(result)
        }
        if dictionary.isAddon {
            importAddon(dictionary, completion: completion)
            return
        }
        if importedVersion(id: dictionary.id) == dictionary.version,
           Self.isValidDictionary(at: dictionaryURL(id: dictionary.id)) {
            let ok = openDictionary(id: dictionary.id)
            DispatchQueue.main.async {
                completion(ok ? .success(()) : .failure(EngineError.badDictionary))
            }
            return
        }
        // Same version but the file is corrupt: fall through to a full
        // re-download (patch chain only from a valid local DB).
        // Incremental path: chain patches from the local version, so
        // an update downloads only the changed rows.
        if let local = importedVersion(id: dictionary.id),
           Self.isValidDictionary(at: dictionaryURL(id: dictionary.id)),
           let chain = patchChain(for: dictionary, from: local) {
            applyPatches(chain, dictionary: dictionary,
                         localVersion: local) { [weak self] result in
                // A patch that fails verification (bad sha/payload)
                // must not wedge updates forever: fall back to the
                // full package once. Network errors just report, a
                // full download would fail the same way.
                if case .failure(let error) = result,
                   let engineError = error as? EngineError,
                   engineError == .badDictionary
                       || engineError == .badCatalog {
                    self?.downloadFullDictionary(dictionary,
                                                 completion: completion)
                } else {
                    completion(result)
                }
            }
            return
        }
        downloadFullDictionary(dictionary, completion: completion)
    }

    /// Full base package: first install, corrupt local file, or no
    /// patch chain from the local version. Saved addon overlays
    /// belonging to this base are re-merged into the staging DB
    /// locally, so replacing the base never re-downloads an addon
    /// package; an overlay that fails to re-merge is skipped and
    /// left pending instead of blocking the base update.
    private func downloadFullDictionary(
        _ dictionary: CloudDictionary,
        completion: @escaping (Result<Void, Error>) -> Void) {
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
            let stagingURL = self.dictsURL
                .appendingPathComponent("\(dictionary.id).staging.db")
            do {
                try FileManager.default.createDirectory(
                    at: self.dictsURL, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: stagingURL)
                try FileManager.default.copyItem(at: tempURL, to: stagingURL)
            } catch {
                finish(.failure(error))
                return
            }
            // Re-merge saved addon overlays into the fresh base and
            // recapture their shadows against it. Only overlays
            // that belong to this base dictionary: an addon merged
            // into a different base stays pending for that base
            // (importAddon merges it locally if this base becomes
            // active), it is not silently carried across. One
            // addon failing to re-merge must not block the base
            // update itself: skip it, leave it pending, and let a
            // later check-updates retry it on its own instead of
            // failing the whole base download forever on the same
            // state.
            let versions = UserDefaults.standard
                .dictionary(forKey: "dict_versions") as? [String: String] ?? [:]
            var recordVersions = [dictionary.id: dictionary.version]
            var newStates: [AddonState] = []
            for state in self.allAddonStates() {
                // If the marker would claim this addon is merged
                // into the new base but we do not merge it below,
                // invalidate the marker so it shows pending
                // instead of a false 已最新 over a DB without the
                // overlay rows.
                func invalidateMarkerIfClaimingNewBase() {
                    if versions[state.addonID + "@base"]
                        == dictionary.id + "|" + dictionary.version {
                        recordVersions[state.addonID + "@base"] = ""
                    }
                }
                guard state.baseID == dictionary.id else {
                    invalidateMarkerIfClaimingNewBase()
                    continue
                }
                guard self.addonStateIsConsistent(state,
                                                  versions: versions),
                      let rows = Self.rowDict(state.rows),
                      let merged = self.overlayMerge(
                          state: state, newRows: rows,
                          version: state.version,
                          overlayPresent: false, dbURL: stagingURL),
                      Self.apply(merged.payload, to: stagingURL)
                else {
                    invalidateMarkerIfClaimingNewBase()
                    continue
                }
                var newState = merged.state
                newState.baseID = dictionary.id
                newState.baseVersion = dictionary.version
                newStates.append(newState)
                recordVersions[state.addonID] = state.version
                recordVersions[state.addonID + "@base"] =
                    dictionary.id + "|" + dictionary.version
            }
            guard Self.isValidDictionary(at: stagingURL) else {
                finish(.failure(EngineError.badDictionary))
                return
            }
            // Build indexes here on the background thread so the
            // main-thread open finds them and returns immediately.
            Self.ensureWordIndex(atPath: stagingURL.path)
            self.swapInDictionary(
                stagingURL: stagingURL, id: dictionary.id,
                recordVersions: recordVersions,
                onSuccess: { [weak self] in
                    newStates.forEach { self?.saveAddonState($0) }
                },
                completion: completion)
        }.resume()
    }

    /// Addon update, cheapest first:
    /// 1. already merged at this version into the current base: done;
    /// 2. saved overlay at this version but the base changed:
    ///    re-merge locally, no download;
    /// 3. patch chain from the merged version: download only the
    ///    changed addon rows (plus local re-merge first if the base
    ///    also changed);
    /// 4. otherwise (first merge, legacy install without overlay
    ///    state, no patch chain, or a state inconsistent with
    ///    dict_versions) download the full addon package, which
    ///    also rebuilds the overlay state.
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
        let versions = UserDefaults.standard
            .dictionary(forKey: "dict_versions") as? [String: String] ?? [:]
        let baseVersion = versions[baseID] ?? ""
        let recorded = versions[dictionary.id]
        // Local paths require a state that agrees with
        // dict_versions. An inconsistent state (lost save, killed
        // extension) is untrusted: fall through to the full
        // download, which cleans the old overlay rows out and
        // rebuilds the state instead of merging on top of
        // shadows that may not describe this DB.
        if let state = loadAddonState(id: dictionary.id),
           addonStateIsConsistent(state, versions: versions) {
            // Whether the overlay rows are already in this base
            // DB is verified against the DB itself inside
            // mergeAddonLocally, never inferred from the marker:
            // marker mismatch does not mean pure base (switching
            // bases back, lost state save). A partial overlay is
            // inconsistent and falls back to the full download.
            func localOrFull(chain: [DictionaryPatch]) {
                mergeAddonLocally(
                    state: state, dictionary: dictionary,
                    baseID: baseID, baseVersion: baseVersion,
                    chain: chain
                ) { [weak self] result in
                    if case .failure(let error) = result,
                       let engineError = error as? EngineError,
                       engineError == .badDictionary
                           || engineError == .badCatalog {
                        self?.downloadFullAddon(
                            dictionary, baseID: baseID,
                            baseVersion: baseVersion,
                            completion: completion)
                    } else {
                        completion(result)
                    }
                }
            }
            if recorded == dictionary.version {
                // Base changed under a current overlay: local merge.
                localOrFull(chain: [])
                return
            }
            if let recorded,
               let chain = patchChain(for: dictionary, from: recorded) {
                localOrFull(chain: chain)
                return
            }
        }
        downloadFullAddon(dictionary, baseID: baseID,
                          baseVersion: baseVersion, completion: completion)
    }

    /// Apply a saved overlay (and optionally an addon patch chain)
    /// to a copy of the base DB. Downloads only the patch files.
    private func mergeAddonLocally(
        state: AddonState, dictionary: CloudDictionary,
        baseID: String, baseVersion: String,
        chain: [DictionaryPatch],
        completion: @escaping (Result<Void, Error>) -> Void) {
        let finish: (Result<Void, Error>) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
        }
        // Copying the DB and re-merging ~14k overlay rows must not
        // run on the caller's (main) thread.
        DispatchQueue.global(qos: .userInitiated).async { [self] in
        let workURL = self.dictsURL.appendingPathComponent("\(baseID).merging.db")
        do {
            try FileManager.default.createDirectory(
                at: self.dictsURL, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: workURL)
            try FileManager.default.copyItem(
                at: self.dictionaryURL(id: baseID), to: workURL)
        } catch {
            finish(.failure(error))
            return
        }
        var current = state
        // Decide from the DB copy itself, using the state's
        // baseID/baseVersion only as part of the consistency
        // check the caller already did: the marker naming another
        // base does not make this DB pure (its file may still
        // carry the overlay from before a base switch).
        switch self.overlayPresence(of: state, in: workURL) {
        case .present:
            // Rows already merged. Shadows may have been captured
            // against another base version; they are kept as the
            // best available approximation (a later addon delete
            // restores that base row) instead of recapturing them
            // from the overlay rows now in the DB, which would
            // make deletes restore the addon score forever.
            break
        case .absent:
            guard let rows = Self.rowDict(state.rows),
                  let merged = self.overlayMerge(
                      state: state, newRows: rows, version: state.version,
                      overlayPresent: false, dbURL: workURL),
                  Self.apply(merged.payload, to: workURL)
            else {
                try? FileManager.default.removeItem(at: workURL)
                finish(.failure(EngineError.badDictionary))
                return
            }
            current = merged.state
        case .partial, nil:
            // Inconsistent DB: do not merge on top of it. The
            // caller falls back to a full addon download, which
            // cleans the old overlay rows out first.
            try? FileManager.default.removeItem(at: workURL)
            finish(.failure(EngineError.badDictionary))
            return
        }
        func step(_ index: Int) {
            if index == chain.count {
                guard Self.isValidDictionary(at: workURL) else {
                    try? FileManager.default.removeItem(at: workURL)
                    finish(.failure(EngineError.badDictionary))
                    return
                }
                var newState = current
                newState.baseID = baseID
                newState.baseVersion = baseVersion
                self.swapInDictionary(
                    stagingURL: workURL, id: baseID,
                    recordVersions: [
                        dictionary.id: dictionary.version,
                        dictionary.id + "@base":
                            baseID + "|" + baseVersion],
                    onSuccess: { [weak self] in
                        self?.saveAddonState(newState)
                    },
                    completion: completion)
                return
            }
            let patch = chain[index]
            guard let url = URL(string: patch.url) else {
                try? FileManager.default.removeItem(at: workURL)
                finish(.failure(EngineError.badCatalog))
                return
            }
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 60
            URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
                guard let self else { return }
                if let error {
                    try? FileManager.default.removeItem(at: workURL)
                    finish(.failure(error))
                    return
                }
                guard let data,
                      Self.sha256(of: data) == patch.sha256.lowercased(),
                      let payload = try? JSONDecoder()
                          .decode(PatchPayload.self, from: data),
                      payload.from == patch.from, payload.to == patch.to,
                      payload.from == current.version,
                      let next = self.applyAddonPatch(
                          payload, state: current, dbURL: workURL)
                else {
                    try? FileManager.default.removeItem(at: workURL)
                    finish(.failure(EngineError.badDictionary))
                    return
                }
                current = next
                step(index + 1)
            }.resume()
        }
        step(0)
        }
    }

    /// One addon patch against a DB copy that already contains the
    /// overlay: upserts replace overlay rows (capturing the shadow
    /// base row for keys the overlay did not cover), deletes remove
    /// the overlay row and restore its shadow. A delete for a key
    /// the overlay does not hold is ignored, so it can never remove
    /// a plain base row. Returns the updated overlay state.
    private func applyAddonPatch(_ payload: PatchPayload,
                                 state: AddonState,
                                 dbURL: URL) -> AddonState? {
        guard let upsertRows = Self.rowDict(payload.upserts),
              payload.deletes.allSatisfy({ $0.count == 2 })
        else { return nil }
        var rows = Self.rowDict(state.rows) ?? [:]
        var shadow = Self.rowDict(state.shadow) ?? [:]
        let uncovered = upsertRows.keys.filter { rows[$0] == nil }
        guard let baseRows = Self.rows(in: dbURL, keys: Array(uncovered))
        else { return nil }
        var upserts: [[String]] = []
        var deletes: [[String]] = []
        for row in payload.deletes {
            let key = Self.rowKey(row[0], row[1])
            guard rows[key] != nil else { continue }
            rows.removeValue(forKey: key)
            if let shadowRow = shadow.removeValue(forKey: key) {
                upserts.append(shadowRow)
            } else {
                deletes.append(row)
            }
        }
        for (key, row) in upsertRows {
            if rows[key] == nil, let baseRow = baseRows[key] {
                shadow[key] = baseRow
            }
            rows[key] = row
            upserts.append(row)
        }
        let ops = PatchPayload(from: payload.from, to: payload.to,
                               upserts: upserts, deletes: deletes)
        guard Self.apply(ops, to: dbURL) else { return nil }
        var newState = state
        newState.version = payload.to
        newState.rows = rows.values.sorted { $0[0] + $0[1] < $1[0] + $1[1] }
        newState.shadow = shadow.values.sorted { $0[0] + $0[1] < $1[0] + $1[1] }
        return newState
    }

    /// Full addon package: first merge, legacy install without
    /// overlay state, or no patch chain. Rows the previous overlay
    /// held but the new package dropped restore their shadow.
    private func downloadFullAddon(
        _ dictionary: CloudDictionary, baseID: String,
        baseVersion: String,
        completion: @escaping (Result<Void, Error>) -> Void) {
        let finish: (Result<Void, Error>) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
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
                  Self.sha256(of: data) == dictionary.sha256.lowercased()
            else {
                finish(.failure(EngineError.badDictionary))
                return
            }
            // Full-pinyin addon packs ship as a SQLite DB of
            // entries; convert to the same upsert rows the JSON
            // patch format carries.
            let payload: PatchPayload
            if dictionary.url.hasSuffix(".db") {
                guard let rows = Self.rowsFromAddonDB(data) else {
                    finish(.failure(EngineError.badDictionary))
                    return
                }
                payload = PatchPayload(
                    from: "", to: dictionary.version,
                    upserts: rows, deletes: [])
            } else if let decoded = try? JSONDecoder()
                        .decode(PatchPayload.self, from: data),
                      decoded.to == dictionary.version {
                payload = decoded
            } else {
                finish(.failure(EngineError.badDictionary))
                return
            }
            guard var newRows = Self.rowDict(payload.upserts),
                  payload.deletes.allSatisfy({ $0.count == 2 })
            else {
                finish(.failure(EngineError.badDictionary))
                return
            }
            for row in payload.deletes {
                newRows.removeValue(forKey: Self.rowKey(row[0], row[1]))
            }
            let workURL = self.dictsURL
                .appendingPathComponent("\(baseID).merging.db")
            do {
                try FileManager.default.createDirectory(
                    at: self.dictsURL, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: workURL)
                try FileManager.default.copyItem(
                    at: self.dictionaryURL(id: baseID), to: workURL)
            } catch {
                finish(.failure(error))
                return
            }
            // Previous overlay counts only when the state agrees
            // with dict_versions AND its rows are verified present
            // in this DB copy; then shadows are kept and rows the
            // new pack dropped restore them. A consistent state
            // whose rows are absent (merged into another base)
            // recaptures shadows from the pure DB copy. Anything
            // else -- state disagreeing with dict_versions (lost
            // save) or a partial overlay -- is untrusted: clean
            // the old overlay rows out of the copy first (delete
            // them, restore their shadows) so no ghost rows
            // survive and shadows for the new pack are captured
            // from base rows, not from leftover overlay scores.
            // One residual approximation: if the DB overlay is
            // newer than the untrusted state (state save lost
            // after an addon update), keys only the newer pack
            // holds are not in the old state to clean, so their
            // recaptured shadow can be the overlay score. The
            // rows themselves are correct; only a later delete of
            // such a word restores that score instead of the base
            // row, until the next base replacement recaptures it.
            // Legacy installs have no state but may already carry
            // overlay rows in the DB: their captured shadows can
            // be the old overlay score rather than the base row,
            // so a later addon delete restores that score instead
            // of the base row. One-time approximation; the word
            // stays findable either way.
            let versions = UserDefaults.standard
                .dictionary(forKey: "dict_versions") as? [String: String] ?? [:]
            let previous = self.loadAddonState(id: dictionary.id)
            var overlayPresent = false
            var baseState = AddonState(
                addonID: dictionary.id, version: "",
                baseID: baseID, baseVersion: baseVersion,
                rows: [], shadow: [])
            if let previous {
                let presence = self.addonStateIsConsistent(
                        previous, versions: versions)
                    ? self.overlayPresence(of: previous, in: workURL)
                    : nil
                switch presence {
                case .present:
                    overlayPresent = true
                    baseState = previous
                case .absent:
                    baseState = previous
                case .partial, nil:
                    let clean = PatchPayload(
                        from: previous.version, to: dictionary.version,
                        upserts: previous.shadow,
                        deletes: previous.rows.map { [$0[0], $0[1]] })
                    guard Self.apply(clean, to: workURL) else {
                        try? FileManager.default.removeItem(at: workURL)
                        finish(.failure(EngineError.badDictionary))
                        return
                    }
                }
            }
            guard let merged = self.overlayMerge(
                      state: baseState, newRows: newRows,
                      version: dictionary.version,
                      overlayPresent: overlayPresent, dbURL: workURL),
                  Self.apply(merged.payload, to: workURL),
                  Self.isValidDictionary(at: workURL)
            else {
                try? FileManager.default.removeItem(at: workURL)
                finish(.failure(EngineError.badDictionary))
                return
            }
            var newState = merged.state
            newState.baseID = baseID
            newState.baseVersion = baseVersion
            self.swapInDictionary(
                stagingURL: workURL, id: baseID,
                recordVersions: [
                    dictionary.id: dictionary.version,
                    dictionary.id + "@base": baseID + "|" + baseVersion],
                onSuccess: { [weak self] in
                    self?.saveAddonState(newState)
                },
                completion: completion)
        }.resume()
    }

    /// Download each base patch in order and apply it to a copy of
    /// the local DB; only swap the copy in after the whole chain
    /// verifies. Addon overlays merged into the old base stay
    /// merged: only overlay rows a patch touched are restored (the
    /// overlay wins over the base row, as a full re-merge would),
    /// their shadows follow the patch, and the addon marker moves
    /// to the new base version so the addon stays 已最新 instead of
    /// re-downloading its whole package.
    private func applyPatches(_ chain: [DictionaryPatch],
                              dictionary: CloudDictionary,
                              localVersion: String,
                              completion: @escaping (Result<Void, Error>) -> Void) {
        let finish: (Result<Void, Error>) -> Void = { result in
            DispatchQueue.main.async { completion(result) }
        }
        let workURL = dictsURL.appendingPathComponent("\(dictionary.id).patching.db")
        do {
            try FileManager.default.createDirectory(
                at: dictsURL, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: workURL)
            try FileManager.default.copyItem(
                at: dictionaryURL(id: dictionary.id), to: workURL)
        } catch {
            finish(.failure(error))
            return
        }
        let versions = UserDefaults.standard
            .dictionary(forKey: "dict_versions") as? [String: String] ?? [:]
        let overlays = allAddonStates().filter {
            $0.baseID == dictionary.id
                && $0.baseVersion == localVersion
                && versions[$0.addonID + "@base"]
                    == dictionary.id + "|" + localVersion
                && versions[$0.addonID] == $0.version
        }
        // Final base row per touched key: score row, or nil = deleted.
        var touched: [String: [String]?] = [:]
        func step(_ index: Int) {
            if index == chain.count {
                var recordVersions = [dictionary.id: dictionary.version]
                var newStates: [AddonState] = []
                for state in overlays {
                    let rows = Self.rowDict(state.rows) ?? [:]
                    var shadow = Self.rowDict(state.shadow) ?? [:]
                    var restore: [[String]] = []
                    for (key, baseRow) in touched where rows[key] != nil {
                        restore.append(rows[key]!)
                        if let baseRow {
                            shadow[key] = baseRow
                        } else {
                            shadow.removeValue(forKey: key)
                        }
                    }
                    if !restore.isEmpty {
                        let ops = PatchPayload(
                            from: localVersion, to: dictionary.version,
                            upserts: restore, deletes: [])
                        guard Self.apply(ops, to: workURL) else {
                            try? FileManager.default.removeItem(at: workURL)
                            finish(.failure(EngineError.badDictionary))
                            return
                        }
                    }
                    var newState = state
                    newState.baseVersion = dictionary.version
                    newState.shadow = shadow.values
                        .sorted { $0[0] + $0[1] < $1[0] + $1[1] }
                    newStates.append(newState)
                    recordVersions[state.addonID] = state.version
                    recordVersions[state.addonID + "@base"] =
                        dictionary.id + "|" + dictionary.version
                }
                guard Self.isValidDictionary(at: workURL) else {
                    try? FileManager.default.removeItem(at: workURL)
                    finish(.failure(EngineError.badDictionary))
                    return
                }
                Self.ensureWordIndex(atPath: workURL.path)
                swapInDictionary(
                    stagingURL: workURL, id: dictionary.id,
                    recordVersions: recordVersions,
                    onSuccess: { [weak self] in
                        newStates.forEach { self?.saveAddonState($0) }
                    },
                    completion: completion)
                return
            }
            let patch = chain[index]
            guard let url = URL(string: patch.url) else {
                try? FileManager.default.removeItem(at: workURL)
                finish(.failure(EngineError.badCatalog))
                return
            }
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 60
            URLSession.shared.dataTask(with: request) { data, _, error in
                if let error {
                    try? FileManager.default.removeItem(at: workURL)
                    finish(.failure(error))
                    return
                }
                guard let data,
                      Self.sha256(of: data) == patch.sha256.lowercased(),
                      let payload = try? JSONDecoder()
                          .decode(PatchPayload.self, from: data),
                      payload.from == patch.from, payload.to == patch.to,
                      Self.rowDict(payload.upserts) != nil,
                      payload.deletes.allSatisfy({ $0.count == 2 }),
                      Self.apply(payload, to: workURL)
                else {
                    try? FileManager.default.removeItem(at: workURL)
                    finish(.failure(EngineError.badDictionary))
                    return
                }
                for row in payload.deletes {
                    touched[Self.rowKey(row[0], row[1])] = .some(nil)
                }
                for row in payload.upserts {
                    touched[Self.rowKey(row[0], row[1])] = .some(row)
                }
                step(index + 1)
            }.resume()
        }
        step(0)
    }

    private static func rowsFromAddonDB(_ data: Data) -> [[String]]? {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("fp-addon-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? data.write(to: tmp)) != nil else { return nil }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(tmp.path, &handle,
                              SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let handle else { return nil }
        defer { sqlite3_close(handle) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(
                handle, "SELECT code, word, score FROM entries",
                -1, &stmt, nil) == SQLITE_OK, let stmt
        else { return nil }
        defer { sqlite3_finalize(stmt) }
        var rows: [[String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let c = sqlite3_column_text(stmt, 0),
                  let w = sqlite3_column_text(stmt, 1)
            else { continue }
            rows.append([String(cString: c), String(cString: w),
                         String(sqlite3_column_int(stmt, 2))])
        }
        return rows.isEmpty ? nil : rows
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
            "INSERT INTO entries (code, word, score, initials, flat) VALUES (?,?,?,?,?)",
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
                // initials/flat are tokenwise first letters of
                // the space-separated code ("ni hao" -> "n h").
                let initials = row[0].split(separator: " ")
                    .compactMap { $0.first }.map(String.init)
                    .joined(separator: " ")
                sqlite3_bind_text(insertStmt, 4, initials, -1, transient)
                sqlite3_bind_text(insertStmt, 5, initials, -1, transient)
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

    /// Swap a validated staging DB in for `id` on the main thread,
    /// keeping the old file as backup until the new one opens. On any
    /// failure the old DB is restored and reopened, and no version is
    /// recorded. Versions are recorded only after a successful open.
    private func swapInDictionary(stagingURL: URL, id: String,
                                  recordVersions: [String: String],
                                  onSuccess: (() -> Void)? = nil,
                                  completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.main.async { [self] in
            // Hold accessLock for the whole swap: a background
            // candidate search must never step a statement this
            // thread is finalizing or use the db after close.
            // Completion fires after unlocking so a completion
            // that calls back into the engine cannot deadlock.
            accessLock.lock()
            var outcome: Result<Void, Error> =
                .failure(EngineError.badDictionary)
            defer {
                accessLock.unlock()
                completion(outcome)
            }
            let destination = dictionaryURL(id: id)
            let backupURL = dictsURL.appendingPathComponent("\(id).backup.db")
            for stmt in stmtCache.values { sqlite3_finalize(stmt) }
            stmtCache.removeAll()
            candidateCache.removeAll()
            queryCache.removeAll()
            fuzzyCache.removeAll()
            fuzzyVariantCache.removeAll()
            pairWordCache.removeAll()
            shortPrefixCache.removeAll()
            assocCache.removeAll()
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
                // Overlay reload deferred until versions/state
                // are recorded below: reloading here would decode
                // against the old overlay and then again after,
                // doubling the transient peak on the main thread.
                guard openDictionaryUnlocked(id: id,
                                             reloadOverlay: false) else {
                    try? FileManager.default.removeItem(at: destination)
                    if hadOld {
                        try? FileManager.default.moveItem(
                            at: backupURL, to: destination)
                        _ = openDictionaryUnlocked(id: id)
                    }
                    outcome = .failure(EngineError.badDictionary)
                    return
                }
                try? FileManager.default.removeItem(at: backupURL)
                var versions = UserDefaults.standard
                    .dictionary(forKey: "dict_versions") as? [String: String] ?? [:]
                for (key, value) in recordVersions { versions[key] = value }
                UserDefaults.standard.set(versions, forKey: "dict_versions")
                onSuccess?()
                // The single overlay reload for this swap, now
                // that versions/state are recorded (fingerprint
                // mismatch forces one decode + binary index
                // rewrite), so score lanes apply immediately
                // after import without a restart.
                reloadAddonKeys()
                shortPrefixCache.removeAll()
                queryCache.removeAll()
                candidateCache.removeAll()
                dictionaryGenerationValue &+= 1
                outcome = .success(())
            } catch {
                _ = openDictionaryUnlocked(id: id)
                outcome = .failure(error)
            }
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
        accessLock.lock()
        defer { accessLock.unlock() }
        candidateCache.removeAll()
        queryCache.removeAll()
        fuzzyCache.removeAll()
        fuzzyVariantCache.removeAll()
        pairWordCache.removeAll()
        pairFreqCache.removeAll()
        shortPrefixCache.removeAll()
        assocCache.removeAll()
    }

    private var stmtCache: [String: OpaquePointer] = [:]
    /// Raw dictionary rows (pre user-boost) memoized by query: the beam
    /// search and fuzzy correction re-ask for the same codes many times
    /// per keystroke, and prefix scans sort thousands of rows.
    private var queryCache = HalfEvictingCache<[(String, Int)]>(limit: 800)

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
    private var candidateCache = HalfEvictingCache<CachedCandidates>(limit: 250)
    private var fuzzyCache = HalfEvictingCache<[(String, Int)]>(limit: 250)
    private var fuzzyVariantCache = HalfEvictingCache<[(String, Int)]>(limit: 250)
    private var pairWordCache = HalfEvictingCache<Bool>(limit: 4000)
    private var pairFreqCache = HalfEvictingCache<Int>(limit: 4000)
    private var shortPrefixCache: [String: [(String, Int)]] = [:]
    private var trackDepth = 0
    private var trackWords = Set<Int>()
    private var trackPrevs = Set<Int>()
    private var trackCodes = Set<Int>()
    private var trackExpiry = TimeInterval.infinity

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

    // MARK: - Full-pinyin candidate engine
    //
    // Written for full pinyin from scratch: the buffer is segmented
    // into syllables of variable length (a/an/ang/zhuang), and a
    // beam over syllable positions composes words. Dictionary codes
    // are space-separated syllables ("ni hao") with tokenwise
    // initials ("n h") in the initials column, both from the
    // fullpinyin cloud dictionary (雾凇拼音 8105 + base).
    // Abbreviation (nh = 你好) and mixed input (nhao / niha) query
    // by token pattern; no long-word completion is offered: a word
    // covering more syllables than typed never appears.

    private static let syllableList = """
    a ai an ang ao ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu ca cai can cang cao ce cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci cong cou cu cuan cui cun cuo da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo e ei en eng er fa fan fang fei fen feng fo fou fu ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen heng hong hou hu hua huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan kang kao ke kei ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian liang liao lie lin ling liu lo long lou lu luan lun luo lv lve ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou mu na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou nu nuan nuo nv nve o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia qian qiang qiao qie qin qing qiong qiu qu quan que qun ran rang rao re ren reng ri rong rou ru rua ruan rui run ruo sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan shuang shui shun shuo si song sou su suan sui sun suo ta tai tan tang tao te tei teng ti tian tiao tie ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun za zai zan zang zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo zi zong zou zu zuan zui zun zuo
    """
    private static let syllables: Set<String> = Set(
        syllableList.split(separator: " ").map(String.init))
    private static let aliases: [String: String] = [
        "jv": "ju", "qv": "qu", "xv": "xu", "yv": "yu",
        "lue": "lve", "nue": "nve",
        "jvan": "juan", "qvan": "quan", "xvan": "xuan", "yvan": "yuan",
        "jve": "jue", "qve": "que", "xve": "xue", "yve": "yue",
        "jvn": "jun", "qvn": "qun", "xvn": "xun", "yvn": "yun",
    ]
    private static let initials: Set<String> = [
        "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h",
        "j", "q", "x", "zh", "ch", "sh", "r", "z", "c", "s", "y", "w",
    ]

    private static func canonicalSyllable(_ typed: String) -> String? {
        if syllables.contains(typed) { return typed }
        return aliases[typed]
    }

    /// One token of a parse: a full syllable, an initial-only
    /// abbreviation token, or an unfinished tail (prefix of a
    /// syllable, only allowed last).
    private enum TokenKind { case syllable, initial, tail }
    private struct Token {
        let text: String        // canonical syllable or initial
        let letters: Int        // typed letters consumed
        let kind: TokenKind
    }

    /// All parses of the buffer into tokens, best first (fewer
    /// abbreviation/tail tokens, fewer tokens). Capped: ambiguity
    /// explodes on long buffers and the beam only needs the
    /// plausible segmentations.
    private static func parses(of buffer: String) -> [[Token]] {
        let chars = Array(buffer)
        var found: [[Token]] = []
        func walk(_ pos: Int, _ tokens: [Token]) {
            guard found.count < 40 else { return }
            if pos == chars.count {
                if !tokens.isEmpty { found.append(tokens) }
                return
            }
            // Full syllables, longest first.
            for len in stride(from: min(6, chars.count - pos),
                              through: 1, by: -1) {
                let typed = String(chars[pos..<(pos + len)])
                if let canon = canonicalSyllable(typed) {
                    walk(pos + len, tokens + [Token(
                        text: canon, letters: len, kind: .syllable)])
                }
            }
            // Initial-only token (abbreviation / mixed input).
            for len in [2, 1] where pos + len <= chars.count {
                let typed = String(chars[pos..<(pos + len)])
                if initials.contains(typed),
                   pos + len < chars.count {
                    walk(pos + len, tokens + [Token(
                        text: typed, letters: len, kind: .initial)])
                }
            }
            // Unfinished tail: the rest is a syllable prefix.
            let rest = String(chars[pos...])
            if rest.count <= 5,
               syllables.contains(where: { $0.hasPrefix(rest) }) {
                found.append(tokens + [Token(
                    text: rest, letters: rest.count, kind: .tail)])
            }
        }
        walk(0, [])
        func rank(_ tokens: [Token]) -> Int {
            let abbrev = tokens.filter { $0.kind == .initial }.count
            let tail = tokens.contains { $0.kind == .tail } ? 1 : 0
            let singleVowel = tokens.filter {
                $0.kind == .syllable && $0.text.count == 1
            }.count
            return abbrev * 1000 + tail * 100 + tokens.count * 10
                + (tokens.count > 1 ? singleVowel * 50 : 0)
        }
        return found.sorted { rank($0) < rank($1) }
    }

    /// Display segmentation for the preview label: best parse
    /// joined by spaces (abbreviation tokens stay as typed).
    static func displaySegmentation(_ buffer: String) -> [String] {
        parses(of: buffer).first?.map(\.text) ?? [buffer]
    }

    private func exactRows(code: String, limit: Int) -> [(String, Int)] {
        cachedRows("e|\(code)|\(limit)") {
            query(sql: "SELECT word, score FROM entries "
                      + "WHERE code = ? ORDER BY score DESC LIMIT ?",
                  bind: code, limit: limit)
        }
    }

    /// Token-pattern query for abbreviation / mixed / tail input.
    /// GLOB pattern plus a token-count constraint, so a word
    /// never covers more syllables than the user typed (no
    /// long-word completion).
    private func patternRows(tokens: [Token],
                             limit: Int) -> [(String, Int)] {
        let pattern = tokens.map { token -> String in
            switch token.kind {
            case .syllable: return token.text
            case .initial, .tail: return token.text + "*"
            }
        }.joined(separator: " ")
        // Token-count constraint: GLOB * crosses spaces, so
        // without it "n* h*" also matches nin hai mei you.
        let spaces = tokens.count - 1
        return cachedRows("g|\(pattern)|\(limit)") {
            query(sql: "SELECT word, score FROM entries "
                      + "WHERE code GLOB ? AND length(code) "
                      + "- length(replace(code, ' ', '')) = \(spaces) "
                      + "ORDER BY score DESC LIMIT ?",
                  bind: pattern, limit: limit)
        }
    }

    private func rankedRows(_ rows: [(String, Int)], code: String,
                            typedCode: String) -> [(String, Int)] {
        rowsWithLearnedPhrases(rows, code: typedCode)
            .map { ($0.0, frequencyScore(code, $0.0, $0.1)
                       + codeBoost(typedCode, $0.0)) }
            .sorted { $0.1 > $1.1 }
    }

    /// Beam composition over one full-syllable parse: words cover
    /// 1-4 syllables, score is frequency minus a per-word boundary
    /// cost plus collocation/bigram bonus, same scale as the
    /// double-pinyin engine. Returns best sentences and the best
    /// first-word partials.
    private func beamSentences(
        syllables: [String], typedCode: String
    ) -> (sentences: [(String, Int)], partials: [(String, Int, Int)]) {
        let n = syllables.count
        var dp: [[(Int, String, String, Int)]] = Array(
            repeating: [], count: n + 1)
        dp[0] = [(0, "", "", 0)]
        var pairMemo: [String: Int] = [:]
        for i in 0..<n {
            var rowsByLength: [Int: [(String, Int)]] = [:]
            for length in 1...4 where i + length <= n {
                let code = syllables[i..<(i + length)]
                    .joined(separator: " ")
                let ranked = rankedRows(
                    exactRows(code: code, limit: 40), code: code,
                    typedCode: typedCode)
                    .map { ($0.0, $0.1 - Self.boundaryCost) }
                rowsByLength[length] = Array(ranked.prefix(8))
            }
            for current in dp[i] {
                for length in 1...4 where i + length <= n {
                    for row in rowsByLength[length] ?? [] {
                        var bonus = 0
                        if !current.2.isEmpty {
                            let key = current.2 + "\u{1}" + row.0
                            if let memo = pairMemo[key] {
                                bonus = memo
                            } else {
                                let pairFreq = dictionaryFrequency(
                                    current.2 + row.0)
                                if pairFreq > 0 {
                                    bonus += min(pairFreq / 4,
                                                 Self.collocationCap)
                                }
                                if let count = bigrams[current.2]?[row.0] {
                                    bonus += min(count, 4) * 400
                                }
                                pairMemo[key] = bonus
                            }
                            bonus = min(bonus, max(
                                0, Self.sentenceBonusCap - current.3))
                        }
                        dp[i + length].append((
                            current.0 + row.1 + bonus,
                            current.1 + row.0, row.0,
                            current.3 + bonus))
                    }
                }
            }
            if i + 1 <= n, !dp[i + 1].isEmpty {
                dp[i + 1] = Array(dp[i + 1]
                    .sorted { $0.0 > $1.0 }.prefix(40))
            }
        }
        var seen = Set<String>()
        let sentences = dp[n]
            .map { ($0.0 + codeBoost(typedCode, $0.1), $0.1) }
            .sorted { $0.0 > $1.0 }
            .filter { !$0.1.isEmpty && seen.insert($0.1).inserted }
            .prefix(5).map { ($0.1, $0.0) }
        // Partials: best words covering a prefix of the parse.
        var partials: [(String, Int, Int)] = []
        for length in 1..<n {
            let code = syllables[0..<length].joined(separator: " ")
            for row in rankedRows(exactRows(code: code, limit: 40),
                                  code: code, typedCode: typedCode)
                .prefix(8) {
                partials.append((row.0, length, row.1))
            }
        }
        return (sentences, partials)
    }

    /// Fuzzy-syllable variants (平翘舌/前后鼻音/n-l), only when the
    /// user enabled 模糊音 (default off).
    private static func fuzzyVariants(_ syllable: String) -> [String] {
        var out: [String] = []
        let pairs = [("zh", "z"), ("ch", "c"), ("sh", "s"),
                     ("ang", "an"), ("eng", "en"), ("ing", "in"),
                     ("n", "l")]
        for (a, b) in pairs {
            if syllable.hasPrefix(a) {
                out.append(b + syllable.dropFirst(a.count))
            } else if syllable.hasPrefix(b), a.count > b.count
                        || syllable.count > 1 {
                let v = a + syllable.dropFirst(b.count)
                if syllables.contains(v) { out.append(v) }
            }
            if syllable.hasSuffix(a) {
                out.append(String(syllable.dropLast(a.count)) + b)
            } else if syllable.hasSuffix(b) {
                let v = String(syllable.dropLast(b.count)) + a
                if syllables.contains(v) { out.append(v) }
            }
        }
        return Array(Set(out.filter { syllables.contains($0) }))
    }

    private var fuzzyEnabled: Bool {
        UserDefaults.standard.bool(forKey: "fuzzy_pinyin")
    }

    func candidates(for buffer: String) -> [Candidate] {
        accessLock.lock()
        defer { accessLock.unlock() }
        return candidatesLocked(for: buffer)
    }

    private func candidatesLocked(for buffer: String) -> [Candidate] {
        let now = Date().timeIntervalSince1970
        if let cached = candidateCache[buffer], now < cached.expiry {
            return cached.result
        }
        boostNow = now
        trackWords = []; trackPrevs = []; trackCodes = []
        trackExpiry = .infinity
        trackDepth += 1
        let result = computeCandidates(for: buffer)
        trackDepth -= 1
        candidateCache[buffer] = CachedCandidates(
            result: result, words: trackWords, prevs: trackPrevs,
            codes: trackCodes, expiry: trackExpiry)
        trackWords = []; trackPrevs = []; trackCodes = []
        trackExpiry = .infinity
        return result
    }

    private func computeCandidates(for buffer: String) -> [Candidate] {
        guard !buffer.isEmpty else { return [] }
        migrateLegacyCountsIfNeeded()
        trackCodes.insert(buffer.hashValue)
        var result: [Candidate] = []
        var seen = Set<String>()
        func add(_ text: String, _ consumed: Int, _ score: Int) {
            let key = "\(text)|\(consumed)"
            guard !seen.contains(key), !text.isEmpty else { return }
            seen.insert(key)
            result.append(Candidate(text: text, consumed: consumed,
                                    score: score))
        }
        // Learned phrases for this exact typed code first.
        for phrase in rankedPhrases(for: buffer).prefix(3) {
            add(phrase.text, buffer.count,
                100_000 + Int(phrase.effective * 100))
        }

        let allParses = Self.parses(of: buffer)
        let fullParses = allParses.filter {
            $0.allSatisfy { $0.kind == .syllable }
        }
        // Exact whole words for every full parse, frequency order.
        var exactAll: [(String, Int)] = []
        for parse in fullParses.prefix(6) {
            let code = parse.map(\.text).joined(separator: " ")
            exactAll += rankedRows(exactRows(code: code, limit: 90),
                                   code: code, typedCode: buffer)
        }
        exactAll.sort { $0.1 > $1.1 }
        for row in exactAll.prefix(5) {
            add(row.0, buffer.count, row.1)
        }
        // Beam sentences from the best full parses.
        var sentences: [(String, Int)] = []
        var partials: [(String, Int, Int, Int)] = []  // text, syllables, score, letters
        for parse in fullParses.prefix(3) where parse.count >= 2 {
            let beam = beamSentences(
                syllables: parse.map(\.text), typedCode: buffer)
            sentences += beam.sentences
            for p in beam.partials {
                let letters = parse[0..<p.1]
                    .reduce(0) { $0 + $1.letters }
                partials.append((p.0, p.1, p.2, letters))
            }
        }
        sentences.sort { $0.1 > $1.1 }
        for row in sentences.prefix(5) {
            add(row.0, buffer.count, row.1)
        }
        // Abbreviation / mixed / tail lanes before the exact
        // tail: for niha the pattern lane is the point of the
        // input, exact ni ha words are not.
        for parse in allParses
        where parse.contains(where: { $0.kind != .syllable }) {
            let code = parse.map(\.text).joined(separator: " ")
            for row in rankedRows(patternRows(tokens: parse, limit: 60),
                                  code: code, typedCode: buffer)
                .prefix(20) {
                add(row.0, buffer.count, row.1)
            }
        }
        for row in exactAll.dropFirst(5).prefix(25) {
            add(row.0, buffer.count, row.1)
        }
        // Abbreviation sentence composition: a long initial
        // string (jttqbc) has no whole-phrase entry, so beam
        // over token segments like the syllable beam.
        if let parse = allParses.first(where: {
            $0.count >= 3 && $0.contains { $0.kind == .initial }
        }) {
            let n = parse.count
            var dp: [[(Int, String)]] = Array(repeating: [], count: n + 1)
            dp[0] = [(0, "")]
            for i in 0..<n {
                var rowsByLength: [Int: [(String, Int)]] = [:]
                for length in 1...4 where i + length <= n {
                    let segment = Array(parse[i..<(i + length)])
                    let code = segment.map(\.text)
                        .joined(separator: " ")
                    rowsByLength[length] = Array(rankedRows(
                        patternRows(tokens: segment, limit: 40),
                        code: code, typedCode: buffer)
                        .prefix(8)
                        .map { ($0.0, $0.1 - Self.boundaryCost) })
                }
                for current in dp[i] {
                    for length in 1...4 where i + length <= n {
                        for row in rowsByLength[length] ?? [] {
                            dp[i + length].append(
                                (current.0 + row.1, current.1 + row.0))
                        }
                    }
                }
                if i + 1 <= n, !dp[i + 1].isEmpty {
                    dp[i + 1] = Array(dp[i + 1]
                        .sorted { $0.0 > $1.0 }.prefix(40))
                }
            }
            for row in dp[n].sorted(by: { $0.0 > $1.0 }).prefix(5) {
                add(row.1, buffer.count, row.0)
            }
        }
        // Single letter: common characters for that initial.
        if buffer.count == 1 {
            let rows = cachedRows("i|\(buffer)") {
                query(sql: "SELECT word, score FROM entries "
                          + "WHERE initials = ? AND length(word) = 1 "
                          + "ORDER BY score DESC LIMIT ?",
                      bind: buffer, limit: 60)
            }
            for row in rankedRows(rows, code: buffer,
                                  typedCode: buffer) {
                add(row.0, 1, row.1)
            }
        }
        // Fuzzy variants, gated by the 模糊音 switch (default off).
        if fuzzyEnabled, let parse = fullParses.first {
            for i in parse.indices {
                for variant in Self.fuzzyVariants(parse[i].text) {
                    var syllables = parse.map(\.text)
                    syllables[i] = variant
                    let code = syllables.joined(separator: " ")
                    for row in rankedRows(
                        exactRows(code: code, limit: 20),
                        code: code, typedCode: buffer).prefix(5) {
                        add(row.0, buffer.count, row.1 - 1500)
                    }
                }
            }
        }
        // Adjacent-key typo correction: one letter swapped for a
        // neighbour, exact words only, penalised and gated behind
        // clean candidates so it never leads clean input.
        if result.count < 5 || fullParses.isEmpty {
            let chars = Array(buffer)
            var corrected: [(String, Int)] = []
            for i in chars.indices {
                for neighbour in Self.neighbours[chars[i]] ?? [] {
                    var variant = chars
                    variant[i] = neighbour
                    let vBuffer = String(variant)
                    for parse in Self.parses(of: vBuffer).prefix(2)
                    where parse.allSatisfy({ $0.kind == .syllable }) {
                        let code = parse.map(\.text)
                            .joined(separator: " ")
                        corrected += rankedRows(
                            exactRows(code: code, limit: 20),
                            code: code, typedCode: buffer)
                            .prefix(5)
                            .map { ($0.0, $0.1 - Self.correctionPenalty) }
                    }
                }
            }
            corrected.sort { $0.1 > $1.1 }
            for row in corrected.prefix(5) {
                add(row.0, buffer.count, row.1)
            }
        }
        // Partial picks: first word, rest stays composing.
        partials.sort { $0.2 > $1.2 }
        for p in partials.prefix(24) {
            add(p.0, p.3, p.2)
        }
        // Mixed Chinese/English: raw letters only for a real
        // English word or when nothing Chinese matched.
        if Self.commonEnglish.contains(buffer) || result.isEmpty {
            let index = Self.commonEnglish.contains(buffer)
                ? min(1, result.count) : result.count
            if !result.contains(where: { $0.text == buffer }) {
                result.insert(Candidate(text: buffer,
                                        consumed: buffer.count,
                                        score: 0), at: index)
            }
        }
        return Array(result.prefix(60))
    }

    /// Single characters for the first token, for the 单字 tab.
    func singleCharacters(for buffer: String) -> [Candidate] {
        accessLock.lock()
        defer { accessLock.unlock() }
        boostNow = Date().timeIntervalSince1970
        guard let parse = Self.parses(of: buffer).first,
              let first = parse.first else { return [] }
        let rows: [(String, Int)]
        if first.kind == .syllable {
            rows = exactRows(code: first.text, limit: 200)
        } else {
            rows = patternRows(tokens: [first], limit: 200)
        }
        return rankedRows(rows, code: first.text, typedCode: buffer)
            .filter { $0.0.count == 1 }
            .map { Candidate(text: $0.0, consumed: first.letters,
                             score: $0.1) }
    }

    /// Partial words for the expanded grid: words covering a
    /// prefix of the best parse, deduped by the caller.
    func prefixPartialCandidates(for buffer: String,
                                 limit: Int) -> [Candidate] {
        accessLock.lock()
        defer { accessLock.unlock() }
        boostNow = Date().timeIntervalSince1970
        guard let parse = Self.parses(of: buffer).first,
              parse.count >= 2 else { return [] }
        var out: [Candidate] = []
        for length in 1..<parse.count {
            let tokens = Array(parse[0..<length])
            let letters = tokens.reduce(0) { $0 + $1.letters }
            let code = tokens.map(\.text).joined(separator: " ")
            let rows = tokens.allSatisfy { $0.kind == .syllable }
                ? exactRows(code: code, limit: limit)
                : patternRows(tokens: tokens, limit: limit)
            for row in rankedRows(rows, code: code,
                                  typedCode: buffer) {
                out.append(Candidate(text: row.0, consumed: letters,
                                     score: row.1))
            }
        }
        return out
    }

    private func isDictionaryWord(_ word: String) -> Bool {
        !query(sql: "SELECT word, score FROM entries "
                   + "WHERE word = ? LIMIT ?",
               bind: word, limit: 1).isEmpty
    }

    private func dictionaryFrequency(_ word: String) -> Int {
        if let hit = pairFreqCache[word] { return hit }
        let rows = query(sql: "SELECT word, score FROM entries "
                             + "WHERE word = ? ORDER BY score DESC LIMIT ?",
                         bind: word, limit: 1)
        let value = rows.first?.1 ?? 0
        pairFreqCache[word] = value
        return value
    }


    /// Learned phrases for `code`, best first. Ranking is decayed
    /// count (same 7d / 30d age brackets as userBoost), then most
    /// recently picked, then text so the order is deterministic.
    /// One accidental pick (count 1, fresh) is therefore pushed
    /// back below the intended text by a single correct pick:
    /// counts tie and recency decides. Legacy phrases with no
    /// recorded time count as epoch 0 for recency and take the
    /// middle decay factor (their age is unknown, not infinite),
    /// keeping their relative count order among themselves.
    /// Also feeds trackExpiry so a cached candidate list cannot
    /// outlive the next decay-bracket boundary of a phrase it used.
    private func rankedPhrases(
        for code: String
    ) -> [(text: String, effective: Double, lastPicked: Double)] {
        guard let phrases = userPhrases[code] else { return [] }
        let times = userPhraseTimes[code] ?? [:]
        return phrases.map { text, count in
            let last = times[text] ?? 0
            let ageDays = (boostNow - last) / 86400
            if trackDepth > 0, last > 0 {
                if ageDays < 7 {
                    trackExpiry = min(trackExpiry, last + 7 * 86400)
                } else if ageDays < 30 {
                    trackExpiry = min(trackExpiry, last + 30 * 86400)
                }
            }
            let factor = last == 0 ? 0.6
                : (ageDays < 7 ? 1.0 : (ageDays < 30 ? 0.6 : 0.3))
            return (text: text,
                    effective: Double(count) * factor,
                    lastPicked: last)
        }.sorted {
            if $0.effective != $1.effective {
                return $0.effective > $1.effective
            }
            if $0.lastPicked != $1.lastPicked {
                return $0.lastPicked > $1.lastPicked
            }
            return $0.text < $1.text
        }
    }

    /// Dictionary rows for `code` with the user's learned phrases
    /// for that exact code merged in. Boosts only re-rank rows a
    /// query already fetched, so a learned rare character ranked
    /// below the fetch limit could never resurface in partial or
    /// beam candidates no matter how often it was picked. The
    /// phrase table is keyed by code, so merging is a dictionary
    /// lookup, not another query. At most two phrases merge. The
    /// merged score is a target net score tied to the phrase's
    /// decayed count: 2300 + 300 per effective pick, capped at
    /// 3500. Basis: a common dictionary word sits around 4200
    /// (记不住 exact is 4218), so even a well-established learned
    /// phrase stays below common words and cannot push them out
    /// of the segment's kept slots, while 2300 is well above the
    /// rare-character tail it has to beat to enter partial's
    /// top 8; a fresh single pick (effective 1) lands at 2600
    /// and fades with the same 7d/30d decay as the ranking.
    /// Callers add userBoost on top of every row, and the pick
    /// that taught the phrase also fed userCounts via learn(),
    /// so the boost is subtracted back out here: the phrase is
    /// counted once, at the target, not target + boost. A phrase
    /// already in the rows keeps the higher raw score, so a
    /// dictionary row's own score plus its boost is unchanged.
    private func rowsWithLearnedPhrases(
        _ rows: [(String, Int)], code: String
    ) -> [(String, Int)] {
        // The result now depends on this segment code's phrases,
        // not just the whole buffer's: record it so learnPhrase
        // for the segment drops cached lists that merged it in.
        trackCodes.insert(code.hashValue)
        let learned = rankedPhrases(for: code).prefix(2)
        guard !learned.isEmpty else { return rows }
        var merged = rows
        for phrase in learned {
            let target = 2300 + Int(min(phrase.effective, 4) * 300)
            let score = target - codeBoost(code, phrase.text)
            if let index = merged.firstIndex(where: { $0.0 == phrase.text }) {
                merged[index].1 = max(merged[index].1, score)
            } else {
                merged.append((phrase.text, score))
            }
        }
        return merged
    }

    /// One-time migration of legacy word-only counts into
    /// code-keyed counts, under each word's highest-scored
    /// dictionary code. Word-only boost crossed readings
    /// (的 learned under de also boosted di); after this,
    /// userCounts stays empty and only codeCounts learns.
    private var legacyCountsMigrated = false
    private func migrateLegacyCountsIfNeeded() {
        guard !legacyCountsMigrated, db != nil else { return }
        legacyCountsMigrated = true
        guard !userCounts.isEmpty else { return }
        for (word, count) in userCounts {
            let rows = query(
                sql: "SELECT code, score FROM entries "
                    + "WHERE word = ? ORDER BY score DESC LIMIT ?",
                bind: word, limit: 1)
            guard let code = rows.first?.0, code.count >= 2
            else { continue }
            let existing = codeCounts[code]?[word] ?? 0
            codeCounts[code, default: [:]][word] =
                max(existing, min(count, 8))
        }
        userCounts = [:]
        candidateCache.removeAll()
        schedulePersist()
    }


    // MARK: - Local association (primary; LLM only supplements)

    /// Loaded once and kept in memory: reading/writing the whole
    /// bigram dictionary in UserDefaults on every commit was a
    /// per-word hitch. Persistence is debounced (see schedulePersist).
    private lazy var bigrams: [String: [String: Int]] =
        (UserDefaults.standard.dictionary(forKey: "fp_bigram_counts")
            as? [String: [String: Int]]) ?? [:]

    func learnBigram(previous: String, next: String) {
        accessLock.lock()
        defer { accessLock.unlock() }
        learnBigramUnlocked(previous: previous, next: next)
    }

    private func learnBigramUnlocked(previous: String, next: String) {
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
        let prevHash = previous.hashValue
        candidateCache.removeAll { $0.prevs.contains(prevHash) }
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
        accessLock.lock()
        defer { accessLock.unlock() }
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
            // Fetch wider than the old 60 and re-rank by the
            // frequency lane: stored-score order lets addon rows
            // (8100-9200) fill the page and bury daily
            // associations. Code is selected for frequencyScore.
            let sql = """
                SELECT code, word, score FROM entries
                WHERE word >= ? AND word < ? AND word != ?
                ORDER BY score DESC LIMIT 300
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
                var rows: [(String, Int)] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let codeText = sqlite3_column_text(stmt, 0),
                       let wordText = sqlite3_column_text(stmt, 1) {
                        let entry = String(cString: wordText)
                        rows.append((entry, frequencyScore(
                            String(cString: codeText), entry,
                            Int(sqlite3_column_int(stmt, 2)))))
                    }
                }
                sqlite3_reset(stmt)
                for (entry, _) in rows.sorted(by: { $0.1 > $1.1 }) {
                    if result.count >= 14 { break }
                    if entry.hasPrefix(word) {
                        add(String(entry.dropFirst(word.count)))
                    }
                }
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

    /// Personal boost for a word picked under this code.
    /// Capped at 3*800+5*200 = 3400 so a few picks cannot
    /// bury a common word, and it never crosses readings.
    /// Decays on the same 7/30-day brackets as userBoost, so
    /// an accidental pick fades instead of pinning forever;
    /// counts recorded before times existed (no entry in
    /// codeCountTimes) take the middle factor.
    private func codeBoost(_ code: String, _ word: String) -> Int {
        if trackDepth > 0 {
            trackWords.insert(word.hashValue)
            trackCodes.insert(code.hashValue)
        }
        let count = min(codeCounts[code]?[word] ?? 0, 8)
        guard count > 0 else { return 0 }
        let base = min(count, 3) * 800 + max(0, count - 3) * 200
        let last = codeCountTimes[code]?[word] ?? 0
        guard last > 0 else { return Int(Double(base) * 0.6) }
        let ageDays = (boostNow - last) / 86400
        if trackDepth > 0 {
            if ageDays < 7 {
                trackExpiry = min(trackExpiry, last + 7 * 86400)
            } else if ageDays < 30 {
                trackExpiry = min(trackExpiry, last + 30 * 86400)
            }
        }
        let factor = ageDays < 7 ? 1.0 : (ageDays < 30 ? 0.6 : 0.3)
        return Int(Double(base) * factor)
    }

    /// Personal boost of a word under a code, for callers that
    /// must not override strong learning (local model rerank
    /// pins these into the top 3).
    func learnedBoost(code: String, word: String) -> Int {
        accessLock.lock()
        defer { accessLock.unlock() }
        return codeBoost(code, word)
    }

    /// Long-press a candidate to forget its personal frequency.
    func resetFrequency(_ word: String) {
        accessLock.lock()
        defer { accessLock.unlock() }
        userCounts.removeValue(forKey: word)
        // Code-keyed boost too: forgetting must forget, or the
        // word keeps its personal rank under every code.
        for code in Array(codeCounts.keys) {
            codeCounts[code]?.removeValue(forKey: word)
            codeCountTimes[code]?.removeValue(forKey: word)
            if codeCounts[code]?.isEmpty == true {
                codeCounts.removeValue(forKey: code)
                codeCountTimes.removeValue(forKey: code)
            }
        }
        lastLearned.removeValue(forKey: word)
        for code in Array(userPhrases.keys) {
            userPhrases[code]?.removeValue(forKey: word)
            userPhraseTimes[code]?.removeValue(forKey: word)
            if userPhrases[code]?.isEmpty == true {
                userPhrases.removeValue(forKey: code)
                userPhraseTimes.removeValue(forKey: code)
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
        persistNowUnlocked()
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
        accessLock.lock()
        defer { accessLock.unlock() }
        persistNowUnlocked()
    }

    /// Caller must hold accessLock. Snapshot + prune happen
    /// under the lock; encoding/writing stays on persistQueue.
    private func persistNowUnlocked() {
        persistWork?.cancel()
        persistWork = nil
        // Prune before snapshot so the written tables stay bounded.
        // pruneLearningTables only runs past 4000 entries and is rare;
        // it clears the candidate cache so the next keystroke recomputes
        // without a stale boost, which is correct but can hitch once.
        pruneLearningTables()
        // Snapshot value types, then encode/write off the main thread.
        let learnedSnapshot = lastLearned
        let bigramSnapshot = bigrams
        let countsSnapshot = userCounts
        let codeCountsSnapshot = codeCounts
        let codeCountTimesSnapshot = codeCountTimes
        let phrasesSnapshot = userPhrases
        let phraseTimesSnapshot = userPhraseTimes
        let countsURL = userCountsURL
        let codeCountsURL = self.codeCountsURL
        let codeCountTimesURL = self.codeCountTimesURL
        let phrasesURL = userPhrasesURL
        let phraseTimesURL = userPhraseTimesURL
        Self.persistQueue.async {
            UserDefaults.standard.set(
                learnedSnapshot, forKey: "user_last_learned")
            UserDefaults.standard.set(
                bigramSnapshot, forKey: "fp_bigram_counts")
            if let data = try? JSONEncoder().encode(countsSnapshot) {
                try? data.write(to: countsURL, options: .atomic)
            }
            if let data = try? JSONEncoder().encode(codeCountsSnapshot) {
                try? data.write(to: codeCountsURL, options: .atomic)
            }
            if let data = try? JSONEncoder()
                .encode(codeCountTimesSnapshot) {
                try? data.write(to: codeCountTimesURL, options: .atomic)
            }
            if let data = try? JSONEncoder().encode(phrasesSnapshot) {
                try? data.write(to: phrasesURL, options: .atomic)
            }
            if let data = try? JSONEncoder()
                .encode(phraseTimesSnapshot) {
                try? data.write(to: phraseTimesURL, options: .atomic)
            }
        }
    }

    /// userCounts/lastLearned grew without bound (every distinct
    /// word ever picked), inflating every persist and lookup table.
    /// Keep the 3000 most recently learned words.
    private func pruneLearningTables() {
        var pruned = false
        if userCounts.count > 4000 {
            let keep = Set(lastLearned
                .sorted { $0.value > $1.value }
                .prefix(3000).map { $0.key })
            userCounts = userCounts.filter { keep.contains($0.key) }
            lastLearned = lastLearned.filter { keep.contains($0.key) }
            pruned = true
        }
        // Code-keyed counts get the same bound: keep the 3000
        // most recently picked (code, word) pairs. Pairs with
        // no recorded time count as oldest.
        let pairCount = codeCounts.values.reduce(0) { $0 + $1.count }
        if pairCount > 4000 {
            var pairs: [(code: String, word: String, time: Double)] = []
            for (code, row) in codeCounts {
                for word in row.keys {
                    pairs.append((code, word,
                                  codeCountTimes[code]?[word] ?? 0))
                }
            }
            let keep = Set(pairs.sorted { $0.time > $1.time }
                .prefix(3000).map { $0.code + "\u{1}" + $0.word })
            for code in Array(codeCounts.keys) {
                codeCounts[code] = codeCounts[code]?.filter {
                    keep.contains(code + "\u{1}" + $0.key)
                }
                codeCountTimes[code] = codeCountTimes[code]?.filter {
                    keep.contains(code + "\u{1}" + $0.key)
                }
                if codeCounts[code]?.isEmpty == true {
                    codeCounts.removeValue(forKey: code)
                    codeCountTimes.removeValue(forKey: code)
                }
            }
            pruned = true
        }
        if pruned {
            // Pruned words lose their boost: cached results
            // are stale.
            candidateCache.removeAll()
        }
    }

    /// Learn the words inside a committed sentence (greedy longest
    /// dictionary match), so sentence picks also train word frequency.
    func learnSentence(_ text: String) {
        accessLock.lock()
        defer { accessLock.unlock() }
        learnSentenceUnlocked(text)
    }

    private func learnSentenceUnlocked(_ text: String) {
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
                if matched != text { learnWordUnlocked(matched) }
                // Train the pair too: beam context and association
                // both read bigrams, and a picked sentence is the
                // clearest signal its words belong together.
                if !previousWord.isEmpty {
                    learnBigramUnlocked(previous: previousWord, next: matched)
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
        accessLock.lock()
        defer { accessLock.unlock() }
        learnWordUnlocked(word)
    }

    private func learnWordUnlocked(_ word: String) {
        // Code-keyed only: resolve the word's dictionary code
        // instead of feeding the legacy word-only counts,
        // whose boost crossed readings.
        let rows = query(
            sql: "SELECT code, score FROM entries "
                + "WHERE word = ? ORDER BY score DESC LIMIT ?",
            bind: word, limit: 1)
        if let code = rows.first?.0, code.count >= 2 {
            learnCodeUnlocked(code: code, word: word)
        }
    }

    /// Remember that this word was picked under this code.
    func learn(code: String, word: String) {
        accessLock.lock()
        defer { accessLock.unlock() }
        learnCodeUnlocked(code: code, word: word)
    }

    private func learnCodeUnlocked(code: String, word: String) {
        guard code.count >= 2, !word.isEmpty else { return }
        codeCounts[code, default: [:]][word, default: 0] += 1
        codeCountTimes[code, default: [:]][word] =
            Date().timeIntervalSince1970
        lastLearned[word] = Date().timeIntervalSince1970
        let wordHash = word.hashValue
        let codeHash = code.hashValue
        candidateCache.removeAll {
            $0.words.contains(wordHash) || $0.codes.contains(codeHash)
        }
        schedulePersist()
    }

    /// Remember that `text` was picked for exactly `code`, so the
    /// same code offers it first next time even when the text is a
    /// composed sentence with no dictionary entry of its own.
    func learnPhrase(code: String, text: String) {
        accessLock.lock()
        defer { accessLock.unlock() }
        learnPhraseUnlocked(code: code, text: text)
    }

    private func learnPhraseUnlocked(code: String, text: String) {
        guard code.count >= 2, !text.isEmpty, text != code else { return }
        userPhrases[code, default: [:]][text, default: 0] += 1
        userPhraseTimes[code, default: [:]][text] =
            Date().timeIntervalSince1970
        // rankedPhrases reads boostNow; outside a candidate
        // computation it may be stale, so refresh it before the
        // pruning sorts below use decayed counts.
        boostNow = Date().timeIntervalSince1970
        if let row = userPhrases[code], row.count > 10 {
            let keep = Set(rankedPhrases(for: code)
                .prefix(10).map { $0.text })
            userPhrases[code] = row.filter { keep.contains($0.key) }
            userPhraseTimes[code] = userPhraseTimes[code]?
                .filter { keep.contains($0.key) }
        }
        if userPhrases.count > 3000 {
            // Keep codes by their best phrase's decayed count and
            // recency, not raw count alone: a code learned once
            // yesterday outranks a code picked twice last year, so
            // a fresh count-1 phrase is not pruned on arrival.
            let keep = Set(userPhrases.keys
                .map { code -> (String, Double, Double) in
                    let best = rankedPhrases(for: code).first
                    return (code, best?.effective ?? 0,
                            best?.lastPicked ?? 0)
                }
                .sorted {
                    if $0.1 != $1.1 { return $0.1 > $1.1 }
                    return $0.2 > $1.2
                }
                .prefix(2500).map { $0.0 })
            userPhrases = userPhrases.filter { keep.contains($0.key) }
            userPhraseTimes = userPhraseTimes
                .filter { keep.contains($0.key) }
        }
        // Only results that consulted this code's phrases can change.
        let codeHash = code.hashValue
        candidateCache.removeAll { $0.codes.contains(codeHash) }
        schedulePersist()
    }

    /// One locked entry for a candidate pick: code boost,
    /// phrase memory, sentence words and the pair bigram.
    /// Four separate locked calls per pick each waited on any
    /// background search in flight. A mixed Chinese/English
    /// pick is remembered only as a phrase for its code.
    func learnSelection(code: String, text: String,
                        previousWord: String, mixed: Bool) {
        accessLock.lock()
        defer { accessLock.unlock() }
        if !mixed {
            learnCodeUnlocked(code: code, word: text)
        }
        learnPhraseUnlocked(code: code, text: text)
        if !mixed {
            learnSentenceUnlocked(text)
            learnBigramUnlocked(previous: previousWord, next: text)
        }
    }

    /// Flush debounced learning persistence now (keyboard going
    /// away): the 1s debounce otherwise loses the last picks if
    /// the extension process is reaped before it fires.
    func flushLearning() {
        accessLock.lock()
        defer { accessLock.unlock() }
        if persistWork != nil { persistNowUnlocked() }
    }
}

/// Full-pinyin display: the buffer already is pinyin; show the
/// best segmentation joined by spaces.
enum PinyinDisplay {
    static func fullPinyin(for buffer: String) -> String {
        Engine.displaySegmentation(buffer).joined()
    }

    static func preview(for buffer: String,
                        englishTailLetters: Int = 0,
                        englishTail: String = "") -> String {
        let chineseCount = max(0, buffer.count - englishTailLetters)
        let chinese = String(buffer.prefix(chineseCount))
        var result = chinese.isEmpty ? ""
            : Engine.displaySegmentation(chinese)
                .joined(separator: " ")
        if englishTailLetters > 0, !englishTail.isEmpty {
            result = result.isEmpty ? englishTail
                : result + " " + englishTail
        }
        return result
    }
}

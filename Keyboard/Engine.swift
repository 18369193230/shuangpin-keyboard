import Foundation
import SQLite3

struct Candidate {
    let text: String
    /// How many code letters selecting this candidate consumes.
    let consumed: Int
    let score: Int
}

/// Natural-code double pinyin engine backed by a bundled SQLite dictionary.
/// Codes are two letters per syllable, so a buffer splits cleanly into pairs.
final class Engine {
    static let shared = Engine()

    private var db: OpaquePointer?
    private var userCounts: [String: Int] = [:]
    private let userCountsURL: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        userCountsURL = docs.appendingPathComponent("user_counts.json")
        if let data = try? Data(contentsOf: userCountsURL),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            userCounts = decoded
        }
        if let path = Bundle.main.path(forResource: "dict", ofType: "db") {
            sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)
        }
    }

    // MARK: - Dictionary queries

    private func query(sql: String, bind: String, limit: Int) -> [(String, Int)] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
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

    private func exact(_ code: String, limit: Int) -> [(String, Int)] {
        query(sql: "SELECT word, score FROM entries WHERE code = ? ORDER BY score DESC LIMIT ?",
              bind: code, limit: limit)
    }

    private func prefix(_ code: String, limit: Int) -> [(String, Int)] {
        // Range scan on the code index: [code, code + "{") covers all completions.
        guard let db else { return [] }
        var stmt: OpaquePointer?
        let sql = """
            SELECT word, score FROM entries
            WHERE code >= ? AND code < ? AND code != ?
            ORDER BY score DESC LIMIT ?
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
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

    func candidates(for buffer: String) -> [Candidate] {
        guard buffer.count >= 2 else { return [] }
        var result: [Candidate] = []
        var seen = Set<String>()
        func add(_ text: String, _ consumed: Int, _ score: Int) {
            let key = "\(text)|\(consumed)"
            guard !seen.contains(key) else { return }
            seen.insert(key)
            result.append(Candidate(text: text, consumed: consumed, score: score))
        }
        func boosted(_ rows: [(String, Int)]) -> [(String, Int)] {
            rows.map { ($0.0, $0.1 + min(userCounts[$0.0] ?? 0, 50) * 120) }
                .sorted { $0.1 > $1.1 }
        }

        let syllables = buffer.count / 2
        if buffer.count % 2 == 0 {
            let exactRows = boosted(exact(buffer, limit: 30))
            // Adjacent-key typo correction, ranked with exact matches by
            // score minus a penalty, so nihj / nihl still offer 你好.
            let fuzzyRows = boosted(fuzzy(buffer))
            let wholeWord = (exactRows + fuzzyRows).sorted { $0.1 > $1.1 }
            let sentence = syllables >= 2 ? bestSentence(buffer) : nil
            if syllables >= 3, let sentence {
                add(sentence.0, buffer.count, sentence.1)
            }
            for row in wholeWord { add(row.0, buffer.count, row.1) }
            if syllables < 3, let sentence {
                add(sentence.0, buffer.count, sentence.1)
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
        // Completions for an unfinished buffer.
        for row in boosted(prefix(buffer, limit: 30)) {
            add(row.0, buffer.count, row.1)
        }
        return Array(result.prefix(60))
    }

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
        let chars = Array(buffer)
        var best: [String: Int] = [:]
        for index in chars.indices {
            for neighbour in Self.neighbours[chars[index]] ?? [] {
                var variant = chars
                variant[index] = neighbour
                for row in exact(String(variant), limit: 3) {
                    let score = row.1 - 1200
                    if best[row.0] == nil || score > best[row.0]! {
                        best[row.0] = score
                    }
                }
            }
        }
        return best.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }.prefix(20).map { $0 }
    }

    /// Best word segmentation of the whole buffer, by summed log frequency
    /// with a per-word penalty favouring longer words.
    private func bestSentence(_ buffer: String) -> (String, Int)? {
        let syllables = buffer.count / 2
        var dp: [(Int, String)?] = Array(repeating: nil, count: syllables + 1)
        dp[0] = (0, "")
        let chars = Array(buffer)
        for i in 0..<syllables {
            guard let current = dp[i] else { continue }
            for length in 1...4 {
                let j = i + length
                if j > syllables { break }
                let code = String(chars[(i * 2)..<(j * 2)])
                guard let best = exact(code, limit: 1).first else { continue }
                let value = current.0 + best.1 - 9500
                if dp[j] == nil || value > dp[j]!.0 {
                    dp[j] = (value, current.1 + best.0)
                }
            }
        }
        guard let final = dp[syllables], !final.1.isEmpty else { return nil }
        return (final.1, final.0)
    }

    // MARK: - Learning

    func learn(_ word: String) {
        userCounts[word, default: 0] += 1
        if let data = try? JSONEncoder().encode(userCounts) {
            try? data.write(to: userCountsURL, options: .atomic)
        }
    }
}

/// Decodes natural-code double pinyin codes back to full pinyin for display
/// in the host text field (marked text), e.g. "nihk" -> "nihao".
enum PinyinDisplay {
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
        // Zero-initial syllables, classic and final-key spellings.
        let zeroInitial: [String: String] = [
            "aa": "a", "ai": "ai", "al": "ai", "an": "an", "aj": "an",
            "ah": "ang", "ao": "ao", "ak": "ao",
            "ee": "e", "ei": "ei", "ez": "ei", "en": "en", "ef": "en",
            "eg": "eng", "er": "er",
            "oo": "o", "ou": "ou", "ob": "ou"
        ]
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

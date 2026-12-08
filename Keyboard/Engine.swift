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
            let sentence = syllables >= 2 ? bestSentence(buffer) : nil
            if syllables >= 3, let sentence {
                add(sentence.0, buffer.count, sentence.1)
            }
            for row in exactRows { add(row.0, buffer.count, row.1) }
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

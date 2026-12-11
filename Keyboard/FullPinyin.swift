import Foundation

/// Full-pinyin front end.
///
/// Segments the typed letters into pinyin syllables. Dictionary
/// codes are space-separated syllables ("ni hao"). Mixed readings
/// run only when there is no complete syllable parse, or the
/// primary parse does not consume the whole buffer.
enum FullPinyin {
    struct Parse {
        /// Canonical syllables (aliases such as jv are stored as ju).
        let syllables: [String]
        /// Letter count of each typed syllable, in order. This can
        /// differ from syllables[i].count for aliases (lue -> lve).
        let syllableLengths: [Int]
        /// Unfinished final syllable, e.g. "h" in "nih" or "qio"
        /// in "qio". Empty for a complete parse.
        let tail: String
        let engineCode: String
        let penalty: Int

        var boundaries: [Int] {
            var result: [Int] = []
            var total = 0
            for length in syllableLengths {
                total += length
                result.append(total)
            }
            return result
        }

        var isComplete: Bool { tail.isEmpty }
    }

    // MARK: - Syllables

    private static let syllableList = """
    a ai an ang ao ba bai ban bang bao bei ben beng bi bian biang biao bie bin bing bo bu ca cai can cang cao ce cei cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci cong cou cu cuan cui cun cuo da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo e ei en eng er fa fan fang fei fen feng fiao fo fou fu ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen heng hong hou hu hua huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan kang kao ke kei ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian liang liao lie lin ling liu lo long lou lu luan lun luo lv lve ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou mu na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou nu nuan nuo nv nve o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia qian qiang qiao qie qin qing qiong qiu qu quan que qun ran rang rao re ren reng ri rong rou ru rua ruan rui run ruo sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan shuang shui shun shuo si song sou su suan sui sun suo ta tai tan tang tao te tei teng ti tian tiao tie ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun za zai zan zang zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo zi zong zou zu zuan zui zun zuo
    """

    private static let syllables: Set<String> = Set(
        syllableList.split(separator: " ").map(String.init))

    /// Spellings people type for ü syllables, mapped to the
    /// dictionary's canonical syllable.
    private static let aliases: [String: String] = [
        "jv": "ju", "qv": "qu", "xv": "xu", "yv": "yu",
        "lue": "lve", "nue": "nve",
        "jvan": "juan", "qvan": "quan", "xvan": "xuan", "yvan": "yuan",
        "jve": "jue", "qve": "que", "xve": "xue", "yve": "yue",
        "jvn": "jun", "qvn": "qun", "xvn": "xun", "yvn": "yun",
    ]

    private static func canonical(_ typed: String) -> String? {
        if syllables.contains(typed) { return typed }
        return aliases[typed]
    }

    private static func isSyllablePrefix(_ text: String) -> Bool {
        if syllables.contains(where: { $0.hasPrefix(text) }) { return true }
        return aliases.keys.contains { $0.hasPrefix(text) }
    }


    // MARK: - Parsing

    // Single-entry memos: candidates, preview and the LLM request
    // all parse the same buffer within one keystroke.
    private static let memoLock = NSRecursiveLock()
    private static var parseMemo: [String: [Parse]] = [:]
    static func clearMemos() {
        memoLock.lock()
        defer { memoLock.unlock() }
        parseMemo.removeAll()
        candidateMemo = nil
    }

    private static var candidateMemo:
        (buffer: String, generation: Int, result: [Candidate])?

    static func parses(for buffer: String) -> [Parse] {
        memoLock.lock(); defer { memoLock.unlock() }
        if let memo = parseMemo[buffer] { return memo }
        let result = computeParses(for: buffer)
        if parseMemo.count >= 32 { parseMemo.removeAll() }
        parseMemo[buffer] = result
        return result
    }

    private static func computeParses(for buffer: String) -> [Parse] {
        let chars = Array(buffer.lowercased())
        guard !chars.isEmpty else { return [] }
        var found: [Parse] = []
        var deadEnds = Set<Int>()

        func walk(index: Int, syllables: [String], lengths: [Int],
                  engineCode: String) {
            guard found.count < 24, !deadEnds.contains(index)
            else { return }
            let foundBefore = found.count
            defer {
                if found.count == foundBefore {
                    deadEnds.insert(index)
                }
            }
            if index == chars.count {
                // Prefer fewer, longer syllables: xian is 先 first,
                // xi'an (西安) second.
                // A one-letter syllable (a/e/o) inside a longer
                // buffer is almost never intended: wuanan is
                // wu+an+an, not wu+a+nan （物啊难）.
                let singleVowels = syllables.filter {
                    $0.count == 1
                }.count
                found.append(Parse(
                    syllables: syllables, syllableLengths: lengths,
                    tail: "", engineCode: engineCode,
                    penalty: max(0, syllables.count - 1) * 120
                        + (syllables.count > 1
                            ? singleVowels * 300 : 0)))
                return
            }
            // Unfinished final syllable: nih, zh, qio, ...
            let rest = String(chars[index...])
            if rest.count <= 5, canonical(rest) == nil,
               isSyllablePrefix(rest) {
                found.append(Parse(
                    syllables: syllables, syllableLengths: lengths,
                    tail: rest, engineCode: engineCode,
                    penalty: 240 + max(0, syllables.count - 1) * 120))
            }
            let maxLength = min(6, chars.count - index)
            guard maxLength >= 1 else { return }
            for length in stride(from: maxLength, through: 1, by: -1) {
                let typed = String(chars[index..<(index + length)])
                guard let syllable = canonical(typed) else { continue }
                let code = engineCode.isEmpty
                    ? syllable : engineCode + " " + syllable
                walk(index: index + length,
                     syllables: syllables + [syllable],
                     lengths: lengths + [length],
                     engineCode: code)
            }
        }

        walk(index: 0, syllables: [], lengths: [], engineCode: "")
        // Dedupe identical engine codes, keeping the best penalty.
        var bestByCode: [String: Parse] = [:]
        for parse in found {
            let key = parse.engineCode + "|" + parse.tail
            if let existing = bestByCode[key],
               existing.penalty <= parse.penalty { continue }
            bestByCode[key] = parse
        }
        // Rank complete parses by dictionary evidence per
        // syllable, not by whole-string exact hit alone: wuanan
        // is wu+an+an （午安+安） even though neither wuajaj nor
        // wa+nan's wanj is a dictionary word. Evidence sums the
        // best score of each syllable, each adjacent pair and
        // the whole code, averaged per syllable so more
        // syllables do not win by accumulation (xian stays 先
        // ahead of xi+an, nabian stays na+bian). Precomputed
        // once per parse; the comparator must not query the
        // dictionary (a swap mid-sort would break strict weak
        // ordering). Unfinished tail parses (nih/niha predicting
        // 你好） keep penalty ordering against complete parses.
        func evidence(_ parse: Parse) -> Int {
            guard parse.isComplete, !parse.engineCode.isEmpty
            else { return 0 }
            let units = parse.syllables
            var total = Engine.shared.bestExactScore(
                for: parse.engineCode)
            for unit in units {
                total += Engine.shared.bestExactScore(for: unit)
            }
            for index in units.indices.dropLast() {
                total += Engine.shared.bestExactScore(
                    for: units[index] + " " + units[index + 1])
            }
            return total / max(units.count, 1) - parse.penalty
        }
        let ranked = bestByCode.values.map {
            (parse: $0, evidence: evidence($0))
        }
        return ranked
            .sorted { a, b in
                if a.parse.isComplete && b.parse.isComplete,
                   a.evidence != b.evidence {
                    return a.evidence > b.evidence
                }
                if a.parse.penalty != b.parse.penalty {
                    return a.parse.penalty < b.parse.penalty
                }
                if a.parse.syllables.count
                    != b.parse.syllables.count {
                    return a.parse.syllables.count
                        < b.parse.syllables.count
                }
                if a.parse.syllables.joined()
                    != b.parse.syllables.joined() {
                    return a.parse.syllables.joined()
                        < b.parse.syllables.joined()
                }
                if a.parse.tail != b.parse.tail {
                    return a.parse.tail < b.parse.tail
                }
                return a.parse.engineCode < b.parse.engineCode
            }
            .prefix(8)
            .map(\.parse)
    }

    static func primaryParse(for buffer: String) -> Parse? {
        parses(for: buffer).first
    }

    /// Segmented preview: "ni hao", "zhong guo", "nih" -> "ni h".
    static func preview(for buffer: String) -> String {
        guard let parse = primaryParse(for: buffer) else {
            return buffer
        }
        var parts = parse.syllables
        if !parse.tail.isEmpty { parts.append(parse.tail) }
        return parts.isEmpty ? buffer : parts.joined(separator: " ")
    }

    /// Full letter counts at each syllable boundary, for the
    /// expanded panel's sidebar. Includes the unfinished tail.
    static func boundaries(for buffer: String) -> [Int] {
        guard let parse = primaryParse(for: buffer) else {
            return Array(1...max(buffer.count, 1))
        }
        var result = parse.boundaries
        if !parse.tail.isEmpty { result.append(buffer.count) }
        return result
    }

    static func sidebarTitles(for buffer: String) -> [String] {
        guard let parse = primaryParse(for: buffer) else {
            return buffer.map(String.init)
        }
        var titles = parse.syllables
        if !parse.tail.isEmpty { titles.append(parse.tail) }
        return titles
    }

    /// Pinyin + syllable count for the LLM sentence request, only
    /// for a complete parse of at least four syllables.
    static func llmPinyin(for buffer: String) -> (String, Int)? {
        if let parse = primaryParse(for: buffer),
           parse.isComplete, parse.syllables.count >= 4 {
            return (parse.syllables.joined(separator: " "),
                    parse.syllables.count)
        }
        // Long abbreviation input: hand the initials to the model.
        if buffer.count >= 4,
           abbreviationTokens(buffer).count >= 2 {
            let spaced = buffer.map(String.init).joined(separator: " ")
            return ("\(spaced)（拼音首字母简拼，每字母一个音节）",
                    buffer.count)
        }
        return nil
    }

    // MARK: - Candidates

    private static func mapCandidate(
        _ candidate: Candidate, parse: Parse, queriedCode: String,
        bufferCount: Int, penalty: Int
    ) -> Candidate? {
        // code, not what the user typed; the full-pinyin English
        // candidate is added separately below.
        if candidate.text == queriedCode { return nil }
        if candidate.text.allSatisfy({ $0.isASCII && $0.isLetter }) {
            return nil
        }
        let consumedFull: Int
        if candidate.consumed >= queriedCode.count {
            consumedFull = bufferCount
        } else {
            let syllableCount = candidate.consumed / 2
            if syllableCount <= 0 {
                consumedFull = parse.syllableLengths.first ?? bufferCount
            } else if syllableCount <= parse.boundaries.count {
                consumedFull = parse.boundaries[syllableCount - 1]
            } else {
                consumedFull = bufferCount
            }
        }
        let engineCode = String(
            queriedCode.prefix(min(candidate.consumed, queriedCode.count)))
        return Candidate(
            text: candidate.text, consumed: consumedFull,
            score: candidate.score - penalty, engineCode: engineCode)
    }

    private static func candidates(for parse: Parse,
                                   bufferCount: Int) -> [Candidate] {
        var result: [Candidate] = []
        var seen = Set<String>()
        func add(_ text: String, _ consumed: Int, _ score: Int, _ code: String) {
            let key = "\(text)|\(consumed)"
            guard seen.insert(key).inserted else { return }
            result.append(Candidate(text: text, consumed: consumed,
                                    score: score - parse.penalty,
                                    engineCode: code))
        }
        if parse.tail.isEmpty {
            for row in Engine.shared.learnedPhrases(
                for: parse.engineCode) {
                add(row.0, bufferCount, row.1, parse.engineCode)
            }
            // Exact rows compete with last-syllable prefix
            // completions by score: the last syllable may be
            // unfinished (niha is usually ni hao, not ni ha),
            // so a high-frequency completion must be able to
            // outrank a forced exact reading. A real exact
            // word keeps first place on its own score.
            var competing = Engine.shared.exactPinyin(
                parse.engineCode, limit: 1_000_000)
            // Single syllable: no completion, or xian would
            // pull in xiang words ahead of the exact reading.
            if parse.syllables.count >= 2,
               let last = parse.syllables.last {
                let prefix = parse.syllables.dropLast()
                    .joined(separator: " ")
                competing += Engine.shared.completePinyin(
                    prefix: prefix, tail: last, limit: 200)
            }
            for row in competing.sorted(by: { $0.1 > $1.1 }) {
                add(row.0, bufferCount, row.1, parse.engineCode)
            }
            if parse.syllables.count >= 2 {
                for row in Engine.shared.pinyinSentences(parse.engineCode) {
                    add(row.0, bufferCount, row.1, parse.engineCode)
                }
                // Partial picks: nihaoma can commit 你好 first.
                for length in stride(
                    from: min(4, parse.syllables.count - 1),
                    through: 1, by: -1) {
                    let code = parse.syllables.prefix(length)
                        .joined(separator: " ")
                    let consumed = parse.syllableLengths
                        .prefix(length).reduce(0, +)
                    for row in Engine.shared.exactPinyin(
                        code, limit: 8) {
                        add(row.0, consumed, row.1, code)
                    }
                }
            }
        } else {
            let rows = Engine.shared.completePinyin(
                prefix: parse.engineCode, tail: parse.tail, limit: 200)
            let consumed = bufferCount
            for row in rows {
                add(row.0, consumed, row.1, parse.engineCode)
            }
        }
        return result
    }

    static func candidates(for buffer: String) -> [Candidate] {
        memoLock.lock(); defer { memoLock.unlock() }
        let buffer = buffer.lowercased()
        guard !buffer.isEmpty else { return [] }
        let generation = Engine.shared.learningGeneration
        if let memo = candidateMemo, memo.buffer == buffer,
           memo.generation == generation {
            return memo.result
        }
        let result = computeCandidates(for: buffer)
        candidateMemo = (buffer, generation, result)
        return result
    }

    private static func computeCandidates(
        for buffer: String
    ) -> [Candidate] {
        let allParses = parses(for: buffer)
        var result: [Candidate] = []
        var seen = Set<String>()
        var earlyInserted = 0
        func merge(_ candidates: [Candidate], primary: Bool,
                   earlyInsert: Bool = false,
                   earlyLimit: Int = .max) {
            var earlyUsed = 0
            for candidate in candidates {
                let key = "\(candidate.text)|\(candidate.consumed)"
                guard seen.insert(key).inserted else { continue }
                if primary || candidate.consumed != buffer.count {
                    result.append(candidate)
                } else if earlyInsert && earlyUsed < earlyLimit {
                    earlyUsed += 1
                    // Initials-first keyboard: a plausible
                    // abbreviation/mixed reading joins after the
                    // first few full-buffer candidates instead of
                    // behind all of them, where it was invisible.
                    var fullSeen = 0
                    var insertAt = result.count
                    for (index, existing) in result.enumerated()
                    where existing.consumed == buffer.count {
                        fullSeen += 1
                        if fullSeen == 5 {
                            insertAt = index + 1
                            break
                        }
                    }
                    result.insert(
                        candidate,
                        at: min(insertAt + earlyInserted,
                                result.count))
                    earlyInserted += 1
                } else {
                    // Secondary readings join after the primary
                    // parse's full-buffer candidates.
                    let insertAt = result.lastIndex {
                        $0.consumed == buffer.count
                    }.map { $0 + 1 } ?? result.count
                    result.insert(candidate, at: insertAt)
                }
            }
        }
        if let primary = allParses.first {
            merge(candidates(for: primary, bufferCount: buffer.count),
                  primary: true)
            for parse in buffer.count > 24
                ? [] : Array(allParses.dropFirst()) {
                // A secondary reading's top words must stay
                // reachable: xi+an's 西安 sat behind all 57
                // exact singles of xian. Its first three
                // full-buffer candidates join after the
                // primary's first five; the rest keep the
                // usual secondary position.
                merge(candidates(for: parse, bufferCount: buffer.count),
                      primary: false,
                      earlyInsert: parse.isComplete,
                      earlyLimit: max(0, 3 - earlyInserted))
            }
        }
        let hasComplete = allParses.contains { $0.isComplete }
        if !hasComplete {
            // No finished syllable reading: abbreviation/mixed is
            // the reading. Tail-parse completions must not lead.
            result = result.filter { $0.consumed != buffer.count }
            seen = Set(result.map { "\($0.text)|\($0.consumed)" })
        }
        // Mixed only when the letters are not a finished syllable
        // reading. A complete parse owns the front; running mixed
        // there inserted n+i+hao style words into nihao.
        let unfinished = allParses.first?.tail.isEmpty == false
        if !hasComplete || unfinished {
            // Long buffers: fewer mixed queries per keystroke.
            // Syllable-first readings rank ahead of initial-first.
            let mixedLimit = buffer.count <= 8 ? 24
                : buffer.count <= 14 ? 6 : 3
            let rankedUnits = mixedUnits(for: buffer).sorted {
                let a = $0.first?.isSyllable == true ? 0 : 1
                let b = $1.first?.isSyllable == true ? 0 : 1
                if a != b { return a < b }
                return $0.filter(\.isSyllable).count
                    > $1.filter(\.isSyllable).count
            }
            for units in rankedUnits.prefix(mixedLimit) {
                let rows = Engine.shared.mixed(units: units, limit: 10)
                let candidates = rows.map {
                    Candidate(text: $0.0, consumed: buffer.count,
                              score: $0.1, engineCode: $0.2)
                }
                merge(candidates,
                      primary: !hasComplete,
                      earlyInsert: hasComplete,
                      earlyLimit: 3)
            }
        }
        // Abbreviation: initials only, zh/ch/sh kept or folded.
        // A complete syllable parse owns the front, so the
        // abbreviation of those syllables stays behind it.
        // With no complete parse the abbreviation is the reading.
        // Initials are a primary input mode, single letter
        // included: one letter must already offer characters.
        let tokens = abbreviationTokens(buffer)
        if !tokens.isEmpty {
            let key = tokens.map {
                ["zh": "z", "ch": "c", "sh": "s"][$0] ?? $0
            }.joined(separator: " ")
            let abbr = Engine.shared.learnedPhrases(for: key)
                + Engine.shared.abbreviation(tokens, limit: 1_000_000)
            let candidates = abbr.map {
                Candidate(text: $0.0, consumed: buffer.count,
                          score: $0.1, engineCode: tokens.joined(separator: " "))
            }
            // Initials are the primary mode: with a complete
            // parse the abbreviation top joins the front area
            // instead of behind every full-pinyin candidate.
            merge(candidates, primary: !hasComplete,
                  earlyInsert: hasComplete, earlyLimit: 3)
            // No whole-phrase entry (spoken sentences rarely
            // have one): fall back to the longest initials
            // prefix that matches, so the user can commit it
            // and keep typing instead of facing raw letters.
            if tokens.count >= 2 {
                for k in stride(from: tokens.count - 1, through: 1, by: -1) {
                    let prefix = Array(tokens.prefix(k))
                    let rows = Engine.shared.abbreviation(prefix, limit: 8)
                    if rows.isEmpty { continue }
                    let consumed = prefix.reduce(0) { $0 + $1.count }
                    merge(rows.map {
                        Candidate(text: $0.0, consumed: consumed,
                                  score: $0.1,
                                  engineCode: prefix.joined(separator: " "))
                    }, primary: false, earlyInsert: false)
                    break
                }
            }
        }
        result = englishCandidate(
            for: buffer, into: result,
            initialsPrimary: allParses.isEmpty)
        // No candidate cap: every match stays reachable by
        // scrolling, rare characters included.
        return result
    }

    /// Mixed Chinese/English: the raw letters stay one tap away.
    private static func englishCandidate(
        for buffer: String, into result: [Candidate],
        initialsPrimary: Bool
    ) -> [Candidate] {
        guard buffer.count >= 3,
              !result.contains(where: {
                  $0.text == buffer && $0.consumed == buffer.count
              })
        else { return result }
        var result = result
        let isWord = EnglishWordList.shared.lookup(buffer) != nil
        // On an initials buffer the raw letters are rarely the
        // intent; keep them reachable but out of the first screen.
        let index = isWord ? min(1, result.count)
            : min(initialsPrimary ? 8 : 4, result.count)
        result.insert(
            Candidate(text: buffer, consumed: buffer.count, score: 0,
                      engineCode: ""),
            at: index)
        return result
    }

    /// Single characters for the first syllable （单字 tab).
    static func singleCharacters(for buffer: String) -> [Candidate] {
        guard let parse = primaryParse(for: buffer),
              let first = parse.syllables.first
        else { return [] }
        let length = parse.syllableLengths.first ?? 1
        return Engine.shared.exactPinyin(first, limit: 40)
            .filter { $0.0.count == 1 }
            .map {
                Candidate(text: $0.0, consumed: length, score: $0.1,
                          engineCode: first)
            }
    }

    /// Unit sequences mixing full syllables and initials,
    /// at least one of each, covering the whole buffer.
    static func mixedUnits(
        for buffer: String
    ) -> [[(text: String, isSyllable: Bool)]] {
        let chars = Array(buffer)
        var found: [[(text: String, isSyllable: Bool)]] = []
        func walk(_ index: Int,
                  _ units: [(text: String, isSyllable: Bool)]) {
            if found.count >= 24 { return }
            if index == chars.count {
                if units.count >= 2,
                   units.contains(where: \.isSyllable),
                   units.contains(where: { !$0.isSyllable }) {
                    found.append(units)
                }
                return
            }
            // Full syllable first.
            for length in stride(from: min(6, chars.count - index),
                                 through: 1, by: -1) {
                let text = String(chars[index..<(index + length)])
                if let canonical = canonical(text) {
                    walk(index + length,
                         units + [(canonical, true)])
                }
            }
            // Initial: zh/ch/sh as one unit, else one letter.
            if index + 1 < chars.count, chars[index + 1] == "h",
               "zcs".contains(chars[index]) {
                walk(index + 2,
                     units + [(String(chars[index]) + "h", false)])
            }
            walk(index + 1, units + [(String(chars[index]), false)])
        }
        walk(0, [])
        return found
    }

    /// Initials of the buffer, zh/ch/sh taken as one token when typed.
    static func abbreviationTokens(_ buffer: String) -> [String] {
        let chars = Array(buffer)
        var tokens: [String] = []
        var i = 0
        while i < chars.count {
            if i + 1 < chars.count, chars[i + 1] == "h",
               "zcs".contains(chars[i]) {
                tokens.append(String(chars[i]) + "h")
                i += 2
            } else {
                tokens.append(String(chars[i]))
                i += 1
            }
        }
        return tokens
    }

    /// Partial words for the expanded panel's 全部 tab.
    static func prefixPartialCandidates(
        for buffer: String, limit: Int
    ) -> [Candidate] {
        guard let parse = primaryParse(for: buffer),
              parse.syllables.count >= 2 else { return [] }
        var result: [Candidate] = []
        for length in stride(from: min(4, parse.syllables.count - 1),
                              through: 1, by: -1) {
            let code = parse.syllables.prefix(length).joined(separator: " ")
            let consumed = parse.syllableLengths.prefix(length).reduce(0, +)
            for row in Engine.shared.exactPinyin(code, limit: limit) {
                result.append(Candidate(
                    text: row.0, consumed: consumed, score: row.1,
                    engineCode: code))
            }
        }
        return result
    }

}

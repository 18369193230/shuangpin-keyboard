import Foundation

/// Full-pinyin front end for this branch.
///
/// The dictionary and ranking engine still use natural-code codes
/// internally: a full-pinyin buffer is segmented into syllables,
/// each syllable is converted to its two-letter natural code, and
/// Engine candidates are mapped back to full-pinyin letter counts.
/// That keeps the imported dictionary, learning tables and ranking
/// behaviour identical to the double-pinyin build while the user
/// only ever types full pinyin.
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
        /// Natural-code code for the complete syllables.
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

    // MARK: - Natural-code conversion

    private static let zeroInitialCodes: [String: String] = [
        "a": "aa", "ai": "al", "an": "aj", "ang": "ah", "ao": "ak",
        "e": "ee", "ei": "ez", "en": "ef", "eng": "eg", "er": "er",
        "o": "oo", "ou": "ob",
    ]

    private static let finalCodes: [String: String] = [
        "a": "a", "ai": "l", "an": "j", "ang": "h", "ao": "k",
        "e": "e", "ei": "z", "en": "f", "eng": "g",
        "i": "i", "ia": "w", "ian": "m", "iang": "d", "iao": "c",
        "ie": "x", "in": "n", "ing": "y", "iong": "s", "iu": "q",
        "o": "o", "ong": "s", "ou": "b",
        "u": "u", "ua": "w", "uai": "y", "uan": "r", "uang": "d",
        "ue": "t", "ui": "v", "un": "p", "uo": "o",
        "v": "v", "ve": "t",
    ]

    static func naturalCode(for syllable: String) -> String? {
        if let code = zeroInitialCodes[syllable] { return code }
        let initials = ["zh", "ch", "sh", "b", "p", "m", "f", "d", "t",
                        "n", "l", "g", "k", "h", "j", "q", "x", "r",
                        "z", "c", "s", "y", "w"]
        for initial in initials where syllable.hasPrefix(initial) {
            let final = String(syllable.dropFirst(initial.count))
            guard let finalCode = finalCodes[final] else { return nil }
            let initialCode: String
            switch initial {
            case "zh": initialCode = "v"
            case "ch": initialCode = "i"
            case "sh": initialCode = "u"
            default: initialCode = initial
            }
            return initialCode + finalCode
        }
        return nil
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
        patternMemo.removeAll()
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
                guard let syllable = canonical(typed),
                      let code = naturalCode(for: syllable)
                else { continue }
                walk(index: index + length,
                     syllables: syllables + [syllable],
                     lengths: lengths + [length],
                     engineCode: engineCode + code)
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
            let chars = Array(parse.engineCode)
            let units = stride(from: 0, to: chars.count, by: 2)
                .map { String(chars[$0..<min($0 + 2, chars.count)]) }
            var total = Engine.shared.bestExactScore(
                for: parse.engineCode)
            for unit in units {
                total += Engine.shared.bestExactScore(for: unit)
            }
            for index in units.indices.dropLast() {
                total += Engine.shared.bestExactScore(
                    for: units[index] + units[index + 1])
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
           !patternParses(for: buffer).isEmpty {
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
        // Engine's raw-letter English candidate carries the natural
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
        var queries: [(code: String, penalty: Int)] = []
        if parse.tail.isEmpty {
            queries.append((parse.engineCode, parse.penalty))
        } else if parse.tail.count == 1 {
            // One letter into the next syllable. z/c/s may still
            // become zh/ch/sh, so query those initials too.
            let keys: [String]
            switch parse.tail {
            case "z": keys = ["z", "v"]
            case "c": keys = ["c", "i"]
            case "s": keys = ["s", "u"]
            default: keys = [parse.tail]
            }
            for (offset, key) in keys.enumerated() {
                queries.append((parse.engineCode + key,
                                parse.penalty + offset * 160))
            }
        } else if ["zh", "ch", "sh"].contains(parse.tail) {
            // Bare retroflex initial: query by initial only, like
            // the single-letter tail. Expanding to syllables cut
            // chang/cheng/zhong off at the 12-completion cap.
            let key = ["zh": "v", "ch": "i", "sh": "u"][parse.tail]!
            queries.append((parse.engineCode + key,
                            parse.penalty + 160))
        } else {
            // Longer unfinished syllable (qio, zhon): complete it
            // every way it can still go and merge the predictions.
            let completions = syllables
                .filter { $0.hasPrefix(parse.tail) && $0 != parse.tail }
                .sorted {
                    $0.count != $1.count
                        ? $0.count < $1.count : $0 < $1
                }
                .prefix(12)
            for completion in completions {
                guard let code = naturalCode(for: completion) else { continue }
                queries.append((parse.engineCode + code,
                                parse.penalty + 320
                                    + (completion.count - parse.tail.count) * 40))
            }
            if queries.isEmpty, let initial = parse.tail.first {
                queries.append((parse.engineCode + String(initial),
                                parse.penalty + 320))
            }
        }

        var result: [Candidate] = []
        var seen = Set<String>()
        for query in queries {
            for candidate in Engine.shared.candidates(for: query.code) {
                guard let mapped = mapCandidate(
                    candidate, parse: parse, queriedCode: query.code,
                    bufferCount: bufferCount, penalty: query.penalty)
                else { continue }
                let key = "\(mapped.text)|\(mapped.consumed)"
                guard seen.insert(key).inserted else { continue }
                result.append(mapped)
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
        // Abbreviation （简拼 nh -> 你好） and mixed full+initial
        // readings. Primary when no full-pinyin parse exists,
        // secondary otherwise.
        let patterns = patternParses(for: buffer)
        for (index, patternParse) in patterns.enumerated() {
            merge(patternCandidates(for: patternParse,
                                    includeSentences: index == 0),
                  primary: result.isEmpty && index == 0,
                  earlyInsert: patternParse.penalty <= 120)
        }
        result = englishCandidate(
            for: buffer, into: result,
            initialsPrimary: allParses.isEmpty)
        return Array(result.prefix(60))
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
              let firstLength = parse.syllableLengths.first
        else {
            guard let first = buffer.first else { return [] }
            return Engine.shared.patternCandidates(
                pattern: initialPattern(for: first)).filter { $0.text.count == 1 }
             .map {
                Candidate(text: $0.text, consumed: 1, score: $0.score,
                          engineCode: $0.engineCode)
            }
        }
        return Engine.shared.singleCharacters(for: parse.engineCode)
            .map {
                Candidate(text: $0.text, consumed: firstLength,
                          score: $0.score,
                          engineCode: String(parse.engineCode.prefix(2)))
            }
    }

    /// Partial words for the expanded panel's 全部 tab.
    static func prefixPartialCandidates(
        for buffer: String, limit: Int
    ) -> [Candidate] {
        guard let parse = primaryParse(for: buffer) else { return [] }
        return Engine.shared
            .prefixPartialCandidates(for: parse.engineCode, limit: limit)
            .compactMap {
                mapCandidate($0, parse: parse,
                             queriedCode: parse.engineCode,
                             bufferCount: buffer.count, penalty: 0)
            }
    }

    // MARK: - Abbreviation （简拼） and mixed patterns

    struct PatternParse {
        let pattern: String
        /// Typed letter count per unit, for mapping consumed
        /// units back to typed letters.
        let unitLengths: [Int]
        let penalty: Int
    }

    /// GLOB unit for one typed initial. Flat/retroflex mix freely:
    /// z stands for z or zh, c for c or ch, s for s or sh, so
    /// "zssm" matches 这是什么 in a single query.
    private static func initialPattern(for letter: Character) -> String {
        switch letter {
        case "z": return "[zv]?"
        case "c": return "[ci]?"
        case "s": return "[su]?"
        default: return "\(letter)?"
        }
    }

    /// All ways to read typed letters as initials, where zh/ch/sh
    /// may be typed in full as one initial: "shsm" reads as
    /// sh+s+m （说什么） as well as s+h+s+m. Digraph readings
    /// come first.
    private static func initialsParses(
        _ chars: [Character]
    ) -> [(pattern: String, unitLengths: [Int])] {
        var result: [(String, [Int])] = []
        func walk(_ index: Int, _ pattern: String,
                  _ lengths: [Int]) {
            guard result.count < 8 else { return }
            if index == chars.count {
                result.append((pattern, lengths))
                return
            }
            if index + 1 < chars.count, chars[index + 1] == "h" {
                let digraph: String? = switch chars[index] {
                case "z": "v?"
                case "c": "i?"
                case "s": "u?"
                default: nil
                }
                if let digraph {
                    walk(index + 2, pattern + digraph,
                         lengths + [2])
                }
            }
            walk(index + 1,
                 pattern + initialPattern(for: chars[index]),
                 lengths + [1])
        }
        walk(0, "", [])
        return result
    }

    /// Abbreviation and mixed readings of the buffer:
    /// - pure initials: nh, wm, zgrm
    /// - full syllables + trailing initials: nihaom
    /// - leading initials + full syllables: nhma
    private static var patternMemo: [String: [PatternParse]] = [:]

    static func patternParses(for buffer: String) -> [PatternParse] {
        memoLock.lock(); defer { memoLock.unlock() }
        if let memo = patternMemo[buffer] { return memo }
        let result = computePatternParses(for: buffer)
        if patternMemo.count >= 32 { patternMemo.removeAll() }
        patternMemo[buffer] = result
        return result
    }

    private static func computePatternParses(
        for buffer: String
    ) -> [PatternParse] {
        let chars = Array(buffer)
        guard chars.count >= 2 else { return [] }
        var result: [PatternParse] = []
        var seenPatterns = Set<String>()
        func add(_ pattern: String, _ unitLengths: [Int],
                 _ penalty: Int) {
            if seenPatterns.contains(pattern) {
                if let index = result.firstIndex(
                    where: { $0.pattern == pattern }),
                   penalty < result[index].penalty {
                    result[index] = PatternParse(
                        pattern: pattern, unitLengths: unitLengths,
                        penalty: penalty)
                }
                return
            }
            seenPatterns.insert(pattern)
            result.append(PatternParse(
                pattern: pattern, unitLengths: unitLengths,
                penalty: penalty))
        }
        // A vowel typed as a standalone initial is almost never
        // intended: initials are consonants, a vowel letter means
        // a full syllable is being typed. Without this, nssha
        // reads as pure initials n+s+s+h+a （年深岁寒） instead of
        // n+s+sha （你说啥/你是啥）, and niss as n+i+s+s instead
        // of ni+s+s. Penalize each vowel-initial unit so mixed
        // readings (penalty 80) win over pure-initial ones.
        func vowelPenalty(_ letters: [Character],
                          _ unitLengths: [Int]) -> Int {
            var penalty = 0
            var index = 0
            for length in unitLengths {
                if length == 1, index < letters.count,
                   "aeiou".contains(letters[index]) {
                    penalty += 120
                }
                index += length
            }
            return penalty
        }
        // Pure abbreviation. Capped: a 70-letter buffer is a full
        // sentence, not initials, and pattern queries over it
        // would only waste the keystroke.
        if chars.count <= 24 {
            for parse in initialsParses(chars) {
                add(parse.pattern, parse.unitLengths,
                    vowelPenalty(chars, parse.unitLengths))
            }
        }
        // Full prefix + initial suffix, and initial prefix + full
        // suffix. Suffix/prefix initial runs are capped at 6.
        for split in 1..<chars.count {
            let head = String(chars[..<split])
            let tail = String(chars[split...])
            if tail.count <= 6, head.count <= 36,
               let parse = parses(for: head).first,
               parse.isComplete {
                for initials in initialsParses(Array(tail)) {
                    add(parse.engineCode + initials.pattern,
                        parse.syllableLengths + initials.unitLengths,
                        80 + vowelPenalty(Array(tail),
                                          initials.unitLengths))
                }
            }
            if head.count <= 6, tail.count <= 36,
               let parse = parses(for: tail).first,
               parse.isComplete {
                for initials in initialsParses(Array(head)) {
                    add(initials.pattern + parse.engineCode,
                        initials.unitLengths + parse.syllableLengths,
                        80 + vowelPenalty(Array(head),
                                          initials.unitLengths))
                }
            }
        }

        // Interleaved full syllables and initials anywhere:
        // bu+c+yong （不常用）, ni+h+ma. The head/tail splits above
        // cannot express an initial in the middle, so bucyong
        // fell back to pure-initial beam garbage （不才用哦你个）.
        var mixedVisited = Set<String>()
        func walkMixed(_ index: Int, _ pattern: String,
                       _ lengths: [Int], _ initials: Int,
                       _ fulls: Int, _ penalty: Int) {
            let state = "\(index)|\(pattern)|"
                + lengths.map(String.init).joined(separator: ",")
                + "|\(initials > 0)|\(fulls > 0)"
            guard mixedVisited.insert(state).inserted else { return }
            if index == chars.count {
                if initials > 0, fulls > 0 {
                    add(pattern, lengths, penalty)
                }
                return
            }
            guard lengths.count < 8 else { return }
            // Full syllable first (longest match).
            let maxLength = min(6, chars.count - index)
            for length in stride(from: maxLength, through: 2, by: -1) {
                let typed = String(chars[index..<(index + length)])
                guard let syllable = canonical(typed),
                      let code = naturalCode(for: syllable)
                else { continue }
                walkMixed(index + length, pattern + code,
                          lengths + [length], initials, fulls + 1,
                          penalty)
            }
            // Digraph initial typed in full: zh/ch/sh.
            if index + 1 < chars.count, chars[index + 1] == "h" {
                let digraph: String? = switch chars[index] {
                case "z": "v?"
                case "c": "i?"
                case "s": "u?"
                default: nil
                }
                if let digraph {
                    walkMixed(index + 2, pattern + digraph,
                              lengths + [2], initials + 1, fulls,
                              penalty + 60)
                }
            }
            // Single initial.
            let letter = chars[index]
            walkMixed(index + 1,
                      pattern + initialPattern(for: letter),
                      lengths + [1], initials + 1, fulls,
                      penalty + 60
                          + ("aeiou".contains(letter) ? 120 : 0))
        }
        if chars.count <= 24 {
            walkMixed(0, "", [], 0, 0, 0)
        }

        // Stable by insertion order on penalty ties, so digraph
        // readings (sh as one initial) stay ahead of split ones.
        return result.enumerated()
            .sorted {
                if $0.element.penalty != $1.element.penalty {
                    return $0.element.penalty < $1.element.penalty
                }
                return $0.offset < $1.offset
            }
            .prefix(5).map { $0.element }
    }

    private static func patternCandidates(
        for patternParse: PatternParse,
        includeSentences: Bool = true
    ) -> [Candidate] {
        Engine.shared.patternCandidates(
            pattern: patternParse.pattern,
            includeSentences: includeSentences)
            .map { candidate in
                let units = min(candidate.consumed,
                                patternParse.unitLengths.count)
                let consumed = patternParse.unitLengths
                    .prefix(units).reduce(0, +)
                return Candidate(
                    text: candidate.text, consumed: consumed,
                    score: candidate.score - patternParse.penalty,
                    engineCode: candidate.engineCode)
            }
    }
}

import XCTest

/// Regression tests for regression-checklist.md items that are
/// pure logic. Candidate tests need the bundled dictionary;
/// they fail when it is not seeded in the test host.
final class FullPinyinRegressionTests: XCTestCase {

    private func requireDictionary() {
        XCTAssertTrue(Engine.shared.hasDictionary,
                      "bundled dictionary must be seeded in tests")
    }

    private func firstText(_ buffer: String) -> String? {
        FullPinyin.candidates(for: buffer).first?.text
    }

    // MARK: Parsing (no dictionary needed)

    func testPrimaryParseNihao() {
        XCTAssertEqual(FullPinyin.primaryParse(for: "nihao")?.syllables,
                       ["ni", "hao"])
    }

    func testXianPrefersSingleSyllable() {
        XCTAssertEqual(FullPinyin.primaryParse(for: "xian")?.syllables,
                       ["xian"])
        // xi'an reading must still exist as a secondary parse.
        XCTAssertTrue(FullPinyin.parses(for: "xian")
            .contains { $0.syllables == ["xi", "an"] })
    }

    func testParseDeterministicOnTies() {
        let a = FullPinyin.parses(for: "fangan").map(\.syllables)
        let b = FullPinyin.parses(for: "fangan").map(\.syllables)
        XCTAssertEqual(a, b)
        XCTAssertFalse(a.isEmpty)
    }

    func testUmlautAliases() {
        XCTAssertNotNil(FullPinyin.primaryParse(for: "nv"))
        XCTAssertNotNil(FullPinyin.primaryParse(for: "lve"))
        XCTAssertNotNil(FullPinyin.primaryParse(for: "ju"))
    }

    func testPreviewSegmentation() {
        XCTAssertEqual(FullPinyin.preview(for: "nihao"), "ni hao")
        XCTAssertEqual(FullPinyin.preview(for: "zhongguo"),
                       "zhong guo")
    }

    func testBoundaries() {
        XCTAssertEqual(FullPinyin.boundaries(for: "nihaoma"),
                       [2, 5, 7])
    }

    func testAbbreviationTokens() {
        XCTAssertEqual(FullPinyin.abbreviationTokens("nh"), ["n", "h"])
        XCTAssertEqual(FullPinyin.abbreviationTokens("zgrm"), ["z", "g", "r", "m"])
        XCTAssertEqual(FullPinyin.abbreviationTokens("zhg"), ["zh", "g"])
        XCTAssertEqual(FullPinyin.abbreviationTokens("shsm"), ["sh", "s", "m"])
        XCTAssertEqual(FullPinyin.abbreviationTokens("bucyong"),
                       ["b", "u", "c", "y", "o", "n", "g"])
    }

    // MARK: Candidates (dictionary required)

    func testFullPinyinFirstCandidates() throws {
        requireDictionary()
        XCTAssertEqual(firstText("nihao"), "你好")
        XCTAssertEqual(firstText("zhongguo"), "中国")
        XCTAssertEqual(firstText("women"), "我们")
        XCTAssertEqual(firstText("xian"), "先")
    }

    func testUnfinishedTailStillPredicts() throws {
        requireDictionary()
        XCTAssertFalse(FullPinyin.candidates(for: "nih").isEmpty)
        XCTAssertFalse(FullPinyin.candidates(for: "niha").isEmpty)
        // Retroflex tail must not lose chang/cheng/zhong class.
        XCTAssertFalse(FullPinyin.candidates(for: "nich").isEmpty)
        XCTAssertFalse(FullPinyin.candidates(for: "wosh").isEmpty)
    }

    func testAbbreviationFirstCandidates() throws {
        requireDictionary()
        XCTAssertEqual(firstText("nh"), "你好")
        XCTAssertEqual(firstText("wm"), "我们")
        XCTAssertEqual(firstText("bj"), "北京")
        XCTAssertTrue(FullPinyin.candidates(for: "zgrm")
            .contains { $0.text == "中国人民" })
        XCTAssertEqual(firstText("xt"), "系统")
        XCTAssertEqual(firstText("wfl"), "我服了")
        XCTAssertEqual(firstText("slm"), "睡了吗")
        XCTAssertEqual(firstText("dyx"), "等一下")
        XCTAssertEqual(firstText("nss"), "你说啥")
    }

    func testMixedAndRetroflexCandidates() throws {
        requireDictionary()
        XCTAssertTrue(FullPinyin.candidates(for: "nihaom")
            .contains { $0.text == "你好吗" })
        XCTAssertTrue(FullPinyin.candidates(for: "nhma")
            .contains { $0.text == "你好吗" })
        XCTAssertEqual(firstText("zssm"), "这是什么")
        XCTAssertEqual(firstText("shsm"), "说什么")
        XCTAssertEqual(firstText("sshm"), "说什么")
        XCTAssertTrue(FullPinyin.candidates(for: "bucyong")
            .contains { $0.text == "不常用" })
        XCTAssertEqual(firstText("dierg"), "第二个")
    }

    func testConsumedLetterCounts() throws {
        requireDictionary()
        let nihao = FullPinyin.candidates(for: "nihaoma")
            .first { $0.text == "你好" }
        XCTAssertEqual(nihao?.consumed, 5)
        let nh = FullPinyin.candidates(for: "nh")
            .first { $0.text == "你好" }
        XCTAssertEqual(nh?.consumed, 2)
    }

    func testAbbreviationNotBuriedByEnglish() throws {
        requireDictionary()
        let texts = FullPinyin.candidates(for: "nh").map(\.text)
        XCTAssertEqual(texts.first, "你好")
        if let english = texts.firstIndex(of: "nh") {
            XCTAssertGreaterThan(english, 0)
        }
    }

    func testEnglishWordVisibleInMixedInput() throws {
        requireDictionary()
        let texts = FullPinyin.candidates(for: "hello").map(\.text)
        XCTAssertTrue(texts.prefix(6).contains("hello"))
    }

    func testWuananSegmentation() throws {
        requireDictionary()
        XCTAssertEqual(FullPinyin.preview(for: "wuanan"),
                       "wu an an")
        XCTAssertNotEqual(firstText("wuanan"), "物啊难")
        XCTAssertEqual(firstText("wanan"), "晚安")
        let texts = FullPinyin.candidates(for: "wuanan")
            .prefix(5).map(\.text)
        XCTAssertTrue(texts.contains("午安安"),
                      "wuanan beam missing 午安安, got \(texts)")
    }

    // MARK: Learning

    func testLearnedPhraseComesFirst() throws {
        requireDictionary()
        XCTAssertEqual(
            FullPinyin.primaryParse(for: "wuanan")?.syllables,
            ["wu", "an", "an"])
        Engine.shared.learnPhrase(code: "wu an an", text: "午安安")
        XCTAssertEqual(firstText("wuanan"), "午安安")
    }

    func testAbbreviationLearningDoesNotPolluteFullPinyin() throws {
        requireDictionary()
        Engine.shared.learnPhrase(code: "n b", text: "牛逼")
        XCTAssertEqual(firstText("nabian"), "那边")
    }

    func testFullPinyinCoverage() throws {
        requireDictionary()
        // Common words, phrases, abbreviation, mixed, unfinished,
        // ambiguous splits. Expectations are high-frequency
        // dictionary items, not the reported symptom words.
        let expectFirst = [
            "nihao": "你好", "zhongguo": "中国", "women": "我们",
            "beijing": "北京", "xiexie": "谢谢", "shenme": "什么",
            "keyi": "可以", "meiyou": "没有",
            "nh": "你好", "wm": "我们", "bj": "北京",
            "xian": "先", "wanan": "晚安",
        ]
        var hits = 0
        for (buffer, word) in expectFirst {
            if firstText(buffer) == word { hits += 1 }
            else {
                XCTFail("\(buffer) first \(firstText(buffer) ?? "nil"), want \(word)")
            }
        }
        XCTAssertEqual(hits, expectFirst.count)
        // A complete syllable reading owns the front: the first
        // candidate consumes the whole buffer, not a letter-pattern
        // fragment.
        for buffer in ["nihao", "beijing", "women", "shenme"] {
            XCTAssertEqual(
                FullPinyin.candidates(for: buffer).first?.consumed,
                buffer.count, buffer)
        }
        // Unfinished syllable still predicts.
        XCTAssertFalse(FullPinyin.candidates(for: "nih").isEmpty)
        XCTAssertFalse(FullPinyin.candidates(for: "zhon").isEmpty)
        XCTAssertTrue(FullPinyin.candidates(for: "nih")
            .prefix(8).map(\.text).contains("你好"))
        // Other syllable split stays reachable.
        XCTAssertTrue(FullPinyin.candidates(for: "xian")
            .map(\.text).contains("西安"))
    }

    func testLearnedAbbreviationPhrase() throws {
        requireDictionary()
        Engine.shared.learnPhrase(code: "n h", text: "你好")
        XCTAssertEqual(firstText("nh"), "你好")
    }

    func testSingleLetterInitials() throws {
        requireDictionary()
        for letter in ["n", "w", "z"] {
            let first = firstText(letter)
            XCTAssertNotNil(first, letter)
            XCTAssertNotEqual(first, letter, letter)
        }
        XCTAssertFalse(FullPinyin.candidates(for: "v").isEmpty)
        XCTAssertNotEqual(firstText("v"), "v")
    }

    func testAbbreviationPrefixFallback() throws {
        requireDictionary()
        let nssmn = FullPinyin.candidates(for: "nssmn")
        XCTAssertTrue(nssmn.contains { $0.text == "你说什么" && $0.consumed == 4 },
                      "nssmn got \(nssmn.prefix(8).map { "\($0.text)/\($0.consumed)" })")
        XCTAssertNotEqual(firstText("nssmn"), "nssmn")
        XCTAssertNotEqual(firstText("nizs"), "nizs")
        XCTAssertFalse(FullPinyin.candidates(for: "nizs").isEmpty)
    }

    func testHouxuanciAndNiha() throws {
        requireDictionary()
        XCTAssertTrue(FullPinyin.candidates(for: "houxuanci")
            .contains { $0.text == "候选词" })
        let niha = FullPinyin.candidates(for: "niha").prefix(10).map(\.text)
        XCTAssertTrue(niha.prefix(3).contains("你好"), "niha got \(niha)")
        for junk in ["霓虹", "泥沙", "你把"] {
            XCTAssertFalse(niha.contains(junk), junk)
        }
    }
}

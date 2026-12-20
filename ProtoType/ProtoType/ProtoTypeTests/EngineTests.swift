import Testing
@testable import ProtoType

struct NextWordEngineTests {

    private func engine() -> NextWordEngine {
        let e = NextWordEngine()
        e.load(
            unigrams: [("the", 1000), ("hello", 300), ("help", 200), ("world", 100)],
            bigrams: [("i", "want", 50), ("i", "am", 30), ("i", "will", 10)]
        )
        return e
    }

    @Test func bigramPreferredAndOrderedByCount() {
        #expect(engine().nextWords(after: "i", limit: 2) == ["want", "am"])
    }

    @Test func backoffToTopUnigramsWhenNoBigram() {
        #expect(engine().nextWords(after: "zzz", limit: 1) == ["the"])
    }

    @Test func completionsArePrefixMatchedByFrequency() {
        #expect(engine().completions(for: "hel", limit: 2) == ["hello", "help"])
    }

    @Test func completionExcludesExactPartial() {
        #expect(engine().completions(for: "the").contains("the") == false)
    }

    @Test func topKPerHeadIsRespected() {
        let e = NextWordEngine(topKPerHead: 1)
        e.load(unigrams: [("a", 1)], bigrams: [("i", "want", 50), ("i", "am", 30)])
        #expect(e.nextWords(after: "i", limit: 5) == ["want"])
    }

    // ngrams_en.json format: head -> ordered next-word list (no counts).
    // List position must be preserved as the ranking.
    @Test func bigramListAdapterPreservesOrder() {
        let e = NextWordEngine()
        e.load(bigramLists: ["i": ["want", "am", "will"]], unigrams: [("the", 100)])
        #expect(e.nextWords(after: "i", limit: 2) == ["want", "am"])
    }

    @Test func frequencyAndFollowers() {
        let e = engine()
        #expect(e.frequency(of: "Hello") == 300)
        #expect(e.frequency(of: "zzz") == 0)
        #expect(e.followers(of: "i") == ["want", "am", "will"])
        #expect(e.followers(of: "zzz").isEmpty)
    }
}

struct AutocorrectEngineTests {

    // "wint" -> "want" (i->a, far apart) vs "wont" (i->o, adjacent keys).
    // Keyboard-distance re-ranking must prefer the adjacent-key correction.
    @Test func prefersAdjacentKeyCorrection() {
        #expect(AutocorrectEngine().reranked(["want", "wont"], typed: "wint").first == "wont")
    }

    @Test func singleGuessIsUnchanged() {
        #expect(AutocorrectEngine().reranked(["want"], typed: "wint") == ["want"])
    }

    @Test func identicalWordHasZeroDistance() {
        #expect(AutocorrectEngine().weightedDistance("hello", "hello") == 0)
    }

    @Test func adjacentSubstitutionCostsLessThanFar() {
        let e = AutocorrectEngine()
        // i->o adjacent should be cheaper than i->a (far).
        #expect(e.weightedDistance("wint", "wont") < e.weightedDistance("wint", "want"))
    }

    // Swapped letters beat an adjacent-key substitution: teh -> the, not ten.
    @Test(arguments: [("teh", ["ten", "the"], "the"), ("thier", ["thief", "their"], "their"),
                      ("yuo", ["yup", "you"], "you"), ("wnat", ["what", "want"], "want")])
    func prefersSwappedLetters(typed: String, guesses: [String], want: String) {
        #expect(AutocorrectEngine().reranked(guesses, typed: typed).first == want)
    }

    @Test func swapCostsLessThanAdjacentSubstitution() {
        #expect(AutocorrectEngine().weightedDistance("teh", "the") == AutocorrectEngine.transpositionCost)
    }
}

/// Apple-style ranking: word frequency, previous word, real tap position, and
/// only auto-replacing when the best guess clearly wins.
struct AutocorrectRankingTests {

    private let e = AutocorrectEngine()

    // "tine": "tune" and "tone" are equally close (u and o both touch i).
    @Test func tieIsKeptWithoutHints() {
        let fix = e.ranked(["tune", "tone"], typed: "tine", hints: .init())
        #expect(fix.candidates.first == "tune")
        #expect(fix.isConfident == false)
    }

    @Test func commonWordWinsAmongEquallyCloseFixes() {
        let freq = ["tune": 10, "tone": 10_000]
        let fix = e.ranked(["tune", "tone"], typed: "tine", hints: .init(frequency: { freq[$0] ?? 0 }))
        #expect(fix.candidates.first == "tone")
    }

    @Test func previousWordBreaksTheTie() {
        let fix = e.ranked(["tune", "tone"], typed: "tine", hints: .init(likelyNext: ["tune"]))
        #expect(fix.candidates.first == "tune")
        #expect(fix.isConfident)
    }

    // Finger landed on the right edge of "i" -> it was meant to be "o".
    @Test func tapPositionPicksTheSideTheFingerLeanedTo() {
        let right = e.ranked(["tune", "tone"], typed: "tine", hints: .init(tapOffsets: [0, 0.4, 0, 0]))
        #expect(right.candidates.first == "tone")
        let left = e.ranked(["tone", "tune"], typed: "tine", hints: .init(tapOffsets: [0, -0.4, 0, 0]))
        #expect(left.candidates.first == "tune")
    }

    @Test func tapOffsetsOfWrongLengthAreIgnored() {
        #expect(e.weightedDistance("tine", "tone", tapOffsets: [0.4]) == e.weightedDistance("tine", "tone"))
    }

    @Test func singleGuessIsConfident() {
        #expect(e.ranked(["want"], typed: "wsnt", hints: .init()).isConfident)
    }

    // iPhone rows are staggered: "a" sits between "q" and "w"; "z" under "s".
    @Test func keyCentersFollowTheStaggeredRows() {
        #expect(AutocorrectEngine.keyCenter("q")?.x == 0.5)
        #expect(AutocorrectEngine.keyCenter("a")?.x == 1.0)
        #expect(AutocorrectEngine.keyCenter("z")?.x == 2.0)
        #expect(AutocorrectEngine.keyCenter("1") == nil)
    }
}

/// Real words that are almost certainly a one-key slip ("nit" -> "not").
struct RealWordFixTests {

    private let freq = ["nit": 5, "not": 160_747, "nut": 900, "bit": 5_000, "but": 133_433,
                        "md": 25, "me": 270_051, "fir": 11, "for": 197_324, "fur": 300]
    private var hints: AutocorrectEngine.Hints { .init(frequency: { freq[$0] ?? 0 }) }
    private let e = AutocorrectEngine()

    @Test func rareWordNextToACommonOneIsFixed() {
        #expect(e.realWordFix(word: "nit", hints: hints) == "not")
        #expect(e.realWordFix(word: "fir", hints: hints) == "for")
    }

    @Test func keepsTheCapital() {
        #expect(e.realWordFix(word: "Nit", hints: hints) == "Not")
    }

    @Test func commonWordIsLeftAlone() {
        #expect(e.realWordFix(word: "bit", hints: hints) == nil)
    }

    @Test func allCapsUnknownAndPersonalWordsAreLeftAlone() {
        #expect(e.realWordFix(word: "MD", hints: hints) == nil)
        #expect(e.realWordFix(word: "zzq", hints: hints) == nil)
        #expect(e.realWordFix(word: "nit", lexicon: ["nit"], hints: hints) == nil)
    }
}

struct TapTrailTests {

    // Keyboard 400pt wide -> keys 40pt; "i" centre is 7.5 keys = 300pt.
    @Test func offsetIsMeasuredFromTheKeyCentre() {
        let t = TapTrail()
        t.touchBegan(x: 320, keyboardWidth: 400)
        t.pressed("i")
        #expect(t.offsets(for: "i") == [0.5])
    }

    @Test func offsetIsClamped() {
        let t = TapTrail()
        t.touchBegan(x: 0, keyboardWidth: 400)
        t.pressed("p")
        #expect(t.offsets(for: "p") == [-0.6])
    }

    @Test func onlyMatchesTheWordAtTheEnd() {
        let t = TapTrail()
        for c in "hi there" { t.pressed(c) }
        #expect(t.offsets(for: "there").count == 5)
        #expect(t.offsets(for: "hi").isEmpty)
    }

    @Test func backspaceRemovesTheLastTap() {
        let t = TapTrail()
        for c in "helo" { t.pressed(c) }
        t.backspace()
        t.pressed("l")
        #expect(t.offsets(for: "hell").count == 4)
    }

    @Test func pressWithoutTouchHasNoOffset() {
        let t = TapTrail()
        t.pressed("a")
        #expect(t.offsets(for: "a") == [nil])
    }
}

struct TranslationEngineTests {

    @Test func directLookupIsCaseInsensitive() {
        let e = TranslationEngine()
        e.loadDictionary(["hola": "hello"])
        #expect(e.translation(for: "Hola") == "hello")
    }

    @Test func missingWordReturnsNil() {
        let e = TranslationEngine()
        e.loadDictionary(["hola": "hello"])
        #expect(e.translation(for: "zzz") == nil)
    }
}

struct EstimatedUnigramTests {
    @Test func higherAndMoreFrequentListPositionsScoreMore() {
        let counts = Dictionary(uniqueKeysWithValues: NextWordEngine.estimatedUnigrams(from: [
            "a": ["bien", "casa"], "b": ["bien"]
        ]))
        #expect(counts["bien"] == 3)   // 2 (top of a) + 1 (only item of b)
        #expect(counts["casa"] == 1)
    }
}

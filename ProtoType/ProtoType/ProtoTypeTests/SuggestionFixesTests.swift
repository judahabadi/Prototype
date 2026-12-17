import Foundation
import Testing
@testable import ProtoType

/// Launch fixes for the suggestion bar: no profanity, correct casing, and
/// predictions after contractions.
struct ProfanityFilterTests {

    @Test func blocksCommonSwearWords() {
        for w in ["fuck", "fucking", "Shit", "bitch", "ass", "scheiße", "mierda", "merde", "caralho", "puta"] {
            #expect(ProfanityFilter.isBlocked(w), "\(w) should be blocked")
        }
    }

    @Test func keepsCleanWordsThatContainBlockedWords() {
        for w in ["class", "pass", "assume", "computadora", "trafficking", "fickle", "full", "big", "hello"] {
            #expect(!ProfanityFilter.isBlocked(w), "\(w) should not be blocked")
        }
    }

    @Test func engineNeverSuggestsProfanity() {
        let e = NextWordEngine()
        e.load(
            unigrams: [("fucking", 900), ("fuck", 800), ("full", 100), ("fun", 90)],
            bigrams: [("oh", "shit", 50), ("oh", "no", 30), ("oh", "my", 20)]
        )
        #expect(e.completions(for: "fu", limit: 3) == ["full", "fun"])
        #expect(e.nextWords(after: "oh", limit: 3) == ["no", "my"])
    }

    @Test func bigramListLoaderFiltersToo() {
        let e = NextWordEngine()
        e.load(bigramLists: ["oh": ["shit", "no"]], unigrams: [("bitch", 50), ("big", 10)])
        #expect(e.nextWords(after: "oh", limit: 3) == ["no"])
        #expect(e.completions(for: "bi", limit: 3) == ["big"])
    }

    /// The real bundled English data (movie subtitles) — "fu" used to suggest
    /// "fucking" first.
    @Test func bundledEnglishDataIsClean() throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("PrototypeKeyboard/Resources")
        let lists = try JSONDecoder().decode(
            [String: [String]].self,
            from: Data(contentsOf: dir.appendingPathComponent("ngrams_en.json"))
        )
        let text = try String(contentsOf: dir.appendingPathComponent("unigrams_en.txt"), encoding: .utf8)
        let unigrams: [(String, Int)] = text.split(separator: "\n").compactMap {
            let p = $0.split(separator: "\t")
            guard p.count == 2, let c = Int(p[1]) else { return nil }
            return (String(p[0]), c)
        }
        let e = NextWordEngine()
        e.load(bigramLists: lists, unigrams: unigrams)
        for prefix in ["fu", "sh", "bi", "as", "di", "co", "pu"] {
            let words = e.completions(for: prefix, limit: 3)
            #expect(!words.contains(where: ProfanityFilter.isBlocked), "\(prefix): \(words)")
        }
        for head in ["oh", "aw", "bull", "holy", "son", "you", "what"] {
            let words = e.nextWords(after: head, limit: 5)
            #expect(!words.contains(where: ProfanityFilter.isBlocked), "\(head): \(words)")
        }
    }
}

struct SuggestionCasingTests {

    @Test func matchesTypedCapital() {
        #expect(SuggestionText.cased("the", typed: "Th") == "The")
    }

    @Test func matchesTypedAllCaps() {
        #expect(SuggestionText.cased("the", typed: "TH") == "THE")
    }

    @Test func lowercaseStaysLowercase() {
        #expect(SuggestionText.cased("the", typed: "th") == "the")
    }

    @Test func pronounIAlwaysCapital() {
        #expect(SuggestionText.cased("i") == "I")
        #expect(SuggestionText.cased("i'm") == "I'm")
    }

    @Test func brandKeepsItsCasing() {
        #expect(SuggestionText.cased("iphone", typed: "ip") == "iPhone")
    }

    @Test func predictionCapitalizedAtSentenceStart() {
        #expect(SuggestionText.cased("how", sentenceStart: true) == "How")
        #expect(SuggestionText.cased("how", sentenceStart: false) == "how")
    }

    @Test func sentenceStartDetection() {
        #expect(SuggestionText.isSentenceStart(""))
        #expect(SuggestionText.isSentenceStart("Hi there. "))
        #expect(SuggestionText.isSentenceStart("Really? "))
        #expect(SuggestionText.isSentenceStart("Line one\n"))
        #expect(!SuggestionText.isSentenceStart("I think "))
        #expect(!SuggestionText.isSentenceStart("Hi, "))
    }
}

struct PreviousWordTests {

    @Test func keepsApostrophes() {
        #expect(SuggestionText.previousWord(in: "Well I'm ") == "I'm")
        #expect(SuggestionText.previousWord(in: "I don't ") == "don't")
    }

    @Test func handlesCurlyApostrophe() {
        #expect(SuggestionText.previousWord(in: "I don\u{2019}t ") == "don\u{2019}t")
        #expect(SuggestionText.lookupKey("Don\u{2019}t") == "don't")
    }

    @Test func dropsPunctuation() {
        #expect(SuggestionText.previousWord(in: "Hello, ") == "Hello")
        #expect(SuggestionText.previousWord(in: "Done. ") == "Done")
        #expect(SuggestionText.previousWord(in: "") == "")
    }

    @Test func contractionHeadsHitTheBigramTable() {
        let e = NextWordEngine()
        e.load(bigramLists: ["i'm": ["not", "sorry"], "m": ["and"]], unigrams: [("the", 1)])
        let key = SuggestionText.lookupKey(SuggestionText.previousWord(in: "Yes I\u{2019}m "))
        #expect(e.nextWords(after: key, limit: 2) == ["not", "sorry"])
    }
}

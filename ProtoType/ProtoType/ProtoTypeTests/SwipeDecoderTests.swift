import CoreGraphics
import Foundation
import Testing
@testable import ProtoType

/// Swipe typing word matcher. Paths are simulated: the line through a word's
/// keys, with each key point nudged off-center like a real finger.
@MainActor
struct SwipeDecoderTests {

    /// iPhone-sized key area (390pt wide, 4 rows of 54pt).
    let layout = SwipeKeyLayout(width: 390, keysHeight: 216)

    /// A swipe through `word`'s keys. `jitter` (in key widths) moves each key
    /// point by a fixed pseudo-random amount, so results are repeatable.
    func path(_ word: String, jitter: CGFloat = 0, seed: inout UInt64) -> [CGPoint] {
        let keys = SwipeDecoder.keys(for: word) ?? []
        let kw = layout.keyWidth
        let corners: [CGPoint] = keys.compactMap { key in
            guard let c = layout.center(of: key) else { return nil }
            func noise() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return (CGFloat(seed >> 33) / CGFloat(UInt32.max) - 0.5) * 2 * jitter * kw
            }
            return CGPoint(x: c.x + noise(), y: c.y + noise())
        }
        var out: [CGPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for t in 0..<8 {
                let u = CGFloat(t) / 8
                out.append(CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u))
            }
        }
        if let last = corners.last { out.append(last) }
        return out
    }

    func path(_ word: String) -> [CGPoint] {
        var seed: UInt64 = 1
        return path(word, seed: &seed)
    }

    // MARK: - Layout

    @Test func lettersSitOnTheRightKeys() {
        #expect(layout.center(of: "q") == CGPoint(x: 19.5, y: 27))
        #expect(layout.center(of: "a") == CGPoint(x: 39, y: 81))
        #expect(layout.center(of: "z") == CGPoint(x: 78, y: 135))
        #expect(layout.center(of: "1") == nil)
    }

    @Test func onlyLetterKeysStartASwipe() {
        #expect(layout.isOnLetterKey(CGPoint(x: 20, y: 27)))      // q
        #expect(layout.isOnLetterKey(CGPoint(x: 78, y: 135)))     // z
        #expect(!layout.isOnLetterKey(CGPoint(x: 20, y: 135)))    // shift
        #expect(!layout.isOnLetterKey(CGPoint(x: 370, y: 135)))   // backspace
        #expect(!layout.isOnLetterKey(CGPoint(x: 195, y: 190)))   // space bar
        #expect(!layout.isOnLetterKey(CGPoint(x: 195, y: -5)))    // suggestion bar
    }

    // MARK: - Keys for a word

    @Test func foldsAccentsAndCollapsesRepeats() {
        #expect(SwipeDecoder.keys(for: "hello").map { String($0) } == "helo")
        #expect(SwipeDecoder.keys(for: "Café").map { String($0) } == "cafe")
        #expect(SwipeDecoder.keys(for: "straße").map { String($0) } == "strase")
        #expect(SwipeDecoder.keys(for: "don't").map { String($0) } == "dont")
        #expect(SwipeDecoder.keys(for: "日本") == nil)
    }

    // MARK: - Matching

    @Test func picksTheSwipedWord() {
        let d = SwipeDecoder(words: [("hello", 100), ("help", 80), ("world", 90), ("word", 70), ("the", 500)])
        #expect(d.candidates(for: path("hello"), layout: layout).first == "hello")
        #expect(d.candidates(for: path("help"), layout: layout).first == "help")
        #expect(d.candidates(for: path("world"), layout: layout).first == "world")
        #expect(d.candidates(for: path("the"), layout: layout).first == "the")
    }

    @Test func givesTheAccentedWord() {
        let d = SwipeDecoder(words: [("café", 100), ("cafe", 10), ("über", 50)])
        #expect(d.candidates(for: path("cafe"), layout: layout).first == "café")
        #expect(d.candidates(for: path("uber"), layout: layout).first == "über")
    }

    @Test func wordMustEndWhereTheSwipeEnds() {
        let d = SwipeDecoder(words: [("hello", 100), ("hollow", 1000)])
        // "hollow" ends on w, far from where "hello" ends (o).
        #expect(d.candidates(for: path("hello"), layout: layout) == ["hello"])
    }

    @Test func tooShortPathGivesNothing() {
        let d = SwipeDecoder(words: [("hello", 100)])
        #expect(d.candidates(for: [CGPoint(x: 10, y: 10)], layout: layout).isEmpty)
    }

    // MARK: - Real word lists (all 5 typing languages)

    private func resource(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("PrototypeKeyboard/Resources/\(name)")
    }

    private func engine(for language: Language) -> NextWordEngine? {
        let e = NextWordEngine()
        if language == .english {
            guard let text = try? String(contentsOf: resource("unigrams_en.txt"), encoding: .utf8) else { return nil }
            var unigrams: [(String, Int)] = []
            for line in text.split(separator: "\n") {
                let p = line.split(separator: "\t")
                if p.count == 2, let c = Int(p[1]) { unigrams.append((String(p[0]), c)) }
            }
            e.load(unigrams: unigrams, bigrams: [])
        } else {
            guard let data = try? Data(contentsOf: resource("ngrams_\(language.isoCode).json")),
                  let lists = try? JSONDecoder().decode([String: [String]].self, from: data) else { return nil }
            e.load(bigramLists: lists, unigrams: NextWordEngine.estimatedUnigrams(from: lists))
        }
        return e
    }

    /// Swipe the 200 most common words of each language with sloppy paths
    /// (key points up to 0.3 key widths off). The right word should be first
    /// most of the time and in the bar (top 3) almost always.
    @Test(arguments: Language.allCases.filter(\.isTypingLanguage))
    func commonWordsInEveryTypingLanguage(_ language: Language) throws {
        let e = try #require(engine(for: language))
        let decoder = SwipeDecoder(words: e.vocabulary)
        let words = e.vocabulary.map(\.word)
            .filter { $0.count >= 2 && !$0.contains("-") && !$0.contains("'") && SwipeDecoder.keys(for: $0) != nil }
            .prefix(200)
        var seed: UInt64 = 42
        var top1 = 0, top3 = 0
        let start = Date()
        for word in words {
            let got = decoder.candidates(for: path(word, jitter: 0.3, seed: &seed), layout: layout, limit: 3)
            if got.first == word { top1 += 1 }
            if got.contains(word) { top3 += 1 }
        }
        let ms = Date().timeIntervalSince(start) / Double(words.count) * 1000
        let n = Double(words.count)
        print("Swipe \(language.displayName): top1 \(Int(Double(top1) / n * 100))%, top3 \(Int(Double(top3) / n * 100))%, \(String(format: "%.1f", ms))ms per swipe")
        #expect(Double(top1) / n >= 0.75)
        #expect(Double(top3) / n >= 0.9)
    }
}

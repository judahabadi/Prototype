import Foundation
import UIKit

/// Autocorrect built on Apple's `UITextChecker` (detection + candidate words),
/// re-ranked so the candidate closest to what was actually typed wins.
///
/// `UITextChecker` ranks by dictionary likelihood, which often picks a common
/// word over the obvious typo (e.g. "wint" -> "want" instead of "wont"). We
/// re-score each candidate by a keyboard-key-distance edit distance — a
/// substitution between adjacent keys (i↔o) costs far less than between far
/// keys (i↔a) — so "wont" wins. The checker's original order (its frequency
/// ranking) breaks ties, combining both signals.
///
/// Lives in `Shared/` so the keyboard extension, the in-app demo, and the test
/// target can all use it. The pure re-ranking helpers are `internal` (not
/// `private`) so they can be unit-tested deterministically without depending on
/// the OS dictionary's guess output.
struct AutocorrectEngine {

    private let checker = UITextChecker()

    /// Top correction for a misspelled word, or nil if it is spelled correctly
    /// or is a known personal/lexicon word.
    func correct(word: String, language: Language, lexicon: Set<String> = []) -> String? {
        guard let guesses = guesses(for: word, language: language, lexicon: lexicon) else { return nil }
        return reranked(guesses, typed: word).first
    }

    /// Ranked correction candidates for a misspelled word; empty when the word
    /// is spelled correctly or is a known personal/lexicon word.
    func suggestions(word: String, language: Language, limit: Int = 2, lexicon: Set<String> = []) -> [String] {
        guard let guesses = guesses(for: word, language: language, lexicon: lexicon) else { return [] }
        return Array(reranked(guesses, typed: word).prefix(limit))
    }

    /// What the keyboard knows beyond the typed letters, used to pick between
    /// candidates the way Apple's keyboard does.
    struct Hints {
        /// How common a word is (corpus count; 0 = unknown).
        var frequency: (String) -> Int = { _ in 0 }
        /// Words that often follow the previous word ("i" -> want, am, ...).
        var likelyNext: Set<String> = []
        /// Per typed letter: where the finger landed, as a horizontal offset
        /// from that key's centre in key widths (- = left). nil = unknown.
        var tapOffsets: [Double?] = []
    }

    /// Ranked fix for a misspelled word plus whether it's safe to auto-replace.
    struct Correction {
        let candidates: [String]
        /// true = clearly the best guess (replace on space); false = only
        /// suggest it, like Apple does when it isn't sure.
        let isConfident: Bool
    }

    /// Candidates ranked by keyboard distance (using the real tap position when
    /// known), how common the word is, and whether it fits after the previous
    /// word. nil when the word isn't flagged as misspelled.
    func correction(word: String, language: Language, limit: Int = 2,
                    lexicon: Set<String> = [], hints: Hints) -> Correction? {
        guard let guesses = guesses(for: word, language: language, lexicon: lexicon),
              !guesses.isEmpty else { return nil }
        return ranked(guesses, typed: word, hints: hints, limit: limit)
    }

    /// A real word that's probably a one-key slip ("nit" -> "not"): the typed
    /// word is rare and a word one key over is far more common. The spell
    /// checker never flags these because they're spelled correctly. Apple's
    /// keyboard fixes them too. nil when there's no such fix.
    func realWordFix(word: String, lexicon: Set<String> = [], hints: Hints) -> String? {
        let lower = word.lowercased()
        let count = hints.frequency(lower)
        // Rare but known words only; skip ALL-CAPS (NY, MD) and personal words.
        guard word.count >= 2, count > 0, count <= Self.rareWordMaxCount,
              word != word.uppercased(), !lexicon.contains(lower) else { return nil }
        let letters = Array(lower)
        var candidates: [String] = []
        for i in letters.indices {
            guard let from = Self.keyCenter(letters[i]) else { continue }
            for row in Self.qwertyRows {
                for c in row where c != letters[i] {
                    guard let to = Self.keyCenter(c) else { continue }
                    let dr = Double(from.row - to.row), dx = from.x - to.x
                    guard (dr * dr + dx * dx).squareRoot() <= 1.2 else { continue }   // neighbouring key
                    var v = letters
                    v[i] = c
                    let variant = String(v)
                    if hints.frequency(variant) >= count * Self.realWordRatio { candidates.append(variant) }
                }
            }
        }
        guard let best = ranked(candidates, typed: lower, hints: hints, limit: 1).candidates.first else { return nil }
        return word.first?.isUppercase == true ? best.prefix(1).uppercased() + best.dropFirst() : best
    }

    /// Real-word fixes: the typed word must be used at most this often...
    static let rareWordMaxCount = 100
    /// ...and the fix at least this many times more often.
    static let realWordRatio = 1000

    /// `UITextChecker` guesses for a word, or nil when the word is not flagged
    /// as misspelled (correctly spelled, or a known lexicon word).
    private func guesses(for word: String, language: Language, lexicon: Set<String>) -> [String]? {
        guard !word.isEmpty, !lexicon.contains(word.lowercased()) else { return nil }
        let range = NSRange(location: 0, length: word.utf16.count)
        let misspelled = checker.rangeOfMisspelledWord(
            in: word, range: range, startingAt: 0, wrap: false, language: language.isoCode
        )
        guard misspelled.location != NSNotFound else { return nil }
        return checker.guesses(forWordRange: misspelled, in: word, language: language.isoCode) ?? []
    }

    /// Remember a word so it is no longer flagged as misspelled (persists in the
    /// system text checker).
    func learn(_ word: String) {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        UITextChecker.learnWord(w)
    }

    // MARK: - Keyboard-aware re-ranking (pure, unit-testable)

    /// Re-order candidates so the one closest to what was typed (by keyboard
    /// distance) wins; the original order breaks ties.
    func reranked(_ guesses: [String], typed: String) -> [String] {
        guard guesses.count > 1 else { return guesses }
        return guesses.enumerated()
            .sorted { a, b in
                let da = weightedDistance(typed, a.element)
                let db = weightedDistance(typed, b.element)
                return da != db ? da < db : a.offset < b.offset
            }
            .map { $0.element }
    }

    /// Weight of word frequency: each 10x more common = this much "closer".
    static let frequencyWeight = 0.1
    /// Bonus for a word that often follows the previous word.
    static let contextBonus = 0.3
    /// The best guess must beat the runner-up by this much to auto-replace.
    static let confidenceMargin = 0.2

    /// Lower = better. Keyboard distance minus frequency and context bonuses.
    func score(_ candidate: String, typed: String, hints: Hints) -> Double {
        let lower = candidate.lowercased()
        var s = weightedDistance(typed, candidate, tapOffsets: hints.tapOffsets)
        s -= Self.frequencyWeight * log10(Double(hints.frequency(lower)) + 1)
        if hints.likelyNext.contains(lower) { s -= Self.contextBonus }
        return s
    }

    /// Rank candidates by `score`; the checker's original order breaks ties.
    func ranked(_ guesses: [String], typed: String, hints: Hints, limit: Int = 2) -> Correction {
        let scored = guesses.enumerated()
            .map { (word: $0.element, offset: $0.offset, score: score($0.element, typed: typed, hints: hints)) }
            .sorted { $0.score != $1.score ? $0.score < $1.score : $0.offset < $1.offset }
        let confident = scored.count < 2 || scored[1].score - scored[0].score >= Self.confidenceMargin
        return Correction(candidates: Array(scored.prefix(limit).map { $0.word }), isConfident: confident)
    }

    private static let qwertyRows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    /// How far each row is shifted right on an iPhone keyboard, in key widths.
    private static let rowShift: [Double] = [0, 0.5, 1.5]

    /// Key centre in key widths from the keyboard's left edge (iPhone QWERTY).
    static func keyCenter(_ c: Character) -> (row: Int, x: Double)? {
        let lc = Character(c.lowercased())
        for (r, row) in qwertyRows.enumerated() {
            if let i = row.firstIndex(of: lc) {
                return (r, Double(row.distance(from: row.startIndex, to: i)) + 0.5 + rowShift[r])
            }
        }
        return nil
    }

    /// Substitution cost in [0, 1]: 0 for the same key, ~0.5 for adjacent keys,
    /// 1.0 for far-apart or non-letter keys. With a tap offset, distance is
    /// measured from where the finger actually landed, so a tap on the right
    /// edge of "i" makes "o" cheaper and "u" dearer.
    private func substitutionCost(_ a: Character, _ b: Character, tapOffset: Double? = nil) -> Double {
        if a.lowercased() == b.lowercased() { return 0 }
        guard let pa = Self.keyCenter(a), let pb = Self.keyCenter(b) else { return 1 }
        let dr = Double(pa.row - pb.row), dx = pa.x + (tapOffset ?? 0) - pb.x
        return min((dr * dr + dx * dx).squareRoot() / 2.0, 1.0)
    }

    /// Cost of swapping two neighbouring letters (teh -> the). Below an
    /// adjacent-key substitution (0.5), since swaps are the most common typo.
    static let transpositionCost = 0.4

    /// Levenshtein distance where substitutions are weighted by keyboard
    /// proximity; insertions/deletions cost 1 each; swapping two neighbouring
    /// letters costs `transpositionCost`.
    func weightedDistance(_ from: String, _ to: String, tapOffsets: [Double?] = []) -> Double {
        let s = Array(from.lowercased()), t = Array(to.lowercased())
        let taps = tapOffsets.count == s.count ? tapOffsets : []
        if s.isEmpty { return Double(t.count) }
        if t.isEmpty { return Double(s.count) }
        var prev2 = [Double](repeating: 0, count: t.count + 1)
        var prev = (0...t.count).map(Double.init)
        var cur = [Double](repeating: 0, count: t.count + 1)
        for i in 1...s.count {
            cur[0] = Double(i)
            for j in 1...t.count {
                let sub = prev[j - 1] + substitutionCost(s[i - 1], t[j - 1], tapOffset: taps.isEmpty ? nil : taps[i - 1])
                cur[j] = min(sub, prev[j] + 1, cur[j - 1] + 1)
                if i > 1, j > 1, s[i - 1] == t[j - 2], s[i - 2] == t[j - 1], s[i - 1] != s[i - 2] {
                    cur[j] = min(cur[j], prev2[j - 2] + Self.transpositionCost)
                }
            }
            (prev2, prev, cur) = (prev, cur, prev2)
        }
        return prev[t.count]
    }
}

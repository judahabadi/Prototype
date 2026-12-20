import Foundation
import KeyboardKit

/// Feeds our next-word/autocorrect suggestions into KeyboardKit's native
/// autocomplete system. KeyboardKit owns all typing, capitalization, and
/// autocorrect-on-space; this only supplies *what* to show and *what* to
/// autocorrect — there is no custom typing code, so capitalization can't break.
///
/// - The word being typed → its autocorrect candidate (marked `.autocorrect`, so
///   KeyboardKit applies it on space) plus completions.
/// - After a space → next-word predictions.
///
/// Translation glosses are no longer attached here: they come from Apple's
/// Translation framework (async) via `AppleTranslator`, which the bar reads
/// directly. This service only produces the words.
final class SuggestionService: AutocompleteService {

    var locale: Locale
    private let nextWord: NextWordEngine
    private let autocorrect = AutocorrectEngine()
    private let contractions = ContractionEngine()
    private let phraseCaps = PhraseCapEngine()
    private let dontCorrect = DontCorrectList()
    private let language: () -> Language
    /// Premium only: after a space, slot 0 keeps the word just typed so its
    /// translation stays visible. Free users get a plain prediction there.
    private let showsTranslations: () -> Bool

    init(
        locale: Locale,
        nextWord: NextWordEngine,
        language: @escaping () -> Language,
        showsTranslations: @escaping () -> Bool
    ) {
        self.locale = locale
        self.nextWord = nextWord
        self.language = language
        self.showsTranslations = showsTranslations
    }

    /// Serializes `build` calls so the spell checker is never used by two
    /// background calls at once.
    private let lock = NSLock()

    func autocomplete(_ text: String) async throws -> Autocomplete.Result {
        // Read the controller's state here, on the caller's (main) thread, then
        // do the slow work (spell check, word-list scan) off the main thread so
        // key taps are never blocked while typing.
        let lang = self.language()
        let premium = self.showsTranslations()
        let taps = TapTrail.shared.offsets(for: trailingWord(in: text))
        return await build(text, language: lang, premium: premium, taps: taps)
    }

    @concurrent
    private func build(_ text: String, language: Language, premium: Bool, taps: [Double?]) async -> Autocomplete.Result {
        lock.withLock {
            let current = trailingWord(in: text)
            let suggestions = current.isEmpty
                ? afterSpaceSuggestions(in: text, premium: premium)
                : midWordSuggestions(for: current, in: text, language: language, taps: taps)
            return Autocomplete.Result(inputText: text, suggestions: suggestions)
        }
    }

    // MARK: - Suggestion building

    /// Just hit space: for Premium, keep the word just committed in slot 0 (so
    /// its translation stays visible); fill the rest with next-word predictions,
    /// cased for the sentence ("I", capital at a sentence start).
    private func afterSpaceSuggestions(in text: String, premium: Bool) -> [Autocomplete.Suggestion] {
        let prev = SuggestionText.previousWord(in: text)
        let sentenceStart = SuggestionText.isSentenceStart(text)
        var out: [Autocomplete.Suggestion] = []
        if !prev.isEmpty, premium {
            out.append(Autocomplete.Suggestion(text: prev, type: .unknown))
        }
        for word in nextWord.nextWords(after: SuggestionText.lookupKey(prev), limit: 4) where out.count < 3 {
            guard word.lowercased() != prev.lowercased() else { continue }
            out.append(regular(SuggestionText.cased(word, sentenceStart: sentenceStart, caps: phraseCaps)))
        }
        return Array(out.prefix(3))
    }

    private func midWordSuggestions(for word: String, in text: String, language: Language,
                                    taps: [Double?]) -> [Autocomplete.Suggestion] {
        var out: [Autocomplete.Suggestion] = []
        // Slot 0: the literal typed word ("keep my spelling").
        out.append(Autocomplete.Suggestion(text: word, type: .unknown))

        // One fix per word, priority-ordered. `.autocorrect` = KeyboardKit
        // applies it on space; `.regular` = suggest-only (user must tap).
        var corrections: [String] = []
        if let contraction = contractions.contraction(for: word, language: language) {
            // wont -> won't. Context-sensitive forms (its/well/were) are valid
            // words too, so they're suggest-only until the n-gram disambiguates.
            let type: Autocomplete.SuggestionType =
                contractions.isContextSensitive(word) ? .regular : .autocorrect
            out.append(Autocomplete.Suggestion(text: contraction, type: type))
            corrections.append(contraction)
        } else if let cased = phraseCaps.fix(word: word) {
            // i -> I, paris -> Paris, iphone -> iPhone.
            out.append(Autocomplete.Suggestion(text: cased, type: .autocorrect))
            corrections.append(cased)
        } else if !dontCorrect.shouldSkip(word) {
            // Spell correction, unless the user has told us to leave this word
            // alone (don't-correct list, App Group). Ranked by key distance
            // (real tap position when known), word frequency and the previous
            // word; only auto-replaced on space when clearly the best guess.
            let previous = SuggestionText.previousWord(in: String(text.dropLast(word.count)))
            let hints = AutocorrectEngine.Hints(
                frequency: { [nextWord] in nextWord.frequency(of: $0) },
                likelyNext: Set(nextWord.followers(of: SuggestionText.lookupKey(previous))),
                tapOffsets: taps
            )
            if let fix = autocorrect.correction(
                word: word, language: language, limit: 2, lexicon: dontCorrect.words, hints: hints
            ), let top = fix.candidates.first {
                corrections = fix.candidates
                out.append(Autocomplete.Suggestion(text: top, type: fix.isConfident ? .autocorrect : .regular))
            } else if let slip = autocorrect.realWordFix(word: word, lexicon: dontCorrect.words, hints: hints) {
                // Spelled right but almost certainly a slip: nit -> not.
                corrections = [slip]
                out.append(Autocomplete.Suggestion(text: slip, type: .autocorrect))
            }
        }

        // Fill the remaining slot(s) with completions.
        for completion in nextWord.completions(for: word, limit: 3) where out.count < 3 {
            let lower = completion.lowercased()
            guard lower != word.lowercased(), !corrections.contains(where: { $0.lowercased() == lower }) else { continue }
            out.append(regular(SuggestionText.cased(completion, typed: word, caps: phraseCaps)))
        }
        return Array(out.prefix(3))
    }

    private func regular(_ word: String) -> Autocomplete.Suggestion {
        Autocomplete.Suggestion(text: word, type: .regular)
    }

    // MARK: - Word helpers

    /// The run of letters immediately before the cursor (the word being typed).
    private func trailingWord(in text: String) -> String {
        var chars: [Character] = []
        for ch in text.reversed() {
            if ch.isLetter { chars.append(ch) } else { break }
        }
        return String(chars.reversed())
    }

    // MARK: - Word management (KeyboardKit AutocompleteService requirements)

    var canIgnoreWords: Bool { false }
    var canLearnWords: Bool { true }
    var ignoredWords: [String] { [] }
    var learnedWords: [String] { [] }
    func hasIgnoredWord(_ word: String) -> Bool { false }
    func hasLearnedWord(_ word: String) -> Bool { false }
    func ignoreWord(_ word: String) {}
    func learnWord(_ word: String) { autocorrect.learn(word) }
    func removeIgnoredWord(_ word: String) {}
    func unlearnWord(_ word: String) {}
}

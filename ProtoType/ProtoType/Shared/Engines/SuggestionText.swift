import Foundation

/// Pure text helpers for the suggestion bar: how to case a suggested word and
/// which word to predict from. In `Shared/` so they're unit-testable (the
/// keyboard's `SuggestionService` lives in the extension target).
enum SuggestionText {

    /// Case a suggested word the way Apple's bar does. The n-gram data is all
    /// lowercase, so without this "Th" suggested "the" and "what" predicted "i".
    /// - Fixes words that are always capitalized ("i" → "I", "paris" → "Paris").
    /// - Matches what the user typed: "Th" → "The", "TH" → "THE".
    /// - Capitalizes a prediction at the start of a sentence.
    static func cased(_ word: String, typed: String = "", sentenceStart: Bool = false,
                      caps: PhraseCapEngine = PhraseCapEngine()) -> String {
        let base = caps.fix(word: word) ?? word
        if typed.count > 1, typed == typed.uppercased(), typed != typed.lowercased() {
            return base.uppercased()
        }
        if typed.first?.isUppercase == true || (typed.isEmpty && sentenceStart) {
            return base.prefix(1).uppercased() + base.dropFirst()
        }
        return base
    }

    /// True when the next word starts a sentence: empty field, or the text ends
    /// with . ! ? or a new line (ignoring trailing spaces).
    static func isSentenceStart(_ text: String) -> Bool {
        if text.last == "\n" { return true }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last else { return true }
        return ".!?".contains(last) || last == "\n"
    }

    /// The last completed word before the cursor, keeping apostrophes so
    /// "I'm " gives "I'm" (not "m") and "don't " gives "don't".
    static func previousWord(in text: String) -> String {
        var separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        separators.remove(charactersIn: "'\u{2019}")
        let last = text.components(separatedBy: separators).filter { !$0.isEmpty }.last ?? ""
        return last.trimmingCharacters(in: CharacterSet(charactersIn: "'\u{2019}"))
    }

    /// Lookup key for the n-gram tables, which use straight apostrophes.
    static func lookupKey(_ word: String) -> String {
        word.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
    }
}

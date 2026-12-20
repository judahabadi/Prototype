import Foundation

/// Workaround for an iOS bug in every custom keyboard: dictation forgets to
/// capitalize the first word of a sentence (it reuses the caps state from the
/// last time Apple's keyboard was on screen). When text appears that the
/// keyboard didn't type, this works out how to capitalize its first letter.
/// Pure so it's unit-testable; the keyboard applies the result.
enum DictationCaps {

    /// `before` / `after` are the text before the cursor around a change.
    /// Returns how many characters to delete back from the cursor and what to
    /// insert in their place, or nil when nothing needs fixing.
    static func fix(before: String, after: String) -> (deleteCount: Int, insert: String)? {
        let old = Array(before), new = Array(after)
        var start = 0
        while start < old.count, start < new.count, old[start] == new[start] { start += 1 }
        // One character is normal typing; leave the user's own casing alone.
        guard new.count - start >= 2,
              let i = new[start...].firstIndex(where: { $0.isLetter }),
              new[i].isLowercase,
              SuggestionText.isSentenceStart(String(new[..<i]))
        else { return nil }
        let tail = new[i...]
        return (tail.count, String(tail.first!).uppercased() + String(tail.dropFirst()))
    }
}

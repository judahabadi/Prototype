import Foundation

/// Remembers where the finger landed on each recent key, so autocorrect can
/// use the real tap position like Apple's keyboard does (a tap on the right
/// edge of "i" probably meant "o").
///
/// Each entry is the typed character plus its horizontal offset from that
/// key's centre, in key widths (nil when unknown). The word being typed is
/// matched against the end of the trail; if they don't line up (cursor moved,
/// text pasted, a correction was applied) no offsets are used.
final class TapTrail {

    static let shared = TapTrail()

    private var entries: [(char: Character, offset: Double?)] = []
    private let lock = NSLock()
    private let capacity = 48

    /// Most recent touch-down point, set by the keyboard's touch watcher just
    /// before the key's press is handled.
    private var lastTouch: (x: Double, width: Double)?

    func touchBegan(x: Double, keyboardWidth: Double) {
        lock.withLock { lastTouch = (x, keyboardWidth) }
    }

    /// Forget the last touch (e.g. on iPad / landscape, where the key grid
    /// isn't the iPhone portrait one this maths assumes).
    func clearTouch() {
        lock.withLock { lastTouch = nil }
    }

    /// A key was pressed. Letters get the offset of the last touch; anything
    /// else is stored without one so words never run together.
    func pressed(_ char: Character) {
        lock.withLock {
            var offset: Double?
            if let touch = lastTouch, touch.width > 0,
               let center = AutocorrectEngine.keyCenter(char) {
                let keyWidth = touch.width / 10
                // Clamp: if the grid estimate is off, never claim more than
                // "the finger was on the far edge of the key".
                offset = min(max(touch.x / keyWidth - center.x, -0.6), 0.6)
            }
            lastTouch = nil
            entries.append((char, offset))
            if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        }
    }

    func backspace() {
        lock.withLock { _ = entries.popLast() }
    }

    /// Offsets for each letter of `word`, or [] if the trail doesn't end with it.
    func offsets(for word: String) -> [Double?] {
        lock.withLock {
            let letters = Array(word)
            guard !letters.isEmpty, entries.count >= letters.count else { return [] }
            let tail = entries.suffix(letters.count)
            guard zip(tail, letters).allSatisfy({ $0.0.char.lowercased() == $0.1.lowercased() }) else { return [] }
            return tail.map { $0.offset }
        }
    }
}

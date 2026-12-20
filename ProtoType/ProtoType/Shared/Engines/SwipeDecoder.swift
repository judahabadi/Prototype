import CoreGraphics
import Foundation

/// Where the letter keys sit, for swipe typing. The keyboard is QWERTY in every
/// typing language (free KeyboardKit layout), iPhone-style: 3 letter rows above
/// the space-bar row, rows of equal height, row 2 indented half a key and row 3
/// (z…m) indented 1.5 keys (shift and backspace sit outside it).
struct SwipeKeyLayout {
    static let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    static let rowIndent: [CGFloat] = [0, 0.5, 1.5]

    let keyWidth: CGFloat
    let rowHeight: CGFloat
    /// Top of the first key row (the suggestion bar sits above it).
    let top: CGFloat

    /// `width` × `keysHeight` is the area of the 4 key rows; `top` is where it starts.
    init(width: CGFloat, keysHeight: CGFloat, top: CGFloat = 0) {
        keyWidth = width / 10
        rowHeight = keysHeight / 4
        self.top = top
    }

    func center(of key: Character) -> CGPoint? {
        for (r, row) in Self.rows.enumerated() {
            if let i = row.firstIndex(of: key) {
                let col = CGFloat(row.distance(from: row.startIndex, to: i))
                return CGPoint(x: (col + 0.5 + Self.rowIndent[r]) * keyWidth,
                               y: top + (CGFloat(r) + 0.5) * rowHeight)
            }
        }
        return nil
    }

    /// True when `point` is on a letter key (not shift, backspace or the bottom row).
    func isOnLetterKey(_ point: CGPoint) -> Bool {
        let r = Int(floor((point.y - top) / rowHeight))
        guard (0..<3).contains(r) else { return false }
        let start = Self.rowIndent[r] * keyWidth
        let end = start + CGFloat(Self.rows[r].count) * keyWidth
        return point.x >= start && point.x < end
    }
}

/// Swipe typing: turns a finger path over the letter keys into likely words.
///
/// Each dictionary word becomes the line through its keys' centers. That line
/// and the finger path are resampled to the same number of points and compared
/// point by point (average distance, in key widths). A word must start and end
/// near the path's ends and pass near every one of its keys. Ranking = distance²
/// minus a small bonus for common words. Accents fold to their base key
/// (swipe "cafe" → "café"; ß swipes as "ss").
final class SwipeDecoder {

    /// Kept small (short strings are stored inline) since the keyboard's
    /// memory is tight: ~2 MB for the 50k-word English list.
    private struct Entry {
        let word: String
        let keys: String        // folded letters a–z, repeats collapsed ("hello" → "helo")
        let logFreq: Float      // log(count / maxCount), ≤ 0
    }

    /// Entries grouped by their first key.
    private var byFirstKey: [Character: [Entry]] = [:]

    /// How far (in key widths) the path may miss a word's keys.
    static let reach: CGFloat = 1.2
    /// Weight of word frequency vs. path distance (tuned offline on synthetic swipes).
    static let frequencyWeight = 0.025
    private static let samples = 32

    /// `words` is a frequency list (any order). Hyphenated and 1-letter words
    /// are skipped. Words that swipe the same ("que"/"qué") are both kept; the
    /// more common one ranks first and the other shows in the bar.
    init(words: [(word: String, count: Int)]) {
        let maxCount = Double(max(words.map(\.count).max() ?? 1, 1))
        for (word, count) in words where word.count >= 2 && !word.contains("-") && count > 0 {
            guard let keys = Self.keys(for: word), keys.count >= 2 else { continue }
            let entry = Entry(word: word, keys: String(keys), logFreq: Float(log(Double(count) / maxCount)))
            byFirstKey[keys[0], default: []].append(entry)
        }
    }

    /// The key sequence for a word: lowercased, accents folded to their base
    /// key, apostrophes dropped, repeated letters collapsed. Nil if the word has
    /// a character with no key.
    static func keys(for word: String) -> [Character]? {
        var out: [Character] = []
        for ch in word.lowercased() {
            if ch == "'" || ch == "’" { continue }
            let folded: String
            switch ch {
            case "ß": folded = "ss"
            case "æ": folded = "ae"
            case "œ": folded = "oe"
            case "ø": folded = "o"
            case "ł": folded = "l"
            default:
                // First scalar of the decomposed form: "é" → "e" + accent mark.
                guard let base = String(ch).decomposedStringWithCanonicalMapping.unicodeScalars.first,
                      base.isASCII, base.properties.isAlphabetic else { return nil }
                folded = String(base)
            }
            for f in folded where out.last != f { out.append(f) }
        }
        return out
    }

    /// Best matches for `path` (in the same coordinates as `layout`), best first.
    func candidates(for path: [CGPoint], layout: SwipeKeyLayout, limit: Int = 4) -> [String] {
        guard path.count >= 2, let start = path.first, let end = path.last else { return [] }
        let kw = layout.keyWidth
        let maxMiss = Self.reach * kw
        let user = Self.resample(path, count: Self.samples)
        let dense = Self.resample(path, count: 64)

        // Key centers by letter (a = 0 … z = 25).
        let letterCenters: [CGPoint] = (UInt8(ascii: "a")...UInt8(ascii: "z")).map {
            layout.center(of: Character(Unicode.Scalar($0))) ?? .zero
        }
        var scored: [(score: Double, word: String)] = []
        for (first, entries) in byFirstKey {
            guard let c = layout.center(of: first), c.distance(to: start) <= maxMiss else { continue }
            for entry in entries {
                let centers = entry.keys.utf8.map { letterCenters[Int($0 &- UInt8(ascii: "a"))] }
                guard let last = centers.last, last.distance(to: end) <= maxMiss,
                      centers.allSatisfy({ k in dense.contains { $0.distance(to: k) <= maxMiss } })
                else { continue }
                let template = Self.resample(centers, count: Self.samples)
                var total: CGFloat = 0
                for i in 0..<Self.samples { total += user[i].distance(to: template[i]) }
                let avg = Double(total / CGFloat(Self.samples) / kw)
                scored.append((avg * avg - Self.frequencyWeight * Double(entry.logFreq), entry.word))
            }
        }
        return scored.sorted { $0.score < $1.score }.prefix(limit).map(\.word)
    }

    /// `count` points evenly spaced along the polyline `points`.
    static func resample(_ points: [CGPoint], count: Int) -> [CGPoint] {
        guard points.count >= 2 else { return Array(repeating: points.first ?? .zero, count: count) }
        var cumulative: [CGFloat] = [0]
        for i in 1..<points.count {
            cumulative.append(cumulative[i - 1] + points[i - 1].distance(to: points[i]))
        }
        let length = cumulative[cumulative.count - 1]
        guard length > 0 else { return Array(repeating: points[0], count: count) }
        var out: [CGPoint] = []
        out.reserveCapacity(count)
        var j = 0
        for k in 0..<count {
            let t = length * CGFloat(k) / CGFloat(count - 1)
            while j < points.count - 2 && cumulative[j + 1] < t { j += 1 }
            let segment = cumulative[j + 1] - cumulative[j]
            let u = segment == 0 ? 0 : (t - cumulative[j]) / segment
            let a = points[j], b = points[j + 1]
            out.append(CGPoint(x: a.x + u * (b.x - a.x), y: a.y + u * (b.y - a.y)))
        }
        return out
    }
}

extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat {
        hypot(x - other.x, y - other.y)
    }
}

import Foundation
import Translation
import Observation

/// Live, on-device translation for the suggestion bar, backed by Apple's
/// Translation framework — the single translation source (the bundled JSON
/// dictionaries are no longer used).
///
/// Apple Translation is async and gated on a downloaded language pack, so the
/// bar can't get a gloss synchronously the way the offline dictionary allowed:
/// - The hosting SwiftUI view drives a `.translationTask(configuration)`; when a
///   session is handed back it calls `run(session:initial:)`, which stays alive
///   and pulls words to translate off an `AsyncStream`.
/// - `translation(for:)` returns the cached gloss or nil. The bar renders a chip
///   without a gloss until the async result lands in `cache`, then re-renders.
/// - `request(_:)` enqueues any uncached words. With no pack/session it's a quiet
///   no-op (predictions + autocorrect still work).
///
/// A single shared instance so the keyboard controller can evict the cache on a
/// memory warning while the SwiftUI view reads from it.
@MainActor
@Observable
final class AppleTranslator {

    static let shared = AppleTranslator()

    /// Drives the view's `.translationTask`; set by `configure` on a pair change.
    var configuration: TranslationSession.Configuration?

    /// Whether Apple's on-device pack for the current pair is ready. The bar uses
    /// it to show a "…" placeholder while a gloss loads (only when installed) or a
    /// "download in the app" hint (when the pack isn't on the device yet).
    enum PackStatus { case unknown, installed, notDownloaded, unsupported }
    private(set) var packStatus: PackStatus = .unknown
    private var source: Locale.Language?
    private var target: Locale.Language?

    /// Word (lowercased) → translation. Reading this in a view body is what makes
    /// the bar re-render when an async result arrives.
    private var cache: [String: String] = [:]
    private var continuation: AsyncStream<String>.Continuation?
    private var pairKey = ""

    private init() {}

    /// Point at a language pair. Idempotent — a no-op when the pair is unchanged,
    /// so the view calling this on every `onAppear` doesn't tear down the live
    /// session. On a real change it clears stale glosses and resets `configuration`
    /// so the view's `.translationTask` restarts.
    func configure(from: Language, to: Language) {
        let key = AppGroup.packKey(from: from, to: to)
        guard key != pairKey else { return }
        pairKey = key
        continuation?.finish()
        continuation = nil
        cache.removeAll()
        let source = Locale.Language(identifier: from.appleTranslationLocale)
        let target = Locale.Language(identifier: to.appleTranslationLocale)
        self.source = source
        self.target = target
        packStatus = .unknown
        configuration = TranslationSession.Configuration(source: source, target: target)
        refreshPackStatus()
    }

    /// Re-check whether the pack is downloaded (the user may have downloaded it in
    /// the app since the keyboard last appeared).
    func refreshPackStatus() {
        guard let source, let target else { return }
        // The app saw this pack installed: trust it (the extension's own check
        // can wrongly say "not downloaded").
        if AppGroup.isPackInstalled(pairKey) {
            packStatus = .installed
            return
        }
        Task {
            let status = await LanguageAvailability().status(from: source, to: target)
            guard source == self.source, target == self.target,
                  packStatus != .installed else { return }
            switch status {
            case .installed: packStatus = .installed
            case .supported: packStatus = .notDownloaded
            case .unsupported: packStatus = .unsupported
            @unknown default: packStatus = .unknown
            }
        }
    }

    /// True while a gloss for this word is on its way (pack ready, not cached yet).
    func isPending(_ word: String) -> Bool {
        packStatus == .installed && !word.isEmpty && cache[word.lowercased()] == nil
    }

    /// Run the translation loop for a live session. Stays alive (via the stream)
    /// so the captured session keeps working as new words arrive; ends when the
    /// pair changes (the stream is finished) or the task is cancelled.
    func run(session: TranslationSession, initial: [String]) async {
        let (stream, cont) = AsyncStream<String>.makeStream()
        continuation?.finish()
        continuation = cont
        enqueue(initial)
        for await word in stream {
            let key = word.lowercased()
            guard cache[key] == nil else { continue }
            if let response = try? await session.translate(word) {
                cache[key] = response.targetText
                // A word translated, so the pack is clearly on the device.
                if packStatus != .installed {
                    packStatus = .installed
                    AppGroup.markPackInstalled(pairKey)
                }
            }
        }
    }

    /// Cached gloss for a word, or nil if not translated yet. The gloss is
    /// re-cased to match the word it glosses (so `Wrong → (Incorrecto)`,
    /// `WRONG → (INCORRECTO)`, `wrong → (incorrecto)`).
    func translation(for word: String) -> String? {
        guard let gloss = cache[word.lowercased()] else { return nil }
        return Self.matchingCase(gloss, to: word)
    }

    /// Cap the gloss to the source word's casing: ALL CAPS, Capitalized, or
    /// lowercase (the common case for mid-sentence typing).
    private static func matchingCase(_ gloss: String, to word: String) -> String {
        guard let first = word.first else { return gloss }
        // One letter ("I") is just a capital, not ALL CAPS: I → (Yo), not (YO).
        if word.count > 1, word.contains(where: { $0.isLetter }), word == word.uppercased(), word != word.lowercased() {
            return gloss.uppercased()
        }
        if first.isUppercase {
            return gloss.prefix(1).uppercased() + gloss.dropFirst()
        }
        return gloss.lowercased()
    }

    /// Translate any of these words we don't already have a gloss for.
    func request(_ words: [String]) {
        enqueue(words)
    }

    /// Drop cached glosses on memory pressure (keeps the session alive).
    func evict() {
        cache.removeAll()
    }

    private func enqueue(_ words: [String]) {
        guard let continuation else { return }
        for word in words {
            let key = word.lowercased()
            guard !key.isEmpty, cache[key] == nil else { continue }
            continuation.yield(word)
        }
    }
}

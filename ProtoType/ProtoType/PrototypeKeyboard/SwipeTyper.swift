import Combine
import SwiftUI
import UIKit
import KeyboardKit

/// Swipe typing on top of KeyboardKit's keys. A drag that starts on a letter
/// and leaves its key quickly is a swipe: we draw the trail, and on lift the
/// best word goes in exactly as if its bar suggestion were tapped (word +
/// space), so the bar then shows next-word predictions and translations, the
/// same as after typing a word.
///
/// Taps, long-press accents and the space bar are left to KeyboardKit: a touch
/// that stays put (or is held before moving) is never a swipe.
@MainActor
@Observable
final class SwipeTyper {

    /// The trail being drawn (view coordinates). Empty when not swiping.
    private(set) var trail: [CGPoint] = []

    /// Swiping only works on the iPhone letter keyboard. Off elsewhere (numbers,
    /// emoji, iPad) so the drag watcher never gets in the way, e.g. of emoji scrolling.
    private(set) var isActive = UIDevice.current.userInterfaceIdiom == .phone
    var gestureMask: GestureMask { isActive ? .all : .subviews }

    @ObservationIgnored var decoder: SwipeDecoder?
    @ObservationIgnored private(set) weak var controller: KeyboardInputViewController?
    @ObservationIgnored private var keyboardTypeWatch: AnyCancellable?
    /// Size of the whole keyboard view (bar + keys), set by the view.
    @ObservationIgnored var viewSize: CGSize = .zero

    @ObservationIgnored private var points: [CGPoint] = []
    @ObservationIgnored private var startTime: Date?
    @ObservationIgnored private var isCandidate = false
    @ObservationIgnored private var isSwiping = false
    @ObservationIgnored private var contextAtStart = ""
    @ObservationIgnored private var caseAtStart: Keyboard.KeyboardCase = .lowercased

    /// A finger held this long before moving is a long-press (accents), not a swipe.
    private static let holdLimit: TimeInterval = 0.35

    private var layout: SwipeKeyLayout {
        SwipeKeyLayout(width: viewSize.width,
                       keysHeight: viewSize.height - ChipToolbar.barHeight,
                       top: ChipToolbar.barHeight)
    }

    private var isEnabled: Bool {
        isActive && controller != nil && decoder != nil && viewSize.width > 0
    }

    func attach(to controller: KeyboardInputViewController) {
        self.controller = controller
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        keyboardTypeWatch = controller.state.keyboardContext.$keyboardType
            .removeDuplicates()
            .sink { [weak self] type in self?.isActive = type.isAlphabetic }
    }

    // MARK: - Gesture

    func changed(_ value: DragGesture.Value) {
        // New touch. (A cancelled drag never calls `ended`, so also check the start point.)
        if startTime == nil || points.first != value.startLocation {
            startTime = value.time
            points = [value.startLocation]
            if !trail.isEmpty { trail = [] }
            isCandidate = isEnabled && layout.isOnLetterKey(value.startLocation)
            isSwiping = false
            if isCandidate, let controller {
                contextAtStart = controller.textDocumentProxy.documentContextBeforeInput ?? ""
                caseAtStart = controller.state.keyboardContext.keyboardCase
            }
        }
        guard isCandidate else { return }
        if let last = points.last, last.distance(to: value.location) >= 2 {
            points.append(value.location)
        }
        if !isSwiping {
            let moved = value.startLocation.distance(to: value.location)
            if moved >= layout.keyWidth {
                isSwiping = true
            } else if value.time.timeIntervalSince(startTime ?? value.time) > Self.holdLimit {
                isCandidate = false   // held in place: long-press, leave it to KeyboardKit
                return
            }
        }
        if isSwiping { trail = points }
    }

    func ended(_ value: DragGesture.Value) {
        defer {
            startTime = nil
            isCandidate = false
            isSwiping = false
            points = []
            if !trail.isEmpty { trail = [] }
        }
        guard isSwiping, let decoder else { return }
        points.append(value.location)
        guard let word = decoder.candidates(for: points, layout: layout, limit: 1).first else { return }
        let startKey = startLetter()
        let before = contextAtStart
        let caps = caseAtStart
        // Run after KeyboardKit has handled the lift on the key the swipe started on.
        DispatchQueue.main.async { [weak self] in
            self?.commit(word, startKey: startKey, contextAtStart: before, caps: caps)
        }
    }

    // MARK: - Inserting

    private func commit(_ word: String, startKey: Character?, contextAtStart: String, caps: Keyboard.KeyboardCase) {
        guard let controller else { return }
        let proxy = controller.textDocumentProxy
        var before = proxy.documentContextBeforeInput ?? ""

        // If KeyboardKit typed the letter the swipe started on (or an accent of
        // it from a long-press popup), take it back.
        if let startKey, before != contextAtStart, let typed = before.last,
           SwipeDecoder.keys(for: String(typed))?.first == startKey,
           before.dropLast().hasSuffix(contextAtStart.suffix(20)) {
            proxy.deleteBackward()
            before.removeLast()
        }

        // Swiped right after a typed word or punctuation: space first, like
        // typing one (this also autocorrects that word, as typing would).
        let handler = controller.services.actionHandler
        let context = controller.state.keyboardContext
        var caps = caps
        if let last = before.last, !last.isWhitespace,
           last.isLetter || last.isNumber || ".,!?;:".contains(last) {
            handler.handle(.character(" "))
            // A space after "." starts a sentence: use the case KeyboardKit sets now.
            if caps != .capsLocked { caps = context.keyboardCase }
        }
        // Same path as tapping a bar word: inserts the word plus a space.
        handler.handle(Autocomplete.Suggestion(text: Self.apply(caps, to: word)))
        // KeyboardKit only drops shift after its own key taps.
        if caps != .capsLocked {
            context.keyboardCase = .lowercased
        }
    }

    private static func apply(_ caps: Keyboard.KeyboardCase, to word: String) -> String {
        switch caps {
        case .capsLocked: return word.uppercased()
        case .uppercased: return word.prefix(1).uppercased() + word.dropFirst()
        default: return word
        }
    }

    private func startLetter() -> Character? {
        guard let start = points.first else { return nil }
        let l = layout
        return SwipeKeyLayout.rows.joined().min { a, b in
            (l.center(of: a)?.distance(to: start) ?? .infinity) < (l.center(of: b)?.distance(to: start) ?? .infinity)
        }
    }
}

/// The swipe trail drawn over the keys. Its own view so only it redraws while swiping.
struct SwipeTrailView: View {
    let typer: SwipeTyper

    var body: some View {
        Path { path in
            guard let first = typer.trail.first else { return }
            path.move(to: first)
            for p in typer.trail.dropFirst() { path.addLine(to: p) }
        }
        .stroke(Color.accentColor.opacity(0.55),
                style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
        .allowsHitTesting(false)
    }
}

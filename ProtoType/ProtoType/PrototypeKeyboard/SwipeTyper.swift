import Combine
import SwiftUI
import UIKit
import KeyboardKit

/// Swipe typing on top of KeyboardKit's keys. A drag that starts on a letter
/// and leaves its key quickly is a swipe: we draw the trail, and on lift we
/// insert the best word (with a space before it when needed). The next-best
/// words show in the bar so a wrong guess is one tap to fix.
///
/// Taps, long-press accents and the space bar are left to KeyboardKit: a touch
/// that stays put (or is held before moving) is never a swipe.
@MainActor
@Observable
final class SwipeTyper {

    /// The trail being drawn (view coordinates). Empty when not swiping.
    private(set) var trail: [CGPoint] = []

    /// The last swiped word and its runner-ups, for the suggestion bar.
    @ObservationIgnored private(set) var lastSwipe: (word: String, alternatives: [String])?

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
        let words = decoder.candidates(for: points, layout: layout, limit: 4)
        guard !words.isEmpty else { return }
        let startKey = startLetter()
        let before = contextAtStart
        let caps = caseAtStart
        // Run after KeyboardKit has handled the lift on the key the swipe started on.
        DispatchQueue.main.async { [weak self] in
            self?.commit(words, startKey: startKey, contextAtStart: before, caps: caps)
        }
    }

    // MARK: - Inserting

    private func commit(_ words: [String], startKey: Character?, contextAtStart: String, caps: Keyboard.KeyboardCase) {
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

        let cased = words.map { Self.apply(caps, to: $0) }
        let needsSpace = before.last.map { !$0.isWhitespace && ($0.isLetter || $0.isNumber || ".,!?;:".contains($0)) } ?? false
        lastSwipe = (cased[0], Array(cased.dropFirst()))
        controller.services.actionHandler.handle(.character((needsSpace ? " " : "") + cased[0]))
        // KeyboardKit only drops shift after its own key taps.
        if caps != .capsLocked {
            controller.state.keyboardContext.keyboardCase = .lowercased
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

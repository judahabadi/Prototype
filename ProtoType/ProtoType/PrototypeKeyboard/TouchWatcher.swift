import UIKit

/// Watches where each finger lands on the keyboard and hands the point to
/// `TapTrail`, without taking part in touch handling: it never recognizes,
/// can't be blocked by the keys' own gestures, and never delays or cancels
/// their touches.
final class TouchWatcher: UIGestureRecognizer {

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view, let touch = touches.first else { return }
        // The offset maths assumes the iPhone portrait key grid.
        guard view.traitCollection.userInterfaceIdiom == .phone,
              view.traitCollection.verticalSizeClass == .regular else {
            TapTrail.shared.clearTouch()
            return
        }
        TapTrail.shared.touchBegan(x: touch.location(in: view).x, keyboardWidth: view.bounds.width)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if allTouchesDone(event) { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if allTouchesDone(event) { state = .failed }
    }

    /// Stay alive while any finger is down so fast overlapping taps are all
    /// seen; reset once every finger has lifted.
    private func allTouchesDone(_ event: UIEvent) -> Bool {
        (event.touches(for: self) ?? []).allSatisfy { $0.phase == .ended || $0.phase == .cancelled }
    }
}

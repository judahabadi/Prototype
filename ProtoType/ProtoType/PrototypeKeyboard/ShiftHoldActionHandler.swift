import KeyboardKit

/// KeyboardKit's standard handler plus Apple's "hold shift and type" behavior:
/// while a finger stays on shift, every letter typed comes out capital, and
/// letting go of shift returns to lowercase. Everything else (including
/// double-tap shift for caps lock) is left to KeyboardKit.
final class ShiftHoldActionHandler: KeyboardAction.StandardActionHandler {

    private var isShiftHeld = false
    private var typedWhileShiftHeld = false

    override func handle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) {
        recordTap(gesture, on: action)
        if action.isShiftAction {
            switch gesture {
            case .press:
                // Caps lock already keeps letters capital; don't interfere.
                isShiftHeld = keyboardContext.keyboardCase != .capsLocked
                typedWhileShiftHeld = false
            case .release where typedWhileShiftHeld:
                // Shift was used as a held modifier: go back to lowercase
                // instead of toggling shift.
                isShiftHeld = false
                typedWhileShiftHeld = false
                keyboardContext.keyboardCase = .lowercased
                return
            case .release, .end:
                isShiftHeld = false
            default:
                break
            }
            return super.handle(gesture, on: action)
        }

        guard isShiftHeld, case let .character(char) = action else {
            return super.handle(gesture, on: action)
        }
        super.handle(gesture, on: .character(char.uppercased()))
        if gesture == .release {
            typedWhileShiftHeld = true
            // KeyboardKit drops back to lowercase after a capital; keep shift on.
            keyboardContext.keyboardCase = .uppercased
        }
    }

    /// Remember where each key was tapped, for autocorrect (see `TapTrail`).
    private func recordTap(_ gesture: Keyboard.Gesture, on action: KeyboardAction) {
        guard gesture == .press else { return }
        switch action {
        case .character(let text): text.forEach { TapTrail.shared.pressed($0) }
        case .space: TapTrail.shared.pressed(" ")
        case .backspace: TapTrail.shared.backspace()
        default: break
        }
    }
}

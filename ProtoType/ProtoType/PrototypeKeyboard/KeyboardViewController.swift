import UIKit
import SwiftUI
import KeyboardKit

/// Native KeyboardKit keyboard. KeyboardKit owns all typing, capitalization, and
/// autocorrect; we only plug in a custom autocomplete service (our word
/// suggestions) so the bar shows our suggestions. Translation glosses come from
/// Apple's Translation framework via `AppleTranslator`, wired up in the SwiftUI
/// view. The action handler is KeyboardKit's standard one, subclassed only to
/// add hold-shift capitals (a fully custom handler is what kept breaking
/// capitalization).
final class KeyboardViewController: KeyboardInputViewController, UIInputViewAudioFeedback {

    var kbState: KeyboardState!
    private var nextWordEngine = NextWordEngine()
    private var loadedNextWordLanguage: Language?
    /// Swipe typing (gesture, trail, inserting the word).
    let swipeTyper = SwipeTyper()

    override func viewDidLoad() {
        // Initialize state before super, since super may trigger view setup.
        AppGroup.defaults.set(true, forKey: "keyboardDidLoad")
        let langs = storedLanguages()
        kbState = KeyboardState(native: langs.native, target: langs.target)

        super.viewDidLoad()

        state.keyboardContext.locale = Locale(identifier: langs.native.isoCode)

        // Make sure autocomplete + the toolbar are on. These settings persist in
        // UserDefaults, and the previous build wrote `isToolbarEnabled = false`,
        // which kept the QuickType bar hidden even after the rewrite. Force them
        // true so our bar shows and KeyboardKit runs our suggestion service.
        state.autocompleteContext.settings.isAutocompleteEnabled = true
        state.autocompleteContext.settings.isToolbarEnabled = true
        state.autocompleteContext.settings.isAutocorrectEnabled = true

        // Auto-capitalization is a persisted (@AppStorage) setting too; if an
        // earlier build wrote it false it stays false, so force it on — same
        // class of bug as isToolbarEnabled above. Drives sentence-start caps.
        state.keyboardContext.settings.isAutocapitalizationEnabled = true

        // Caps lock (double-tap shift), like Apple's keyboard. Also a persisted
        // setting, so force it on for the same reason.
        state.keyboardContext.settings.isCapsLockShortcutEnabled = true

        // Light/dark switch: update KeyboardKit's color scheme the moment iOS
        // flips it, so the keys change in the same frame as the bar instead of
        // lagging a beat behind.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: KeyboardViewController, _: UITraitCollection) in
            controller.state.keyboardContext.sync(with: controller)
        }

        swipeTyper.attach(to: self)
        applyFeedbackSettings()
        loadEngines()
        installAutocompleteService()
    }

    /// Haptics (default on) and key clicks (default off) are user settings in
    /// the host app, shared via the App Group.
    private func applyFeedbackSettings() {
        let defaults = AppGroup.defaults
        let haptics = defaults.object(forKey: AppGroup.hapticsKey) == nil
            ? true
            : defaults.bool(forKey: AppGroup.hapticsKey)
        state.feedbackContext.settings.isHapticFeedbackEnabled = haptics
        state.feedbackContext.settings.isAudioFeedbackEnabled = defaults.bool(forKey: AppGroup.clicksKey)
    }

    /// The last loaded next-word set. Static so it outlives this controller:
    /// iOS often makes a new controller each time the keyboard opens (e.g. after
    /// switching apps) while the extension process stays alive, and re-parsing
    /// ~1 MB of word data every time caused the open lag.
    private static var cachedEngine: (language: Language, engine: NextWordEngine, swipe: SwipeDecoder)?

    /// Load the next-word set for the user's typing language (reloads only when
    /// it changes). Parsing runs off the main thread so the keys respond right
    /// away; until it's ready the bar shows autocorrect + the typed word only.
    /// Translation doesn't depend on bundled data — it comes from Apple's
    /// on-device model.
    private func loadEngines() {
        let language = kbState.nativeLanguage
        guard loadedNextWordLanguage != language else { return }
        loadedNextWordLanguage = language
        if let cached = Self.cachedEngine, cached.language == language {
            nextWordEngine = cached.engine
            swipeTyper.decoder = cached.swipe
            return
        }
        nextWordEngine = NextWordEngine()
        swipeTyper.decoder = nil
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let engine = NextWordEngine.forLanguage(language) ?? NextWordEngine.english()
            else { return }
            // Swipe typing uses the same word list as predictions.
            let swipe = SwipeDecoder(words: engine.vocabulary)
            await MainActor.run {
                Self.cachedEngine = (language, engine, swipe)
                guard let self, self.loadedNextWordLanguage == language else { return }
                self.nextWordEngine = engine
                self.swipeTyper.decoder = swipe
                self.installAutocompleteService()
            }
        }
    }

    /// Install our autocomplete service. KeyboardKit calls it on
    /// every text change and applies autocorrect suggestions on space.
    private func installAutocompleteService() {
        services.autocompleteService = SuggestionService(
            locale: Locale(identifier: kbState.nativeLanguage.isoCode),
            nextWord: nextWordEngine,
            language: { [weak self] in self?.kbState.nativeLanguage ?? .english },
            showsTranslations: { [weak self] in self?.kbState.hasPremium ?? false }
        )
        // KeyboardKit's standard handler + "hold shift and type" capitals.
        // Created after the service so it picks up the current one.
        services.actionHandler = ShiftHoldActionHandler(controller: self)
    }

    /// Reload engines + locale for the current language pair.
    func reloadForLanguageChange() {
        state.keyboardContext.locale = Locale(identifier: kbState.nativeLanguage.isoCode)
        loadEngines()
        installAutocompleteService()
    }

    /// The language pair the user selected in the app (stored in the App Group).
    private func storedLanguages() -> (native: Language, target: Language) {
        let defaults = AppGroup.defaults
        let native = Language.native(from: defaults.string(forKey: AppGroup.nativeKey))
        var target = Language(rawValue: defaults.string(forKey: AppGroup.targetKey) ?? "") ?? .spanish
        if target == native { target = (native == .english) ? .spanish : .english }
        return (native, target)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The user picks the language pair in the app; re-read it each time the
        // keyboard appears and reload if it changed (the extension may stay in
        // memory across appearances).
        let langs = storedLanguages()
        if langs.native != kbState.nativeLanguage || langs.target != kbState.targetLanguage {
            kbState.nativeLanguage = langs.native
            kbState.targetLanguage = langs.target
            reloadForLanguageChange()
        }
        kbState.hasPremium = AppGroup.defaults.bool(forKey: AppGroup.premiumKey)
        AppleTranslator.shared.refreshPackStatus()
        applyFeedbackSettings()
    }

    override func viewWillSetupKeyboardView() {
        setupKeyboardView { controller in
            ProtoTypeKeyboardView(
                state: self.kbState,
                services: controller.services,
                swipeTyper: self.swipeTyper,
                autocompleteContext: controller.state.autocompleteContext,
                keyboardContext: controller.state.keyboardContext,
                textBeforeCursor: { [weak self] in
                    self?.textDocumentProxy.documentContextBeforeInput ?? ""
                }
            )
        }
    }

    // MARK: - Dictation capitals

    /// Text before the cursor just before a change the keyboard didn't make
    /// (dictation, paste, cursor move).
    private var contextBeforeChange = ""

    override func textWillChange(_ textInput: UITextInput?) {
        super.textWillChange(textInput)
        contextBeforeChange = textDocumentProxy.documentContextBeforeInput ?? ""
    }

    /// iOS dictation lowercases the first word of a sentence when a custom
    /// keyboard is active (an iOS bug in every custom keyboard). Put the capital
    /// back, unless the field doesn't want auto-capitals (URLs, emails).
    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        let proxy = textDocumentProxy
        let after = proxy.documentContextBeforeInput ?? ""
        defer { contextBeforeChange = proxy.documentContextBeforeInput ?? "" }
        guard proxy.autocapitalizationType != UITextAutocapitalizationType.none,
              let fix = DictationCaps.fix(before: contextBeforeChange, after: after)
        else { return }
        for _ in 0..<fix.deleteCount { proxy.deleteBackward() }
        proxy.insertText(fix.insert)
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        AppleTranslator.shared.evict()
    }

    // MARK: - UIInputViewAudioFeedback

    func playInputClick() { UIDevice.current.playInputClick() }
    var enableInputClicksWhenVisible: Bool { AppGroup.defaults.bool(forKey: AppGroup.clicksKey) }
}

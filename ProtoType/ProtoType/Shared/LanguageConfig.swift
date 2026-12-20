import Foundation

enum Language: String, CaseIterable, Identifiable, Codable {
    case arabic, mandarin, spanish, english,
         hindi, portuguese, russian, japanese,
         french, german

    var id: String { rawValue }

    var isoCode: String {
        switch self {
        case .arabic: return "ar"
        case .mandarin: return "zh"
        case .spanish: return "es"
        case .english: return "en"
        case .hindi: return "hi"
        case .portuguese: return "pt"
        case .russian: return "ru"
        case .japanese: return "ja"
        case .french: return "fr"
        case .german: return "de"
        }
    }

    // Apple Translation framework uses more specific BCP-47 tags for some languages
    var appleTranslationLocale: String {
        switch self {
        case .mandarin: return "zh-Hans"   // Apple ships Simplified; use zh-Hant for Traditional
        case .portuguese: return "pt-BR"   // Apple ships Brazilian Portuguese
        case .english: return "en-US"
        default: return isoCode
        }
    }

    var isRTL: Bool {
        self == .arabic
    }

    /// Languages you can type in ("I speak"). The free KeyboardKit layout is
    /// QWERTY only, so non-Latin scripts stay translation targets for now.
    var isTypingLanguage: Bool {
        [.english, .spanish, .french, .german, .portuguese].contains(self)
    }

    /// The stored native language, falling back to English if it isn't a typing language.
    static func native(from raw: String?) -> Language {
        let lang = Language(rawValue: raw ?? "") ?? .english
        return lang.isTypingLanguage ? lang : .english
    }

    var displayName: String {
        switch self {
        case .arabic: return "Arabic"
        case .mandarin: return "Mandarin"
        case .spanish: return "Spanish"
        case .english: return "English"
        case .hindi: return "Hindi"
        case .portuguese: return "Portuguese"
        case .russian: return "Russian"
        case .japanese: return "Japanese"
        case .french: return "French"
        case .german: return "German"
        }
    }

    var nativeName: String {
        switch self {
        case .arabic: return "العربية"
        case .mandarin: return "中文"
        case .spanish: return "Español"
        case .english: return "English"
        case .hindi: return "हिन्दी"
        case .portuguese: return "Português"
        case .russian: return "Русский"
        case .japanese: return "日本語"
        case .french: return "Français"
        case .german: return "Deutsch"
        }
    }

    var flag: String {
        switch self {
        case .arabic: return "🇸🇦"
        case .mandarin: return "🇨🇳"
        case .spanish: return "🇪🇸"
        case .english: return "🇬🇧"
        case .hindi: return "🇮🇳"
        case .portuguese: return "🇵🇹"
        case .russian: return "🇷🇺"
        case .japanese: return "🇯🇵"
        case .french: return "🇫🇷"
        case .german: return "🇩🇪"
        }
    }

    func jsonFileName(to target: Language) -> String {
        "translations_\(isoCode)_\(target.isoCode)"
    }
}

enum AppGroup {
    static let id = "group.harrykhizer.ProtoType"
    static let nativeKey = "nativeLanguage"
    static let targetKey = "targetLanguage"
    static let hapticsKey = "hapticFeedback"
    static let clicksKey = "keyboardClicks"
    static let onboardingDismissedKey = "onboardingDismissed"
    static let premiumKey = "hasPremium"
    /// Translation pairs ("en->es") the app has seen installed. The keyboard
    /// trusts this because Apple's availability check inside the extension can
    /// report "not downloaded" for a pack that's actually on the device.
    static let installedPacksKey = "installedTranslationPacks"

    static func packKey(from: Language, to: Language) -> String {
        "\(from.appleTranslationLocale)->\(to.appleTranslationLocale)"
    }

    static func markPackInstalled(_ key: String) {
        var keys = defaults.stringArray(forKey: installedPacksKey) ?? []
        guard !keys.contains(key) else { return }
        keys.append(key)
        defaults.set(keys, forKey: installedPacksKey)
    }

    static func isPackInstalled(_ key: String) -> Bool {
        defaults.stringArray(forKey: installedPacksKey)?.contains(key) ?? false
    }

    static var defaults: UserDefaults {
        UserDefaults(suiteName: id) ?? .standard
    }
}

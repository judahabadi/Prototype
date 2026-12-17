import Foundation

/// Words the keyboard never *suggests* (completions and next-word predictions).
/// The user can still type them, and autocorrect leaves them alone — we just
/// never put them in the bar unprompted, like Apple's keyboard.
///
/// Needed because the bundled n-grams come from movie subtitles: without this,
/// typing "fu" suggested "fucking" first. One list covers every typing
/// language (en/es/fr/de/pt); words are compared lowercased.
enum ProfanityFilter {

    /// Blocked anywhere inside a word ("fuck" also blocks "motherfucker").
    /// Only stems that don't occur inside clean words in our languages.
    static let stems: [String] = [
        // English
        "fuck", "shit", "bitch", "cunt", "whore", "slut", "nigg", "fagg",
        "asshole", "dickhead", "bullshit",
        // German
        "scheiß", "scheiss", "arschloch", "wichser", "fotze", "hurensohn",
        // Spanish
        "mierda", "pendej", "gilipoll", "cabrón", "cabron", "chingad",
        // French
        "connard", "connass", "salope", "enculé", "encule", "putain",
        // Portuguese
        "caralh", "buceta", "arromb",
    ]

    /// Blocked only as the whole word, because they appear inside clean words
    /// ("ass" in "class", "puta" in "computadora").
    static let words: Set<String> = [
        // English
        "ass", "asses", "dick", "dicks", "cock", "cocks", "pussy", "damn",
        "goddamn", "dammit", "bastard", "bastards", "crap", "piss", "pissed",
        "tits", "twat", "wanker", "bollocks", "prick", "hoe", "hoes",
        "retard", "retarded", "fag", "fags",
        // German
        "arsch", "hure", "huren", "schlampe", "kacke",
        "fick", "ficken", "fickt", "gefickt",   // not a stem: "trafficking", "fickle"
        // Spanish
        "puta", "putas", "puto", "putos", "joder", "coño", "verga", "polla",
        "chingar", "chinga", "culo",
        // French
        "merde", "merdes", "pute", "putes", "chier", "nique", "niquer", "couilles",
        // Portuguese
        "merda", "porra", "foda", "foder", "fodido", "cacete", "viado",
    ]

    static func isBlocked(_ word: String) -> Bool {
        let w = word.lowercased()
        return words.contains(w) || stems.contains { w.contains($0) }
    }
}

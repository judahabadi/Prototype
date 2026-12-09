import XCTest
import UIKit
import Translation
@testable import ProtoType

/// Measurement only (no pass/fail gates): scores autocorrect, predictions,
/// translation availability and engine memory, and attaches a text report that
/// CI exports with the bar snapshots.
final class KeyboardQualityReportTests: XCTestCase {

    private var lines: [String] = []
    private func log(_ s: String) { lines.append(s); print("[quality] " + s) }

    private func resource(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("PrototypeKeyboard/Resources/\(name)")
    }

    private func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    // typo -> expected fix, per language the spell checker can handle.
    private let typoSets: [Language: [(String, String)]] = [
        .english: [("teh", "the"), ("recieve", "receive"), ("wnat", "want"), ("definately", "definitely"),
                   ("becuase", "because"), ("freind", "friend"), ("tommorow", "tomorrow"), ("adress", "address"),
                   ("beleive", "believe"), ("wierd", "weird"), ("untill", "until"), ("thier", "their"),
                   ("goign", "going"), ("hellp", "help"), ("realy", "really"), ("knwo", "know"),
                   ("whta", "what"), ("abotu", "about"), ("peopel", "people"), ("sorrry", "sorry"),
                   ("thnaks", "thanks"), ("helo", "hello"), ("tonigth", "tonight"), ("seperate", "separate"),
                   ("occured", "occurred"), ("keybaord", "keyboard"), ("langauge", "language"), ("wrok", "work"),
                   ("tiem", "time"), ("yuo", "you")],
        .spanish: [("hloa", "hola"), ("gracais", "gracias"), ("porqe", "porque"), ("tambein", "también"),
                   ("mañnaa", "mañana"), ("qiero", "quiero"), ("bein", "bien"), ("cmoo", "como")],
        .french: [("bonjuor", "bonjour"), ("merci", "merci"), ("aujourdhui", "aujourd'hui"), ("comme", "comme"),
                  ("beacoup", "beaucoup"), ("maintenat", "maintenant"), ("pourqoi", "pourquoi"), ("toujuors", "toujours")],
        .german: [("danek", "danke"), ("bitet", "bitte"), ("vieleicht", "vielleicht"), ("morgne", "morgen"),
                  ("heute", "heute"), ("warum", "warum"), ("schnel", "schnell"), ("frueher", "früher")],
        .portuguese: [("obrigdo", "obrigado"), ("tambem", "também"), ("amanha", "amanhã"), ("porqeu", "porque"),
                      ("voce", "você"), ("ontme", "ontem"), ("agroa", "agora"), ("muiot", "muito")],
        .russian: [("привте", "привет"), ("спасиоб", "спасибо"), ("пожалуйсат", "пожалуйста"), ("сегодян", "сегодня"),
                   ("хорошл", "хорошо"), ("почмеу", "почему"), ("завтар", "завтра"), ("теперт", "теперь")]
    ]

    @MainActor
    func testKeyboardQualityReport() async throws {
        log("== Keyboard quality report ==")

        // 1. Autocorrect (UITextChecker + keyboard re-rank, what the keyboard ships)
        log("")
        log("-- Autocorrect (top suggestion == expected) --")
        log("UITextChecker languages: \(UITextChecker.availableLanguages.sorted().joined(separator: ", "))")
        let ac = AutocorrectEngine()
        for lang in Language.allCases {
            let hasChecker = UITextChecker.availableLanguages.contains { $0.hasPrefix(lang.isoCode) }
            guard let set = typoSets[lang] else {
                log("\(lang.displayName): no typo set (script has no spell checker path); checker available=\(hasChecker)")
                continue
            }
            var hits = 0, flagged = 0
            var misses: [String] = []
            let start = Date()
            for (typo, want) in set {
                let s = ac.suggestions(word: typo, language: lang, limit: 3)
                if !s.isEmpty || typo == want { flagged += 1 }
                if s.first?.lowercased() == want.lowercased() || (typo == want && s.isEmpty) { hits += 1 }
                else { misses.append("\(typo)->\(s.first ?? "nil")") }
            }
            let ms = Date().timeIntervalSince(start) / Double(set.count) * 1000
            log("\(lang.displayName): \(hits)/\(set.count) correct, avg \(String(format: "%.1f", ms))ms/word, checker=\(hasChecker). Misses: \(misses.joined(separator: ", "))")
        }

        // 2. Predictions (only English is loaded by the keyboard)
        log("")
        log("-- Next-word predictions (English engine, as loaded by keyboard) --")
        let before = footprintMB()
        let ngData = try Data(contentsOf: resource("ngrams_en.json"))
        let lists = try JSONDecoder().decode([String: [String]].self, from: ngData)
        let uniText = try String(contentsOf: resource("unigrams_en.txt"), encoding: .utf8)
        var unigrams: [(String, Int)] = []
        for line in uniText.split(separator: "\n") {
            let p = line.split(separator: "\t")
            if p.count == 2, let c = Int(p[1]) { unigrams.append((String(p[0]), c)) }
        }
        let nw = NextWordEngine()
        let loadStart = Date()
        nw.load(bigramLists: lists, unigrams: unigrams)
        let loadSec = Date().timeIntervalSince(loadStart)
        let after = footprintMB()
        log("Loaded \(lists.count) bigram heads, \(unigrams.count) unigrams in \(String(format: "%.2f", loadSec))s, +\(String(format: "%.1f", after - before))MB")
        for w in ["i", "thank", "how", "see", "what", "going", "good", "let", "can", "love"] {
            log("after '\(w)': \(nw.nextWords(after: w, limit: 3).joined(separator: " | "))")
        }
        for p in ["th", "hel", "tom", "beca", "wo", "pl"] {
            log("complete '\(p)': \(nw.completions(for: p, limit: 3).joined(separator: " | "))")
        }
        var t = Date()
        for _ in 0..<500 { _ = nw.completions(for: "zy", limit: 3) }
        log("worst-case completion scan: \(String(format: "%.2f", Date().timeIntervalSince(t) / 500 * 1000))ms")
        t = Date()
        for _ in 0..<500 { _ = nw.nextWords(after: "the", limit: 3) }
        log("next-word lookup: \(String(format: "%.3f", Date().timeIntervalSince(t) / 500 * 1000))ms")

        // Other typing languages (same loading path as NextWordEngine.forLanguage)
        log("")
        log("-- Predictions in other typing languages --")
        let probes: [Language: (heads: [String], partials: [String])] = [
            .spanish: (["yo", "muy", "buenos", "me"], ["gra", "buen", "tra"]),
            .french: (["je", "merci", "bonne", "il"], ["merc", "tra", "bonj"]),
            .german: (["ich", "guten", "danke", "wie"], ["sch", "dan", "mor"]),
            .portuguese: (["eu", "muito", "bom", "obrigado"], ["obr", "tra", "amanh"])
        ]
        for lang in Language.allCases where lang.isTypingLanguage && lang != .english {
            guard let d = try? Data(contentsOf: resource("ngrams_\(lang.isoCode).json")),
                  let l = try? JSONDecoder().decode([String: [String]].self, from: d),
                  let probe = probes[lang] else { continue }
            let e = NextWordEngine()
            e.load(bigramLists: l, unigrams: NextWordEngine.estimatedUnigrams(from: l))
            let next = probe.heads.map { "\($0) -> \(e.nextWords(after: $0, limit: 3).joined(separator: "/"))" }
            let comp = probe.partials.map { "\($0)… -> \(e.completions(for: $0, limit: 3).joined(separator: "/"))" }
            log("\(lang.displayName): \(next.joined(separator: "; "))")
            log("  completions: \(comp.joined(separator: "; "))")
        }

        // 3. Translation availability (simulator can't run Apple Translation)
        log("")
        log("-- Apple Translation availability (simulator; real translation needs a device) --")
        let avail = LanguageAvailability()
        for lang in Language.allCases where lang != .english {
            let s1 = await avail.status(from: Locale.Language(identifier: Language.english.appleTranslationLocale),
                                        to: Locale.Language(identifier: lang.appleTranslationLocale))
            log("en -> \(lang.isoCode): \(s1)")
        }

        log("")
        log("Process footprint at end (test host, simulator): \(String(format: "%.1f", footprintMB()))MB")

        let att = XCTAttachment(string: lines.joined(separator: "\n"))
        att.name = "keyboard_quality_report.txt"
        att.lifetime = .keepAlways
        add(att)
    }
}

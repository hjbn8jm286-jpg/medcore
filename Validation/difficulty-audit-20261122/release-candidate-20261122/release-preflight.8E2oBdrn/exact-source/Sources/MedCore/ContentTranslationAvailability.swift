import Foundation
@preconcurrency import Translation

/// Read-only model metadata. Does not construct translation sessions, request
/// preparation/downloads, or infer that a merely supported pair is installed.
@MainActor enum ContentTranslationAvailability {
    static func installedTargets(preferred: String) async -> [String] {
        guard !Task.isCancelled else { return [] }
        let codes = StudyLanguage.choices.map(\.0)
        var installed: Set<String> = ["zh-Hant"] // Local Foundation script conversion.
        if #available(macOS 26.0, *) {
            let availability = LanguageAvailability()
            for code in codes where code != "zh-Hans" && code != "zh-Hant" && !StudyLanguage.reviewedOnly.contains(code) {
                guard !Task.isCancelled else { return [] }
                let status = await availability.status(from: StudyLanguage.source, to: Locale.Language(identifier: code))
                guard !Task.isCancelled else { return [] }
                if status == .installed { installed.insert(code) }
            }
        }
        return orderedTargets(preferred: preferred, installed: installed, codes: codes)
    }

    /// A fresh metadata snapshot replaces the previous one: removed/unsupported
    /// models leave the sequence; newly installed models enter on the next poll.
    static func orderedTargets(preferred: String, installed: Set<String>, codes: [String] = StudyLanguage.choices.map(\.0)) -> [String] {
        var seen = Set<String>()
        let eligible = codes.filter { code in
            code != "zh-Hans" && !StudyLanguage.reviewedOnly.contains(code) && (code == "zh-Hant" || installed.contains(code)) && seen.insert(code).inserted
        }
        guard eligible.contains(preferred) else { return eligible }
        return [preferred] + eligible.filter { $0 != preferred }
    }
}

/// Pure ordering tests only. No native model query or translation work.
@MainActor func checkContentTranslationAvailability() throws {
    func require(_ condition: Bool) throws {
        guard condition else { throw OriginalTextError.invalid("Content translation availability ordering regression") }
    }
    let initial = ContentTranslationAvailability.orderedTargets(preferred: "fr", installed: ["en", "fr"])
    try require(initial == ["fr", "zh-Hant", "en"])
    let added = ContentTranslationAvailability.orderedTargets(preferred: "ar", installed: ["en", "fr", "ar", "de"])
    try require(added == ["ar", "zh-Hant", "en", "fr", "de"])
    let removed = ContentTranslationAvailability.orderedTargets(preferred: "fr", installed: ["en"])
    try require(removed == ["zh-Hant", "en"] && !removed.contains("fr"))
    try require(ContentTranslationAvailability.orderedTargets(preferred: "ar", installed: []) == ["zh-Hant"])
    try require(ContentTranslationAvailability.orderedTargets(preferred: "zh-Hans", installed: ["zh-Hans", "en", "unsupported"]) == ["zh-Hant", "en"])
    try require(ContentTranslationAvailability.orderedTargets(preferred: "de", installed: ["de"], codes: ["zh-Hans", "zh-Hant", "de", "de"]) == ["de", "zh-Hant"])
    try require(ContentTranslationAvailability.orderedTargets(preferred: "zh-Hant", installed: Set(StudyLanguage.choices.map(\.0))).count == 10)
    try require(ContentTranslationAvailability.orderedTargets(preferred: "it", installed: ["it", "id", "en"]) == ["zh-Hant", "en"])
    print("Content availability: current-first ordering, added/removed/missing models, source exclusion and deduplication pass; pure metadata fixtures only")
}

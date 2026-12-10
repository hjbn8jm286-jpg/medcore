import SwiftUI
import MedCoreCore

/// A section of a printed edition can span several independently installed packages.
struct EditionPracticePages {
    typealias Source = QuestionBrowseScope
    var sources = [Source]()
    var index = 0
    var after: Int64 = 0
    var seen = Set<String>()
    var hasMore: Bool { index < sources.count }

    static func prepare(store: Store, edition: ApprovedTextbook, chapter: String, section: String,
                        packs: [InstalledResource]) async throws -> Self {
        var pages = Self()
        for pack in packs where pack.fileAvailable && pack.questionCount > 0 && editionMatches(pack, edition) {
            try Task.checkCancellation()
            if chapter.isEmpty {
                pages.sources.append(Source(book: pack.displayTitle, chapter: "", topics: ""))
                continue
            }
            let chapters = try await store.chapters(textbook: pack.displayTitle).filter { raw in
                edition.chapter(matching: raw)?.title == chapter
            }
            if chapters.isEmpty { continue }
            let topics = section.isEmpty ? [] : try await store.topics(textbook: pack.displayTitle)
            for raw in chapters {
                let legacyIDs = Set(section.split(separator: ",").map(String.init))
                let ids = topics.filter { point in
                    guard point.chapter == raw else { return false }
                    return ChapterDirectory.sectionTitle(topic: point.name, chapter: chapter, subject: pack.subjectTitle, edition: pack.textbookID, catalogEdition: edition.editionID) == section ||
                        point.name == section || point.name == ChapterDirectory.bare(section) || legacyIDs.contains(point.id)
                }.map(\.id)
                if !section.isEmpty && ids.isEmpty { continue }
                pages.sources.append(Source(book: pack.displayTitle, chapter: raw, topics: ids.joined(separator: ",")))
            }
        }
        if let source = try await TCMTextbookLinks.source(store:store,edition:edition.editionID,chapter:chapter,section:section) { pages.sources.append(source) }
        return pages
    }

    mutating func next(store: Store, excluded: Set<String>, hideArchived: Bool, kind: String = "", difficulty: Int = 0) async throws -> [Question] {
        var result = [Question]()
        while hasMore && result.count < 50 {
            try Task.checkCancellation()
            let source = sources[index]
            let batch = try await store.browse(textbook: source.book, after: after, chapter: source.chapter,
                                                difficulty: difficulty, topicID: source.topics, excludedKinds: excluded, hideArchived: hideArchived, kind: kind)
            for q in batch {
                after = q.localID
                if seen.insert(ExchangeQuestion(question: q).contentHash).inserted { result.append(q) }
                if result.count == 50 { break }
            }
            if batch.count < 50 && (batch.isEmpty || after == batch.last?.localID) { index += 1; after = 0 }
        }
        return result
    }
}

func editionMatches(_ resource: InstalledResource, _ edition: ApprovedTextbook) -> Bool {
    guard resource.subjectTitle == edition.subject else { return false }
    if let id = resource.catalogEditionID { return id == edition.editionID }
    if resource.textbookID == ChapterDirectory.anatomyEdition { return edition.isbn == "9787524700302" }
    return resource.textbookID.uuidString.caseInsensitiveCompare(edition.editionID) == .orderedSame
}

struct DirectoryRow: View {
    var title: String
    var back = false
    var expanded: Bool? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                if back { Image(systemName: "chevron.backward") }
                CatalogLabel(title)
                Spacer(minLength: 2)
                if !back { Image(systemName: expanded == true ? "chevron.down" : "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true) }
            }.padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(HoverButtonStyle()).textSelection(.disabled)
    }
}

/// The native macOS disclosure label normally only reacts on the chevron.
struct FullRowDisclosure: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.forward").font(.caption)
                    configuration.label
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(HoverButtonStyle()).textSelection(.disabled)
            if configuration.isExpanded { configuration.content.padding(.leading, 12) }
        }
    }
}


@MainActor enum StudyEditionPreference {
    private static func key(_ subject: String) -> String {
        let defaults = UserDefaults.standard
        let account = defaults.string(forKey: "account.apple.userID") ?? ""
        let origin = defaults.string(forKey: "account.apple.origin") ?? ""
        return "study.edition." + (PrivateSyncRuntime.scope(userID: account, endpoint: origin) ?? "local") + "." + subject
    }
    @MainActor static func saved(_ subject: String) -> String? {
        UserDefaults.standard.string(forKey: key(subject))
    }
    @MainActor static func remember(_ edition: ApprovedTextbook) {
        UserDefaults.standard.set(edition.editionID, forKey: key(edition.subject))
    }
}

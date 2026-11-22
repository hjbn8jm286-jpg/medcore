import SwiftUI
import MedCoreCore

// Namespaced stable identities keep a textbook and its editions independent.
enum ResourceFavorites {
    static let preference = "resourceLibrary.favorites.v1"
    static func preferenceKey(in defaults: UserDefaults = .standard) -> String {
        guard let user = defaults.string(forKey: "account.apple.userID"), !user.isEmpty else {
            // Existing unowned favorites stay in the local, signed-out collection.
            return preference
        }
        let origin = defaults.string(forKey: "account.apple.origin") ?? ""
        let identity = CryptoService.sha256(Data((origin + "\u{0}" + user).utf8))
        return preference + "." + identity
    }
    static func decode(_ value: String) -> Set<String> {
        guard let data = value.data(using: .utf8), let values = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(values)
    }
    static func key(_ parts: String...) -> String {
        let data = (try? JSONEncoder().encode(parts)) ?? Data()
        return data.base64EncodedString()
    }
}

struct ResourceFavoriteButton: View {
    let identity: String
    @AppStorage(ResourceFavorites.preferenceKey()) private var saved = "[]"
    private var isFavorite: Bool { ResourceFavorites.decode(saved).contains(identity) }
    var body: some View {
        Button {
            var values = ResourceFavorites.decode(saved)
            if !values.insert(identity).inserted { values.remove(identity) }
            if let data = try? JSONEncoder().encode(values.sorted()), let text = String(data: data, encoding: .utf8) { saved = text }
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .foregroundStyle(isFavorite ? Color.yellow : Color.secondary)
        }.buttonStyle(PointerButtonStyle(.borderless))
        .help(isFavorite ? "取消收藏" : "收藏")
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }
}

struct SavedResource: Identifiable {
    let id: String
    let subject: String
    let kind: String
    let edition: String?

    init?(_ key: String) {
        guard let data = Data(base64Encoded: key),
              let parts = try? JSONDecoder().decode([String].self, from: data),
              parts.count >= 2 else { return nil }
        switch (parts[0], parts.count) {
        case ("subject", 2), ("approvedEdition", 3), ("installedEdition", 3): break
        default: return nil
        }
        id = key
        kind = parts[0]
        subject = parts[1]
        edition = parts.count == 3 ? parts[2] : nil
    }

    var editionTitle: String? {
        guard let edition else { return nil }
        if kind == "approvedEdition", let book = ApprovedTextbook.books[subject]?.first(where: { $0.editionID == edition }) {
            return book.editionLabel.isEmpty ? book.authors : book.editionLabel
        }
        return edition == ChapterDirectory.anatomyEdition.uuidString ? "邵水金 · 第六版 · 中国中医药出版社" : edition
    }
}

struct FavoriteOpenRequest: Identifiable {
    let id = UUID()
    let resource: SavedResource
}

enum FavoriteTab: String, CaseIterable { case questions = "题目", textbooks = "教材", editions = "版本" }

struct SavedResourceRows: View {
    let editions: Bool
    @AppStorage(ResourceFavorites.preferenceKey()) private var saved = "[]"
    let open: (SavedResource) -> Void

    var body: some View {
        let resources = ResourceFavorites.decode(saved).compactMap(SavedResource.init).filter { ($0.edition != nil) == editions }.sorted {
            ($0.subject, $0.editionTitle ?? "", $0.id) < ($1.subject, $1.editionTitle ?? "", $1.id)
        }
        if resources.isEmpty { Text("暂无收藏").foregroundStyle(.secondary) } else {
            Section {
                ForEach(resources) { resource in
                    HStack {
                        Button {
                            open(resource)
                        } label: {
                            VStack(alignment: .leading) {
                                CatalogLabel(resource.subject)
                                if let edition = resource.editionTitle {
                                    CatalogLabel(edition).font(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(HoverButtonStyle())
                        ResourceFavoriteButton(identity: resource.id)
                    }
                }
            } header: { CatalogLabel(editions ? "版本" : "教材") }
        }
    }
}

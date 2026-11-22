import Foundation
@testable import MedCore

@main struct ResourceFavoriteIsolation {
    static func main() throws {
        let suite = "app.medcore.qa.favorites." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }

        func activate(_ user: String, _ server: String) {
            prefs.set(user, forKey: "account.apple.userID")
            prefs.set(server, forKey: "account.apple.origin")
        }
        func saved() -> Set<String> {
            ResourceFavorites.decode(prefs.string(forKey: ResourceFavorites.preferenceKey(in: prefs)) ?? "[]")
        }
        func save(_ ids: [String]) throws {
            let encoded = try JSONEncoder().encode(ids)
            prefs.set(String(decoding: encoded, as: UTF8.self), forKey: ResourceFavorites.preferenceKey(in: prefs))
        }

        let legacy = ResourceFavorites.key("subject", "legacy")
        let book = ResourceFavorites.key("subject", "QA")
        let edition = ResourceFavorites.key("approvedEdition", "QA", "edition-1")
        try save([legacy])
        activate("A", "https://a.example")
        precondition(saved().isEmpty)
        try save([book, edition])
        activate("B", "https://a.example")
        precondition(saved().isEmpty)
        try save([edition])
        try save([])
        activate("A", "https://b.example")
        precondition(saved().isEmpty)
        activate("A", "https://a.example")
        precondition(saved() == [book, edition])
        activate("", "")
        precondition(saved() == [legacy])
        print("PASS original local favorites preserved; A/B account and server boundaries; removing B favorites leaves both A entries intact.")
    }
}

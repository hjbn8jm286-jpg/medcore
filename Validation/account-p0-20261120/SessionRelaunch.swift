import Foundation
import MedCoreCore

@main struct SessionRelaunch {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 3, let run = UUID(uuidString: args[2]) else { throw StoreError.invalidInput }
        let suite = "app.medcore.qa.relaunch." + run.uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let keys = KeychainStore(service: suite)
        struct Session: Decodable { let userID, accessToken: String }
        switch args[1] {
        case "save":
            let session = try JSONDecoder().decode(Session.self, from: FileHandle.standardInput.readDataToEndOfFile())
            try await keys.write(Data(session.accessToken.utf8), name: "sync-token:" + session.userID)
            defaults.set(session.userID, forKey: "account.apple.userID")
            defaults.set("email", forKey: "account.method")
            guard defaults.synchronize() else { throw StoreError.invalidInput }
        case "restore":
            guard defaults.string(forKey: "account.method") == "email",
                  let id = defaults.string(forKey: "account.apple.userID"),
                  let token = try await keys.read("sync-token:" + id) else { throw StoreError.invalidInput }
            // Private pipe back to the fixture service. Never write the session to a test log.
            FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: ["userID": id, "accessToken": String(decoding: token, as: UTF8.self)]))
        case "offline":
            guard let id = defaults.string(forKey: "account.apple.userID"),
                  let token = try await keys.read("sync-token:" + id) else { throw StoreError.invalidInput }
            let outbox = PendingLogout(service: suite + ".logout")
            try await outbox.enqueue(endpoint: URL(string: "https://isolated.example")!, token: token)
            try await keys.remove("sync-token:" + id)
            defaults.removePersistentDomain(forName: suite)
            await outbox.retry { _ in throw URLError(.notConnectedToInternet) }
        case "online":
            guard defaults.string(forKey: "account.apple.userID") == nil else { throw StoreError.invalidInput }
            let outbox = PendingLogout(service: suite + ".logout")
            await outbox.retry { request in
                guard request.url?.absoluteString == "https://isolated.example/v1/auth/logout", request.httpMethod == "POST",
                      let auth = request.value(forHTTPHeaderField: "Authorization") else { throw StoreError.invalidInput }
                FileHandle.standardOutput.write(Data((auth + "\n").utf8))
                guard readLine() == "204" else { throw StoreError.invalidInput }
            }
        case "cleanup":
            if let id = defaults.string(forKey: "account.apple.userID") { try await keys.remove("sync-token:" + id) }
            defaults.removePersistentDomain(forName: suite)
        default: throw StoreError.invalidInput
        }
    }
}

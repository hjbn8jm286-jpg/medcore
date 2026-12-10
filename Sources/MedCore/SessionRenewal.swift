import Foundation
import MedCoreCore

struct AccountSessionResponse: Decodable {
    let userID, accessToken: String
    let renewalProof: String?

    func save(in keys: KeychainStore) async throws {
        // An old server may omit the proof. Match the token before using any saved proof.
        if let renewalProof {
            let data = try JSONEncoder().encode(RenewalCredential(tokenHash: CryptoService.sha256(Data(accessToken.utf8)), proof: renewalProof))
            try await keys.write(data, name: "session-renewal:" + userID)
        }
        try await keys.write(Data(accessToken.utf8), name: "sync-token:" + userID)
    }
}

private struct RenewalCredential: Codable {
    let tokenHash, proof: String
}

enum SessionRenewal {
    static func renew(userID: String, endpoint: URL, token: Data, keys: KeychainStore) async throws {
        guard HTTPSyncTransport.accepts(endpoint: endpoint),
              let raw = try await keys.read("session-renewal:" + userID) else { return }
        let credential = try JSONDecoder().decode(RenewalCredential.self, from: raw)
        guard credential.tokenHash == CryptoService.sha256(token) else { return }
        var request = URLRequest(url: endpoint.appendingPathComponent("v1/auth/session/renew"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + String(decoding: token, as: UTF8.self), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["renewalProof": credential.proof])
        struct Receipt: Decodable { let userID: String }
        let receipt = try await NetworkClient().decode(Receipt.self, request: request, maximumBytes: 2048)
        guard receipt.userID == userID else { throw SyncFailure.invalidAccount }
    }
}

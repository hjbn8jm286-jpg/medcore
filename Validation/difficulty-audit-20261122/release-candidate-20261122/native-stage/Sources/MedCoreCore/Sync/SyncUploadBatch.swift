import Foundation

struct SyncPushBody: Encodable {
    let userID: String
    let deviceID: String
    let records: [SyncRecord]
    var syncProtocol: Int? = nil
    enum CodingKeys: String, CodingKey { case userID, deviceID, records, syncProtocol }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(userID, forKey: .userID)
        try c.encode(deviceID, forKey: .deviceID)
        try c.encode(records, forKey: .records)
        try c.encodeIfPresent(syncProtocol, forKey: .syncProtocol)
    }
}

/// Measures the actual JSON envelope, including Base64 expansion and escaped identifiers.
public enum SyncUploadBatch {
    public static func prefix(userID: String, deviceID: String, records: [SyncRecord], maximumBytes: Int = 4_000_000) throws -> [SyncRecord] {
        let encoder = JSONEncoder()
        var batch: [SyncRecord] = []
        // The empty envelope already includes both brackets. Each additional
        // record contributes its encoded bytes and, after the first, one comma.
        var bytes = try encoder.encode(SyncPushBody(userID: userID, deviceID: deviceID, records: [])).count
        for record in records.prefix(5) {
            guard record.userID == userID else { throw SyncFailure.invalidAccount }
            bytes += try encoder.encode(record).count + (batch.isEmpty ? 0 : 1)
            if bytes > maximumBytes {
                guard !batch.isEmpty else { throw SyncFailure.invalidRecord }
                break
            }
            batch.append(record)
        }
        return batch
    }
}

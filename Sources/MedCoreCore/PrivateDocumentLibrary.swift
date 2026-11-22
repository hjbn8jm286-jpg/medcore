import Foundation
import CryptoKit

public struct PrivateDocumentEntry: Codable, Identifiable, Sendable {
    public var id, name, kind: String
    public var digest: String?
    public var value, version: Int
    public var operation: String?
    public init(id: String = UUID().uuidString, name: String, kind: String, digest: String? = nil, value: Int = 1, version: Int = 0) {
        self.id = id; self.name = name; self.kind = kind; self.digest = digest; self.value = value; self.version = version
    }
}

private final class LibraryRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Each signed-in server/account has its own immutable document cache and durable local edits.
public actor PrivateDocumentLibrary {
    @MainActor private static var active: (url: URL, user: String, token: String, store: PrivateDocumentLibrary)?
    @MainActor public static func forAccount(endpoint: URL, user: String, token: String) throws -> PrivateDocumentLibrary {
        if let active, active.url == endpoint, active.user == user, active.token == token { return active.store }
        let base = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let store = try PrivateDocumentLibrary(endpoint:endpoint,user:user,token:token,directory:base.appendingPathComponent("MedCorePrivateDocuments"))
        active = (endpoint,user,token,store)
        return store
    }
    let root: URL
    private let endpoint: URL
    private let token: String
    private let session: URLSession
    private var syncing = false
    private var conflicts: [String:PrivateDocumentEntry] = [:]
    public func conflictedEntries() -> [PrivateDocumentEntry] { conflicts.values.sorted { $0.id < $1.id } }
    public func resolve(_ remote: PrivateDocumentEntry, keepLocal: Bool) throws {
        guard conflicts[remote.id]?.version == remote.version else { throw SyncFailure.concurrentChange }
        var all = try entries()
        guard let i = all.firstIndex(where: { $0.id == remote.id }) else { throw SyncFailure.invalidRecord }
        if keepLocal {
            all[i].version = remote.version
            all[i].operation = UUID().uuidString
        } else { all[i] = remote }
        try save(all)
        conflicts.removeValue(forKey:remote.id)
    }
    public init(endpoint: URL, user: String, token: String, directory: URL) throws {
        try self.init(endpoint:endpoint,user:user,token:token,directory:directory,session:URLSession(configuration:.ephemeral,delegate:LibraryRedirect(),delegateQueue:nil))
    }
    package init(endpoint: URL, user: String, token: String, directory: URL, session: URLSession) throws {
        guard HTTPSyncTransport.accepts(endpoint: endpoint), !user.isEmpty, !token.isEmpty else { throw SyncFailure.invalidAccount }
        self.session = session
        self.endpoint = endpoint; self.token = token
        root = directory.appendingPathComponent(CryptoService.sha256(Data((endpoint.absoluteString+"\u{0}"+user).utf8)))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories:true)
    }
    func request(_ path: String, method: String) -> URLRequest {
        let base = endpoint.appendingPathComponent("v1/private-library")
        var r = URLRequest(url: path.isEmpty ? base : base.appendingPathComponent(path))
        r.httpMethod = method; r.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        return r
    }
    private func check(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw NetworkError.status(response.statusCode) }
    }
    private func checksum(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 262144), !data.isEmpty { hash.update(data:data) }
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }
    private func file(_ digest: String) throws -> URL {
        guard digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw SyncFailure.invalidRecord }
        return root.appendingPathComponent(digest)
    }
    public func entries() throws -> [PrivateDocumentEntry] {
        let url = root.appendingPathComponent("entries.json")
        guard FileManager.default.fileExists(atPath:url.path) else { return [] }
        return try JSONDecoder().decode([PrivateDocumentEntry].self,from:Data(contentsOf:url))
    }
    private func save(_ rows: [PrivateDocumentEntry]) throws {
        try JSONEncoder().encode(rows).write(to:root.appendingPathComponent("entries.json"),options:.atomic)
    }
    public func edit(_ entry: PrivateDocumentEntry) throws {
        var rows = try entries()
        if let index = rows.firstIndex(where:{$0.id == entry.id}) {
            guard rows[index].version == entry.version, rows[index].operation == entry.operation else { throw SyncFailure.concurrentChange }
            rows.remove(at:index)
        }
        var changed = entry; changed.operation = UUID().uuidString; rows.append(changed); try save(rows)
    }
    public func add(_ url: URL, kind: String) throws {
        let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard (1...268435456).contains(size), ["pdf","image"].contains(kind) else { throw SyncFailure.invalidRecord }
        let tmp = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.copyItem(at:url,to:tmp)
        defer { try? FileManager.default.removeItem(at:tmp) }
        let hash = try checksum(tmp), dst = try file(hash)
        if !FileManager.default.fileExists(atPath:dst.path) { try FileManager.default.moveItem(at:tmp,to:dst) }
        try edit(.init(name:url.lastPathComponent,kind:kind,digest:hash))
    }
    public func localFile(_ entry: PrivateDocumentEntry) async throws -> URL {
        guard let digest = entry.digest else { throw SyncFailure.invalidRecord }
        let dest = try file(digest)
        if FileManager.default.fileExists(atPath:dest.path), try checksum(dest) == digest { return dest }
        let (tmp,response) = try await session.download(for:request("files/"+digest,method:"GET"))
        defer { try? FileManager.default.removeItem(at:tmp) }
        try check(response)
        guard try checksum(tmp) == digest else { throw SyncFailure.invalidRecord }
        if FileManager.default.fileExists(atPath:dest.path) { _ = try FileManager.default.replaceItemAt(dest,withItemAt:tmp) }
        else { try FileManager.default.moveItem(at:tmp,to:dest) }
        return dest
    }
    public func synchronize() async throws {
        guard !syncing else { throw SyncFailure.alreadyRunning }; syncing = true; defer { syncing = false }
        struct Listing: Decodable { let entries: [PrivateDocumentEntry] }
        struct Receipt: Decodable { let version: Int }
        let network = NetworkClient(session:session)
        let listing = try await network.decode(Listing.self,request:request("",method:"GET"),maximumBytes:10_000_000)
        conflicts = [:]
        var rows = try entries()
        for remote in listing.entries {
            if let index = rows.firstIndex(where:{$0.id == remote.id}) {
                if rows[index].operation == nil { rows[index] = remote }
            } else { rows.append(remote) }
        }
        try save(rows)
        for pending in rows where pending.operation != nil {
            if pending.version == 0, let hash = pending.digest {
                let src = try file(hash)
                let (_,response) = try await session.upload(for:request("files/"+hash,method:"PUT"),fromFile:src)
                try check(response)
            }
            var req = request("entries/"+pending.id,method:"PUT")
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONEncoder().encode(pending)
            let receipt: Receipt
            do { receipt = try await network.decode(Receipt.self,request:req,maximumBytes:4096) }
            catch NetworkError.status(409) {
                if let remote = listing.entries.first(where: { $0.id == pending.id }) { conflicts[pending.id] = remote }
                else { throw NetworkError.status(409) }
                continue
            }
            var updated = try entries()
            if let i = updated.firstIndex(where:{$0.id == pending.id}) {
                if updated[i].operation == pending.operation { updated[i].operation = nil }
                updated[i].version = receipt.version
                try save(updated)
            }
        }
        if !conflicts.isEmpty { throw NetworkError.status(409) }
    }
}

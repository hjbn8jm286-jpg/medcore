import Foundation
import CSQLite
import CryptoKit
import Darwin

/// Difficulty only. Never silently substitutes a grade for an unrecognized
/// release, package revision, question identity, or ordered effective payload.
struct ReviewedDifficultyOverlay: Decodable, Sendable {
    struct Pin: Decodable, Sendable {
        let namespace: String
        let version: Int
        let sha256: String
    }
    struct Row: Decodable, Sendable {
        let id: String
        let effectiveContentHash: String // Kept for independent audit reconciliation; not the runtime gate.
        let orderedContentHash: String
        let level: Int
    }
    let schemaVersion: Int
    let build: Int
    let sourceHashes: [String:String]
    let packages: [Pin]
    let rows: [Row]

    static let SHA256Pin = "af16aec496eb0ac2b8d469425caaa2465aad5adb2f2e1b0dcb2b5cd3fcaecf3e"
    static let resourceName = "ReviewedDifficultyOverlay"
    static let shipped: Index? = {
        guard ReviewedPublicCorrections.count > 0 else { return nil }
        // Existing signed releases package SwiftPM's resource bundle inside
        // Contents/Resources; swift run can place it next to the executable.
        // Don't use Bundle.module here: it traps if packaging is incomplete.
        let app = Bundle.main
        let roots = [app.resourceURL, app.bundleURL, app.executableURL?.deletingLastPathComponent()]
        for root in roots.compactMap({ $0 }) {
            let url = root.appendingPathComponent("MedCore_MedCoreCore.bundle", isDirectory: true)
                .appendingPathComponent(resourceName + ".json", isDirectory: false)
            if let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) {
                return try? Index(bytes: bytes, expectedSHA256: SHA256Pin, exactCount: 1_795)
            }
        }
        return nil
    }()

    static func sha(_ data: Data) -> String { hex(SHA256.hash(data: data)) }
    private static func hex(_ digest: SHA256.Digest) -> String {
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: digest.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }
    private static func validSHA(_ s: String) -> Bool {
        s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    static func orderedHash(_ question: Question) -> String {
        var data = Data()
        func token(_ text: String) {
            data.append(contentsOf: String(text.utf8.count).utf8)
            data.append(58)
            data.append(contentsOf: text.utf8)
        }
        func list<T>(_ values: [T]?, _ encode: (T) -> String) {
            token(String(values?.count ?? -1))
            values?.forEach { token(encode($0)) }
        }
        func optional(_ text: String?) {
            token(text == nil ? "0" : "1")
            if let text { token(text) }
        }
        token("medcore.difficulty.ordered.v1")
        token(question.kind)
        token(question.prompt)
        list(question.options) { $0 }
        token(String(question.answer))
        list(question.answerIndices) { String($0) }
        optional(question.answerText)
        optional(question.explanation)
        list(question.scoringPoints) { $0 }
        return sha(data)
    }

    struct Index: Sendable {
        let packages: [String:Pin]
        let rows: [String:[Int64:Row]]
        init(bytes: Data, expectedSHA256: String, exactCount: Int) throws {
            guard bytes.count <= 2_000_000, ReviewedDifficultyOverlay.sha(bytes) == expectedSHA256 else { throw PackageError.checksum }
            let pack = try JSONDecoder().decode(ReviewedDifficultyOverlay.self, from: bytes)
            guard pack.schemaVersion == 1, pack.build == 114, pack.rows.count == exactCount,
                  Set(pack.sourceHashes.keys) == ["progress","inventory","native","contentHashes","packages","reviewedCorrections"],
                  pack.sourceHashes.values.allSatisfy(ReviewedDifficultyOverlay.validSHA),
                  pack.sourceHashes["reviewedCorrections"] == ReviewedPublicCorrections.approvedSHA256 else { throw PackageError.invalidManifest }
            var packages = [String:Pin]()
            for p in pack.packages {
                guard UUID(uuidString: p.namespace)?.uuidString == p.namespace, p.version > 0,
                      ReviewedDifficultyOverlay.validSHA(p.sha256), packages.updateValue(p, forKey: p.namespace) == nil else {
                    throw PackageError.invalidManifest
                }
            }
            var rows = [String:[Int64:Row]]()
            for item in pack.rows {
                let parts = item.id.split(separator: ":", omittingEmptySubsequences: false)
                guard parts.count == 2, packages[String(parts[0])] != nil,
                      let id = Int64(parts[1]), id > 0, String(id) == parts[1],
                      (1...5).contains(item.level),
                      ReviewedDifficultyOverlay.validSHA(item.effectiveContentHash),
                      ReviewedDifficultyOverlay.validSHA(item.orderedContentHash),
                      rows[String(parts[0]), default: [:]].updateValue(item, forKey: id) == nil else {
                    throw PackageError.invalidManifest
                }
            }
            self.packages = packages
            self.rows = rows
        }
    }
    struct Stamp: Equatable, Sendable {
        let dev: Int64
        let inode: UInt64
        let size: Int64
        let ctimeSeconds: Int64
        let ctimeNanoseconds: Int64
        let mtimeSeconds: Int64
        let mtimeNanoseconds: Int64
        init?(_ url: URL) {
            var s = stat()
            guard url.withUnsafeFileSystemRepresentation({ path in path.map { lstat($0, &s) } ?? -1 }) == 0,
                  s.st_mode & S_IFMT == S_IFREG, s.st_size > 0 else { return nil }
            dev = Int64(s.st_dev); inode = UInt64(s.st_ino); size = Int64(s.st_size)
            ctimeSeconds = Int64(s.st_ctimespec.tv_sec); ctimeNanoseconds = Int64(s.st_ctimespec.tv_nsec)
            mtimeSeconds = Int64(s.st_mtimespec.tv_sec); mtimeNanoseconds = Int64(s.st_mtimespec.tv_nsec)
        }
        static func plainSQLite(_ url: URL) -> Stamp? {
            // Approved packages are immutable installer files. A sidecar can
            // change attached content independently of the main-file digest.
            let fm = FileManager.default
            guard !fm.fileExists(atPath: url.path + "-wal"), !fm.fileExists(atPath: url.path + "-journal") else { return nil }
            return Stamp(url)
        }
    }
    struct VerifiedPackage: Sendable {
        let url: URL
        let version: Int
        let sha256: String
        let stamp: Stamp
        let levels: [Int64:Int]
    }
    static func exactSHA(_ url: URL, stamp: Stamp, expected: String) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var total: Int64 = 0
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            total += Int64(chunk.count)
            guard total <= stamp.size else { return false }
            hasher.update(data: chunk)
        }
        return total == stamp.size && hex(hasher.finalize()) == expected && Stamp.plainSQLite(url) == stamp
    }
}

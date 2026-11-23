import Foundation

/// 章节资源目录的比对与下载安装（F1）。
///
/// 教材按章节独立发布：每章有自己的 packageID、contentVersion、签名与文件。
/// 这里做三件事：
/// 1. 比对远端目录与本机已装版本，算出每个章节要「安装 / 升级 / 已最新」；
/// 2. 下载 manifest / 签名 / 数据库三段内容，先落临时文件再交给 `installPackage`；
/// 3. 校验目录里的 packageID 与清单一致，避免目录被篡改成别的包。
public enum ChapterAction: String, Sendable, Equatable {
    case install
    case upgrade
    case current
}

public struct ChapterPlanEntry: Sendable {
    public let chapter: ChapterResource
    public let installedVersion: Int
    public let action: ChapterAction
}

public enum ChapterPlanner {
    /// 纯计算，不触网。`installed` 来自 `Store.installedResources()`。
    public static func plan(catalog: TextbookCatalog, installed: [InstalledResource]) -> [ChapterPlanEntry] {
        var versions: [UUID: Int] = [:]
        for resource in installed { versions[resource.id] = max(versions[resource.id] ?? 0, resource.version) }
        return catalog.chapters.map { chapter in
            let current = versions[chapter.packageID] ?? 0
            let action: ChapterAction
            if current == 0 {
                action = .install
            } else if let remote = chapter.version, remote > current {
                action = .upgrade
            } else {
                action = .current
            }
            return ChapterPlanEntry(chapter: chapter, installedVersion: current, action: action)
        }
    }
}

public struct ChapterInstaller {
    public typealias Fetcher = @Sendable (URL) async throws -> Data

    public enum InstallError: Error, Equatable {
        case manifestTooLarge
        case databaseTooLarge
        case packageMismatch
        case signatureMissing
    }

    /// 单个章节包上限，与包协议一致。
    public static let maximumDatabaseBytes = 4 * 1024 * 1024 * 1024
    public static let maximumManifestBytes = 64 * 1024
    public static let maximumSignatureBytes = 1024

    private let fetch: Fetcher
    public init(fetch: @escaping Fetcher) { self.fetch = fetch }

    /// 下载并安装一个章节。调用方负责在完成后刷新目录界面。
    @discardableResult
    public func install(_ chapter: ChapterResource, into store: Store, trustedPublisherKey: Data) async throws -> PackageManifest {
        let manifestBytes = try await fetch(chapter.manifestURL)
        guard manifestBytes.count <= Self.maximumManifestBytes else { throw InstallError.manifestTooLarge }
        let signature = try await fetch(chapter.signatureURL)
        guard !signature.isEmpty, signature.count <= Self.maximumSignatureBytes else { throw InstallError.signatureMissing }
        let database = try await fetch(chapter.databaseURL)
        guard database.count <= Self.maximumDatabaseBytes else { throw InstallError.databaseTooLarge }

        // 目录能指定任意清单 URL，这里必须确认清单里的包就是该章节。
        let manifest = try JSONDecoder().decode(PackageManifest.self, from: manifestBytes)
        guard manifest.packageID == chapter.packageID else { throw InstallError.packageMismatch }

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("MedCoreChapter-" + UUID().uuidString + ".sqlite")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try database.write(to: temporary, options: .atomic)
        return try await store.installPackage(database: temporary, manifest: manifestBytes,
                                              signature: signature, trustedPublisherKey: trustedPublisherKey)
    }
}

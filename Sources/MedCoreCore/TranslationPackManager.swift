import Foundation
import CryptoKit

/// 按需离线译文包描述（托管在 dl.getmedcore.com / R2），避免基础安装包膨胀至 1 GB+。
public struct TranslationPackDescriptor: Codable, Sendable, Equatable {
    public let language: String
    public let version: Int
    public let url: String
    public let sha256: String
    public let bytes: Int
    public let entryCount: Int
    public let method: String

    public init(language: String, version: Int, url: String, sha256: String,
                bytes: Int, entryCount: Int, method: String = "machine") {
        self.language = language
        self.version = version
        self.url = url
        self.sha256 = sha256
        self.bytes = bytes
        self.entryCount = entryCount
        self.method = method
    }
}

public struct TranslationPackManifest: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let generatedAt: String
    public let packs: [TranslationPackDescriptor]

    public init(schemaVersion: Int = 1, generatedAt: String, packs: [TranslationPackDescriptor]) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.packs = packs
    }
}

public struct InstalledTranslationPack: Codable, Sendable, Equatable {
    public let language: String
    public let version: Int
    public let sha256: String
    public let entryCount: Int
    public let installedAt: Date
    public let keys: [String]
}

public enum TranslationPackError: Error, Sendable, Equatable {
    case missingTrustAnchor
    case invalidSignature
    case invalidManifest
    case unsupportedLanguage(String)
    case insecureOrUntrustedURL
    case packTooLarge
    case checksumMismatch
    case corruptedPayload
}

/// 按语言按需下载、校验、安装与卸载离线译文包。
///
/// 译文包格式为标准 zlib 压缩的 JSONL（每行 `{"key":"<64位十六进制>","output":"<译文>"}`），
/// 下载后先校验整包 SHA-256，再流式解码写入 `TranslationCacheStorage` 分桶目录。
public actor TranslationPackManager {
    public static let allowedLanguages: Set<String> = [
        "zh-Hant", "en", "fr", "ar", "ru", "es", "pt", "ja", "ko", "de", "bo"
    ]
    public static let allowedHosts: Set<String> = ["dl.getmedcore.com", "getmedcore.com"]
    public static let maximumPackBytes = 150 * 1024 * 1024

    private let storage: TranslationCacheStorage
    private let metadataDir: URL
    private let network: NetworkClient

    public init(cacheRoot: URL, network: NetworkClient = NetworkClient()) {
        self.storage = TranslationCacheStorage(root: cacheRoot)
        self.metadataDir = cacheRoot.appendingPathComponent("installed-packs", isDirectory: true)
        self.network = network
    }

    public static func accepts(url: URL?) -> Bool {
        guard let url, TransportPolicy.accepts(url), let host = url.host?.lowercased() else { return false }
        if allowedHosts.contains(host) { return true }
        return TransportPolicy.allowsInsecureLoopback && TransportPolicy.isLoopback(host)
    }

    /// 验签并解析远端译文包清单。
    public static func decodeManifest(_ data: Data, signature: Data, trustedKey: Data?) throws -> TranslationPackManifest {
        guard let trustedKey, trustedKey.count == 32 else { throw TranslationPackError.missingTrustAnchor }
        let publicKey: Curve25519.Signing.PublicKey
        do { publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: trustedKey) }
        catch { throw TranslationPackError.missingTrustAnchor }
        guard publicKey.isValidSignature(signature, for: data) else { throw TranslationPackError.invalidSignature }
        guard let manifest = try? JSONDecoder().decode(TranslationPackManifest.self, from: data),
              manifest.schemaVersion == 1 else {
            throw TranslationPackError.invalidManifest
        }
        return manifest
    }

    public func installedPacks() -> [InstalledTranslationPack] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: metadataDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        let decoder = JSONDecoder()
        return files.compactMap { file in
            guard file.pathExtension == "json", let data = try? Data(contentsOf: file) else { return nil }
            return try? decoder.decode(InstalledTranslationPack.self, from: data)
        }.sorted { $0.language < $1.language }
    }

    /// 下载并安装指定语言的离线译文包。
    @discardableResult
    public func install(_ descriptor: TranslationPackDescriptor) async throws -> InstalledTranslationPack {
        guard Self.allowedLanguages.contains(descriptor.language) else {
            throw TranslationPackError.unsupportedLanguage(descriptor.language)
        }
        guard TranslationCacheStorage.allowedMethods.contains(descriptor.method) else {
            throw TranslationPackError.invalidManifest
        }
        guard descriptor.sha256.count == 64, descriptor.sha256.allSatisfy(\.isHexDigit) else {
            throw TranslationPackError.invalidManifest
        }
        guard descriptor.bytes > 0, descriptor.bytes <= Self.maximumPackBytes else {
            throw TranslationPackError.packTooLarge
        }
        guard let url = URL(string: descriptor.url), Self.accepts(url: url) else {
            throw TranslationPackError.insecureOrUntrustedURL
        }

        let compressed = try await network.data(for: URLRequest(url: url), maximumBytes: descriptor.bytes)
        guard compressed.count == descriptor.bytes,
              CryptoService.sha256(compressed) == descriptor.sha256.lowercased() else {
            throw TranslationPackError.checksumMismatch
        }

        return try installVerifiedData(compressed, descriptor: descriptor)
    }

    /// 将已校验的 zlib 压缩 JSONL 数据解包写入分桶缓存（也可直接用于离线测试）。
    @discardableResult
    public func installVerifiedData(_ compressed: Data, descriptor: TranslationPackDescriptor) throws -> InstalledTranslationPack {
        guard Self.allowedLanguages.contains(descriptor.language) else {
            throw TranslationPackError.unsupportedLanguage(descriptor.language)
        }
        guard CryptoService.sha256(compressed) == descriptor.sha256.lowercased() else {
            throw TranslationPackError.checksumMismatch
        }
        let raw: Data
        if let decoded = try? (compressed as NSData).decompressed(using: .zlib) as Data {
            raw = decoded
        } else if compressed.count > 6,
                  let decoded = try? (compressed.dropFirst(2).dropLast(4) as NSData).decompressed(using: .zlib) as Data {
            // Also tolerate standard RFC 1950 zlib wrapper (2-byte header + 4-byte Adler-32 trailer).
            raw = decoded
        } else {
            throw TranslationPackError.corruptedPayload
        }

        struct PackLine: Decodable {
            let key: String
            let output: String
        }

        let decoder = JSONDecoder()
        var installedKeys: [String] = []
        installedKeys.reserveCapacity(max(0, descriptor.entryCount))

        var start = raw.startIndex
        let newline = UInt8(ascii: "\n")
        while start < raw.endIndex {
            let end = raw[start...].firstIndex(of: newline) ?? raw.endIndex
            let slice = raw[start..<end]
            start = end < raw.endIndex ? raw.index(after: end) : raw.endIndex
            if slice.isEmpty { continue }
            guard let item = try? decoder.decode(PackLine.self, from: Data(slice)),
                  TranslationCacheLayout.isKey(item.key),
                  !item.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TranslationPackError.corruptedPayload
            }
            try storage.write(output: item.output, key: item.key, method: descriptor.method)
            installedKeys.append(item.key)
        }

        let record = InstalledTranslationPack(
            language: descriptor.language,
            version: descriptor.version,
            sha256: descriptor.sha256.lowercased(),
            entryCount: installedKeys.count,
            installedAt: Date(),
            keys: installedKeys
        )
        try FileManager.default.createDirectory(at: metadataDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let metaURL = metadataDir.appendingPathComponent(descriptor.language + ".json")
        let encoded = try JSONEncoder().encode(record)
        try encoded.write(to: metaURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metaURL.path)
        return record
    }

    /// 卸载指定语言包并释放对应缓存文件。
    public func remove(language: String) throws {
        guard Self.allowedLanguages.contains(language) else {
            throw TranslationPackError.unsupportedLanguage(language)
        }
        let metaURL = metadataDir.appendingPathComponent(language + ".json")
        let fm = FileManager.default
        if let data = try? Data(contentsOf: metaURL),
           let record = try? JSONDecoder().decode(InstalledTranslationPack.self, from: data) {
            for key in record.keys {
                if let url = storage.fileURL(key: key) { try? fm.removeItem(at: url) }
                if let legacy = storage.legacyURL(key: key) { try? fm.removeItem(at: legacy) }
            }
        }
        try? fm.removeItem(at: metaURL)
    }
}

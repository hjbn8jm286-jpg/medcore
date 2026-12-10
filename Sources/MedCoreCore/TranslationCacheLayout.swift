import Foundation

/// 翻译缓存文件的落盘布局。
///
/// 事故背景：10 万条缓存平铺在同一个目录里，APFS 单目录枚举成本随条目线性上升，
/// 任何一次巡检都要遍历 10 万个目录项。改为按 key 前两位拆成 256 个子目录后，
/// 单目录条目数降到总量的约 1/256，枚举与删除都回到常数级。
///
/// 兼容性：旧版是平铺的 `<key>.json`。读取时先查分桶路径、再回落旧路径；
/// 巡检时把旧路径的文件逐步搬进分桶目录（单次有界，避免长时间占满 I/O）。
public enum TranslationCacheLayout {
    /// 子目录数量：key 前两位十六进制即 0x00…0xff。
    public static let shardCount = 256

    /// hash key 的十六进制长度（SHA-256 = 32 字节）。
    public static let keyHexLength = 64

    /// 是否为合法的 hash key（64 位小写十六进制）。
    public static func isKey(_ value: String) -> Bool {
        guard value.utf8.count == keyHexLength else { return false }
        return value.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x66)
        }
    }

    /// key 所属子目录名。
    public static func shard(for key: String) -> String? {
        guard isKey(key) else { return nil }
        return String(key.prefix(2))
    }

    /// 分桶布局下的相对路径：`ab/ab12….json`。
    public static func relativePath(for key: String) -> String? {
        guard let shard = shard(for: key) else { return nil }
        return "\(shard)/\(key).json"
    }

    /// 旧版平铺布局的相对路径：`ab12….json`。只用于读取历史缓存与搬迁。
    public static func legacyRelativePath(for key: String) -> String? {
        guard isKey(key) else { return nil }
        return "\(key).json"
    }

    /// 全部 256 个子目录名。
    public static var allShards: [String] {
        (0..<shardCount).map { String(format: "%02x", $0) }
    }
}

import Foundation
import NaturalLanguage

/// 题目文本的句子向量（B：入库时预计算）。
///
/// 复用系统 `NLEmbedding` 中文句子模型。模型对象加载一次并缓存：
/// 每次调用都重新 `sentenceEmbedding` 会反复解析模型，代价远高于计算本身。
public enum QuestionEmbedding {
    /// 参与向量的最大字符数，与既有 `SemanticIndex` 的截断保持一致。
    public static let maximumCharacters = 512

    /// 模型是否可用（系统未安装中文句子模型时为 false）。
    public static var isAvailable: Bool { ModelBox.shared.get() != nil }

    /// 模型修订号。换模型后旧向量必须整体失效，因此随向量一起持久化。
    public static var revision: String? { ModelBox.shared.get().map { String($0.revision) } }

    /// 查询向量缓存：同一查询在翻页时会被反复用到，重算一次约 40ms，必须缓存。
    private final class QueryCache: @unchecked Sendable {
        static let shared = QueryCache()
        private let lock = NSLock()
        private var storage: [String: [Float]] = [:]
        private let capacity = 16

        func value(_ key: String) -> [Float]? {
            lock.lock(); defer { lock.unlock() }
            return storage[key]
        }

        func store(_ key: String, _ vector: [Float]) {
            lock.lock(); defer { lock.unlock() }
            if storage.count >= capacity { storage.removeAll(keepingCapacity: true) }
            storage[key] = vector
        }
    }

    /// 查询侧向量（带缓存）。
    public static func queryVector(for text: String) -> [Float]? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        if let cached = QueryCache.shared.value(key) { return cached }
        guard let vector = vector(for: key) else { return nil }
        QueryCache.shared.store(key, vector)
        return vector
    }

    /// 计算一条文本的向量；失败返回 nil。向量已做 L2 归一化，检索端只需点积。
    public static func vector(for text: String) -> [Float]? {
        guard let model = ModelBox.shared.get() else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let raw = model.vector(for: String(trimmed.prefix(maximumCharacters))) else { return nil }
        let norm = sqrt(raw.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return nil }
        return raw.map { Float($0 / norm) }
    }

    /// 测试用：强制重新探测模型（系统语言包可能后装）。
    static func resetModelCache() { ModelBox.shared.reset() }

    /// 模型缓存。`NLEmbedding` 不是 Sendable，用锁保护的盒子持有它。
    private final class ModelBox: @unchecked Sendable {
        static let shared = ModelBox()
        private let lock = NSLock()
        private var loaded = false
        private var model: NLEmbedding?

        func get() -> NLEmbedding? {
            lock.lock(); defer { lock.unlock() }
            if !loaded {
                model = NLEmbedding.sentenceEmbedding(for: .simplifiedChinese)
                loaded = true
            }
            return model
        }

        func reset() {
            lock.lock(); loaded = false; model = nil; lock.unlock()
        }
    }
}

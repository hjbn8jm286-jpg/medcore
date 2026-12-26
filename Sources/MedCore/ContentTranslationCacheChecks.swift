#if DEBUG
import Foundation

@MainActor func checkContentTranslationCache() async throws {
    enum CheckError: Error { case failed(String), noModel }
    func require(_ condition: Bool, _ name: String) throws { if !condition { throw CheckError.failed(name) } }
    let root = ContentTranslationCache.defaultRoot.deletingLastPathComponent().appendingPathComponent("medcore-cache-check-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var calls = 0
    let translator: ContentTranslationCache.Translator = { texts, target, _ in
        calls += 1
        return texts.map { target + ":" + $0 }
    }
    let cache = ContentTranslationCache(root: root, translator: translator)
    let first = try await cache.translate(texts: ["甲", "", "乙"], target: "en")
    try require(first == ["en:甲", "", "en:乙"] && calls == 2, "order blank")
    let reopened = ContentTranslationCache(root: root, translator: translator)
    _ = try await reopened.translate(texts: ["乙", "甲"], target: "en")
    try require(calls == 2, "disk reopen per-field reuse")
    _ = try await reopened.translate(texts: ["甲改"], target: "en")
    _ = try await reopened.translate(texts: ["甲"], target: "fr")
    _ = try await reopened.translate(texts: ["甲"], target: "en", source: "zh-Hant")
    try require(calls == 5, "source text/source language/target identity")
    final class ModelState { var installed = false }
    let model = ModelState()
    var retries = 0
    let retryCache = ContentTranslationCache(root: root) { texts, _,_ in
        retries += 1
        guard model.installed else { throw CheckError.noModel }
        return texts.map { "installed:" + $0 }
    }
    do { _ = try await retryCache.translate(texts: ["待装"], target: "de"); throw CheckError.failed("model expected") }
    catch CheckError.noModel { }
    model.installed = true
    let retried = try await retryCache.translate(texts: ["待装"], target: "de")
    try require(retries == 2 && retried == ["installed:待装"], "no error cache/retry installation")
    var identityCalls = 0
    let identity = ContentTranslationCache(root: root) { texts,_,_ in identityCalls += 1; return texts }
    _ = try await identity.translate(texts: ["Latin123"], target: "en")
    _ = try await identity.translate(texts: ["Latin123"], target: "en")
    try require(identityCalls == 1, "successful unchanged term cached")

    var gate: CheckedContinuation<[String], Never>?, workerCalls = 0
    let delayed = ContentTranslationCache(root: root) { _,_,_ in
        workerCalls += 1
        return await withCheckedContinuation { gate = $0 }
    }
    let a = Task { try await delayed.translate(texts: ["并发"], target: "ja") }
    while gate == nil { await Task.yield() }
    let b = Task { try await delayed.translate(texts: ["并发"], target: "ja") }
    for _ in 0..<20 { await Task.yield() }
    a.cancel()
    for _ in 0..<20 { await Task.yield() }
    gate?.resume(returning: ["shared"]); gate = nil
    do { _ = try await a.value; throw CheckError.failed("cancel waiter") } catch is CancellationError { }
    let shared = try await b.value
    try require(workerCalls == 1 && shared == ["shared"], "dedup/one cancellation retains other waiter")
    let c = Task { try await delayed.translate(texts: ["取消晚回"], target: "ja") }
    while gate == nil { await Task.yield() }
    c.cancel()
    for _ in 0..<20 { await Task.yield() }
    gate?.resume(returning: ["stale"]); gate = nil
    do { _ = try await c.value; throw CheckError.failed("cancel late") } catch is CancellationError { }
    for _ in 0..<20 { await Task.yield() }
    var afterCancel = 0
    let fresh = ContentTranslationCache(root: root) { texts,_,_ in afterCancel += 1; return texts.map { "fresh:"+$0 } }
    let final = try await fresh.translate(texts: ["取消晚回"], target: "ja")
    try require(afterCancel == 1 && final == ["fresh:取消晚回"], "cancelled late result not cached")
    var running = 0, peak = 0
    let serial = ContentTranslationCache(root: root) { texts,_,_ in
        running += 1; peak = max(peak, running)
        defer { running -= 1 }
        try await Task.sleep(for: .milliseconds(10))
        return texts.map { "serial:" + $0 }
    }
    async let serialA = serial.translate(texts: ["serialA"], target: "ko")
    async let serialB = serial.translate(texts: ["serialB"], target: "ko")
    _ = try await (serialA, serialB)
    try require(peak == 1, "bounded single worker across different keys")
    print("Content translation cache: per-field hash/languages/order/reopen, no-model retry, identity output, concurrent dedup and late cancellation pass; synthetic temp cache only")
}
#endif

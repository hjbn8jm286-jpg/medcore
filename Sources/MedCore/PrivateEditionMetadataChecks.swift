#if DEBUG
import Foundation
import MedCoreCore

func checkPrivateEditionMetadata() async throws {
    func require(_ ok: Bool, _ name: String) throws { if !ok { throw OriginalTextError.invalid("Private edition metadata: " + name) } }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-PrivateEdition-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try Store(directory: root)
    var known = ExchangeQuestion(textbook: "Synthetic arbitrary source", prompt: "Synthetic imported question", options: ["A", "B"], answer: 0, explanation: "Synthetic explanation")
    known.kind = "单选"; known.answerIndices = [0]; known.chapter = "第四章 泌尿系统"; known.knowledge = "第二节 肾"
    let oldJSON = try JSONEncoder().encode(known)
    let legacyDecoded = try JSONDecoder().decode(ExchangeQuestion.self, from: oldJSON)
    try require(legacyDecoded.catalogEditionID == nil, "legacy exchange decodes without metadata")
    let oldHash = known.contentHash
    known.catalogEditionID = "9787524700302"
    try require(known.contentHash == oldHash, "existing dedup fingerprint unchanged")
    let receipt = try await store.importQuestionsWithReceipt([known])
    guard let saved = try await store.browse(textbook: receipt.textbook).first else { throw OriginalTextError.invalid("Missing imported fixture") }
    try require(saved.catalogEditionID == known.catalogEditionID && saved.chapter == known.chapter, "actual import hydration preserves edition and chapter")
    try require(ExchangeQuestion(question: saved).catalogEditionID == known.catalogEditionID, "export adapter preserves binding")
    try require(try JSONDecoder().decode(Question.self, from: JSONEncoder().encode(saved)).catalogEditionID == known.catalogEditionID, "question Codable round trip")
    var legacyObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as! [String: Any]
    legacyObject.removeValue(forKey: "catalogEditionID")
    let oldQuestion = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject: legacyObject))
    try require(oldQuestion.catalogEditionID == nil && oldQuestion.id == saved.id, "old question decode and identity unchanged")
    try require(try await store.importQuestions([known]) == 0, "same-edition duplicate still deduplicates")
    var conflicting = known; conflicting.catalogEditionID = "9787513269025"
    var rejected = false
    do { _ = try await store.importQuestions([conflicting]) } catch { rejected = true }
    try require(rejected, "conflicting duplicate edition rejected")
    var missing = known; missing.catalogEditionID = nil
    rejected = false
    do { _ = try await store.savePracticeQuiz([missing]) } catch { rejected = true }
    try require(rejected, "practice cannot silently inherit duplicate edition")
    var legacy = known; legacy.textbook = "Synthetic legacy source"; legacy.catalogEditionID = nil
    let legacyReceipt = try await store.importQuestionsWithReceipt([legacy])
    var rebound = legacy; rebound.catalogEditionID = known.catalogEditionID
    rejected = false
    do { _ = try await store.importQuestions([rebound]) } catch { rejected = true }
    try require(rejected, "legacy unbound duplicate not silently rebound")
    try require(try await store.browse(textbook: legacyReceipt.textbook).first?.catalogEditionID == nil, "legacy database row untouched")
    let practice = try await store.savePracticeQuiz([known])
    try require(practice.count == 1 && practice[0].catalogEditionID == known.catalogEditionID && practice[0].id == saved.id, "real direct practice hydration and stable ID")
    let reopened = try Store(directory: root)
    try require(try await reopened.resolveQuestion(saved.id)?.catalogEditionID == known.catalogEditionID, "reopen/resolve retains explicit metadata")
    var invalid = known; invalid.catalogEditionID = " 9787524700302 "
    try require((try? invalid.validate()) == nil, "untrimmed metadata rejected without guessing")
    print("Private edition metadata: actual temporary import/browse/resolve/reopen/practice/export/legacy/dedup/conflict checks passed")
}
#endif

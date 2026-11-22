import Foundation
import MedCoreCore

func reviewImportChecks(includeCredentials: Bool = true) async throws {
    let profile = try PersonalAIProfile(address: "https://example.test/v1/", model: "my-model")
    let equivalent = try PersonalAIProfile(address: "https://example.test/v1/chat/completions", model: "my-model")
    try verify(profile == equivalent)
    let other = try PersonalAIProfile(address: "https://other.test/v1", model: "my-model")
    try verify(profile.credential != other.credential)
    for address in ["http://example.test", "https://user:password@example.test", "https://example.test?token=secret"] {
        try verify((try? PersonalAIProfile(address: address, model: "m")) == nil)
    }
    let request = try profile.request(key: "fixture", instruction: "Explain", input: "Sample")
    let payload = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any]
    try verify(request.url?.absoluteString == "https://example.test/v1/chat/completions" &&
        request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" &&
        payload?["model"] as? String == "my-model" && (payload?["messages"] as? [[String:String]])?.last?["content"] == "Sample")
    print("PASS: personal model endpoint, credential scope and chat request")
    let isolated = try PersonalAIProfile(address: profile.endpoint.absoluteString, model: profile.model, owner: "second-account")
    try verify(isolated.credential != profile.credential)
    let catalog = profile.catalogRequest(key: Data("fixture".utf8))
    try verify(catalog.url?.absoluteString == "https://example.test/v1/models" && catalog.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    try verify(try PersonalAIProfile.modelIDs(Data(#"{"data":[{"id":"b"},{"id":"a"},{"id":"b"}]}"#.utf8)) == ["a","b"])
    print("PASS: personal model account isolation, catalog request and model list")
    if includeCredentials {
    let suite = UUID().uuidString
    let preferences = UserDefaults(suiteName: suite)!
    defer { preferences.removePersistentDomain(forName: suite) }
    preferences.set("account-A", forKey: "account.apple.userID")
    preferences.set("https://example.test", forKey: "account.apple.origin")
    preferences.set(RubricReview.pro, forKey: RubricReview.modelPreference)
    RubricReview.prepareProfiles(defaults: preferences)
    let flashSlot = RubricReview.credentialName(.deepSeek, model: RubricReview.flash, defaults: preferences)
    let proSlot = RubricReview.credentialName(.deepSeek, model: RubricReview.pro, defaults: preferences)
    try verify(proSlot.hasSuffix(".DeepSeek") && proSlot != flashSlot)
    preferences.set(RubricReview.flash, forKey: RubricReview.modelPreference)
    RubricReview.prepareProfiles(defaults: preferences)
    try verify(RubricReview.credentialName(.deepSeek, model: RubricReview.pro, defaults: preferences) == proSlot)
    let isolatedKeys = KeychainStore(service: "app.medcore.checks." + suite, cacheForSession: true)
    do {
        try await isolatedKeys.write(Data([1]), name: proSlot)
        preferences.set("account-B", forKey: "account.apple.userID")
        let secondSlot = RubricReview.credentialName(.deepSeek, model: RubricReview.pro, defaults: preferences)
        try verify(try await isolatedKeys.read(secondSlot) == nil)
        try await isolatedKeys.write(Data([8]), name: secondSlot)
        preferences.set("account-A", forKey: "account.apple.userID")
        try verify(RubricReview.credentialName(.deepSeek, model: RubricReview.pro, defaults: preferences) == proSlot)
        try verify(try await isolatedKeys.read(proSlot) == Data([1]))
        try await isolatedKeys.remove(secondSlot)
        print("PASS: two account identities and independent Keychain values")
        try await isolatedKeys.write(Data([2]), name: flashSlot)
        try verify(try await isolatedKeys.read(proSlot) == Data([1]))
        try verify(try await isolatedKeys.read(flashSlot) == Data([2]))
        try await isolatedKeys.write(Data([3]), name: flashSlot)
        try verify(try await isolatedKeys.read(flashSlot) == Data([3]))
        await isolatedKeys.clearSession()
        try verify(try await isolatedKeys.read(flashSlot) == Data([3]))
        try await isolatedKeys.remove(flashSlot)
        try verify(try await isolatedKeys.read(flashSlot) == nil)
        try verify(try await isolatedKeys.contains(proSlot))
        try await isolatedKeys.remove(proSlot)
    } catch {
        try? await isolatedKeys.remove(flashSlot)
        try? await isolatedKeys.remove(proSlot)
        throw error
    }
    }
    let cases: [(String,String,String,RubricVerdict.Status)] = [
        ("关节囊松弛","关节囊薄而松弛","关节囊薄而松弛",.hit),
        ("关节囊松弛","关节囊并不松弛","松弛",.uncertain),
        ("喙肩韧带","喙肱韧带","喙肱韧带",.error),
        ("寰椎","枢椎","枢椎",.error),
        ("喙肩韧带","不知道","喙肩韧带",.uncertain)
    ]
    for (point, answer, quote, expected) in cases {
        let data = try JSONSerialization.data(withJSONObject:["items":[["index":0,"status":"hit","evidence":quote,"feedback":"核对"]]])
        let rows = try RubricReview.validate(data,criteria:[point],answer:answer)
        try verify(rows.first?.status == expected)
    }
    let valid = #"{"index":0,"status":"hit","evidence":"松弛","feedback":"提到了松紧特点"}"#
    for malformed in ["{", #"{"items":[]}"#, "{\"items\":[\(valid),\(valid)]}", "{\"items\":[\(valid.replacingOccurrences(of: "提到了松紧特点", with: " "))]}"] {
        do {
            _ = try RubricReview.validate(Data(malformed.utf8), criteria: ["关节囊松弛"], answer: "松弛")
            try verify(false)
        } catch is ExchangeError {}
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let store = try Store(directory:folder)
    let records = (0..<100_000).map { ExchangeQuestion(textbook:"容量测试",prompt:"批量验证第\($0)题",options:["甲","乙"],answer:0,explanation:"") }
    let start = Date()
    let data = try JSONEncoder().encode(records)
    let parsed = try QuestionExchange.decode(data,format:.json)
    try verify(try await store.importQuestions(parsed) == 100_000)
    try verify(try await store.importQuestions([parsed[0]]) == 0)
    print("PASS: rubric evidence, negation, conflicting terms; 100000 questions decoded and committed in \(String(format:"%.2f", -start.timeIntervalSinceNow))s")
}

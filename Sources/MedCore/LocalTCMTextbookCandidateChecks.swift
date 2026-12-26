#if DEBUG
import CryptoKit
import Foundation
import MedCoreCore
struct TCMCandidateFixture {
    static func question(prompt: String = "关于肺通调水道，以下哪项正确？",
                         answers: [String] = ["肺为水之上源","随意编造的一条选项"],
                         indices: [Int] = [0], edition: String? = "9787524703235") throws -> Question {
        var fields: [String:Any]=["localID":43210,"textbook":"私人 · 自动中基夹具","packageNamespace":"future-fixture",
            "developmentOnly":false,"medicallyReviewed":false,"kind":indices.count>1 ? "多选":"单选",
            "answer":indices[0],"answerIndices":indices,"options":answers,"prompt":prompt,"explanation":"",
            "chapter":"","knowledge":"","difficulty":2]
        if let edition {fields["catalogEditionID"]=edition}
        return try JSONDecoder().decode(Question.self,from:JSONSerialization.data(withJSONObject:fields))
    }
    static func actual(_ doc:TextbookOriginalPages) throws {
        func require(_ value:Bool,_ message:String)throws {if !value{throw OriginalTextError.invalid("TCM candidate test: "+message)}}
        func pick(_ q:Question,_ d:TextbookOriginalPages,edition:String="9787524703235",subject:String="中医基础理论") -> [VerifiedTextbookLink] {
            LocalTCMTextbookCandidateMatcher.candidates(question:q,document:d,editionID:edition,subject:subject)
        }
        let single=try question()
        let result=pick(single,doc)
        try require(result.map(\.page)==[88] && result.first?.automaticCandidate==true,"actual unknown single item pins p88 only, got \(result.map(\.page))")
        let a="肺为水之上源",b="用补益方药或具有补益功效的措施治疗虚性病证"
        let multi=try question(prompt:"关于肺通调水道与虚则补之，正确的叙述有哪些？",answers:[a,b,"任意编造的干扰条目"],indices:[0,1])
        let across=pick(multi,doc)
        try require(across.map(\.page)==[88,184] && across.allSatisfy{$0.automaticCandidate==true},"actual independently corroborated cross-chapter multi, got \(across.map(\.page))")
        try require(pick(try question(edition:nil),doc).isEmpty,"explicit edition required")
        try require(pick(single,doc,edition:"9787524700302").isEmpty,"wrong edition")
        try require(pick(single,doc,subject:"人体解剖学").isEmpty,"wrong subject")
        try require(pick(try question(prompt:"关于肺通调水道，以下不正确的是什么？"),doc).isEmpty,"negative stem")
        try require(pick(try question(prompt:"患者肺通调水道，以下描述正确的是？"),doc).isEmpty,"clinical vignette held")
        try require(pick(try question(prompt:"关于肺通调水道与虚则补之，正确的是？",answers:[a,"书里并无这一完整说法","不使用的干扰项"],indices:[0,1]),doc).isEmpty,"no partial multi")
        let paragraph="肺通调水道而行水。肺为水之上源。"
        let ambiguous=try TextbookOriginalPages(text:"第88页\n\(paragraph)\n第89页\n\(paragraph)")
        try require(pick(single,ambiguous).isEmpty,"ambiguous answer paragraphs")
        let contradicted=try TextbookOriginalPages(text:"第88页\n肺通调水道。有人误认为肺为水之上源，这是错误说法。")
        try require(pick(single,contradicted).isEmpty,"contradicted answer rejected")
        let onlyDistractor=try TextbookOriginalPages(text:"第88页\n肺通调水道。随意编造的一条选项。")
        try require(pick(single,onlyDistractor).isEmpty,"distractor not searched")
        let noIndependent=try question(prompt:"肺为水之上源的说法，正确的是？")
        try require(pick(noIndependent,doc).isEmpty,"mere stem-answer repetition not independent")
        for link in across {_ = try VerifiedTextbookLinks.paragraph(link,document:doc)}
        print("TCM matcher: unknown single p88, cross-chapter p88+p184 multi and edition/negation/partial/ambiguous/false/clinical/distractor checks passed")
    }
}


/// Tests both production entry points because the simpler one delegates to the shared material route.
/// Uses an isolated Store with no user questions or attempts.
func checkLocalTCMAutomaticRoutes(textbookRoot: URL, anatomyPath: URL) async throws {
    func require(_ condition:Bool,_ note:String)throws {
        if !condition {throw OriginalTextError.invalid("Offline TCM route: "+note)}
    }
    let tcm=try LocalIllustratedTextbook.load(root:textbookRoot)
    try TCMCandidateFixture.actual(tcm.document)
    try checkLocalTextbookCandidateMatcher()
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent("medcore-offline-tcm-auto-"+UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false)
    let store=try Store(directory:temp)
    let q=try TCMCandidateFixture.question()
    let material=try await LocalTextbookCandidateLookup.material(question:q,store:store,illustratedRoot:textbookRoot)
    let expected=material?.links ?? []
    try require(expected.count==1 && expected[0].edition==LocalIllustratedTextbook.edition && expected[0].automaticCandidate==true,"same edition shared material")
    if let material, let first=expected.first {
        try require(try VerifiedTextbookLinks.paragraph(first,document:material.document).contains("肺为水之上源"),"AI gets the very same validated TCM paragraph")
    }
    let linkOnly=try await LocalTextbookCandidateLookup.candidates(question:q,store:store,illustratedRoot:textbookRoot)
    try require(linkOnly.map(\.paragraphHash)==expected.map(\.paragraphHash),"reader and local AI preparation return same exact links")
    let unbound=try TCMCandidateFixture.question(edition:nil)
    try require(try await LocalTextbookCandidateLookup.material(question:unbound,store:store,illustratedRoot:textbookRoot)==nil,"unbound edition no implicit source")
    var old=try TCMCandidateFixture.question(prompt:"关于肾实质，正确的是",answers:["肾柱是伸入肾锥体之间的皮质","虚假的备选"],edition:LocalTextbookOriginal.edition)
    old.chapter="第四章 泌尿系统"
    let anatomy=try Data(contentsOf:anatomyPath)
    let prior=try await LocalTextbookCandidateLookup.material(question:old,store:store,bookData:anatomy,illustratedRoot:textbookRoot)
    try require(prior?.document.lastPage==244 && prior?.links.allSatisfy{$0.edition==LocalTextbookOriginal.edition}==true,"real anatomy pins and prior matcher")
    var bad=anatomy;bad.append(0)
    do {
        _ = try await LocalTextbookCandidateLookup.material(question:old,store:store,bookData:bad)
        throw OriginalTextError.invalid("测试失败：拒绝篡改的解剖原文")
    } catch let err as OriginalTextError{
        try require(!err.localizedDescription.contains("测试失败"),"modified anatomy text never becomes a jump")
    }
    print("Offline TCM evidence routes: same pinned paragraphs for reader and AI preparation, unbound no route, anatomy pin and legacy matcher unchanged; temporary Store only, no network")
}
#endif

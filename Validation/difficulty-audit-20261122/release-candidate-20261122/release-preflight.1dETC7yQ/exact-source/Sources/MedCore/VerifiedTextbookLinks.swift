import Foundation
import CryptoKit
import MedCoreCore

struct VerifiedTextbookLink: Identifiable, Codable, Sendable {
    let questionID, questionHash: String
    let edition: String
    let page: Int
    let heading, anchor, paragraphHash: String
    var pageNumberInferred: Bool? = nil
    var automaticCandidate: Bool? = nil
    var supportNote: String? = nil
    var id: String { questionID }
}
enum VerifiedTextbookLinks {
    static func hash(_ text:String)->String { SHA256.hash(data:Data(text.utf8)).map { String(format:"%02x",$0) }.joined() }
    static func fingerprint(_ question:Question)->String {
        hash([question.prompt,question.options.joined(separator:"\u{1f}"),question.kind,String(question.answer),(question.answerIndices ?? []).map(String.init).joined(separator:","),question.answerText ?? ""].joined(separator:"\u{1e}"))
    }
    static func match(_ question:Question, entries:[VerifiedTextbookLink] = audited + AdditionalTextbookLinks.audited + DigestiveTextbookLinks.audited + ExpandedTextbookLinks.audited + CardioRespTextbookLinks.audited)->VerifiedTextbookLink? {
        let matches=entries.filter { $0.questionID == question.id && $0.questionHash == fingerprint(question) && $0.edition == LocalTextbookOriginal.edition }
        return matches.count == 1 ? matches[0] : nil
    }
    static func paragraph(_ link:VerifiedTextbookLink, document:TextbookOriginalPages)throws->String {
        guard [LocalTextbookOriginal.edition, LocalIllustratedTextbook.edition].contains(link.edition), let page=document.pages[link.page], page.contains(link.heading) else { throw OriginalTextError.invalid("教材版本、页码或标题不匹配，未跳转。") }
        let paragraphs=page.components(separatedBy:"\n\n").filter { $0.contains(link.anchor) && hash($0)==link.paragraphHash }
        guard paragraphs.count == 1 else { throw OriginalTextError.invalid("教材段落已变化或锚点不唯一，未跳转。") }
        return paragraphs[0]
    }
    // Audited against the owner's local reviewed edition on 2026-11-18.
    // Stable IDs come from the existing imported bank. No question or answer is changed.
    // Only hashes and short locators are stored; source textbook stays outside the bundle.
    static let audited:[VerifiedTextbookLink] = [
        .init(questionID:"E1CB0001-0000-4000-8000-000000000001:92",questionHash:"d0dcf4b07deee32ce8c61a07c762353af0638afdcbfc3da2580debe6e6942599",edition:"9787524700302",page:103,heading:"三、膀胱壁的构造",anchor:"两个输尿管口之间的皱襞",paragraphHash:"c0bfc8befd0f4b568df751cc14d4a41e7e8db650e43ea589a05e2c049827af2c"),
        .init(questionID:"E1CB0001-0000-4000-8000-000000000001:93",questionHash:"50a024fb1d9c3645fdb16734675c159fe9a832118c73207b693cb5483401af01",edition:"9787524700302",page:99,heading:"一、肾的形态",anchor:"内侧缘中部的凹陷",paragraphHash:"42f2c9b0cbee7dae7278f1e4fff18a7609e7fdba9d45d592906c3f4ec54ebe5c"),
        .init(questionID:"E1CB0001-0000-4000-8000-000000000001:247",questionHash:"adad27201c444dd4e938dc661770a8265d43ff2fef27e9fdaeb1f596f12ad704",edition:"9787524700302",page:99,heading:"二、肾的结构",anchor:"伸入肾锥体之间的皮质",paragraphHash:"982a21f9a97a0be1d2a6e33d2848bfbf405eafca548b3b9cc737581ffb77b015"),
        .init(questionID:"E1CB0001-0000-4000-8000-000000000001:248",questionHash:"b9cd48631e7e3889561a31c86ca696cdafa7e76fd28b1679c846482a4ea5ae6c",edition:"9787524700302",page:99,heading:"一、肾的形态",anchor:"右侧肾蒂较左侧肾蒂短",paragraphHash:"42f2c9b0cbee7dae7278f1e4fff18a7609e7fdba9d45d592906c3f4ec54ebe5c"),
        .init(questionID:"E1CB0001-0000-4000-8000-000000000001:249",questionHash:"7c0715ab91839bc32a3dc1dc5ae7ac0c088001e98427728847d756c5c0cb5d9a",edition:"9787524700302",page:103,heading:"三、膀胱壁的构造",anchor:"无论膀胱充盈或空虚",paragraphHash:"c0bfc8befd0f4b568df751cc14d4a41e7e8db650e43ea589a05e2c049827af2c"),
    ]
}
func checkVerifiedTextbookLinks() throws {
    let bytes=Data(#"{"developmentOnly":false,"medicallyReviewed":false,"chapter":"","knowledge":"","difficulty":1,"localID":7,"textbook":"Synthetic","packageNamespace":"fixture","prompt":"Synthetic question","options":["A","B"],"answer":0,"answerIndices":[0],"explanation":"","kind":"单选"}"#.utf8)
    let q=try JSONDecoder().decode(Question.self,from:bytes)
    let para="Synthetic exact reference paragraph"
    let link=VerifiedTextbookLink(questionID:q.id,questionHash:VerifiedTextbookLinks.fingerprint(q),edition:LocalTextbookOriginal.edition,page:99,heading:"Synthetic heading",anchor:"exact reference",paragraphHash:VerifiedTextbookLinks.hash(para))
    let doc=try TextbookOriginalPages(text:"第99页\nSynthetic heading\n\n"+para)
    func require(_ v:Bool)throws { if !v { throw OriginalTextError.invalid("Citation regression") } }
    try require(VerifiedTextbookLinks.match(q,entries:[link])?.id==q.id)
    try require(try VerifiedTextbookLinks.paragraph(link,document:doc)==para)
    let aliasBytes=Data(String(decoding:bytes,as:UTF8.self).replacingOccurrences(of:"\"packageNamespace\":\"fixture\"",with:"\"packageNamespace\":\"unverified-package\"").utf8)
    let unverifiedAlias=try JSONDecoder().decode(Question.self,from:aliasBytes)
    try require(VerifiedTextbookLinks.match(unverifiedAlias,entries:[link])==nil)
    var changed=q;changed.answerIndices=[1]
    try require(VerifiedTextbookLinks.match(changed,entries:[link])==nil)
    try require(VerifiedTextbookLinks.match(q,entries:[link,link])==nil)
    let stale=try TextbookOriginalPages(text:"第99页\nSynthetic heading\n\n"+para+" changed")
    try require((try? VerifiedTextbookLinks.paragraph(link,document:stale))==nil)
    let wrong=VerifiedTextbookLink(questionID:q.id,questionHash:link.questionHash,edition:"wrong",page:99,heading:link.heading,anchor:link.anchor,paragraphHash:link.paragraphHash)
    try require(VerifiedTextbookLinks.match(q,entries:[wrong])==nil)
    try require((try? VerifiedTextbookLinks.paragraph(wrong,document:doc))==nil)
    try require(VerifiedTextbookLinks.audited.count==5)
    print("Verified textbook links: 9 synthetic exact-match/stale/duplicate/edition checks passed; no Store")
}
func checkAuditedTextbookLinks(questionData:Data) throws {
    let questions=try JSONDecoder().decode([Question].self,from:questionData)
    let bookURL = CommandLine.arguments.first(where: { $0.hasPrefix("--textbook-link-audit-book=") }).map { URL(fileURLWithPath:String($0.dropFirst("--textbook-link-audit-book=".count))) }
    let data=try Data(contentsOf:bookURL ?? LocalTextbookOriginal.file(in:LocalTextbookOriginal.root()))
    guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==LocalTextbookOriginal.cleanReadingSHA else { throw OriginalTextError.invalid("Audit edition mismatch") }
    let document=try LocalTextbookOriginal.parse(data)
    guard questions.count==5 else { throw OriginalTextError.invalid("Audit fixture count") }
    for question in questions {
        guard let link=VerifiedTextbookLinks.match(question) else { throw OriginalTextError.invalid("Audit question mismatch: "+question.id) }
        _ = try VerifiedTextbookLinks.paragraph(link,document:document)
    }
    print("Read-only actual audit passed: five existing question IDs/fingerprints and exact local textbook paragraphs; no Store opened or writes")
}

func checkDigestiveEvidence(questionsData:Data,bookData:Data) throws {
    let questions=try JSONDecoder().decode([Question].self,from:questionsData)
    guard questions.count==28 else { throw OriginalTextError.invalid("Digestive audit count") }
    let document=try LocalTextbookOriginal.parse(bookData)
    for question in questions {
        guard let link=VerifiedTextbookLinks.match(question) else { throw OriginalTextError.invalid("Digestive question mismatch: "+question.id) }
        _ = try VerifiedTextbookLinks.paragraph(link,document:document)
    }
    print("Digestive evidence: 28 actual question fingerprints and local paragraphs verified; two inferred page labels")
}

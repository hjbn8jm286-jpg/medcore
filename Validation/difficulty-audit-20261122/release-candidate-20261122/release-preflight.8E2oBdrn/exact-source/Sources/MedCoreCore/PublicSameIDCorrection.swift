import Foundation
import CryptoKit

/// Deliberately narrow model: same UUID/local ID, same browse dimensions and
/// same option order. Source and target keys are pinned together.
struct PublicSameIDCorrection: Codable {
    struct Identity: Codable, Equatable {
        var namespace: String
        var localID: Int64
        var developmentOnly: Bool
        var edition: String?
        var textbook: String
        var kind: String
        var chapter: String
        var knowledge: String
    }
    struct Value: Codable, Equatable {
        var prompt: String
        var options: [String]
        var answer: Int
        var indices: [Int]?
        var text: String?
        var explanation: String
        var scoringPoints: [String]?
        var sourceReference: String?
    }
    let identity: Identity
    let before: Value
    let after: Value
    let locators: [ReviewedPublicCorrectionLocator]
    static func identity(_ q: Question) -> Identity? {
        guard let ns=q.packageNamespace,UUID(uuidString:ns) != nil, q.localID>0,
              !q.textbook.hasPrefix("私人 · ") else {return nil}
        return Identity(namespace:ns,localID:q.localID,developmentOnly:q.developmentOnly,edition:q.catalogEditionID,textbook:q.textbook,kind:q.kind,chapter:q.chapter,knowledge:q.knowledge)
    }
    static func value(_ q: Question) -> Value {
        Value(prompt:q.prompt,options:q.options,answer:q.answer,indices:q.answerIndices,text:q.answerText,explanation:q.explanation,scoringPoints:q.scoringPoints,sourceReference:q.sourceReference)
    }
    func correctedPayload(for q:Question) throws -> ExchangeQuestion? {
        guard Self.identity(q)==identity, Self.value(q)==before, before != after, before.options.count==after.options.count else{return nil}
        // Preserve all noncontent metadata; translations for changed source must not be used.
        var result=ExchangeQuestion(question:q)
        result.prompt=after.prompt; result.options=after.options; result.answer=after.answer
        result.answerIndices=after.indices; result.answerText=after.text
        result.explanation=after.explanation; result.scoringPoints=after.scoringPoints
        result.sourceReference=after.sourceReference
        result.translations=nil
        try result.validate()
        return result
    }
}
struct PublicSameIDPack {
    fileprivate let byID:[String:PublicSameIDCorrection]
    init(data:Data,expectedSHA256:String) throws {
        let sha=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        guard data.count<4_000_000,sha==expectedSHA256 else{throw PackageError.checksum}
        let items=try JSONDecoder().decode([PublicSameIDCorrection].self,from:data)
        var rows:[String:PublicSameIDCorrection]=[:]
        for item in items {
            let i=item.identity,k="\(i.namespace):\(i.localID)"
            guard UUID(uuidString:i.namespace) != nil, i.localID>0, rows[k]==nil else{throw PackageError.identityConflict}
            rows[k]=item
        }
        byID=rows
    }
    func correctedPayload(for q:Question) throws -> ExchangeQuestion? {
        try byID[q.id]?.correctedPayload(for:q)
    }
}

public struct ReviewedPublicCorrectionLocator: Codable, Sendable, Equatable {
    public let edition, anchor, paragraphHash: String
    public let page:Int
}

/// The signed application supplies this content, never an imported payload or a mutable user file.
public enum ReviewedPublicCorrections {
    public static let approvedSHA256 = "ca6fd7eec33cbec36426578c8db7930c7557304129657602aafc5e73d1837234"
    private static func read() throws -> PublicSameIDPack {
        guard let p=Bundle.main.url(forResource:"ReviewedPublicCorrections",withExtension:"json") else {throw PackageError.invalidManifest}
        return try .init(data:Data(contentsOf:p,options:.mappedIfSafe),expectedSHA256:approvedSHA256)
    }
    private static let shipped:PublicSameIDPack? = try? read()
    public static var count:Int {shipped?.byID.count ?? 0}
    static func potentialLocalIDs(in namespace: String?) -> [Int64] {
        guard let namespace, let rows = shipped?.byID.values else { return [] }
        return rows.compactMap { $0.identity.namespace == namespace ? $0.identity.localID : nil }.sorted()
    }
    private static func matches(_ q:Question,_ value:PublicSameIDCorrection.Value)->Bool {PublicSameIDCorrection.value(q)==value}
    public static func apply(_ q:Question)->Question {
        guard let payload=try? shipped?.correctedPayload(for:q) else{return q}
        var n=Question(packageNamespace:q.packageNamespace,localID:q.localID,textbook:q.textbook,prompt:payload.prompt,
            options:payload.options,answer:payload.answer,explanation:payload.explanation,
            chapter:q.chapter,knowledge:q.knowledge,kind:q.kind,difficulty:q.difficulty)
        n.catalogEditionID=q.catalogEditionID; n.developmentOnly=q.developmentOnly;n.medicallyReviewed=q.medicallyReviewed
        n.answerIndices=payload.answerIndices;n.answerText=payload.answerText;n.scoringPoints=payload.scoringPoints
        n.sourceReference=payload.sourceReference;n.translations=payload.translations
        return n
    }
    /// nil means unrelated; an empty list for a known but stale identity is fail-closed.
    public static func locators(_ q:Question)->[ReviewedPublicCorrectionLocator]? {
        guard let row=shipped?.byID[q.id] else{return nil}
        guard PublicSameIDCorrection.identity(q)==row.identity else{return []}
        if matches(q,row.after) { return row.locators }
        // A persisted exam or old attempt remains an exact snapshot, with its
        // pre-correction evidence. A different source payload must fail closed.
        if matches(q,row.before) {return nil}
        return []
    }
}

import Foundation
import CryptoKit
import MedCoreCore

/// No persistent associations, question edits, network, or fallback edition.
enum LocalTextbookCandidateLookup {
    struct Retrieval: Sendable {
        let document: TextbookOriginalPages
        let links: [VerifiedTextbookLink]
    }
    static func candidates(question:Question,store:Store,bookData:Data? = nil,illustratedRoot:URL? = nil) async throws -> [VerifiedTextbookLink] {
        return try await material(question:question,store:store,bookData:bookData,illustratedRoot:illustratedRoot)?.links ?? []
    }
    static func material(question:Question,store:Store,bookData:Data? = nil,illustratedRoot:URL? = nil) async throws -> Retrieval? {
        let resources=try await store.installedResources()
        guard let edition=QuestionEditionContext.resolve(question,resources:resources) else{return nil}
        let job=Task.detached(priority:.userInitiated) {
            try retrieve(question:question,editionID:edition.editionID,subject:edition.subject,bookData:bookData,illustratedRoot:illustratedRoot)
        }
        return try await withTaskCancellationHandler {
            let result=try await job.value
            try Task.checkCancellation()
            return result
        } onCancel: { job.cancel() }
    }
    // Internal input paths are used only by read-only fixtures. The exact SHA gates remain mandatory.
    static func retrieve(question:Question,editionID:String,subject:String,bookData:Data? = nil,illustratedRoot:URL? = nil) throws -> Retrieval? {
        try Task.checkCancellation()
        let document:TextbookOriginalPages
        var links:[VerifiedTextbookLink]
        switch (editionID,subject) {
        case (LocalTextbookOriginal.edition,"人体解剖学"):
            let data:Data
            if let bookData {data=bookData} else {
                let url=LocalTextbookOriginal.file(in:try LocalTextbookOriginal.root())
                guard FileManager.default.fileExists(atPath:url.path) else {throw OriginalTextError.invalid("本机尚无此版本原文，未查找或跳转。")}
                data=try Data(contentsOf:url)
            }
            guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() == LocalTextbookOriginal.cleanReadingSHA else {
                throw OriginalTextError.invalid("本机原文与已确认版本不符，未查找或跳转。")
            }
            document=try LocalTextbookOriginal.parse(data)
            links=LocalTextbookCandidateMatcher.candidates(question:question,document:document,editionID:editionID,subject:subject)
        case (LocalIllustratedTextbook.edition,"中医基础理论"):
            guard question.catalogEditionID==editionID else{return nil}
            document=try LocalIllustratedTextbook.load(root:illustratedRoot).document
            links=LocalTCMTextbookCandidateMatcher.candidates(question:question,document:document,editionID:editionID,subject:subject)
        default: return nil
        }
        try Task.checkCancellation()
        for index in links.indices {
            links[index].automaticCandidate=true
            _ = try VerifiedTextbookLinks.paragraph(links[index],document:document)
        }
        return Retrieval(document:document,links:links)
    }
}

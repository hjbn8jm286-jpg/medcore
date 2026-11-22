import Foundation
import MedCoreCore

// Locators only. The pinned original stays in the separate local reader.
enum ReviewedTCMBankEvidence {
    static let fileName = "ReviewedTCMBankEvidence"
    static let namespace = "E1CB0039-0000-4000-8000-000000000001"
    // Replaced only after an approved bundle has been constructed and checked.
    static let approvedManifestSHA256 = "32df807a9c16370f1f25c687ec1bba877bd378b6b350ea08d053189924aad21b"
    struct Manifest: Decodable {
        let version: Int
        let packageNamespace, edition, canonicalSHA256: String
        let rows: [Row]
    }
    struct Row: Decodable {
        let localID: Int64
        let chapter, questionHash: String
        let supportNote: String?
        let locators: [Locator]
    }
    struct Locator: Decodable {
        let page: Int
        let anchor, paragraphHash: String
    }
    static func decode(_ data: Data, manifestSHA256: String) throws -> [Int64:Row] {
        func validHash(_ value: String) -> Bool {value.count == 64 && value.utf8.allSatisfy {(48...57).contains($0) || (97...102).contains($0)}}
        guard data.count <= 1_000_000, validHash(manifestSHA256), LocalIllustratedTextbook.digest(data) == manifestSHA256 else {
            throw OriginalTextError.invalid("教材依据清单校验失败。")
        }
        let m=try JSONDecoder().decode(Manifest.self,from:data)
        guard m.version==1, m.packageNamespace==namespace, m.edition==LocalIllustratedTextbook.edition,
              m.canonicalSHA256==LocalIllustratedTextbook.textSHA256, (1...500).contains(m.rows.count) else {
            throw OriginalTextError.invalid("教材依据清单身份或版次不符。")
        }
        var rows=[Int64:Row]()
        for row in m.rows {
            guard ((279...566).contains(row.localID) || [32,107,192].contains(row.localID)), rows[row.localID]==nil,
                  validHash(row.questionHash), !row.chapter.isEmpty, row.chapter.count <= 80,
                  (row.supportNote?.count ?? 0) <= 180, (1...14).contains(row.locators.count),
                  Set(row.locators.map { "\($0.page):\($0.paragraphHash)" }).count==row.locators.count,
                  row.locators.allSatisfy({ (1...194).contains($0.page) && !$0.anchor.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
                      $0.anchor.count <= 140 && validHash($0.paragraphHash) }) else {
                throw OriginalTextError.invalid("教材依据清单含重复或不完整的原文定位。")
            }
            rows[row.localID]=row
        }
        return rows
    }
    private static let bundled: [Int64:Row] = {
        guard let url=Bundle.main.url(forResource:fileName,withExtension:"json"),
              let data=try? Data(contentsOf:url),
              let rows=try? decode(data,manifestSHA256:approvedManifestSHA256) else {return [:]}
        return rows
    }()
    static func links(for question: Question, indexed: [Int64:Row]? = nil) -> [VerifiedTextbookLink]? {
        guard question.packageNamespace==namespace, question.textbook=="中医基础理论",
              question.catalogEditionID==LocalIllustratedTextbook.edition,
              !question.needsAnswerKey,
              let row=(indexed ?? bundled)[question.localID], row.chapter==question.chapter,
              row.questionHash==VerifiedTextbookLinks.fingerprint(question) else {return nil}
        return row.locators.map { ref in
            let note="电子正文定位；未据印刷版核对页码。" + (row.supportNote ?? "")
            return VerifiedTextbookLink(questionID:question.id,questionHash:row.questionHash,edition:LocalIllustratedTextbook.edition,
                page:ref.page,heading:ref.anchor,anchor:ref.anchor,paragraphHash:ref.paragraphHash,supportNote:note)
        }
    }
}

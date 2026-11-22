import Foundation
import CryptoKit
enum TextbookChapterNavigation {
    static func normalize(_ text:String) -> String {
        text.components(separatedBy:.whitespacesAndNewlines).joined()
    }
    static func page(title:String, document:TextbookOriginalPages) -> Int? {
        let key=normalize(title)
        guard !key.isEmpty else { return nil }
        let found=document.pages.keys.sorted().filter { p in
            document.pages[p]!.components(separatedBy:.newlines).contains { normalize($0)==key }
        }
        return found.count == 1 ? found[0] : nil
    }
    private final class Cache: @unchecked Sendable {
        static let shared = Cache()
        private let lock = NSLock()
        private var value: (edition: String, sha: String, document: TextbookOriginalPages)?
        func document(edition: String, sha: String? = nil) -> TextbookOriginalPages? {
            lock.lock(); defer { lock.unlock() }
            guard value?.edition == edition else { return nil }
            if let sha, value?.sha != sha { return nil }
            return value?.document
        }
        func store(edition: String, sha: String, document: TextbookOriginalPages) {
            lock.lock(); value = (edition, sha, document); lock.unlock()
        }
    }
    static func document(edition:String) throws -> TextbookOriginalPages {
        if edition == LocalIllustratedTextbook.edition {
            if let document = Cache.shared.document(edition: edition) { return document }
            let document = try LocalIllustratedTextbook.load().document
            Cache.shared.store(edition: edition, sha: LocalIllustratedTextbook.edition, document: document)
            return document
        }
        guard edition == LocalTextbookOriginal.edition else {throw OriginalTextError.invalid("此版教材尚无本机原文。")}
        let data=try Data(contentsOf:LocalTextbookOriginal.file(in:LocalTextbookOriginal.root()))
        let sha=SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()
        guard sha==LocalTextbookOriginal.cleanReadingSHA else {throw OriginalTextError.invalid("教材版本校验未通过。")}
        if let document = Cache.shared.document(edition: edition, sha: sha) { return document }
        let document=try LocalTextbookOriginal.parse(data)
        Cache.shared.store(edition: edition, sha: sha, document: document)
        return document
    }
}
func checkTextbookChapterNavigation() throws {
    let doc=try TextbookOriginalPages(text:"第1页\n目录以外内容\n第12页\n第一章 基础\n第20页\n第二节 阴阳学说\n第22页\n第二节 阴阳学说")
    guard TextbookChapterNavigation.page(title:"第一章基础",document:doc)==12,
          TextbookChapterNavigation.page(title:"第二节 阴阳学说",document:doc)==nil,
          TextbookChapterNavigation.page(title:"不存在章节",document:doc)==nil else {throw OriginalTextError.invalid("Chapter navigation regression")}
    print("Chapter navigation: unique actual heading only; missing/ambiguous never page1")
}

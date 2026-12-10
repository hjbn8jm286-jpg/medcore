import SwiftUI
import MedCoreCore

struct ReviewedTextbookTranslationView: View {
    struct Segment: Codable { let id,text: String; var section:String? = nil }
    struct Figure: Codable { let id,caption: String; let labels:[String] }
    struct ReviewQuestions: Codable { let title:String; let items:[Segment] }
    struct Page: Codable {
        let editionID,bookSHA256: String
        let page:Int
        let language:String
        let segments:[Segment]
        let figures:[Figure]
        var note:String? = nil
        let printedNumberVisible:Bool
        var reviewQuestions:ReviewQuestions? = nil
    }
    struct Pack: Codable { let version:Int;let pages:[Page] }
    static let approvedSHA256="dca2601273618f1b3b8c6a6d4d097724eddae7eafa346a1c4c4e6f254e5b57f5"
    static let shipped:Pack? = {
        guard let url=Bundle.main.url(forResource:"ReviewedTextbookTranslations",withExtension:"json"),
              let data=try? Data(contentsOf:url),data.count<=16_000_000,
              LocalIllustratedTextbook.digest(data)==approvedSHA256 else{return nil}
        return try? JSONDecoder().decode(Pack.self,from:data)
    }()
    static func lookup(edition:String,bookSHA256:String,page:Int,language:String)->Page? {
        guard let shipped else{return nil}
        return lookup(edition:edition,bookSHA256:bookSHA256,page:page,language:language,pack:shipped)
    }
    static func lookup(edition:String,bookSHA256:String,page:Int,language:String,pack:Pack)->Page? {
        let acceptedBooks = [
            LocalTextbookOriginal.edition: "43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c",
            LocalIllustratedTextbook.edition: "eb9eba35b0755847801fb94ac69cf1fb7a8e81537cd3b782f95344bd6b1e1925"
        ]
        guard pack.version==1,acceptedBooks[edition]==bookSHA256,
              language != "zh-Hans",page>0 else{return nil}
        let matches=pack.pages.filter{$0.editionID==edition && $0.bookSHA256==bookSHA256 && $0.page==page && $0.language==language}
        guard matches.count==1,let value=matches.first,!value.segments.isEmpty,
              Set(value.segments.map(\.id)).count==value.segments.count,
              value.segments.allSatisfy({!$0.id.isEmpty && !$0.text.isEmpty}),
              Set(value.figures.map(\.id)).count==value.figures.count,
              value.figures.allSatisfy({!$0.id.isEmpty && !$0.caption.isEmpty && $0.labels.allSatisfy{!$0.isEmpty}}) else{return nil}
        if let review=value.reviewQuestions {
            guard !review.title.isEmpty,!review.items.isEmpty,Set(review.items.map(\.id)).count==review.items.count,review.items.allSatisfy({!$0.id.isEmpty && !$0.text.isEmpty}) else{return nil}
        }
        return value
    }
    let page:Page
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text("已核译文 · 节选").font(.title2.bold())
                    Spacer(minLength: 12)
                    Button("返回原文"){dismiss()}
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("已核译文 · 节选").font(.title2.bold())
                    Button("返回原文"){dismiss()}
                }
            }
            Text("ISBN \(page.editionID) · 第\(page.page)页 · \(page.language)").font(.headline)
            Text(page.printedNumberVisible ? "本页原照页码可见" : "本页页码据对页/连续顺序推定").font(.caption)
            Text("仅展示本页已核对的节选及图中文字，不是全书译本，也不替换原文。未提供的页/语言仍请阅读原文。历史表述不等于现行医学建议。").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    ForEach(Array(page.segments.enumerated()),id:\.element.id) { index, segment in
                        if let section=segment.section, !section.isEmpty, index == 0 || page.segments[index-1].section != section {
                            Text(verbatim:section).font(.headline).accessibilityAddTraits(.isHeader)
                        }
                        Text(verbatim:segment.text).lineSpacing(4)
                    }
                    ForEach(page.figures,id:\.id) { figure in
                        Text(verbatim:figure.caption).font(.headline)
                        ForEach(Array(figure.labels.enumerated()),id:\.offset) { _,label in Text(verbatim:label) }
                    }
                    if let review=page.reviewQuestions {
                        Divider();Text(verbatim:review.title).font(.headline)
                        ForEach(review.items,id:\.id) {Text(verbatim:$0.text)}
                    }
                    if let note=page.note,!note.isEmpty {
                        Divider();Text("独立编校说明（非原文）").font(.headline)
                        Text(verbatim:note).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
            }
        }.padding(18).frame(minWidth:360,idealWidth:620,minHeight:380)
    }
}

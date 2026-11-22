import Foundation
import SwiftUI
import MedCoreCore

enum QuestionEditionContext {
    static var editions:[ApprovedTextbook] {ApprovedTextbook.books.values.flatMap{$0}.filter{!$0.isbn.isEmpty}.sorted{($0.subject+$0.editionLabel)<($1.subject+$1.editionLabel)}}
    static func edition(_ id:String)->ApprovedTextbook? {editions.first{$0.editionID==id}}
    static func resolve(_ question:Question,resources:[InstalledResource])->ApprovedTextbook? {
        let packs=resources.filter{$0.displayTitle==question.textbook && $0.fileAvailable}
        if let id=question.catalogEditionID {
            guard let explicit=edition(id) else{return nil}
            if !packs.isEmpty && !packs.allSatisfy({editionMatches($0,explicit)}) {return nil}
            return explicit
        }
        guard packs.count==1,let pack=packs.first else{return nil}
        let candidates=editions.filter{editionMatches(pack,$0)}
        return candidates.count==1 ? candidates[0] : nil
    }
    static func prepare(_ rows:[ExchangeQuestion],selection:String,chapter:String="")throws->[ExchangeQuestion] {
        var rows=rows
        for index in rows.indices {
            if let existing=rows[index].catalogEditionID {
                guard edition(existing) != nil else {throw ExchangeError.invalid("导入文件的版次标识未被教材目录识别，请核对后再导入。")}
                if !selection.isEmpty && selection != "unbound" && selection != existing {throw ExchangeError.invalid("所选版次与文件内版次冲突，请分批导入，不会覆盖已有元数据。")}
            } else if selection == "unbound" {continue}
            else {
                guard let chosen=edition(selection) else {throw ExchangeError.invalid("请明确选择对应教材版本，或选择‘暂不绑定’。同名教材不会自动猜版次。")}
                rows[index].catalogEditionID=chosen.editionID
            }
        }
        if !chapter.isEmpty {
            guard let selected=edition(selection),selected.chapters.contains(where:{$0.title==chapter}) else {throw ExchangeError.invalid("章节与所选版次不符。")}
            for index in rows.indices {
                let existing=rows[index].chapter ?? ""
                guard existing.isEmpty || selected.chapter(matching:existing)?.title==chapter else {throw ExchangeError.invalid("此批题目已有其他章节，请分批导入；不会覆盖章节。")}
                if existing.isEmpty {rows[index].chapter=chapter}
            }
        }
        return rows
    }
}
struct ImportEditionPicker:View {
    @Binding var selection:String
    @Binding var chapter:String
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            Picker("导入题对应教材版本",selection:$selection) {
                Text("请选择；文件已有明确版次则保留").tag("")
                Text("缺少版次的题暂不绑定（不自动定位教材）").tag("unbound")
                ForEach(QuestionEditionContext.editions,id:\.editionID) { book in Text("\(book.subject) · \(book.editionLabel) · ISBN \(book.isbn)").tag(book.editionID) }
            }
            if let book=QuestionEditionContext.edition(selection) {
                Picker("缺失章节时填写",selection:$chapter) {
                    Text("保留文件章节；无章节则不推断").tag("")
                    ForEach(book.chapters,id:\.title) {Text($0.title).tag($0.title)}
                }
            }
            Text("明确绑定后，答题后在本机自动查找同版教材段落和公共/私人知识点；没有可靠匹配则留空。不会改动旧导入题或上传材料。").font(.caption).foregroundStyle(.secondary)
        }.onChange(of:selection) {chapter=""}
    }
}

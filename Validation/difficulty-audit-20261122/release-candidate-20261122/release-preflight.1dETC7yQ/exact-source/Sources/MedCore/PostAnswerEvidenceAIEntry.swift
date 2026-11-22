import SwiftUI
import MedCoreCore

/// This entry is mounted only by answered/review states. Opening prepares local
/// materials; it does not read credentials or contact any provider.
struct PostAnswerEvidenceAIEntry:View {
    let question:Question
    let store:Store
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    @State private var opened=false
    var body:some View {
        if smartEnabled {
            Button("用 DeepSeek 对照资料讲解",systemImage:"text.bubble") {opened=true}
            .sheet(isPresented:$opened) {PostAnswerEvidenceAILoader(question:question,store:store)}
                .onDisappear { opened = false }
        }
    }
}
private struct PostAnswerEvidenceAILoader:View {
    let question:Question
    let store:Store
    @Environment(\.dismiss) private var dismiss
    @State private var loaded=false
    @State private var textbook:[RelatedEvidenceAISource]=[]
    @State private var knowledge:[LocalKnowledgeMatcher.Match]=[]
    @State private var note=""
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            if loaded {
                if !note.isEmpty {Text(note).font(.caption).foregroundStyle(.orange).padding(.horizontal)}
                RelatedEvidenceAIView(question:question,textbook:textbook,knowledge:knowledge)
            } else {ProgressView("正在本机整理可选资料，不发送网络请求…");Button("取消"){dismiss()}}
        }.frame(minWidth:680,minHeight:650)
        .task(id:question.id+VerifiedTextbookLinks.fingerprint(question)) {
            loaded=false;note="";textbook=[];knowledge=[]
            do {knowledge=try await LocalKnowledgeLookup.matches(question:question,store:store,resources:[])}
            catch {guard !Task.isCancelled else{return};note="知识点暂不可用；不会使用旧缓存或猜测资料。"}
            do {
                var links=TextbookEvidenceRegistry.links(for:question)
                let verified = !links.isEmpty
                let document: TextbookOriginalPages?
                if verified, let edition=links.first?.edition {
                    let audited: TextbookOriginalPages
                    if edition==LocalIllustratedTextbook.edition {
                        audited=try LocalIllustratedTextbook.load().document
                    } else if edition==LocalTextbookOriginal.edition {
                        let data=try Data(contentsOf:LocalTextbookOriginal.file(in:LocalTextbookOriginal.root()))
                        guard VerifiedTextbookLinks.hash(String(decoding:data,as:UTF8.self))==LocalTextbookOriginal.cleanReadingSHA else {throw OriginalTextError.invalid("原文版本不符")}
                        audited=try LocalTextbookOriginal.parse(data)
                    } else {throw OriginalTextError.invalid("教材版次不受支持")}
                    try TextbookEvidenceSet(links:links).validate(document:audited)
                    document=audited
                } else {
                    let candidate=try await LocalTextbookCandidateLookup.material(question:question,store:store)
                    links=candidate?.links ?? []
                    document=candidate?.document
                }
                textbook=try links.map {link in
                    guard let document else {throw OriginalTextError.invalid("本机原文暂不可用")}
                    let text=try VerifiedTextbookLinks.paragraph(link,document:document)
                    return RelatedEvidenceAISource(label:"\(link.edition == LocalIllustratedTextbook.edition ? "李可建、战丽彬第六版" : "邵水金第六版") · 第\(link.page)页 · \(link.heading)\(link.pageNumberInferred == true ? "（页码推定）" : "")\(link.supportNote.map{" · "+$0} ?? "")",text:text,verified:verified)
                }
            } catch {guard !Task.isCancelled else{return};note += " 本机教材原文暂不可用或依据校验失败，未附带任何教材段落。"}
            guard !Task.isCancelled else{return};loaded=true
        }
    }
}

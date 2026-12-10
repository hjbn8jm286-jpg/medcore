import SwiftUI
import MedCoreCore

/// Only answered/review surfaces mount this view, never live exam controls.
struct TextbookEvidenceEntry: View {
    let links: [VerifiedTextbookLink]
    let question: Question?
    let store: Store?
    @State private var opened: VerifiedTextbookLink?
    @State private var openedSet: TextbookEvidenceSet?
    @State private var verifiedReady = false
    @State private var candidates: [VerifiedTextbookLink] = []
    @State private var loading = false
    @State private var status = ""
    init(link: VerifiedTextbookLink?) { self.links = link.map{[$0]} ?? []; question=nil;store=nil }
    init(question: Question, store: Store) {
        self.question=question;self.store=store
        self.links=TextbookEvidenceRegistry.links(for:question)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if !links.isEmpty {
                if verifiedReady {
                    Button(links.count == 1 ? "看教材依据" : "看教材依据 · \(links.count)处段落",systemImage:"book.pages") { openedSet=TextbookEvidenceSet(links:links) }
                    Text("正文依据已核对 · \(links.first?.edition == LocalIllustratedTextbook.edition ? "李可建、战丽彬第六版" : "邵水金第六版") · \(links.count)处支持段落").font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(links.enumerated()),id:\.offset) { index,link in
                        Text("\(index+1). 第\(link.page)页 · \(link.heading)\(link.pageNumberInferred == true ? " · 页码据相邻页推定" : "")").font(.caption).foregroundStyle(.secondary)
                        if let note=link.supportNote {Text(note).font(.caption).foregroundStyle(.orange)}
                    }
                    Text("所有支持段落已通过本机原文校验；核对的是参考答案支持，不代表题目原始出处。返回原题不改作答及普通阅读位置。").font(.caption2).foregroundStyle(.secondary)
                } else if loading { ProgressView("正在验证全部依据段落…") }
                else { Text(status.isEmpty ? "正在准备依据…" : status).font(.caption).foregroundStyle(.orange) }
            } else if loading {
                ProgressView("正在本机查找同版本候选段落…")
            } else {
                Text("暂无人工核验依据。").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(candidates.enumerated()),id:\.offset) { _,candidate in
                    Button("查看自动候选 · 第\(candidate.page)页",systemImage:"text.magnifyingglass") { opened=candidate }
                }
                if !candidates.isEmpty {
                    Text("自动候选，待核对：仅匹配题干与参考答案文字，不证明答案正确；未验证印刷页码。仅本机处理，不上传。").font(.caption).foregroundStyle(.orange)
                } else { Text(status.isEmpty ? "未找到可靠候选，不会跳转第1页。" : status).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .task(id: (question.map { $0.id+VerifiedTextbookLinks.fingerprint($0) } ?? "")+TextbookEvidenceSet(links:links).id) {
            loading=true;status="";candidates=[];verifiedReady=false
            if !links.isEmpty {
                do {try TextbookEvidenceSet(links:links).validateLocal();try Task.checkCancellation();verifiedReady=true;loading=false}
                catch {guard !Task.isCancelled else{return};loading=false;status="依据未打开：任一段缺失或原文不符时不提供不完整依据。"+error.localizedDescription}
                return
            }
            guard let question,let store else {loading=false;return}
            do {
                let result=try await LocalTextbookCandidateLookup.candidates(question:question,store:store)
                try Task.checkCancellation()
                candidates=result;loading=false
            } catch is CancellationError {} catch {
                guard !Task.isCancelled else{return}
                loading=false;status=error.localizedDescription
            }
        }
        .sheet(item:$openedSet) { evidence in TextbookEvidenceSetReader(evidence:evidence) }
        .sheet(item:$opened) { link in TextbookOriginalView(citation:link,referenceMode:true).id(link.id+link.paragraphHash) }
    }
}

/// Every segment remains visible while navigating, rather than presenting only
/// the first paragraph as though it supported a multi-part answer alone.
private struct TextbookEvidenceSetReader: View {
    let evidence:TextbookEvidenceSet
    @State private var selected=0
    @State private var ready=false
    @State private var failure=""
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            if ready {
                Text("完整依据包含以下 \(evidence.links.count) 处段落；请结合阅读").font(.headline).padding(.horizontal)
                ForEach(Array(evidence.links.enumerated()),id:\.offset) { index,link in
                    Button {selected=index} label: {
                        Label("\(index+1). 第\(link.page)页 · \(link.heading)\(link.pageNumberInferred == true ? "（页码推定）" : "")",systemImage:selected==index ? "checkmark.circle.fill" : "circle")
                    }.padding(.horizontal)
                }
                Divider()
                TextbookOriginalView(citation:evidence.links[selected],referenceMode:true).id(evidence.links[selected].paragraphHash+String(evidence.links[selected].page))
            } else if !failure.isEmpty {
                Text(failure).foregroundStyle(.orange);Button("返回原题"){dismiss()}
            } else {ProgressView("正在复核完整依据…")}
        }.padding(.top).frame(minWidth:800,minHeight:650)
        .task(id:evidence.id) {ready=false;selected=0;failure="";do {try evidence.validateLocal();try Task.checkCancellation();ready=true} catch {guard !Task.isCancelled else{return};failure="完整依据校验失败，未打开任何段落。"+error.localizedDescription}}
    }
}

import SwiftUI
import MedCoreCore

/// Existing local knowledge entries, displayed read-only after answering.
struct QuestionKnowledgeEntry:View {
    let question:Question
    let store:Store
    @State private var opened=false
    var body:some View {
        Button("关联知识点",systemImage:"link") {opened=true}
            .sheet(isPresented:$opened) {QuestionKnowledgeSheet(question:question,store:store)}
    }
}
private struct QuestionKnowledgeSheet:View {
    let question:Question
    let store:Store
    @Environment(\.dismiss) private var dismiss
    @State private var rows:[LocalKnowledgeMatcher.Match]=[]
    @State private var loading=true
    @State private var error=""
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {Text("本题关联知识点").font(.title2);Spacer();Button("返回原题"){dismiss()}}
            Text("仅阅读现有本机公共/私人知识点，不新建、不自动绑定、不上传。").font(.caption).foregroundStyle(.secondary)
            if loading {ProgressView("正在查找…")}
            else if !error.isEmpty {Text(error).foregroundStyle(.orange)}
            else if rows.isEmpty {Text("暂无可靠匹配。请核对导入版次及章节；对应知识点新增后，下次打开自动重新查找。").foregroundStyle(.secondary)}
            else {ScrollView {LazyVStack(alignment:.leading,spacing:16) {ForEach(rows) { row in
                DisclosureGroup {
                    Text(verbatim:row.point.body).textSelection(.enabled)
                } label: {VStack(alignment:.leading) {Text(verbatim:row.point.title).font(.headline);Text(row.point.isPublic ? "公共知识点 · 只读" : "私人知识点 · 只读").font(.caption);Text(row.reason).font(.caption).foregroundStyle(.secondary)}}
            }}}}
        }.padding(24).frame(minWidth:650,minHeight:480)
        .task(id:question.id+VerifiedTextbookLinks.fingerprint(question)) {
            loading=true;error="";rows=[]
            do {let found=try await LocalKnowledgeLookup.matches(question:question,store:store,resources:[]);try Task.checkCancellation();rows=found;loading=false}
            catch {guard !Task.isCancelled && !(error is CancellationError) else{return};self.error=error.localizedDescription;loading=false}
        }
    }
}

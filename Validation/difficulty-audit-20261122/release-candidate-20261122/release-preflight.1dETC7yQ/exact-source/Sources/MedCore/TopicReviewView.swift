import SwiftUI
import MedCoreCore

struct TopicReviewView: View {
    let store: Store
    let books: [String]
    let initial: String
    let resources: [InstalledResource]
    let open: (String, StudyTopic) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var rows: [StudyTopic] = []
    @State private var error = ""

    var body: some View {
        VStack(alignment:.leading) {
            HStack { Text("考点汇总").font(.headline); Spacer(); Button("关闭"){ dismiss() } }
            Picker("题库",selection:$source) {
                ForEach(books,id:\.self) { book in
                    CatalogLabel(resources.first { $0.displayTitle == book }.map { $0.subjectTitle + " · " + ChapterDirectory.title($0) } ?? book).tag(book)
                }
            }
            List(rows) { point in
                Button { open(source,point) } label: {
                    HStack { CatalogLabel(point.name); CatalogLabel(point.chapter).font(.caption).foregroundStyle(.secondary); Spacer(); Text("\(point.count) 题") }.contentShape(Rectangle())
                }.buttonStyle(HoverButtonStyle())
            }
            if rows.isEmpty { Text(error.isEmpty ? "当前题库暂无关联考点" : error).foregroundStyle(.secondary) }
        }.padding().frame(width:550,height:440)
        .onAppear { source = books.contains(initial) ? initial : books.first(where: { book in resources.contains { $0.displayTitle == book && $0.questionCount > 0 } }) ?? books.first ?? "" }
        .task(id:source) {
            rows=[];error=""
            guard !source.isEmpty else {return}
            do { let result = try await store.topics(textbook:source); if !Task.isCancelled { rows=result } } catch { self.error=error.localizedDescription }
        }
    }
}

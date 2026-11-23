import SwiftUI
import MedCoreCore

struct SearchCompletions: View {
    @Binding var query: String
    let context: String
    let focused: Bool
    @AppStorage("search.remember") private var enabled = true
    @AppStorage(SearchHistory.key) private var saved = Data()
    private var recent: [String] { (try? JSONDecoder().decode([String].self, from: saved)) ?? [] }
    private var candidates: [String] {
        if query.isEmpty { return Array(recent.prefix(3)) }
        return MedicalSearch.suggestions(query, context: context).filter { $0 != query }
    }
    var body: some View {
        if focused || !query.isEmpty {
            let words = candidates
            if !words.isEmpty || !recent.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        if !recent.isEmpty {
                            Menu {
                                ForEach(recent, id: \.self) { term in
                                    Button("删除“" + term + "”") { SearchHistory.remove(term) }
                                }
                                Divider()
                                Button("清空搜索历史") { SearchHistory.remove() }
                            } label: { Image(systemName:"clock.arrow.circlepath") }
                                .accessibilityLabel("移除这条搜索历史")
                            .fixedSize().help("管理搜索历史")
                        }
                        ForEach(words,id: \.self) { term in
                            Button(term) { query = term; remember(term) }.controlSize(.small)
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
        Color.clear.frame(height: 0).task(id: query) {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, term.count <= 100 else { return }
            let revision = UserDefaults.standard.string(forKey: SearchHistory.revision)
            do { try await Task.sleep(for: .seconds(1.5)); guard revision == UserDefaults.standard.string(forKey: SearchHistory.revision) else { return }; remember(term) } catch {}
        }
    }
    private func remember(_ term: String) {
        guard enabled else { return }
        if let data = try? JSONEncoder().encode(Array(([term] + recent.filter { $0 != term }).prefix(12))) { saved = data }
    }
}

import SwiftUI

struct RemovalRow: Identifiable {
    let id: String
    let title: String
}

struct BatchRemovalView: View {
    let title: LocalizedStringKey
    let load: () async throws -> [RemovalRow]
    let remove: (Set<String>) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [RemovalRow] = []
    @State private var selection: Set<String> = []
    @State private var busy = true
    @State private var confirming = false
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            HStack {
                Button("全选") { selection = Set(rows.map(\.id)) }.disabled(rows.isEmpty)
                Button("取消选择") { selection.removeAll() }.disabled(selection.isEmpty)
                Spacer()
                Text(verbatim: "\(selection.count) / \(rows.count)").monospacedDigit()
            }
            List(rows, selection: $selection) { row in
                HStack {
                    Button {
                        if !selection.insert(row.id).inserted { selection.remove(row.id) }
                    } label: {
                        Image(systemName: selection.contains(row.id) ? "checkmark.square.fill" : "square")
                    }.buttonStyle(PointerButtonStyle(.borderless)).accessibilityLabel(Text(verbatim: row.title))
                    Text(verbatim: row.title).lineLimit(2)
                }.tag(row.id)
            }
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(.red) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("删除…", role: .destructive) { confirming = true }.disabled(selection.isEmpty)
            }
        }.padding().frame(minWidth: 460, minHeight: 350)
        .disabled(busy).interactiveDismissDisabled(busy)
        .task {
            do { rows = try await load() } catch { self.error = error.localizedDescription }
            busy = false
        }
        .alert("删除所选项目？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                busy = true
                Task {
                    do { try await remove(selection); dismiss() }
                    catch { self.error = error.localizedDescription }
                    busy = false
                }
            }
        } message: { Text(verbatim: "\(selection.count) / \(rows.count)") }
    }
}

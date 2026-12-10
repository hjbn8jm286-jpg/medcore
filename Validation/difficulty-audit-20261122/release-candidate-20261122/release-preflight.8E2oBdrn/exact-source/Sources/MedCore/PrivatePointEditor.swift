import SwiftUI
import MedCoreCore

struct PrivatePointEditor: View {
    @State var point: KnowledgePoint
    let store: Store
    let onSave: (KnowledgePoint) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingBody: Bool
    @State private var saving = false
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑私人知识点").font(.headline)
            TextField("标题", text: $point.title)
            StudyTextEditor(text: $point.body).focused($editingBody)
                .accessibilityLabel("正文").frame(minHeight: 180)
            KnowledgeBinding(point: $point, store: store)
            CommunitySubmission(kind: "knowledge") {
                try point.validate()
                return try JSONEncoder().encode(["title":point.title,"body":point.body,"textbook":point.textbook,"chapter":point.chapter])
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                NoteActions(title: point.title, context: point.chapter, text: $point.body)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.studyShortcut("保存知识点").buttonStyle(PointerButtonStyle(.borderedProminent))
                    .disabled(point.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              point.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.textFieldStyle(.roundedBorder).padding(20).frame(minWidth: 520, minHeight: 360)
        .disabled(saving).interactiveDismissDisabled(saving)
        .onAppear { editingBody = true }
    }
    private func save() {
        guard !saving else { return }
        saving = true
        let value = point
        Task {
            do {
                try await store.saveKnowledge(value)
                onSave(value)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}

import MedCoreCore
import SwiftUI

struct PersonalControls: View {
    let store: Store
    let question: Question
    @State private var source = ""
    @State private var rightsConfirmed = false
    @State private var draftID: String?
    @State private var value = Store.Annotation()
    @State private var error: String?
    @State private var saved = false
    var body: some View {
        DisclosureGroup("个人管理") {
            VStack(alignment: .leading) {
                HStack {
                    Toggle("收藏", isOn: $value.favorite)
                    Toggle("已掌握", isOn: $value.mastered)
                    Button("加入错题本") { Task { do { try await store.addMistake(question.id); saved = true } catch { self.error = error.localizedDescription } } }
                }.toggleStyle(.checkbox)
                StudyTextEditor(text: $value.note).frame(height: 65).border(.separator)
                HStack {
                    Button("保存备注与状态") { Task { do { try await store.saveAnnotation(question.id, value: value); saved = true } catch { self.error = error.localizedDescription } } }
                    if saved { Text("已保存到本机").font(.caption).foregroundStyle(.secondary) }
                }
                if question.textbook.hasPrefix("私人 · ") {
                    PrivateContributionControl(question: question, store: store)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
        }.task(id: question.id) {
            do { value = try await store.annotation(question.id) } catch { self.error = error.localizedDescription }
        }
    }
}

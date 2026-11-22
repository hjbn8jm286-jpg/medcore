import SwiftUI

struct KnowledgeSourceBar<Search: View>: View {
    @Binding var publicLayer: Bool
    @ViewBuilder var search: () -> Search

    private var picker: some View {
        Picker("知识点来源", selection: $publicLayer) {
            Text("公共 · 只读").tag(true)
            Text("私人 · 导入与自写").tag(false)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                picker
                HStack { search() }.frame(minWidth: 180)
            }
            VStack(alignment: .leading, spacing: 6) {
                picker
                HStack { search() }
            }
        }
    }
}

import SwiftUI

public struct StudyTextEditor: View {
    @Binding private var text: String
    @AppStorage("study.editor.pointSize") private var size = 14
    public init(text: Binding<String>) { _text = text }
    public var body: some View { TextEditor(text: $text).font(.system(size: CGFloat(size))) }
}

public struct EditorSizeSetting: View {
    @AppStorage("study.editor.pointSize") private var size = 14
    private let title: String
    public init(title: String = "输入字号") { self.title = title }
    public var body: some View {
        Stepper(value: $size, in: 11...32) {
            HStack { Text(verbatim: title); Text(verbatim: "\(size) pt").monospacedDigit().font(.system(size: CGFloat(size))) }
        }
    }
}

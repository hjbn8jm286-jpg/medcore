import SwiftUI
import MedCoreCore
import UniformTypeIdentifiers

struct PaperOutput: View {
    @AppStorage(StudyLanguage.preference) private var interfaceLanguage = "zh-Hans"
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, interfaceLanguage) }
    private var presentation: String { paper.presentationDocument(teacher: teacher, language: interfaceLanguage) }
    let paper: FixedExam
    @State private var teacher = false
    @State private var busy = false
    @State private var exportedURL: URL?
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Toggle(ui("教师版"), isOn: $teacher)
                Button(ui("打开 PDF")) {
                    do { exportedURL = try DocumentBridge.openPDF(text: presentation, name: teacher ? ui("教师版") : ExportPresentation.text("学生版", language: interfaceLanguage)) }
                    catch { self.error = error.localizedDescription }
                }
                Button(ui("Word / WPS…")) { Task { await export("docx", edit: true) } }
                Menu(ui("导出本卷…")) {
                    ForEach(["png"] + DocumentBridge.exportExtensions + QuestionExchange.Format.allCases.map(\.rawValue) + StructuredExport.extensions, id: \.self) { ext in
                        Button(ext.uppercased()) { Task { await export(ext) } }
                    }
                }
                Button(ui("打印试卷")) { NativePrint.run(title: paper.rules.name, text: presentation) }
            }.disabled(busy)
            if let exportedURL { SystemFileActions(url: exportedURL) }
            if let error { Text(verbatim: error).foregroundStyle(.secondary) }
        }
    }
    private func export(_ ext:String,edit:Bool=false) async {
        if ext == "png" {
            guard !busy else { return }
            busy = true
            defer { busy = false }
            do {
                if let first = try await NativePanels.exportImages(paper.items.map { ExchangeQuestion(question: $0.question) }, teacher: teacher, language: interfaceLanguage) { exportedURL = first }
            } catch { self.error = error.localizedDescription }
            return
        }
        guard let url=await NativePanels.save(name:ExportPresentation.text("MedCore试卷", language: interfaceLanguage)+"."+ext,types:[UTType(filenameExtension:ext) ?? .data]) else{return}
        let rows=paper.items.map { ExchangeQuestion(question: $0.question) }
        do {
            if ext=="txt" { try paper.document(teacher: teacher).write(to:url,atomically:true,encoding:.utf8) } else if let format=QuestionExchange.Format(rawValue:ext) {
                let version=teacher
                let data=try await Task.detached{try QuestionExchange.encode(rows,format:format,teacher:version)}.value
                try data.write(to:url,options:.atomic)
            } else if StructuredExport.extensions.contains(ext) { try StructuredExport.encode(rows,extension:ext,teacher:teacher).write(to:url,options:.atomic) }else{try DocumentBridge.write(presentation,to:url,language:interfaceLanguage)}
            exportedURL=url
            if edit { try await DocumentEditor.open(url) }
        }catch{self.error=error.localizedDescription}
    }
}

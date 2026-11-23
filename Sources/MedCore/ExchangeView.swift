import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MedCoreCore

struct ExchangeView: View {
    @AppStorage(StudyLanguage.preference) private var language="zh-Hans"
    private func ui(_ key:String)->String {InterfaceLanguage.text(key,language)}
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    var refreshID = UUID()
    var homeRequest: UUID? = nil
    let request: WorkspaceCommand?
    let token: UUID
    @Binding var incomingFiles: [URL]
    let store: Store
    let textbook: String
    let mistakes: Bool
    let onImport: () -> Void
    let openImportedQuestion: (Question) -> Void
    @State private var receipt: PrivateImportReceipt?
    @State private var importEdition = ""
    @State private var importChapter = ""
    private struct Draft {
        let text: String
        let source: String
    }
    @State private var draftSource = ""
    @State private var draftRevision = 0
    var embedded = false
    var isActive = true
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DocumentEditor.preferenceKey) private var preferredEditor = ""
    private enum TransferMode: String, CaseIterable { case importing = "导入题目", exporting = "导出与编辑", printing = "打印与共享" }
    @State private var mode = TransferMode.importing
    @State private var editQueue = false
    @AppStorage("review.model.DeepSeek") private var deepSeekModel = ""
    @State private var aiDraft: String?
    @State private var pdfBook: PDFQuizBook?
    @State private var pdfTitle = ""
    @State private var makePDFBank = false
    @State private var cameraOpen = false
    @State private var draftsPending: [Draft] = []
    @State private var validation = [String]()
    @State private var dropTarget = false
    @State private var editors: [EditorApplication] = []
    @State private var exportedURL: URL?
    @State private var sharedText = ""
    @State private var documentText = ""
    @State private var showTextPreview = false
    @State private var documentFormat = "docx"
    @State private var preview: [ExchangeQuestion] = []
    @State private var format = "json"
    @State private var teacher = true
    @State private var busy = false
    @State private var message = ""
    @State private var error: String?
    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(ui("文件工作台")).font(.title2.bold())
                    }
                    Spacer()
                    Button(embedded ? "返回学习" : "关闭") { closeWorkspace() }.disabled(busy)
                }
                if !incomingFiles.isEmpty {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                CatalogLabel("待导入文件").font(.headline)
                                Text(verbatim: incomingFiles.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                Button("编辑") { editQueue = true }.disabled(busy)
                            }
                            ForEach(incomingFiles, id: \.self) { url in queueRow(url) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    modePicker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
                    modePicker.pickerStyle(.menu)
                }
                if mode != .importing {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 12) {
                            LabeledContent("输出范围") { VStack(alignment: .trailing, spacing: 4) { CatalogLabel(textbook.isEmpty ? "请先选择教材" : textbook).multilineTextAlignment(.trailing); if mistakes { Text("错题本") } } }
                            ViewThatFits(in: .horizontal) {
                                versionPicker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
                                versionPicker.pickerStyle(.menu)
                            }
                        }.padding(8)
                    }
                }
                switch mode {
                case .importing: importPanel
                case .exporting: exportPanel
                case .printing: printPanel
                }
                if busy { HStack(spacing: 10) { ProgressView().controlSize(.small); Text(ui("正在处理，请稍候…")).foregroundStyle(.secondary) } }
                if !message.isEmpty { Label(CatalogLanguage.current(message), systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }

                if let exportedURL {
                    Divider()
                    Text("最近输出").font(.headline)
                    SystemFileActions(url: exportedURL)
                    if !sharedText.isEmpty { SystemTextShare(text: sharedText) }
                }
            }.padding(28).frame(maxWidth: 920, alignment: .leading).frame(maxWidth: .infinity, alignment: .top)
        }
        .onChange(of: draftRevision) { if isActive && showTextPreview { proxy.scrollTo("currentImportDraft", anchor: .top) } }
        .onChange(of: showTextPreview) { if isActive && !showTextPreview && receipt != nil { proxy.scrollTo("importReceipt", anchor: .center) } }
        }
        .id(homeRequest)
        .frame(idealWidth: embedded ? nil : 780, maxWidth: .infinity, idealHeight: embedded ? nil : 740, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .onChange(of: homeRequest) { mode = .importing }
        .onChange(of: token) {
            guard isActive, !busy else { return }
            switch request {
            case .open: mode = .importing; chooseFile()
            case .importing: mode = .importing
            case .exporting: mode = .exporting
            case .printQuestions: mode = .printing; output(printing: true)
            default: break
            }
        }
        .sheet(isPresented: $editQueue) {
            BatchRemovalView(title: "待导入文件", load: {
                var seen = Set<URL>()
                return incomingFiles.filter { seen.insert($0).inserted }.map { RemovalRow(id: $0.absoluteString, title: $0.lastPathComponent) }
            }, remove: { ids in incomingFiles.removeAll { ids.contains($0.absoluteString) } })
        }
        .sheet(isPresented:$cameraOpen) { QuestionCamera { data in
            recognizeImage(data, source: CatalogLanguage.current("拍照录题"))
        } }
        .task(id:refreshID) { editors = DocumentEditor.applications() }
        .alert(ui("操作未完成"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好") { error = nil } } message: { Text(verbatim:ImportDiagnosticPresentation.message(error ?? "",language:language)) }
    }
    private var modePicker: some View {
        Picker("操作", selection: $mode) {
            ForEach(TransferMode.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
        }
    }
    private var versionPicker: some View {
        Picker("内容版本", selection: $teacher) {
            Text("学生版 · 无答案").tag(false)
            Text("教师版 · 含解析").tag(true)
        }
    }
    private func queueRow(_ url: URL) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                queueFilename(url).lineLimit(1).frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                queueActions(url).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 7) {
                queueFilename(url).lineLimit(2)
                queueActions(url)
            }
        }.padding(.vertical, 3)
    }
    private func queueFilename(_ url: URL) -> some View {
        Label { Text(verbatim: url.lastPathComponent).truncationMode(.middle) } icon: { Image(systemName: "doc") }
            .help(Text(verbatim: url.lastPathComponent))
            .accessibilityLabel(Text(verbatim: url.lastPathComponent))
    }
    private func queueActions(_ url: URL) -> some View {
        HStack(spacing: 8) {
            Button(ui("预览导入")) {
                mode = .importing
                batch([url])
                incomingFiles.removeAll { $0 == url }
            }.disabled(busy)
            Button("移除") { incomingFiles.removeAll { $0 == url } }
        }
    }
    @ViewBuilder private var importActions: some View {
        Button(ui("批量选择文件或图片…")) { chooseFile() }.buttonStyle(PointerButtonStyle(.borderedProminent))
        Button("粘贴题目") { pasteMaterial() }
        Button("拍照录题") { cameraOpen = true }
    }
    private var importPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            ImportEditionPicker(selection:$importEdition,chapter:$importChapter).disabled(busy)
            VStack(spacing: 14) {
                Image(systemName: "doc.badge.arrow.up").font(.system(size: 34, weight: .light)).foregroundStyle(Color.accentColor)
                Text("拖入题库或文档").font(.title3.weight(.medium))
                Text("Word、PDF、RTF、TXT、JSON、JSONL、CSV、TSV、GIFT、Parquet、PB、TeX、Markdown").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ViewThatFits(in: .horizontal) {
                    HStack { importActions }.fixedSize(horizontal: true, vertical: false)
                    VStack(spacing: 8) { importActions }
                }.disabled(busy)
                Text("每批最多 100,000 题、64 MB · 图片先校对，确认后写入私人题库").font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(30).background(Color.accentColor.opacity(dropTarget ? 0.08 : 0.025), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [5])))
                .dropDestination(for: URL.self) { urls, _ in
                    guard !busy, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
                    batch(urls); return true
                } isTargeted: { dropTarget = $0 }
            HStack {
                Image(systemName: "text.alignleft")
                Text("将题目文字拖到这里，或点击输入")
                Spacer()
            }
            .padding(8).contentShape(Rectangle())
            .onTapGesture { if !busy { showTextPreview = true } }
            .dropDestination(for: String.self) { texts, _ in
                guard !busy, !texts.isEmpty else { return false }
                addDraft(texts.joined(separator: "\n"), source: ""); return true
            }
            if let receipt {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: CatalogLanguage.current("导入 %lld 题，跳过 %lld 道重复题。", receipt.inserted, receipt.duplicates))
                        Text(verbatim: receipt.textbook).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(ui(receipt.inserted == 0 ? "查看已有题目" : "查看刚导入的题")) {
                        Task {
                            do {
                                guard let q = try await store.page(textbook: receipt.textbook, after: receipt.localID-1).first,
                                      q.localID == receipt.localID else { throw ExchangeError.invalid("该题已移除。") }
                                openImportedQuestion(q)
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(busy)
                }.id("importReceipt")
            }
            if smartEnabled { Button("教材 PDF 出题") {
                Task {
                    guard let url = await NativePanels.open(types:[.pdf]) else { return }
                    busy = true
                    defer { busy = false }
                    do {
                        pdfBook = try await Task.detached(priority: .userInitiated) { try PDFQuizBook.load(url) }.value
                        pdfTitle = url.deletingPathExtension().lastPathComponent
                        makePDFBank = true
                    } catch { self.error = error.localizedDescription }
                }
            }.disabled(busy).sheet(isPresented: $makePDFBank) {
                if let pdfBook { PDFQuizImport(book: pdfBook, title: pdfTitle, store: store, onImport: onImport) }
            } }
            Button("获取 Word 模板") { documentOutput(edit: false, templateOnly: true) }.disabled(busy)
            if !validation.isEmpty {
                DisclosureGroup(InterfaceLanguage.format("文件校验结果（%lld）",language,validation.count)) {
                    ScrollView { LazyVStack(alignment:.leading) { ForEach(Array(validation.enumerated()),id:\.offset) { _, line in Text(line).textSelection(.enabled) } } }.frame(maxHeight:180)
                }
            }
            if showTextPreview {
                HStack {
                    Text(ui("校正文档内容")).font(.headline)
                    Text(verbatim: draftSource).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if !draftsPending.isEmpty { Text(verbatim:InterfaceLanguage.format("待处理 %lld 份",language,1+draftsPending.count)).font(.caption) }
                }.id("currentImportDraft")
                Text("题干和选项即可入库。可在选项下写「答案：B」或「答案：AC」，未填答案的题可稍后补录。").font(.caption).foregroundStyle(.secondary)
                StudyTextEditor(text: $documentText).disabled(busy).frame(height: 200).padding(8).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button(ui("一键加入私人题库")) { importDraft(immediately: true) }
                        .buttonStyle(PointerButtonStyle(.borderedProminent)).keyboardShortcut(.return, modifiers: .command)
                    Button(ui("加入本批预览")) { importDraft(immediately: false) }
                    if smartEnabled { Button("整理识别稿") { organizeDraft() } }
                }.disabled(busy || documentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if smartEnabled, let aiDraft {
                    Text("DeepSeek 整理结果").font(.headline)
                    ScrollView { Text(verbatim: aiDraft).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 180)
                    HStack {
                        Button("采用整理结果") { documentText = aiDraft; self.aiDraft = nil }
                        Button("保留原稿") { self.aiDraft = nil }
                    }
                }
                Button("移除此识别稿") { advanceDraft() }.disabled(busy)
            }
            if !preview.isEmpty {
                HStack { Text(verbatim:InterfaceLanguage.format("待导入 %lld 题",language,preview.count)).font(.headline); Spacer(); Button(ui("确认导入")) { commit() }.buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(busy) }
                List(Array(preview.prefix(30).enumerated()), id: \.offset) { index, q in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(index + 1). \(q.prompt)").lineLimit(2)
                        HStack { CatalogLabel(q.textbook); CatalogLabel(q.kind ?? "单选"); Text(verbatim:NavigationInterfaceTranslations.difficultyLabel(q.difficulty ?? 1, language)) }
                            .font(.caption).foregroundStyle(.secondary)
                            .help(IntelliLevel.assess(prompt: q.prompt, options: q.options, kind: q.kind ?? "单选").reasonText)
                    }.padding(.vertical, 4)
                }.frame(height: 240)
                Text("展示前 30 题；重复题干在入库时跳过，已有题目保持不变。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var exportPanel: some View {
        VStack(alignment: .leading, spacing: 20) {
            GroupBox {
                VStack(alignment: .leading, spacing: 14) {
                    Label("文档与编辑", systemImage: "doc.text").font(.headline)
                    ViewThatFits(in: .horizontal) {
                        HStack { documentPicker; exportDocumentActions }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 8) {
                            documentPicker
                            ViewThatFits(in: .horizontal) {
                                HStack { exportDocumentActions }.fixedSize(horizontal: true, vertical: false)
                                VStack(alignment: .leading, spacing: 6) { exportDocumentActions }
                            }
                        }
                    }.disabled(busy || textbook.isEmpty)
                    Button("导入到 ClassroomLens 课堂笔记") { documentOutput(edit: false, classroom: true) }
                        .disabled(busy || textbook.isEmpty)
                    DisclosureGroup("编辑器设置") {
                    Picker("常用编辑器", selection: $preferredEditor) {
                        Text("系统默认应用").tag("")
                        ForEach(editors) { editor in Text(editor.name).tag(editor.id) }
                        if !preferredEditor.isEmpty && !editors.contains(where: { $0.id == preferredEditor }) { Text("手动选择的编辑器").tag(preferredEditor) }
                    }.frame(maxWidth: 400)
                    Button("选择其他编辑器…") { if let editor = DocumentEditor.choose() { preferredEditor = editor.id; if !editors.contains(where: { $0.id == editor.id }) { editors.append(editor) } } }.disabled(busy)
                    }
                }.padding(10)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 14) {
                    Label("题目数据交换", systemImage: "arrow.left.arrow.right").font(.headline)
                    HStack {
                        Picker("数据格式", selection: $format) { ForEach(QuestionExchange.Format.allCases.map(\.rawValue) + StructuredExport.extensions, id: \.self) { Text($0.uppercased()).tag($0) } }.frame(maxWidth: 240)
                        Spacer()
                        Button("导出题目…") { output(printing: false) }.disabled(busy || textbook.isEmpty)
                    }
                    Text("JSON 教师版保留答案与解析，可重新导入；私人学习记录完整备份请前往个人管理。").font(.caption).foregroundStyle(.secondary)
                }.padding(10)
            }
        }
    }
    private var documentPicker: some View {
        Picker("文档格式", selection: $documentFormat) {
            ForEach(DocumentBridge.exportExtensions + ["png"], id: \.self) { ext in Text(ext.uppercased()).tag(ext) }
        }.frame(maxWidth: 240)
    }
    @ViewBuilder private var exportDocumentActions: some View {
        Button("导出文档…") { documentOutput(edit: false) }.buttonStyle(PointerButtonStyle(.borderedProminent))
        Button("打开 PDF") { documentOutput(edit: false, openPDF: true) }
        Button("一键编辑") { documentOutput(edit: true) }
    }
    private var printPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("原生打印", systemImage: "printer").font(.headline)
            Text("按上方范围与内容版本输出，打印面板可选择打印机、纸张或保存为 PDF。").font(.callout).foregroundStyle(.secondary)
            Button("打开 PDF"){documentOutput(edit:false,openPDF:true)}.disabled(busy || textbook.isEmpty)
            Button("打开打印面板…") { output(printing: true) }.buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(busy || textbook.isEmpty)
            Divider()
            Label("发送到其他应用", systemImage: "square.and.arrow.up").font(.headline)
            Text("先导出文件，即可共享到系统提供的备忘录、隔空投送、邮件、信息等目标，也能用其他应用打开。").font(.callout).foregroundStyle(.secondary)
            if exportedURL == nil { Button("先去导出文档") { mode = .exporting } }
        }
    }
    private func closeWorkspace() {
        if let onClose { onClose() } else { dismiss() }
    }
    private func documentOutput(edit: Bool, templateOnly: Bool = false, openPDF: Bool = false, classroom: Bool = false) {
        busy = true
        Task {
            do {
                var rows: [ExchangeQuestion] = []; var cursor: Int64 = 0
                if templateOnly { rows = [ExchangeQuestion(textbook: "填写教材", prompt: "填写题干", options: ["选项一", "选项二"], answer: 0, explanation: "填写解析")] }
                else {
                    while true {
                        let page = try await store.page(textbook: textbook, after: cursor, mistakes: mistakes)
                        if page.isEmpty { break }
                        rows += page.map { ExchangeQuestion(question: $0) }
                        guard rows.count <= 10_000 else { throw ExchangeError.invalid("文档输出单次上限 10000 题。") }
                        cursor = page.last!.localID
                    }
                }
                guard !rows.isEmpty else { throw ExchangeError.invalid("当前范围没有题目。") }
                if classroom {
                    defer { busy = false }
                    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "local.classroomlens.app"),
                          let types = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]],
                          types.contains(where: { ($0["CFBundleURLSchemes"] as? [String])?.contains("classroomlens") == true }) else {
                        throw ExchangeError.invalid("请安装支持课堂笔记导入的 ClassroomLens。")
                    }
                    let token = UUID().uuidString
                    let board = NSPasteboard(name: .init("MedCore.ClassroomLens." + token))
                    guard board.setString(DocumentBridge.template(rows, teacher: teacher), forType: .string) else {
                        board.releaseGlobally()
                        throw ExchangeError.invalid("无法传递课堂笔记。")
                    }
                    do {
                        _ = try await NSWorkspace.shared.open([URL(string: "classroomlens://import-note/" + token)!], withApplicationAt: app, configuration: .init())
                        message = "已发送至 ClassroomLens 课堂笔记。"
                    } catch { board.releaseGlobally(); throw error }
                    return
                }
                let ext = openPDF ? "pdf" : edit || templateOnly ? "docx" : documentFormat
                if ext == "png" {
                    defer { busy = false }
                    if let first = try await NativePanels.exportImages(rows, teacher: teacher, language:language) {
                        exportedURL = first
                        sharedText = ""
                        message = first.deletingLastPathComponent().lastPathComponent
                    }
                    return
                }
                if openPDF { exportedURL = try DocumentBridge.openPDF(text:ExportPresentation.questions(rows,teacher:teacher,language:language),name:textbook);busy=false;return }
                if let url = await NativePanels.save(name: "MedCore.\(ext)", types: [UTType(filenameExtension: ext) ?? .data]) {
                    try DocumentBridge.write(DocumentBridge.template(rows, teacher: templateOnly || teacher), to: url, language:edit || templateOnly ? "zh-Hans":language)
                    exportedURL = url
                    sharedText = DocumentBridge.template(rows, teacher: templateOnly || teacher)
                    NSDocumentController.shared.noteNewRecentDocumentURL(url)
                    message = "文档已保存。外部编辑后的文件需重新导入并预览确认。"
                    if edit { try await DocumentEditor.open(url, bundleID: preferredEditor) }
                }
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image] + (DocumentBridge.extensions + QuestionExchange.Format.allCases.map(\.rawValue)).compactMap { UTType(filenameExtension:$0) }
        Task { if await panel.begin() == .OK { batch(panel.urls) } }
    }

    private func batch(_ urls: [URL]) {
        guard !busy else { return }
        busy = true; validation = []; message = ""
        Task {
            defer { busy = false }
            var total = 0, rows = preview, drafts = [Draft]()
            var seen = Set(rows.map { ($0.textbook.hasPrefix("私人 · ") ? $0.textbook : "私人 · " + $0.textbook) + "/" + $0.contentHash })
            for url in urls {
                do {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    total += try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                    guard total <= 64_000_000 else { throw ExchangeError.invalid("超过 64 MB 批次容量") }
                    let ext = url.pathExtension.lowercased()
                    var parsed: [ExchangeQuestion]
                    if UTType(filenameExtension:ext)?.conforms(to:.image) == true {
                        let text = try await Task.detached { try QuestionOCR.recognize(Data(contentsOf:url,options:.mappedIfSafe)) }.value
                        drafts.append(Draft(text: text, source: url.lastPathComponent)); validation.append(url.lastPathComponent + " · " + CatalogLanguage.current("OCR 待校正")); continue
                    } else if let format = QuestionExchange.Format(rawValue:ext), format != .txt {
                        parsed = try await Task.detached { try QuestionExchange.decode(Data(contentsOf:url,options:.mappedIfSafe),format:format) }.value
                    } else if DocumentBridge.extensions.contains(ext) {
                        let text = try DocumentBridge.readText(url)
                        do {
                            let report = try await Task.detached { try DocumentBridge.parseImportText(text) }.value
                            parsed = report.questions; validation += report.warnings.map { url.lastPathComponent + " · " + $0 }
                        } catch { drafts.append(Draft(text: text, source: url.lastPathComponent)); validation.append(url.lastPathComponent + " · " + CatalogLanguage.current(error.localizedDescription)); continue }
                    } else { throw ExchangeError.invalid("格式无法识别") }
                    guard rows.count + parsed.count <= 100_000 else { throw ExchangeError.invalid("超过十万题批次容量") }
                    let candidates = parsed
                    let keys = await Task.detached { candidates.map { ($0.textbook.hasPrefix("私人 · ") ? $0.textbook : "私人 · " + $0.textbook) + "/" + $0.contentHash } }.value
                    var duplicates = 0
                    for (key,row) in zip(keys,parsed) {
                        if seen.insert(key).inserted { rows.append(row) } else { duplicates += 1 }
                    }
                    validation.append(CatalogLanguage.current("%@ · 通过 %lld 题 · 批内重复 %lld 题", url.lastPathComponent, parsed.count - duplicates, duplicates))
                } catch { validation.append(url.lastPathComponent + " · " + CatalogLanguage.current("跳过") + " · " + CatalogLanguage.current(error.localizedDescription)) }
            }
            preview = rows
            for draft in drafts { addDraft(draft.text, source: draft.source) }
            if drafts.isEmpty { message = CatalogLanguage.current("已检查 %lld 个文件，可入库 %lld 题。", urls.count, rows.count) }
        }
    }
    private func importDraft(immediately: Bool) {
        guard !busy else { return }
        let input = documentText
        busy = true
        Task {
            defer { busy = false }
            do {
                let rows = try await Task.detached {
                    try DocumentBridge.parsePrivateDraft(input)
                }.value
                if immediately {
                    try await saveRows(rows)
                } else {
                    guard preview.count + rows.count <= 100_000 else { throw ExchangeError.invalid("超出本批容量。") }
                    preview += rows
                }
                advanceDraft()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func organizeDraft() {
        guard !busy else { return }
        let input = documentText
        busy = true
        Task {
            defer { busy = false }
            do { aiDraft = try await RubricReview.organizeCapture(input, model: deepSeekModel) }
            catch { self.error = error.localizedDescription }
        }
    }
    private func recognizeImage(_ data: Data, source: String) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let text = try await Task.detached { try QuestionOCR.recognize(data) }.value
                addDraft(text, source: source)
            } catch { self.error = error.localizedDescription }
        }
    }
    private func pasteMaterial() {
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            batch(urls)
        } else if let data = board.data(forType: .png) ?? board.data(forType: .tiff) {
            recognizeImage(data, source: CatalogLanguage.current("粘贴题目"))
        } else if let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            addDraft(text, source: CatalogLanguage.current("粘贴题目"))
        } else { error = "请先复制题目文字或图片。" }
    }
    private func saveRows(_ rows: [ExchangeQuestion]) async throws {
        receipt = try await store.importQuestionsWithReceipt(QuestionEditionContext.prepare(rows,selection:importEdition,chapter:importChapter))
        message = ""
        onImport()
    }
    private func addDraft(_ text: String, source: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if showTextPreview && !documentText.isEmpty { draftsPending.append(Draft(text: text, source: source)) }
        else { documentText = text; draftSource = source; showTextPreview = true; draftRevision += 1 }
    }
    private func advanceDraft() {
        aiDraft = nil
        if draftsPending.isEmpty { documentText = ""; draftSource = ""; showTextPreview = false }
        else { let next = draftsPending.removeFirst(); documentText = next.text; draftSource = next.source; showTextPreview = true; draftRevision += 1 }
    }
    private func commit() {
        busy = true
        Task {
            do { try await saveRows(preview); preview = [] }
            catch { self.error = error.localizedDescription }
            busy = false
        }
    }
    private func output(printing: Bool) {
        busy = true
        Task {
            do {
                var rows: [ExchangeQuestion] = []; var cursor: Int64 = 0
                while true {
                    let page = try await store.page(textbook: textbook, after: cursor, mistakes: mistakes)
                    if page.isEmpty { break }
                    rows += page.map { ExchangeQuestion(question: $0) }
                    guard rows.count <= 10_000 else { throw ExchangeError.invalid("当前范围超过单次 10000 题输出上限，请缩小范围。") }
                    cursor = page.last!.localID
                }
                guard !rows.isEmpty else { throw ExchangeError.invalid("当前范围没有题目。") }
                if printing {
                    NativePrint.run(title: textbook, text: ExportPresentation.questions(rows,teacher:teacher,language:language))
                } else {
                    let items=rows, version=teacher, selectedFormat=format
                    let data = selectedFormat == "txt" ? Data(DocumentBridge.template(items,teacher:version).utf8) : try await Task.detached { if let known = QuestionExchange.Format(rawValue:selectedFormat) { return try QuestionExchange.encode(items,format:known,teacher:version) }; return try StructuredExport.encode(items,extension:selectedFormat,teacher:version) }.value
                    if let url = await NativePanels.save(name: "MedCore-\(CatalogLanguage.current(teacher ? "教师版" : "学生版")).\(format)", types: [UTType(filenameExtension: format) ?? .data]) { try data.write(to: url, options: .atomic); exportedURL = url; sharedText = String(decoding: try QuestionExchange.encode(rows, format: .txt, teacher: teacher), as: UTF8.self); NSDocumentController.shared.noteNewRecentDocumentURL(url); message = CatalogLanguage.current("已导出 %lld 题。", rows.count) }
                }
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

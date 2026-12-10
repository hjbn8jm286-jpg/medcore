import UserNotifications
import AppKit
import PDFKit
import UniformTypeIdentifiers
import CoreText
import MedCoreCore

/// Native document adapters. No browser engine is embedded.
@MainActor enum DocumentBridge {
    static func openPDF(_ rows:[ExchangeQuestion],teacher:Bool)throws->URL {
        try openPDF(text:template(rows,teacher:teacher),name:teacher ? "教师版" : "学生版")
    }
    static func openPDF(text:String,name:String)throws->URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false)
        let url = directory.appendingPathComponent(name+".pdf")
        try write(text,to:url)
        guard NSWorkspace.shared.open(url) else {throw ExchangeError.invalid("无法打开 PDF。")}
        return url
    }
    static let exportExtensions = ["docx","pdf","rtf","doc","odt","html"]
    static let extensions = ["docx", "doc", "rtf", "pdf", "txt"]
    static func readText(_ url: URL) throws -> String {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 64_000_000 else { throw ExchangeError.invalid("文档超过 64 MB，请拆分导入。") }
        if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: url), pdf.pageCount <= 500, let text = pdf.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ExchangeError.invalid("PDF 无可提取文字或超过 500 页；扫描件需 OCR，当前尚未接入。")
            }
            return text
        }
        if url.pathExtension.lowercased() == "doc", let text = try LegacyWordHTML.text(from: Data(contentsOf: url)) { return text }
        if url.pathExtension.lowercased() == "txt" { return try String(contentsOf: url, encoding: .utf8) }
        return try NSAttributedString(url: url, options: [:], documentAttributes: nil).string
    }
    nonisolated static func parseImportText(_ text: String) throws -> ExamImportReport {
        if text.contains("题干："), text.contains("教材："), !text.contains("参考答案与解析") {
            return ExamImportReport(questions: try parseTemplate(text), warnings: [])
        }
        if text.range(of: #"(?m)^\s*(?:参考答案与解析|答案与解析|答案及解析|参考答案)\s*$"#, options: .regularExpression) == nil {
            var inline = text.replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: #"(?m)^\s*(?:正确答案|参考答案|答案)\s*[：:]"#, with: "正确答案：", options: .regularExpression)
            if inline.contains("正确答案：") {
                if inline.range(of: #"(?m)^\s*\d+[、.．]"#, options: .regularExpression) == nil {
                    inline = "1. " + inline.trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: #"^题目\s*[：:]\s*"#, with: "", options: .regularExpression)
                }
                return try InlineChoiceParser.parse(inline, source: "导入复习题", textbook: "导入复习题")
            }
        }
        return try NumberedExamParser.parse(text)
    }
    nonisolated static func parsePrivateDraft(_ text: String) throws -> [ExchangeQuestion] {
        if let report = try? parseImportText(text) { return report.questions }
        return try CapturedChoiceParser.parse(text, textbook: "导入复习题")
    }

    static func parseImport(_ text: String) throws -> ExamImportReport { try parseImportText(text) }
    static func template(_ rows:[ExchangeQuestion],teacher:Bool)->String {QuestionTextTemplate.template(rows,teacher:teacher)}
    nonisolated static func parseTemplate(_ text:String)throws->[ExchangeQuestion] {try QuestionTextTemplate.parseTemplate(text)}
    nonisolated static func htmlDocument(_ text: String, language: String = "zh-Hans") -> String {
        func escape(_ input: String) -> String {
            input.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        let code = InterfaceLanguage.codes.contains(language) ? language : "zh-Hans"
        let lang = code == "zh-Hans" ? "zh-CN" : code
        let title = code == "zh-Hans" ? "MedCore 试题" : ExportPresentation.text("MedCore试卷", language: code)
        return "<!doctype html><html lang=\"\(lang)\"><meta charset=\"utf-8\"><title>\(escape(title))</title><main style=\"white-space:pre-wrap;font:1rem/1.65 system-ui;max-width:52rem;margin:2rem auto\">\(escape(text))</main></html>"
    }
    static func write(_ text: String, to url: URL, language: String = "zh-Hans") throws {
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
        if url.pathExtension.lowercased() == "pdf" {
            let data = NSMutableData()
            var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
            guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw StoreError.invalidInput }
            let framesetter = CTFramesetterCreateWithAttributedString(string)
            var offset = 0
            while offset < string.length {
                context.beginPDFPage(nil)
                let path = CGPath(rect: mediaBox.insetBy(dx: 42, dy: 42), transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
                CTFrameDraw(frame, context)
                let visible = CTFrameGetVisibleStringRange(frame)
                guard visible.length > 0 else { throw StoreError.invalidInput }
                offset += visible.length
                context.endPDFPage()
            }
            context.closePDF(); try (data as Data).write(to: url, options: .atomic)
        } else {
            let type: NSAttributedString.DocumentType
            switch url.pathExtension.lowercased() {
            case "docx": type = .officeOpenXML
            case "rtf": type = .rtf
            case "doc": type = .docFormat
            case "odt": type = .openDocument
            case "html":
                try Data(htmlDocument(text, language: language).utf8).write(to:url,options:.atomic)
                return
            default: throw ExchangeError.invalid("不支持的文档导出格式。")
            }
            let data = try string.data(from: NSRange(location: 0, length: string.length), documentAttributes: [.documentType: type])
            try data.write(to: url, options: .atomic)
        }
    }
    static func openInWord(_ url: URL) throws {
        guard let word = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.Word") else { throw ExchangeError.invalid("本机未安装 Microsoft Word；文档已保存，可用系统默认应用打开。") }
        NSWorkspace.shared.open([url], withApplicationAt: word, configuration: NSWorkspace.OpenConfiguration())
    }
}

extension DocumentBridge {
    static func check() async throws {
        let reminder = await StudyNotifications.dailyRequest(minutes: 20 * 60 + 15)
        guard reminder.identifier == "medcore.review.daily",
              reminder.content.userInfo["destination"] as? String == "mistakes",
              let trigger = reminder.trigger as? UNCalendarNotificationTrigger, trigger.repeats,
              trigger.dateComponents.hour == 20, trigger.dateComponents.minute == 15,
              trigger.nextTriggerDate() != nil else { throw ExchangeError.invalid("本机通知排程检查失败") }
        guard AnswerOptionKey.index(for: "A", modifiers: .shift, count: 4) == 0,
              AnswerOptionKey.index(for: "b", modifiers: [], count: 4) == 1,
              AnswerOptionKey.index(for: "D", modifiers: .capsLock, count: 4) == 3,
              AnswerOptionKey.index(for: "3", modifiers: .numericPad, count: 4) == 2,
              AnswerOptionKey.index(for: "E", modifiers: [], count: 4) == nil,
              AnswerOptionKey.index(for: "c", modifiers: .command, count: 4) == nil,
              AnswerOptionKey.index(for: "a", modifiers: .option, count: 4) == nil else {
            throw ExchangeError.invalid("选项快捷键检查失败")
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreDocumentChecks-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let q = ExchangeQuestion(textbook: "文档测试", prompt: "中文题干与换行\n继续题干", options: ["选项一", "选项二"], answer: 1, explanation: "含中文解析与符号 + −")
        let text = template([q], teacher: true)
        for ext in ["docx", "rtf", "pdf", "doc", "odt"] {
            let url = folder.appendingPathComponent("fixture." + ext)
            try write(text, to: url)
            let read = try readText(url)
            let parsed = try parseTemplate(read)
            guard parsed.count == 1, parsed[0].answer == 1, parsed[0].prompt.contains("中文题干"), parsed[0].explanation.contains("中文解析") else { throw StoreError.invalidInput }
        }
        let scan = folder.appendingPathComponent("ocr-sample.pdf")
        try write("肩关节 关节囊 太阳病", to:scan)
        guard let doc = PDFDocument(url:scan), let image = doc.page(at:0)?.thumbnail(of:NSSize(width:1800,height:2500),for:.mediaBox).tiffRepresentation,
              try QuestionOCR.recognize(image).contains("关节") else { throw ExchangeError.invalid("OCR 试卷图像回归失败") }
        let choiceScan = folder.appendingPathComponent("choice-scan.pdf")
        try write("肩关节练习题\nA. 第一选项\nB. 第二选项", to: choiceScan)
        guard let scanDocument = PDFDocument(url: choiceScan), let scanPage = scanDocument.page(at: 0),
              let raster = scanPage.thumbnail(of: NSSize(width:1800,height:2500), for:.mediaBox).tiffRepresentation else { throw StoreError.invalidInput }
        let capture = try QuestionOCR.recognize(raster)
        let unkeyed = try parsePrivateDraft(capture)
        let keyed = try parsePrivateDraft(capture + "\n答案：B")
        guard unkeyed.count == 1, unkeyed[0].answerIndices == [], keyed.count == 1, keyed[0].answer == 1 else {
            throw ExchangeError.invalid("识别稿选项或题尾答案不匹配：" + capture)
        }
        let store = try Store(directory: folder.appendingPathComponent("test-store"))
        try await checkEditionDirectory(store)
        try await checkSavedExam(store, root: folder)
        try await checkBundledPractice(store)
        try await checkStudyCoaching(in: folder)
        let bank = "私人 · " + unkeyed[0].textbook
        guard try await store.importQuestions(unkeyed) == 1,
              try await store.paper(textbook: bank, count: 1, mistakes: false).isEmpty,
              let pending = try await store.page(textbook: bank).first, pending.needsAnswerKey else { throw StoreError.invalidInput }
        var fresh = unkeyed[0]
        fresh.prompt += "（第二题）"
        let mixedReceipt = try await store.importQuestionsWithReceipt([unkeyed[0], fresh])
        let duplicateReceipt = try await store.importQuestionsWithReceipt([fresh])
        guard mixedReceipt.inserted == 1, mixedReceipt.duplicates == 1, mixedReceipt.localID != pending.localID,
              duplicateReceipt.inserted == 0, duplicateReceipt.duplicates == 1, duplicateReceipt.localID == mixedReceipt.localID,
              try await store.page(textbook: mixedReceipt.textbook, after: mixedReceipt.localID-1).first?.prompt == fresh.prompt else {
            throw ExchangeError.invalid("无法定位本次导入的题目。")
        }
        print("PASS: mixed and duplicate-only imports locate the intended question")
        let completed = try await store.completeAnswerKey(pending, indices: [1])
        guard completed.id == pending.id, completed.answer == 1, !completed.needsAnswerKey,
              try await store.paper(textbook: bank, count: 1, mistakes: false).count == 1 else { throw StoreError.invalidInput }
        try await store.recordAnswer(completed, choice: 1, elapsed: 1)
        print("PASS: raster OCR, optional trailing answer, private import, grading after adding missing key")
        for turns in 1...3 {
            let sideways = try ScanOrientation.corrected(image, turns: turns)
            let upright = try ScanOrientation.corrected(sideways, turns: 4 - turns)
            guard try QuestionOCR.recognize(upright).contains("关节") else { throw StoreError.invalidInput }
        }
        print("PASS: scan orientation and Chinese OCR after all three quarter-turn corrections")
        print("PASS: Vision OCR recognized Chinese anatomy text from rasterized exam page")
        let webURL = folder.appendingPathComponent("fixture.html")
        try write("中文题干 <测试> & 选项", to:webURL)
        let html=try String(contentsOf:webURL,encoding:.utf8)
        guard html.contains("中文题干 &lt;测试&gt; &amp; 选项") else{throw StoreError.invalidInput}
        let longURL = folder.appendingPathComponent("multipage.pdf")
        try write(template(Array(repeating: q, count: 80), teacher: true), to: longURL)
        guard let pdf = PDFDocument(url: longURL), pdf.pageCount > 1 else { throw StoreError.invalidInput }
        for i in [0, pdf.pageCount - 1] {
            guard let page = pdf.page(at: i), let data = page.thumbnail(of: NSSize(width: 700, height: 1000), for: .mediaBox).tiffRepresentation, let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) else { throw StoreError.invalidInput }
            try png.write(to: folder.appendingPathComponent("page-\(i).png"))
        }
        print("PASS: DOCX/RTF/PDF text round trips, template parsing, paginated PDF \(pdf.pageCount) pages")
        let sample = folder.appendingPathComponent("fixture.docx")
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: sample)
        let editors = DocumentEditor.applications(for: sample)
        guard Set(editors.map(\.id)).count == editors.count else { throw StoreError.invalidInput }
        print("Editor discovery: \(editors.map(\.name).joined(separator: ", "))")
        let fileMenu = NSSharingServicePicker(items: [sample]).standardShareMenuItem
        let textMenu = NSSharingServicePicker(items: ["MedCore 分享测试文字"]).standardShareMenuItem
        print("Native integrations: \(apps.count) DOCX handlers; system file/text share menus prepared (\(fileMenu.title), \(textMenu.title)). No data sent.")
        print("Document QA: \(folder.path)")
    }
}

@MainActor enum DocumentCommands {
    static func openExistingWord() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["docx", "doc", "rtf"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try DocumentBridge.openInWord(url) }
        catch {
            let alert = NSAlert(); alert.messageText = "无法使用 Word 打开"; alert.informativeText = error.localizedDescription; alert.runModal()
        }
    }
}

extension DocumentBridge {
    private static func checkStudyCoaching(in folder: URL) async throws {
        let store = try Store(directory: folder.appendingPathComponent("mock-coaching"))
        let pdf = PDFDocument()
        let pages = ["Chapter 1 Test\nMaterial A text.", "Second page sample.", "Chapter 2 Review\nLast page sample."]
        for (index, text) in pages.enumerated() {
            let path = folder.appendingPathComponent("part-\(index).pdf")
            try write(text, to: path)
            guard let page = PDFDocument(url: path)?.page(at: 0) else { throw StoreError.invalidInput }
            pdf.insert(page, at: index)
        }
        let file = folder.appendingPathComponent("combined.pdf")
        guard pdf.write(to: file) else { throw StoreError.invalidInput }
        let book = try PDFQuizBook.load(file)
        let batches = book.batches(in: 1...3)
        guard batches.count == 2, batches[0].chapter == "Chapter 1 Test", batches[1].chapter == "Chapter 2 Review",
              book.batches(in: 2...2).first?.chapter == batches[0].chapter else { throw StoreError.invalidInput }
        let reply = #"[{"kind":"单选","prompt":"Which page?","options":["A","B"],"answerIndices":[1],"explanation":"See material.","quote":"Second page sample."}]"#
        let rows = try batches[0].questions(from: reply, title: "PDF Test", count: 2, kinds: ["单选"])
        guard rows.first?.sourceReference?.contains("p. 2") == true, rows.first?.chapter == batches[0].chapter,
              try batches[1].questions(from: "[]", title: "PDF Test", count: 2, kinds: ["单选"]).isEmpty,
              (try? batches[1].questions(from: reply, title: "PDF Test", count: 2, kinds: ["单选"])) == nil,
              try await store.importQuestions(rows) == 1, try await store.importQuestions(rows) == 0 else { throw StoreError.invalidInput }
        let drills = ["四君子汤","六君子汤","异功散"].map { name in
            var row = ExchangeQuestion(textbook: "教练测试", prompt: name + "测试", options: ["A","B"], answer: 0, explanation: "Test evidence.")
            row.knowledge = name; return row
        }
        let questions = try await store.savePracticeQuiz(drills)
        let feedback = #"{"explanation":"Test","source":"explanation","quote":"Test evidence.","hypothesis":"Possibly confused A and B.","question":"What made you choose B?"}"#
        guard try ObjectiveFeedback.checked(feedback, for: questions[0], selected: [1]).quote == questions[0].explanation,
              try ObjectiveFeedback.checked(feedback.replacingOccurrences(of: "Test evidence.", with: "a fabricated quote"), for: questions[0], selected: [1]).quote == questions[0].explanation,
              try ObjectiveFeedback.checked(feedback, for: questions[0], selected: [0]).hypothesis.isEmpty else { throw StoreError.invalidInput }
        for reference in ["", "原文件未提供解析。"] {
            let source = ExchangeQuestion(textbook: "讲解测试", prompt: "客观题样例" + reference, options: ["甲", "乙"], answer: 1, explanation: reference)
            let stored = try await store.savePracticeQuiz([source])
            let supplemental = try ObjectiveFeedback.checked(feedback, for: stored[0], selected: [])
            guard supplemental.quote == "B. 乙", supplemental.source == "answerKey", supplemental.question.isEmpty else { throw StoreError.invalidInput }
        }
        try await store.answer(questions[0], choice: 1)
        guard try await store.focusedPractice() == nil else { throw StoreError.invalidInput }
        try await store.answer(questions[1], choice: 1)
        guard let drill = try await store.focusedPractice(), drill.topic == "脾胃气虚类方剂", drill.questions.count == 3 else { throw StoreError.invalidInput }
        let shelf = ExamShelf(root: store.folder)
        try shelf.saveFocused(drill); try shelf.saveFocused(drill)
        let papers = try shelf.all(.papers, as: FixedExam.self)
        guard papers.count == 1, papers[0].items.map(\.id) == drill.questions.map(\.id) else { throw StoreError.invalidInput }
        print("PASS: cited error hypothesis and verification question, whole PDF chapter batches and page citations, two distinct errors produce one saved focused exam")
    }

    private static func checkBundledPractice(_ store: Store) async throws {
        try await store.installBundledAnatomyPractice()
        try await store.installBundledAnatomyPractice()
        let resources = try await store.installedResources()
        guard let book = ApprovedTextbook.books["人体解剖学"]?.first(where: { $0.isbn == "9787524700302" }),
              let pack = resources.first(where: { $0.chapterTitle == "标本与应用练习" }),
              editionMatches(pack, book), !pack.developmentOnly, pack.questionCount >= 100 else { throw StoreError.invalidInput }
        let rows = try await store.page(textbook: pack.displayTitle)
        guard rows.count == 10, rows.allSatisfy({ $0.sourceReference?.contains("原图") == true }),
              rows.prefix(8).map({ ExchangeQuestion(question: $0).displayAnswer }) == ["C","B","D","C","A","B","D","A、C、E"],
              rows.suffix(2).map({ $0.scoringPoints?.count }) == [4,3] else { throw StoreError.invalidInput }
        let sections = ["第三节 关节学","第四节 肌学","第二节 消化管","第三节 肺","第三节 输尿管",
                        "第三节 女性生殖系统","第二节 心血管系统","第三节 淋巴系统","第三节 消化腺","第二节 心血管系统"]
        for (q, section) in zip(rows, sections) {
            var pages = try await EditionPracticePages.prepare(store: store, edition: book, chapter: q.chapter,
                                                               section: section, packs: [pack])
            let found = try await pages.next(store: store, excluded: [], hideArchived: false, kind: q.kind)
            guard found.contains(where: { $0.id == q.id }) else { throw ExchangeError.invalid("公共题目录定位失败：" + section) }
        }
        print("PASS: 10 public anatomy questions reachable by edition, chapter, section and type; answer keys, rubrics and figure references verified")
    }

    private static func checkEditionDirectory(_ store: Store) async throws {
        guard let editions = ApprovedTextbook.books["人体解剖学"],
              let edition = editions.first(where: { $0.isbn == "9787524700302" }),
              let other = editions.first(where: { $0.isbn != edition.isbn }) else { throw StoreError.invalidInput }
        var fixture = [ExchangeQuestion]()
        for n in 1...54 {
            var q = ExchangeQuestion(textbook: edition.subject, prompt: "章节目次验证 \(n)", options: ["甲","乙"], answer: 0, explanation: "")
            q.chapter = n % 2 == 0 ? "第一节 运动系统" : "运动系统"
            q.knowledge = n < 54 ? "肌学" : "骨学"
            fixture.append(q)
        }
        _ = try await store.installAnatomyDevelopmentChapter(fixture)
        let packs = try await store.installedResources()
        var muscle = try await EditionPracticePages.prepare(store: store, edition: edition, chapter: "第一章 运动系统",
                                                            section: "第四节 肌学", packs: packs + packs)
        let first = try await muscle.next(store: store, excluded: [], hideArchived: true)
        let rest = try await muscle.next(store: store, excluded: [], hideArchived: true)
        var empty = try await EditionPracticePages.prepare(store: store, edition: other, chapter: "第一章 运动系统",
                                                           section: "", packs: packs)
        guard first.count == 50, rest.count == 3, !muscle.hasMore,
              Set((first + rest).map(\.prompt)).count == 53,
              try await empty.next(store: store, excluded: [], hideArchived: true).isEmpty else { throw StoreError.invalidInput }
        let whole = try await EditionPracticePages.prepare(store: store, edition: edition, chapter: "", section: "", packs: packs)
        let bone = try await EditionPracticePages.prepare(store: store, edition: edition, chapter: "第一章 运动系统", section: "第二节 骨学", packs: packs)
        let joint = try await EditionPracticePages.prepare(store: store, edition: edition, chapter: "第一章 运动系统", section: "第三节 关节学", packs: packs)
        for (scope, expected) in [(whole, 54), (muscle, 53), (bone, 1), (joint, 0), (empty, 0)] {
            let counts = try await store.questionKindCounts(in: scope.sources, excluded: [], hideArchived: true)
            guard counts.values.reduce(0, +) == expected else { throw ExchangeError.invalid("题型数量与目录范围不一致") }
        }
        try await store.setArchive(first[0].id, prompt: first[0].prompt)
        guard try await store.questionKindCounts(in: muscle.sources, excluded: [], hideArchived: true)["单选"] == 52,
              try await store.questionKindCounts(in: muscle.sources, excluded: ["单选"], hideArchived: false).isEmpty else { throw StoreError.invalidInput }
        try await store.setArchive(first[0].id, prompt: nil)
        print("PASS: scoped type counts across editions, overlapping packs, empty sections and archives")
        let expectedChapters = ["绪论", "第一章 运动系统", "第二章 消化系统", "第三章 呼吸系统", "第四章 泌尿系统", "第五章 生殖系统", "第六章 循环系统", "第七章 内分泌系统", "第八章 感觉器", "第九章 神经系统"]
        let catalog = ExamCatalog(books: try await store.textbooks(), resources: packs)
        guard let pack = packs.first(where: { editionMatches($0, edition) }),
              catalog.edition(of: pack)?.editionID == edition.editionID, !catalog.unboundBanks.contains(pack.displayTitle),
              edition.chapters.map(\.title) == expectedChapters,
              expectedChapters.shuffled().sorted(by: ChapterDirectory.precedes) == expectedChapters,
              let motion = edition.chapter(matching: "第一节 运动系统"), motion.title == expectedChapters[1] else { throw StoreError.invalidInput }
        var old = ExamRules()
        old.book = pack.displayTitle; old.chapters = ["第一节 运动系统"]; old.section = "第四节 肌学"
        catalog.restore(&old)
        guard old.book == "人体解剖学", old.edition == edition.editionID, old.chapters == [motion.title],
              old.sectionFilter(in: motion.title) == ["第四节 肌学"] else { throw StoreError.invalidInput }
        old.selectSection("第二节 骨学", in: motion, among: expectedChapters)
        old.selectChapter(expectedChapters[2], among: expectedChapters)
        guard old.sectionFilter(in: motion.title) == ["第二节 骨学", "第四节 肌学"], old.sectionFilter(in: expectedChapters[2]).isEmpty else { throw StoreError.invalidInput }
        var combined = [EditionPracticePages.Source]()
        for section in old.sectionFilter(in: motion.title) {
            combined += try await EditionPracticePages.prepare(store: store, edition: edition, chapter: motion.title, section: section, packs: packs).sources
        }
        let pool = try await ExamPool.collect(store: store, sources: combined, labels: [pack.displayTitle: pack.textbookID], mistakes: false, edition: edition)
        guard pool.counts["单选"] == 54, Set(pool.byChapter.keys) == [motion.title] else { throw StoreError.invalidInput }
        old.selectChapter(expectedChapters[2], among: expectedChapters)
        old.selectSection("第二节 骨学", in: motion, among: expectedChapters)
        old.selectSection("第四节 肌学", in: motion, among: expectedChapters)
        guard old.noChaptersSelected == true, old.chapters.isEmpty else { throw StoreError.invalidInput }
        old.clearRange()
        old.selectSection("第二节 骨学", in: motion, among: expectedChapters)
        guard old.chapters == Set(expectedChapters),
              old.sectionFilter(in: motion.title) == Set(motion.sections).subtracting(["第二节 骨学"]) else { throw StoreError.invalidInput }
        old.selectSection("第二节 骨学", in: motion, among: expectedChapters)
        guard old.includesWholeBook else { throw StoreError.invalidInput }
        old.selectChapter(motion.title, among: expectedChapters)
        guard old.chapters == Set(expectedChapters).subtracting([motion.title]) else { throw StoreError.invalidInput }
        old.setAllChapters(false)
        guard old.noChaptersSelected == true, old.chapters.isEmpty else { throw StoreError.invalidInput }
        old.setAllChapters(true)
        guard old.includesWholeBook, old.sectionsByChapter == nil else { throw StoreError.invalidInput }
        old.useEdition(other)
        guard old.chapters.isEmpty, old.sectionsByChapter == nil, old.edition == other.editionID else { throw StoreError.invalidInput }
        print("PASS: exam subject/edition separation, legacy package and template migration, printed chapter order, combined section pool, edition switching")
        let versions = ApprovedTextbook.books.values.flatMap { $0 }
        let covered = versions.filter { !$0.chapters.isEmpty }
        let plans = Set(SubjectResourcePlan.builtIn.map(\.title))
        let chapterOne = edition.chapters.first { $0.title == "第一章 运动系统" }
        let binding = KnowledgeBinding.matches(title: "六淫邪气", body: "", subject: "中医基础理论", edition: "9787524703235").first
        guard Set(ApprovedTextbook.books.keys) == plans, plans.count == 47,
              chapterOne?.sections == ["第一节 概述", "第二节 骨学", "第三节 关节学", "第四节 肌学"],
              edition.chapters.filter({ $0.title.hasPrefix("第") }).count == 9,
              binding?.path == "第七章 病因 / 第一节 外感病因" else { throw StoreError.invalidInput }
        print("PASS: every course has editions, empty sibling sections retained, nine anatomy chapters, local etiology binding by edition")
        print("PASS: numbered edition directory, legacy chapter aliases, section-only selection, deduplicated pagination, version isolation")
        print("Catalog: \(SubjectResourcePlan.builtIn.count) subjects, \(versions.count) edition entries, \(covered.count) with chapter directories")
    }
    @MainActor private static func checkSavedExam(_ store: Store, root: URL) async throws {
        let suggested = #"{"allocation":[{"kind":"单选","count":2,"points":3}]}"#
        guard (try ExamBlueprint.read(suggested, available: ["单选": 2])).allocation.first?.points == 3,
              (try? ExamBlueprint.read(suggested, available: ["单选": 1])) == nil else { throw StoreError.invalidInput }
        let title = "组卷回归"
        var rows = (1...4).map { n in
            ExchangeQuestion(textbook: title, prompt: "试卷试题 " + String(n), options: ["甲","乙","丙"], answer: 0, explanation: "教师解析")
        }
        rows[2].kind = "多选"; rows[2].answerIndices = [0, 2]
        rows[3].kind = "简答"; rows[3].options = []; rows[3].answerText = "采分词"
        for i in rows.indices { rows[i].chapter = "第一章 练习" }
        _ = try await store.importQuestions(rows)
        let bank = "私人 · " + title
        let source = EditionPracticePages.Source(book: bank, chapter: "第一章 练习", topics: "")
        let pool = try await ExamPool.collect(store: store, sources: [source, source], labels: [:], mistakes: false)
        var rules = ExamRules()
        rules.name = title; rules.counts = ["单选": 1, "多选": 1, "简答": 1]; rules.points = ["单选": 1, "多选": 2, "简答": 4]
        let paper = FixedExam(rules: rules, items: pool.draw(rules))
        guard pool.counts["单选"] == 2, paper.total == 7, paper.items.count == 3,
              let single = paper.items.first, let multi = paper.items.first(where: { $0.question.kind == "多选" }),
              let written = paper.items.first(where: { !$0.objective }),
              paper.document(teacher: true).contains("采分词"), !paper.document(teacher: false).contains("采分词"),
              !paper.document(teacher: false).contains("教师解析"), pool.draw(rules, locked: [single]).first?.id == single.id else { throw StoreError.invalidInput }
        let shelf = ExamShelf(root: root)
        try shelf.save(paper); try shelf.saveTemplate(rules)
        var attempt = ExamAttempt(paper: paper)
        attempt.responses[multi.id, default: .init()].selected = [0]
        guard attempt.score(multi) == 0, attempt.score(written) == nil else { throw StoreError.invalidInput }
        attempt.responses[multi.id]?.selected.insert(2)
        try shelf.save(&attempt)
        var stale = attempt
        attempt.cursor = 1; try shelf.save(&attempt)
        do { try shelf.save(&stale); throw StoreError.invalidInput } catch is ExchangeError {}
        let restored = try shelf.all(.attempts, as: ExamAttempt.self)
        let fixed = try shelf.all(.papers, as: FixedExam.self)
        guard restored.first?.deadline == attempt.deadline, restored.first?.score(multi) == 2, restored.first?.cursor == 1,
              fixed.first?.items.map(\.id) == paper.items.map(\.id), fixed.first?.total == 7,
              try shelf.all(.templates, as: ExamRules.self).first?.counts == rules.counts else { throw StoreError.invalidInput }
        let before = try await store.personalSummary().attempts
        for _ in 0..<2 {
            try await store.recordAnswer(single.question, choice: 0, elapsed: 0, submissionID: attempt.events[0])
            _ = try await store.recordStructuredAnswer(multi.question, selected: [0,2], text: "", selfReviewed: nil, elapsed: 0, submissionID: attempt.events[1])
        }
        guard try await store.personalSummary().attempts == before + 2 else { throw StoreError.invalidInput }
        let fullTitle = "全选题目回归"
        let allRows = (0...ExamPool.sampleSize).map { index in
            ExchangeQuestion(textbook: fullTitle, prompt: "全选题目回归 \(index)", options: ["甲", "乙"], answer: 1, explanation: "")
        }
        _ = try await store.importQuestions(allRows)
        let fullSource = EditionPracticePages.Source(book: "私人 · " + fullTitle, chapter: "", topics: "")
        let fullPool = try await ExamPool.collect(store: store, sources: [fullSource, fullSource], labels: [:], mistakes: false, completeKinds: ["单选"])
        rules.counts = fullPool.counts
        let allItems = fullPool.draw(rules)
        guard allItems.count == allRows.count, Set(allItems.map(\.id)).count == allItems.count else { throw StoreError.invalidInput }
        print("PASS: select all questions beyond the sampling limit without duplicates")
        print("PASS: fixed mixed paper, points, locked redraw, duplicate sources, private exam, redaction, fixed deadline, resume, stale save rejection, idempotent submissions and templates")
    }

    static func checkWPS() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-WPS-" + UUID().uuidString + ".docx")
        try write("MedCore WPS 编辑接入测试\n这是临时测试文档，不含私人备考数据。\n可编辑文档交接正常。", to: url)
        guard let wps = DocumentEditor.applications(for: url).first(where: { $0.name.localizedCaseInsensitiveContains("WPS") }) else { throw ExchangeError.invalid("本机没有注册可接收 DOCX 的 WPS。") }
        try await DocumentEditor.open(url, bundleID: wps.id)
        print("PASS: WPS accepted document-open request: \(url.path)")
    }
}

extension DocumentBridge {
    static func checkDeepSeekExplanations() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MedCore-DeepSeek-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(directory: folder)
        let sample = ExchangeQuestion(textbook: "人体解剖学", prompt: "肝脏右纵沟的前方为（ ）",
            options: ["肝圆韧带", "下腔静脉", "静脉韧带", "胆囊", "肝静脉"], answer: 3, explanation: "原文件未提供解析。")
        let rows = try await store.savePracticeQuiz([sample])
        guard let q = rows.first else { throw StoreError.invalidInput }
        var failures = [String]()
        for model in [RubricReview.flash, RubricReview.pro] {
            do {
                let reply = try await RubricReview.explain(q, selected: [0], model: model, language: "zh-Hans", userID: "diagnostic", origin: "")
                guard reply.source == "answerKey", reply.quote == "D. 胆囊", !reply.explanation.isEmpty,
                      !reply.hypothesis.isEmpty, !reply.question.isEmpty else { throw StoreError.invalidInput }
                print("PASS \(model): explanation, local answer reference, error hypothesis and follow-up")
            } catch { failures.append(model + ": " + error.localizedDescription) }
            if model == RubricReview.flash { try await Task.sleep(for: .seconds(2)) }
        }
        if !failures.isEmpty { throw ExchangeError.invalid(failures.joined(separator: "\n")) }
    }

    static func checkExamImport(_ url: URL) async throws {
        let text = try readText(url)
        let report = ExamImportReport(questions: try parsePrivateDraft(text), warnings: [])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MedCoreExamImport-" + UUID().uuidString)
        let store = try Store(directory: folder)
        let inserted = try await store.importQuestions(report.questions)
        let repeated = try await store.importQuestions(report.questions)
        guard inserted == report.questions.count, repeated == 0 else { throw ExchangeError.invalid("检查：识别 \(report.questions.count)，首次入库 \(inserted)，再次入库 \(repeated)") }
        let book = "私人 · " + report.questions[0].textbook
        var rows: [Question] = []; var after: Int64 = 0
        while true { let page = try await store.page(textbook: book, after: after); if page.isEmpty { break }; rows += page; after = page.last!.localID }
        guard rows.count == report.questions.count else { throw ExchangeError.invalid("检查：读取 \(rows.count)，预期 \(report.questions.count)") }
        for (row, original) in zip(rows, report.questions) {
            guard row.kind == original.kind ?? "单选", row.answerIndices == original.answerIndices, row.answerText == original.answerText, row.chapter == original.chapter ?? "", row.explanation == original.explanation else { throw ExchangeError.invalid("检查：题目 \(row.localID) 元数据往返不一致") }
        }
        let counts = Dictionary(grouping: report.questions, by: { $0.kind ?? "单选" }).mapValues(\.count)
        print("PASS: native DOCX extraction, numbered answer association, mixed-type storage/reload and duplicate import: \(inserted) questions; \(counts)")
        print("Warnings: \(report.warnings.joined(separator: " / "))")
    }
}

extension DocumentBridge {
    static func installDevelopmentDocuments(_ urls: [URL]) async throws {
        var questions: [ExchangeQuestion] = []; var indexByHash: [String:Int] = [:]; var duplicateCount = 0
        for url in urls {
            let report = try parseImportText(readText(url))
            print("Recognized \(url.lastPathComponent): \(report.questions.count) questions; \(Dictionary(grouping: report.questions, by: { $0.kind ?? "单选" }).mapValues(\.count))")
            for var q in report.questions {
                q.sourceReference = url.lastPathComponent + " / " + (q.sourceReference ?? "")
                if let index = indexByHash[q.contentHash] {
                    // Exact duplicates must have compatible answers; conflicting keys require review.
                    let old = questions[index]
                    guard old.kind == q.kind, Set((old.answerIndices ?? [old.answer]).compactMap { old.options.indices.contains($0) ? old.options[$0] : nil }) == Set((q.answerIndices ?? [q.answer]).compactMap { q.options.indices.contains($0) ? q.options[$0] : nil }), old.answerText == q.answerText else { throw ExchangeError.invalid("重复题干存在答案或选项差异，需人工核对：" + q.prompt) }
                    questions[index].sourceReference = (old.sourceReference ?? "") + "\n重复来源：" + (q.sourceReference ?? "")
                    duplicateCount += 1
                } else { indexByHash[q.contentHash] = questions.count; questions.append(q) }
            }
        }
        let store = try Store()
        let manifest = try await store.installAnatomyDevelopmentChapter(questions)
        let inventory = try await store.installedResources()
        guard inventory.contains(where: { $0.id == manifest.packageID && $0.developmentOnly && $0.fileAvailable && $0.questionCount == questions.count }) else { throw StoreError.invalidInput }
        print("INSTALLED local development chapter: 人体解剖学 / 第一节 运动系统; unique=\(questions.count), duplicates=\(duplicateCount), version=\(manifest.contentVersion). No upload or public publication.")
    }
}

extension DocumentBridge {
    private static func points(_ url: URL, prefix: String, chapter: String) throws -> [KnowledgePoint] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"(?m)^(\d+)\.\s*"#)
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.enumerated().map { index,m in
            let start = m.range.location + m.range.length
            let end = index+1 < matches.count ? matches[index+1].range.location : ns.length
            let body = ns.substring(with: NSRange(location: start, length: end-start)).trimmingCharacters(in: .whitespacesAndNewlines)
            let number = Int(ns.substring(with:m.range(at:1)))!
            return KnowledgePoint(id: prefix+String(format:"%02d",number), title: "\(number). " + String((body.components(separatedBy:.newlines).first ?? body).prefix(42)), body: body, textbook:"人体解剖学",chapter:chapter,isPublic:true)
        }
    }
    static func installSystemKnowledge(directory: URL, store: Store) async throws {
        let groups = [
            ("循环系统", "circulation-", "11", ["心房","颈总动脉","搏动","上腔静脉","浅静脉","肝门静脉","胸导管","淋巴器官","静脉瓣","颈动脉窦","颈动脉小球","三尖瓣","腹主动脉","颈外动脉","肠系膜上动脉","滤过","阑尾动脉"]),
            ("感觉器", "senses-", "18", ["屈光","眼球内容物","眼副器","睫状肌","中耳","迷路","感受器","视神经盘","黄斑","眼球壁","房水","眼外肌"])
        ]
        for (chapter, prefix, suffix, terms) in groups {
            let packTitle = chapter + "知识点"
            let book = "人体解剖学 · " + packTitle
            let packageID = UUID(uuidString: "E1CB0020-0000-4000-8000-0000000000" + suffix)!
            let chapterID = UUID(uuidString: "E1CB0021-0000-4000-8000-0000000000" + suffix)!
            let supplied = try points(directory.appendingPathComponent(chapter + "知识点.txt"), prefix: prefix, chapter: chapter)
            guard supplied.count == terms.count else { throw StoreError.invalidInput }
            let installed = try await store.installedResources().first { $0.id == packageID }
            var previous: [KnowledgePoint] = []
            if installed != nil {
                while true {
                    let page = try await store.publicKnowledge(textbook: book, after: previous.last?.id ?? "")
                    previous += page
                    if page.count < 50 { break }
                }
            }
            let ids = Set(supplied.map(\.id))
            let merged = previous.filter { !ids.contains($0.id) } + supplied
            if !supplied.allSatisfy({ point in previous.contains { $0.id == point.id && $0.body == point.body } }) {
                _ = try await store.installAnatomyDevelopmentChapter([], knowledge: merged, chapterTitle: packTitle, packageID: packageID, chapterID: chapterID, medicallyReviewed: installed?.medicallyReviewed ?? false)
            }
            let read = try await store.publicKnowledge(textbook: book)
            guard supplied.allSatisfy({ point in read.contains { $0.id == point.id && $0.body == point.body && $0.isPublic } }) else { throw StoreError.invalidInput }
            print("\(chapter): \(supplied.count) 条公共知识点。")
        }
    }

    static func installReviewedKnowledgeFixtures(motor: URL, visceral: URL) async throws {
        let motorPoints = try points(motor,prefix:"motor-",chapter:"运动系统")
        let visceralPoints = try points(visceral,prefix:"visceral-",chapter:"内脏学总复习")
        guard motorPoints.count==26,visceralPoints.count==43 else { throw StoreError.invalidInput }
        let store=try Store();let base="人体解剖学 · 第一节 运动系统"
        var questions:[Question]=[];var cursor:Int64=0
        while true { let page=try await store.page(textbook:base,after:cursor);if page.isEmpty{break};questions+=page;cursor=page.last!.localID }
        // Explicit lexical links in the provided test material; no generated medical summaries.
        let tokens=["运动系统","骨","肱骨","髋骨","脑颅骨","面颅骨","关节","韧带","脱位","膈","上肢肌","三角肌","肱二头肌","肱三头肌","胸肌","椎间孔","翼点","胸骨角","颈椎","鼻旁窦","肩关节","髋关节","大腿肌","小腿肌","膝关节","颅底"]
        var linked=motorPoints
        for i in linked.indices { linked[i].questionReferences=questions.filter{$0.prompt.contains(tokens[i])}.map(\.id) }
        let first=try await store.installAnatomyDevelopmentChapter(questions.map{ExchangeQuestion(question:$0)},knowledge:linked,medicallyReviewed:true)
        print("Installed reviewed motor: \(first.questionCount) questions + \(linked.count) knowledge points; v\(first.contentVersion)")
        let groups:[(String,[Int])]=[
            ("内脏学总复习",Array(1...43)),
            ("消化系统",Array(1...13)+[28,29,40,43]),
            ("呼吸系统",[14,15,16,17,30,32,35,37,38]),
            ("泌尿系统",[18,19,21,31,34,36,39]),
            ("生殖系统",[22,23,24,25,26,33,41])
        ]
        for(index,group)in groups.enumerated(){
            var selected=group.1.map{visceralPoints[$0-1]}
            for i in selected.indices{selected[i].chapter=group.0}
            let suffix=String(format:"%012d",index+10)
            let packageID=UUID(uuidString:"E1CB0002-0000-4000-8000-"+suffix)!
            let chapterID=UUID(uuidString:"E1CB0003-0000-4000-8000-"+suffix)!
            _ = try await store.installAnatomyDevelopmentChapter([],knowledge:selected,chapterTitle:group.0,packageID:packageID,chapterID:chapterID,medicallyReviewed:true)
            let read=try await store.publicKnowledge(textbook:"人体解剖学 · "+group.0)
            guard read.count==selected.count,Set(read.map(\.id))==Set(selected.map(\.id)) else{throw StoreError.invalidInput}
            print("Installed \(group.0): \(read.count) public read-only knowledge points")
        }
        let motorRead=try await store.publicKnowledge(textbook:base)
        guard motorRead.count==26,questions.count==289 else{throw StoreError.invalidInput}
        print("PASS: 69 supplied concepts stored; aggregate 43 retained; cross-system items 20,27,42 only in aggregate; 289 questions preserved. Review status: user-confirmed. No upload.")
    }
}

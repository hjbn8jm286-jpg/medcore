import MedCoreCore
import SwiftUI
import AppKit

#if DEBUG
struct IntelliLevelInput: Decodable {
    let textbook: String
    let prompt: String
    let options: [String]
    let kind: String?
}
#endif

struct MedCoreApp: App {
    @NSApplicationDelegateAdaptor(NoteImportService.self) private var noteService
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    @AppStorage("account.apple.userID") private var accountID = ""
    @AppStorage("account.apple.origin") private var origin = ""
    var body: some Scene {
        WindowGroup {
            LoginGate(showsWelcome: true) { StudyView().id([origin, accountID]) }.buttonStyle(PointerButtonStyle(.automatic)).background(NativeMenuLocalization(language:language)).textSelection(.enabled).environment(\.locale, Locale(identifier:language)).environment(\.layoutDirection, language == "ar" ? .rightToLeft : .leftToRight).tint(AppPalette.accent)
                .background(StudyWindowRegistration())
                .task {
                    // Starting the monitor also enables retries after an offline sign-out.
                    await Connectivity.shared.waitForInitialPath()
                    while !Task.isCancelled {
                        if Connectivity.shared.online { await PendingLogout.shared.retry() }
                        do { try await Task.sleep(for: .seconds(60)) } catch { return }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: Connectivity.changed)) { _ in
                    if Connectivity.shared.online { Task { await PendingLogout.shared.retry() } }
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)
                    .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification))) { _ in
                    Task { await RubricReview.keys.clearSession() }
                }
        }.defaultSize(width: 1220, height: 800)
            .commands {
                SidebarCommands()
                NativeEditingCommands()
                NavigationMenu()

            }
        Settings { LoginGate { MedCoreSettings().id([origin, accountID]) }.buttonStyle(PointerButtonStyle(.automatic)).background(NativeMenuLocalization(language:language)).textSelection(.enabled).background(LocalizedWindowTitle(title: "MedCore · " + CatalogLanguage.title("设置", language))).environment(\.locale, Locale(identifier:language)).environment(\.layoutDirection, language == "ar" ? .rightToLeft : .leftToRight).tint(AppPalette.accent) }
    }
}

@main enum DesktopLauncher {
    /// Check and install flags must not become uncaught `async` main throws:
    /// Swift would trap in `swift_errorInMain` and the system would record a crash.
    @MainActor static func main() async {
        do {
            try await run()
        } catch {
            var text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { text = String(describing: error) }
            FileHandle.standardError.write(Data((text + "\n").utf8))
            exit(1)
        }
    }

    @MainActor private static func run() async throws {
        // 无界面导出诊断报告：便于在用户机器上排障（报告不含用户内容），正式版保留。
        if let index = CommandLine.arguments.firstIndex(of: "--export-diagnostics"), index + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[index + 1]
            do {
                let store = try await PrivateSyncRuntime.currentLibrary()
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
                let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
                let report = try await store.diagnosticsReport(
                    appVersion: version, build: build,
                    macOS: ProcessInfo.processInfo.operatingSystemVersionString,
                    locale: Locale.preferredLanguages.first ?? "zh-Hans")
                try report.text.write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
                print("DIAGNOSTICS_OK path=\(path) bytes=\(report.text.utf8.count)")
            } catch {
                print("DIAGNOSTICS_FAILED \(error)")
                exit(2)
            }
            return
        }
        #if DEBUG
        if try await runDebugCommand() { return }
        #endif
        RubricReview.prepareProfiles()
        MedCoreApp.main()
    }

    #if DEBUG
    @MainActor private static func runDebugCommand() async throws -> Bool {
        if let illustrated=CommandLine.arguments.first(where:{$0.hasPrefix("--offline-tcm-route-check=")}),
           let anatomy=CommandLine.arguments.first(where:{$0.hasPrefix("--offline-anatomy-book=")}) {
            try await checkLocalTCMAutomaticRoutes(textbookRoot: URL(fileURLWithPath: String(illustrated.dropFirst("--offline-tcm-route-check=".count)),isDirectory:true),
                                                   anatomyPath:URL(fileURLWithPath:String(anatomy.dropFirst("--offline-anatomy-book=".count))))
            return true
        }
        if CommandLine.arguments.contains(where: {$0.hasPrefix("--offline-tcm-route-check") || $0.hasPrefix("--offline-anatomy-book")}) {
            throw OriginalTextError.invalid("核验必须提供两本原文路径，不会打开应用。")
        }
        if CommandLine.arguments.count==5, CommandLine.arguments[1]=="--reviewed-public-corrections-check" {
            try checkReviewedPublicCorrections(fixture:CommandLine.arguments[2],anatomy:CommandLine.arguments[3],tcm:CommandLine.arguments[4]);return true
        }
        if let q=CommandLine.arguments.first(where:{$0.hasPrefix("--reviewed-anatomy-intake-questions=")}),
           let b=CommandLine.arguments.first(where:{$0.hasPrefix("--reviewed-anatomy-intake-book=")}) {
            try checkReviewedAnatomyIntakeEvidence(questions: Data(contentsOf: URL(fileURLWithPath: String(q.dropFirst("--reviewed-anatomy-intake-questions=".count)))),
                                                  book: Data(contentsOf: URL(fileURLWithPath:String(b.dropFirst("--reviewed-anatomy-intake-book=".count)))))
            return true
        }
        if let fixture=CommandLine.arguments.first(where:{$0.hasPrefix("--reviewed-tcm-bank-evidence-check=")}),
           let root=CommandLine.arguments.first(where:{$0.hasPrefix("--reviewed-tcm-bank-textbook-root=")}) {
            try checkReviewedTCMBankEvidence(questions: Data(contentsOf: URL(fileURLWithPath: String(fixture.dropFirst("--reviewed-tcm-bank-evidence-check=".count)))),
                                             textbookRoot: URL(fileURLWithPath: String(root.dropFirst("--reviewed-tcm-bank-textbook-root=".count)), isDirectory: true))
            return true
        }
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--reviewed-tcm-bank-evidence-check") || $0.hasPrefix("--reviewed-tcm-bank-textbook-root") }) {
            throw OriginalTextError.invalid("核验需要题库回读和原文路径；不会打开应用。")
        }
        if let fixture=CommandLine.arguments.first(where:{$0.hasPrefix("--a-bank-evidence-check=")}),
           let root=CommandLine.arguments.first(where:{$0.hasPrefix("--a-bank-textbook-root=")}) {
            try checkAChapterBankEvidence(questionsData: Data(contentsOf: URL(fileURLWithPath: String(fixture.dropFirst("--a-bank-evidence-check=".count)))),
                                          textbookRoot: URL(fileURLWithPath: String(root.dropFirst("--a-bank-textbook-root=".count)), isDirectory: true))
            return true
        }
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--a-bank-evidence-check") || $0.hasPrefix("--a-bank-textbook-root") }) {
            throw OriginalTextError.invalid("A独立题核验需要题目和原文路径；不会打开应用。")
        }
        if let fixture=CommandLine.arguments.first(where:{$0.hasPrefix("--a-exam-evidence-check=")}),
           let root=CommandLine.arguments.first(where:{$0.hasPrefix("--a-exam-textbook-root=")}) {
            try checkAExamEvidence(paperData: Data(contentsOf: URL(fileURLWithPath: String(fixture.dropFirst("--a-exam-evidence-check=".count)))),
                                   textbookRoot: URL(fileURLWithPath: String(root.dropFirst("--a-exam-textbook-root=".count)), isDirectory: true))
            return true
        }
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--a-exam-evidence-check") || $0.hasPrefix("--a-exam-textbook-root") }) {
            throw OriginalTextError.invalid("A卷核验必须提供试卷和原文路径；不会打开应用。")
        }
        if let fixture=CommandLine.arguments.first(where:{$0.hasPrefix("--evidence-fixture=")}), let book=CommandLine.arguments.first(where:{$0.hasPrefix("--public-evidence-book=")}) {
            try checkActualEvidenceSets(questionsData:Data(contentsOf:URL(fileURLWithPath:String(fixture.dropFirst("--evidence-fixture=".count)))),bookData:Data(contentsOf:URL(fileURLWithPath:String(book.dropFirst("--public-evidence-book=".count)))));return true
        }
        if CommandLine.arguments.contains("--private-import-links-checks"), let book=CommandLine.arguments.first(where:{$0.hasPrefix("--public-evidence-book=")}) {
            try await checkPrivateImportLinks(bookData:Data(contentsOf:URL(fileURLWithPath:String(book.dropFirst("--public-evidence-book=".count)))));return true
        }
        if let root=CommandLine.arguments.first(where:{$0.hasPrefix("--anatomy-figures-root=")}),let book=CommandLine.arguments.first(where:{$0.hasPrefix("--public-evidence-book=")}) {
            let data=try Data(contentsOf:URL(fileURLWithPath:String(book.dropFirst("--public-evidence-book=".count))))
            let rows=try LocalAnatomyFigures.load(bookData:data,root:URL(fileURLWithPath:String(root.dropFirst("--anatomy-figures-root=".count))))
            guard !rows.isEmpty else {throw OriginalTextError.invalid("No verified figures")}
            print("Actual anatomy overlay verified: \(rows.count) images across \(Set(rows.map(\.page)).count) pages; original text unchanged");return true
        }
        if CommandLine.arguments.contains("--reader-language-layout-checks") {for code in InterfaceLanguage.codes {try await checkReaderRealLayout(language:code,compact:true)};return true}
        if CommandLine.arguments.contains("--translated-reader-layout-checks") {try await checkReaderRealLayout(language:"zh-Hant",compact:true,translated:true);return true}
        if let path=CommandLine.arguments.first(where:{$0.hasPrefix("--content-cache-status=")}) {try checkContentTranslationFieldStatus(data:Data(contentsOf:URL(fileURLWithPath:String(path.dropFirst("--content-cache-status=".count)))));return true}
        if let path=CommandLine.arguments.first(where:{$0.hasPrefix("--content-corpus=")}) {
            let language=CommandLine.arguments.first(where:{$0.hasPrefix("--content-locale=")}).map{String($0.dropFirst("--content-locale=".count))} ?? "zh-Hant"
            try await checkContentTranslationCorpus(data:Data(contentsOf:URL(fileURLWithPath:String(path.dropFirst("--content-corpus=".count)))),language:language);return true
        }
        if let path=CommandLine.arguments.first(where:{$0.hasPrefix("--curated-tcm-fixture=")}) {
            let questions=try JSONDecoder().decode([Question].self,from:Data(contentsOf:URL(fileURLWithPath:String(path.dropFirst("--curated-tcm-fixture=".count)))))
            try checkCuratedTCMTranslation(questions:questions);return true
        }
        if CommandLine.arguments.contains("--translation-availability-checks") {try checkContentTranslationAvailability();print("Installed targets",await ContentTranslationAvailability.installedTargets(preferred:"zh-Hant"));return true}
        if let path=CommandLine.arguments.first(where:{$0.hasPrefix("--approved-tcm-source=")}) {
            let data=try Data(contentsOf:URL(fileURLWithPath:String(path.dropFirst("--approved-tcm-source=".count))))
            if CommandLine.arguments.contains("--install-approved-tcm") {
                let rows=try ApprovedTCMQuestions.rows(data);let store=try Store()
                try await ApprovedTCMQuestions.install(rows:rows,store:store)
                print("Approved 25-question TCM shared package installed/verified; no cloud or translation request")
            } else {try await checkApprovedTCMQuestions(data:data)}
            return true
        }
        if let path=CommandLine.arguments.first(where:{$0.hasPrefix("--append-shared-questions=")}),
           let storeArg=CommandLine.arguments.first(where:{$0.hasPrefix("--store-directory=")}) {
            let questionsURL=URL(fileURLWithPath:String(path.dropFirst("--append-shared-questions=".count)))
            let storeDirectory=URL(fileURLWithPath:String(storeArg.dropFirst("--store-directory=".count)),isDirectory:true)
            try await UpdateApprovedPackage.run(questionsURL:questionsURL, storeDirectory:storeDirectory)
            return true
        }
        if CommandLine.arguments.contains("--content-explanation-checks") {
            let question=try BundledUrinaryQuestions.all()[4]
            _ = try await ContentTranslationCache.shared.translate(texts:[question.prompt]+question.options+[question.explanation],target:"en")
            print("Actual Q5 ordered visible fields plus explanation prepared with installed local English model; no medical-review claim")
            try await checkContentExplanations();return true
        }
        if CommandLine.arguments.contains("--content-adaptation-checks") {try await checkContentAdaptation();return true}
        if CommandLine.arguments.contains("--translation-cache-checks") {try await checkContentTranslationCache();return true}
        if CommandLine.arguments.contains("--translation-batch-pilot") {try await checkContentTranslationBatchPilot();return true}
        if CommandLine.arguments.contains("--actual-content-translation-checks") {try await checkActualContentTranslation();return true}
        if CommandLine.arguments.contains("--content-translation-checks") {try checkReaderContentSegments();try await checkQuestionVisibleFieldTranslation();try checkShortcutInterfaceLocalization();return true}
        if CommandLine.arguments.contains("--export-interface-checks") {try checkExportInterfaceLocalization();try checkImportDiagnosticPresentation();return true}
        if CommandLine.arguments.contains("--interface-language-checks") {try checkInterfaceLanguage();try checkExamInterfaceTranslations();try checkAdvancedAIInterfaceTranslations();try checkSettingsLanguage();return true}
        if let output=CommandLine.arguments.first(where:{$0.hasPrefix("--export-interface-localizations=")}) {try InterfaceLanguage.export(to:URL(fileURLWithPath:String(output.dropFirst("--export-interface-localizations=".count))));return true}
        if CommandLine.arguments.contains("--reader-real-layout-checks") { do { try await checkReaderRealLayout(allowBackgroundWindow: CommandLine.arguments.contains("--reader-background-preview")) } catch { print("READER_LAYOUT_FAILED",error); exit(2) }; return true }
        if CommandLine.arguments.contains("--responsive-reader-checks") { try checkResponsiveReaderLayout(); try checkReaderPageMetrics(); try checkTextbookChapterNavigation(); return true }
        // 批量难度分级：读 JSON（[{textbook,prompt,options,kind}]），输出带分级结果的 JSON。
        if let index = CommandLine.arguments.firstIndex(of: "--intellilevel-report"), index + 1 < CommandLine.arguments.count {
            let input = CommandLine.arguments[index + 1]
            let output = CommandLine.arguments.count > index + 2 ? CommandLine.arguments[index + 2] : input + ".leveled.json"
            do {
                let rows = try JSONDecoder().decode([IntelliLevelInput].self, from: Data(contentsOf: URL(fileURLWithPath: input)))
                var distribution = [Int: Int]()
                var results: [[String: Any]] = []
                for row in rows {
                    let a = IntelliLevel.assess(prompt: row.prompt, options: row.options, kind: row.kind ?? "单选")
                    distribution[a.level, default: 0] += 1
                    results.append(["textbook": row.textbook, "prompt": row.prompt, "kind": row.kind ?? "单选",
                                    "level": a.level, "score": a.score, "confidence": a.confidence,
                                    "provisional": a.provisional, "reason": a.reasonText,
                                    "version": IntelliLevel.version])
                }
                let data = try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: URL(fileURLWithPath: output))
                print("INTELLILEVEL_OK count=\(rows.count) distribution=\(distribution.sorted { $0.key < $1.key })")
            } catch {
                print("INTELLILEVEL_FAILED \(error)")
                exit(2)
            }
            return true
        }
        if CommandLine.arguments.contains("--exam-resume-checks") { try await checkExamResume(); return true }
        if CommandLine.arguments.contains("--hidden-exam-timer-checks") { try await checkHiddenExamTimer(); return true }
        if CommandLine.arguments.contains("--local-saved-paper-visibility-checks") { try await checkLocalSavedPaperVisibility(); return true }
        if CommandLine.arguments.contains("--inline-exam-persistence-checks") { try await checkInlineExamPersistence(); try checkHiddenExamKeys(); return true }
        if CommandLine.arguments.contains("--native-menu-localization-checks") { try checkNativeMenuLocalization(); return true }
        if CommandLine.arguments.contains("--workspace-responsiveness-checks") { try checkNativeMenuLocalization(); try await checkWorkspaceResponsiveness(); return true }
        if CommandLine.arguments.contains("--inline-original-route-checks") { try checkInlineOriginalRoute(); try checkStudyPanePolicy(); return true }
        if CommandLine.arguments.contains("--reader-window-checks") { try checkDetachablePane(); try checkReaderViewport(); try checkReaderPanNative(); try checkStudyPanePolicy(); try checkTextbookChapterNavigation(); return true }
        if CommandLine.arguments.contains("--anatomy-figures-checks") {try checkLocalAnatomyFigures();return true}
        if CommandLine.arguments.contains("--illustrated-textbook-checks") {try checkLocalIllustratedTextbook();return true}
        if CommandLine.arguments.contains("--tcm-textbook-checks") {let path=CommandLine.arguments.first(where:{$0.hasPrefix("--tcm-book-root=")});try await checkTCMTextbookLinks(root:path.map{URL(fileURLWithPath:String($0.dropFirst("--tcm-book-root=".count)))});return true}
        if CommandLine.arguments.contains("--related-evidence-ai-checks") {try await checkRelatedEvidenceAI();return true}
        if CommandLine.arguments.contains("--reviewed-knowledge-checks") {try checkReviewedKnowledgeLinks();return true}
        if let fixture=CommandLine.arguments.first(where:{$0.hasPrefix("--reviewed-knowledge-coverage=")}) {try checkReviewedKnowledgeCoverage(data:Data(contentsOf:URL(fileURLWithPath:String(fixture.dropFirst("--reviewed-knowledge-coverage=".count)))));return true}
        if CommandLine.arguments.contains("--private-edition-checks") {try await checkPrivateEditionMetadata();return true}
        if CommandLine.arguments.contains("--textbook-multi-checks") {try checkTextbookEvidenceSets();try checkMultiAnchorRegression();return true}
        if CommandLine.arguments.contains("--textbook-candidate-checks") {try checkLocalTextbookCandidateMatcher();return true}
        if let fixture=CommandLine.arguments.first(where:{$0.hasPrefix("--textbook-candidate-coverage=")}), let book=CommandLine.arguments.first(where:{$0.hasPrefix("--public-evidence-book=")}) {
            try checkTextbookCandidateCoverage(data:Data(contentsOf:URL(fileURLWithPath:String(fixture.dropFirst("--textbook-candidate-coverage=".count)))),bookData:Data(contentsOf:URL(fileURLWithPath:String(book.dropFirst("--public-evidence-book=".count)))));return true
        }
        if CommandLine.arguments.contains("--knowledge-lifecycle-checks") {try await checkKnowledgeLoadLifecycle();return true}
        if CommandLine.arguments.contains("--local-knowledge-dynamic-checks") { try await checkLocalKnowledgeDynamic();return true }
        if let input=CommandLine.arguments.first(where:{$0.hasPrefix("--knowledge-coverage=")}) { try checkLocalKnowledgeCoverage(data:Data(contentsOf:URL(fileURLWithPath:String(input.dropFirst("--knowledge-coverage=".count)))));return true }
        if CommandLine.arguments.contains("--local-knowledge-checks") { try checkLocalKnowledgeMatcher(); return true }
        if CommandLine.arguments.contains("--bundled-urinary-checks") { try await checkBundledUrinaryQuestions(); return true }
        if CommandLine.arguments.contains("--install-approved-urinary") {
            let store = try Store()
            guard let edition=ApprovedTextbook.books["人体解剖学"]?.first(where:{$0.editionID=="9787524700302"}) else { throw OriginalTextError.invalid("Edition missing") }
            func counts() async throws -> [String:Int] {
                let packs=try await store.installedResources()
                var result=[String:Int]()
                for section in ["","第一节 概述","第二节 肾","第三节 输尿管","第四节 膀胱","第五节 尿道"] {
                    var pages=try await EditionPracticePages.prepare(store:store,edition:edition,chapter:"第四章 泌尿系统",section:section,packs:packs)
                    let count=try await store.questionKindCounts(in:pages.sources,excluded:[],hideArchived:true)
                    result[section.isEmpty ? "本章全部" : section]=count["单选",default:0]
                    var rows=[Question]()
                    while pages.hasMore { rows += try await pages.next(store:store,excluded:[],hideArchived:true,kind:"单选") }
                    guard rows.count==count["单选",default:0] else {throw OriginalTextError.invalid("Counts/fetch mismatch")}
                }
                let all=try await EditionPracticePages.prepare(store:store,edition:edition,chapter:"",section:"",packs:packs)
                result["版本全部题型_单选"]=try await store.questionKindCounts(in:all.sources,excluded:[],hideArchived:true)["单选",default:0]
                return result
            }
            let before=try await counts()
            try await BundledUrinaryQuestions.installIfNeeded(store:store)
            let after=try await counts()
            print("NATIVE_COUNTS_BEFORE",before)
            print("NATIVE_COUNTS_AFTER",after)
            print("Approved urinary package installed/verified: ten normal questions; no sync invoked")
            return true
        }
        if let fixture=CommandLine.arguments.first(where:{$0.hasPrefix("--digestive-evidence-checks=")}), let book=CommandLine.arguments.first(where:{$0.hasPrefix("--public-evidence-book=")}) {
            try checkDigestiveEvidence(questionsData:Data(contentsOf:URL(fileURLWithPath:String(fixture.dropFirst("--digestive-evidence-checks=".count)))),bookData:Data(contentsOf:URL(fileURLWithPath:String(book.dropFirst("--public-evidence-book=".count)))));return true
        }
        if CommandLine.arguments.contains("--public-evidence-checks") {
            let path = CommandLine.arguments.first(where: { $0.hasPrefix("--public-evidence-book=") }).map { String($0.dropFirst("--public-evidence-book=".count)) }
            let data = try path.map { try Data(contentsOf: URL(fileURLWithPath:$0)) }
            try checkPublicPracticeEvidence(bookData:data)
            if let data {
                let document = try LocalTextbookOriginal.parse(data)
                for link in VerifiedTextbookLinks.audited + AdditionalTextbookLinks.audited + DigestiveTextbookLinks.audited + ExpandedTextbookLinks.audited { _ = try VerifiedTextbookLinks.paragraph(link,document:document) }
                print("Existing bank evidence: 63 exact local paragraphs verified read-only")
            }
            return true
        }
        if CommandLine.arguments.contains("--public-catalog-checks") { try checkPublicPracticeCatalog(); return true }
        if let audit = CommandLine.arguments.first(where: { $0.hasPrefix("--textbook-link-audit=") }) { try checkAuditedTextbookLinks(questionData:Data(contentsOf:URL(fileURLWithPath:String(audit.dropFirst("--textbook-link-audit=".count))))); return true }
        if CommandLine.arguments.contains("--contribution-ai-review-client-checks") { try checkContributionAIReviewClient(); return true }
        if CommandLine.arguments.contains("--textbook-link-checks") { try checkVerifiedTextbookLinks(); return true }
        if CommandLine.arguments.contains("--icon-checks") { try checkIconProfiles(); return true }
        if CommandLine.arguments.contains("--textbook-selection-ai-checks") { try checkTextbookSelectionAI(); return true }
        if CommandLine.arguments.contains("--answer-correction-checks") { try checkAnswerCorrectionPreview(); return true }
        if CommandLine.arguments.contains("--public-knowledge-layout-checks") {
            let map=PublicKnowledgePresentation.sourceOrdinals
            guard map.count==154, map["workbook-ch1-core-01"]==0, map["zangxiang-liver-sinews"]==31 else { throw OriginalTextError.invalid("Public knowledge source order not packaged") }
            print("Bundle.main public knowledge: 154 reviewed ordinals, first and boundary offsets")
            return true
        }
        if CommandLine.arguments.contains("--public-tcm-evidence-presentation-checks") {
            let lines = "【重点】依据症状推求病因。\n【难点】选择依据是标本缓急。"
            func point(_ body: String, textbook: String = "中医基础理论", isPublic: Bool = true) -> KnowledgePoint {
                KnowledgePoint(id:"demo", title:"合成", body:body, textbook:textbook, chapter:"第一章", isPublic:isPublic)
            }
            let workbook = lines + "\n\n归类：第一节 示例。依据：习题册复习内容整理；未作主教材精确页码引用。"
            let ordinary = lines + "\r\n\r\n　依据: 电子教材第134页。\r\n"
            let interior = "依据：正文内的特殊标题。\n" + lines
            guard PublicKnowledgePresentation.body(point(workbook)) == lines,
                  PublicKnowledgePresentation.body(point(ordinary)) == lines,
                  PublicKnowledgePresentation.body(point(interior)) == interior,
                  PublicKnowledgePresentation.body(point(lines)) == lines,
                  PublicKnowledgePresentation.body(point(workbook, isPublic:false)) == workbook,
                  PublicKnowledgePresentation.body(point(workbook, textbook:"人体解剖学")) == lines + "\n\n依据：习题册复习内容整理；未作主教材精确页码引用。",
                  PublicKnowledgePresentation.documentBody(point(ordinary)) == lines,
                  PublicKnowledgePresentation.documentBody(point(ordinary, textbook:"人体解剖学")) == ordinary else {
                throw OriginalTextError.invalid("Public TCM knowledge footer presentation regressed")
            }
            print("Public knowledge: TCM evidence footers removed from reading and documents; body and non-TCM/private data preserved")
            return true
        }
        if CommandLine.arguments.contains("--textbook-original-checks") { try checkTextbookOriginal(); return true }
        if let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--textbook-original-import=") }) {
            let source = URL(fileURLWithPath: String(argument.dropFirst("--textbook-original-import=".count)))
            guard (try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 10_000_000 else { throw OriginalTextError.invalid("File too large") }
            let data = try Data(contentsOf: source)
            let root = try LocalTextbookOriginal.root()
            _ = try LocalTextbookOriginal.save(data, in: root)
            let stored = LocalTextbookOriginal.file(in: root)
            let actual = try Data(contentsOf: stored)
            guard actual == data else { throw OriginalTextError.invalid("Readback differs") }
            let pages = try LocalTextbookOriginal.parse(actual)
            print("Original text imported and read back: ISBN \(LocalTextbookOriginal.edition), \(pages.pages.count) pages, first \(pages.pages.keys.min() ?? 0), last \(pages.lastPage), bytes \(actual.count)")
            print("Local file: \(stored.path)")
            return true
        }
        RubricReview.prepareProfiles()
        let developmentFiles = CommandLine.arguments.filter { $0.hasPrefix("--development-import=") }.map { URL(fileURLWithPath: String($0.dropFirst("--development-import=".count))) }
        if CommandLine.arguments.contains("--install-bundled-questions") {
            let store = try Store()
            try await store.installBundledAnatomyPractice()
            let questions = try await store.page(textbook: "人体解剖学 · 标本与应用练习", after: 0)
            print(questions.count, Dictionary(grouping: questions, by: \.kind).mapValues(\.count))
        } else if let i = CommandLine.arguments.firstIndex(of: "--install-system-knowledge"), CommandLine.arguments.count == i + 3 {
            try await DocumentBridge.installSystemKnowledge(directory: URL(fileURLWithPath: CommandLine.arguments[i+1]), store: Store(directory: URL(fileURLWithPath: CommandLine.arguments[i+2])))
        } else if CommandLine.arguments.contains("--install-reviewed-system-papers") {
            let store = try Store()
            for (name, chapter, suffix) in [("循环系统复习（选择题）.doc","循环系统","11"),("感觉器内分泌复习（选择题）.doc","感觉器与内分泌系统","12")] {
                let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop").appendingPathComponent(name)
                var questions = try DocumentBridge.parseImportText(DocumentBridge.readText(url)).questions
                for index in questions.indices {
                    questions[index].textbook = "人体解剖学"
                    questions[index].chapter = chapter
                    questions[index].sourceReference = name + " / " + (questions[index].sourceReference ?? String(index+1))
                }
                let manifest = try await store.installAnatomyDevelopmentChapter(questions,chapterTitle:chapter,
                    packageID:UUID(uuidString:"E1CB0010-0000-4000-8000-0000000000"+suffix)!,
                    chapterID:UUID(uuidString:"E1CB0011-0000-4000-8000-0000000000"+suffix)!,medicallyReviewed:true)
                var installed:[Question]=[]
                while true {
                    let page=try await store.page(textbook:"人体解剖学 · "+chapter,after:installed.last?.localID ?? 0)
                    if page.isEmpty {break}
                    installed += page
                }
                guard installed.map(\.prompt)==questions.map(\.prompt),installed.allSatisfy({$0.medicallyReviewed && !$0.chapter.isEmpty}) else {throw StoreError.invalidInput}
                print(chapter,manifest.questionCount,Dictionary(grouping:installed,by:\.kind).mapValues(\.count))
            }
        } else if CommandLine.arguments.contains("--install-reviewed-knowledge") {
            guard let motor=CommandLine.arguments.first(where:{$0.hasPrefix("--motor=")}), let visceral=CommandLine.arguments.first(where:{$0.hasPrefix("--visceral=")}) else{throw StoreError.invalidInput}
            try await DocumentBridge.installReviewedKnowledgeFixtures(motor:URL(fileURLWithPath:String(motor.dropFirst(8))),visceral:URL(fileURLWithPath:String(visceral.dropFirst(11))))
        } else if !developmentFiles.isEmpty {
            try await DocumentBridge.installDevelopmentDocuments(developmentFiles)
        } else if let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--exam-import-check=") }) {
            try await DocumentBridge.checkExamImport(URL(fileURLWithPath: String(argument.dropFirst("--exam-import-check=".count))))
        } else if CommandLine.arguments.contains("--wps-check") {
            try await DocumentBridge.checkWPS()
        } else if CommandLine.arguments.contains("--check-deepseek-explanations") {
            do { try await DocumentBridge.checkDeepSeekExplanations() }
            catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
        } else if CommandLine.arguments.contains("--check-deepseek-models") {
            do { print(try await RubricReview.availableModels().joined(separator: "\n")) }
            catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
        } else if CommandLine.arguments.contains("--document-checks") {
            try await DocumentBridge.check()
            return true
        } else {
            return false
        }
        return true
    }
    #endif
}


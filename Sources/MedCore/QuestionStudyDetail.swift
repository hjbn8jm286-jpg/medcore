import Combine
import SwiftUI
import MedCoreCore

private enum PracticeReviewAction: String, Identifiable {
    case hint = "给我一个审题提示"
    case compare = "辨析易混选项"
    case recall = "口述复习"
    case explain = "解析与连续追问"

    var id: Self { self }
    var instruction: String {
        switch self {
        case .hint: "只给一个审题提示，以一个引导问题结束。不透露答案、选项编号、排除结果或足以直接识别答案的结论。"
        case .compare: "从本题中选择最容易混淆的两个真实选项，引用题干线索，解释区分两者的关键。若有学生错选，优先比较错选与参考答案。缺少依据时注明。"
        case .recall: "以口述自测开始。第一轮只提一个关于本题考点的回忆问题，等待学生回答。后续逐条对照材料反馈正确点、遗漏和下一问；不要替学生作答。"
        case .explain: "请讲解本题，根据已提供的实际作答分析可能的错因，并问一个问题来验证。未提供作答时不要推测学生选了什么。"
        }
    }
}

struct QuestionStudyDetail: View {
    @Environment(\.locale) private var locale
    @State private var showContentTranslation = false
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    @State private var glossary: [String:String] = [:]
    @State private var reviewAction: PracticeReviewAction?
    @State private var generator: StudyGenerator.Mode?
    @State private var inMistakes = false
    let listOptionKeys: PassthroughSubject<(String, Int), Never>
    let noteRequest: UUID
    @State private var noteSheet = false
    @State private var correctionPreview = false
    let query: String
    let question: Question
    let resource: InstalledResource?
    let store: Store
    let answer: Int?
    let saving: Bool
    let onAnswer: (Int) -> Void
    let onKnowledge: (Bool) -> Void
    let onMixedCompleted: (Bool) -> Void
    let expanded: Bool
    let onExpand: () -> Void
    let onArchive: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let autofocus: Bool
    let isActive: Bool
    let onPersonalChange: () -> Void
    let onKeyCompleted: (Question) -> Void
    @State private var mixedChoices = Set<Int>()
    @State private var mixedSaving = false
    @State private var written = ""
    @State private var keyChoices = Set<Int>()
    let onSaveFailure: (String) -> Void
    var retainedForReview: Bool = false
    @State private var annotation = Store.Annotation()
    @State private var baseline = ""
    @State private var loaded = false
    @State private var noteExpanded = false
    @State private var error: String?
    @FocusState private var answerFocus: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    CatalogLabel(resource?.subjectTitle ?? question.textbook.replacingOccurrences(of: " · 演示", with: "")).font(.callout.weight(.medium))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { ForEach(StudyTopic.names(question.knowledge), id: \.self) { name in
                            HStack(spacing: 0) { Text("#"); CatalogLabel(name) }.font(.caption2).padding(.horizontal,6).background(.quaternary,in: Capsule())
                        } }
                    }.fixedSize(horizontal:false,vertical:true)
                    HStack(spacing: 4) { ForEach(Array(ChapterDirectory.practicePath(question, edition: resource?.textbookID).components(separatedBy: " / ").enumerated()), id: \.offset) { index, name in if index > 0 { Text("/") }; CatalogLabel(name) } }.font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if smartEnabled { DeepSeekModelPicker.answerMenu }
                Button(action: onExpand) { Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }.help(expanded ? "还原答题区" : "展开答题区").accessibilityLabel(expanded ? "还原答题区" : "展开答题区")
                Button { annotation.favorite.toggle(); save() } label: { Image(systemName: annotation.favorite ? "star.fill" : "star") }.foregroundStyle(annotation.favorite ? Color.orange : .secondary).studyShortcut("收藏题目").help("收藏题目").accessibilityLabel("收藏题目").disabled(!loaded)
                Menu {
                    Button("答案更正预览") { correctionPreview = true }.disabled(!["单选", "多选", "判断"].contains(question.kind))
                    Button("归档此题", systemImage: "archivebox", action: onArchive)
                    Button("打开本题 PDF") { do { _ = try DocumentBridge.openPDF([ExchangeQuestion(question:question)],teacher:answer != nil) } catch { self.error=error.localizedDescription } }
                    Button(inMistakes ? "移出错题本" : "加入错题本") {
                        Task {
                            do {
                                if inMistakes { try await store.removeMistake(question.id) }
                                else { try await store.addMistake(question.id) }
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(!loaded)
                    Button(annotation.mastered ? "标记为待复习" : "标记为已掌握") { annotation.mastered.toggle(); save() }
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 24).help("更多操作").accessibilityLabel("更多操作")
            }.buttonStyle(PointerButtonStyle(.borderless)).padding(.horizontal, 18).padding(.vertical, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 8) {
                        badge(question.kind, tint: .accentColor)
                        badge(NavigationInterfaceTranslations.difficultyLabel(question.difficulty, locale.identifier), tint: .secondary)
                        if annotation.mastered { badge("已掌握", tint: .green) }
                        Spacer()
                        Text("#\(question.localID)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                    }
                    QuestionContentTranslationControls(showTranslation: $showContentTranslation)
                    QuestionTranslation(question: question, source: question.prompt) { SelectableQuestionText(source: $0, query: query, context: question.textbook, glossary: glossary) }.frame(maxWidth: .infinity, alignment: .leading)
                    if retainedForReview {
                        Label("本题已移出错题本，解析保留至你切换题目或返回。", systemImage: "checkmark.circle")
                            .font(.callout).foregroundStyle(.secondary)
                        Text("客观题加入错题本或最近答错后，累计答对三次会自动移出；也可通过右上角菜单重新加入。").font(.caption).foregroundStyle(.secondary)
                    }
                    if question.needsAnswerKey {
                        Text("答案待补 · 选择正确选项后保存").font(.headline)
                        ForEach(question.options.indices, id: \.self) { i in
                            Toggle(isOn: Binding(get: { keyChoices.contains(i) }, set: { selected in
                                if selected { keyChoices.insert(i) } else { keyChoices.remove(i) }
                            })) { Text(verbatim: String(UnicodeScalar(65 + i)!) + ". " + question.options[i]) }
                        }
                        Button("保存参考答案") {
                            Task {
                                do { onKeyCompleted(try await store.completeAnswerKey(question, indices: Array(keyChoices))) }
                                catch { self.error = error.localizedDescription }
                            }
                        }.disabled(keyChoices.isEmpty)
                    } else if question.kind != "单选" {
                        MixedQuestionPractice(glossary:glossary, question: question, store: store, result: answer.map { $0 == question.answer }, completed: onMixedCompleted, selected: $mixedChoices, busy: $mixedSaving, written: $written)
                    } else {
                    VStack(spacing: 10) {
                        ForEach(question.options.indices, id: \.self) { index in option(index) }
                    }
                    if let answer {
                        VStack(alignment: .leading, spacing: 12) {
                            Label(answer == question.answer ? "回答正确" : "已归入错题本", systemImage: answer == question.answer ? "checkmark.circle.fill" : "arrow.counterclockwise.circle.fill")
                                .font(.headline).foregroundStyle(answer == question.answer ? .green : .orange)
                            HStack { Text("正确答案").foregroundStyle(.secondary); Text(String(UnicodeScalar(65 + question.answer)!)).fontWeight(.semibold) }.font(.callout)
                            if !question.explanation.isEmpty { QuestionTranslation(question: question, source: question.explanation) { SelectableQuestionText(source:$0,query:query,context:question.textbook,glossary:glossary,explanation:true) }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true) }
                            if smartEnabled && isActive { ObjectiveExplanation(question: question, selected: [answer]) }
                        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(Color.accentColor.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                    } else {
                        Text("单选题：点击即提交。也可在答题区按选项字母或数字 1–9 提交答案").font(.caption).foregroundStyle(.tertiary)
                    }
                    }
                    if answer != nil || inMistakes || retainedForReview { TextbookEvidenceEntry(question: question, store: store).id(question.id);PostAnswerEvidenceAIEntry(question:question,store:store).id("sourcedAI-"+question.id) }
                    if smartEnabled { Menu("复习工具") {
                        if answer == nil && !question.needsAnswerKey {
                            Button("给我一个审题提示") { reviewAction = .hint }
                        }
                        if answer != nil || inMistakes || retainedForReview {
                            if question.options.count > 1 {
                                Button("辨析易混选项") { reviewAction = .compare }
                            }
                            Button("口述复习") { reviewAction = .recall }
                        }
                        Button("解析与连续追问") { reviewAction = .explain }
                        Button("同考点测验") { generator = .quiz }
                        Button("生成闪卡") { generator = .cards }
                    } }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { knowledgeActions }
                        VStack(alignment: .leading, spacing: 8) { knowledgeActions }
                    }.font(.callout)
                    Divider()
                    DisclosureGroup(isExpanded: $noteExpanded) {
                        VStack(alignment: .leading, spacing: 8) {
                            StudyTextEditor(text: $annotation.note).scrollContentBackground(.hidden).frame(minHeight: 100).padding(10).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                            HStack {
                                Text(annotation.note == baseline ? "笔记已保存本机" : "笔记尚未保存").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                NoteActions(title: question.prompt, context: question.chapter, text: $annotation.note)
                                Button("保存笔记") { save() }.controlSize(.small).disabled(!loaded || annotation.note == baseline)
                            }
                        }.padding(.top, 10)
                    } label: { Label("我的笔记", systemImage: "square.and.pencil").font(.callout.weight(.medium)) }
                    if question.textbook.hasPrefix("私人 · ") && !question.needsAnswerKey { PrivateContributionControl(question: question, store: store) }
                    if let source = question.sourceReference, !source.isEmpty { DisclosureGroup("题目来源") { Text(source).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) } }
                }.padding(18).frame(maxWidth: 840, alignment: .leading).frame(maxWidth: .infinity)
            }
            .focusable().focusEffectDisabled().focused($answerFocus)
            
            
            .answerOptionKeys(count: question.options.count,
                              enabled: isActive && answerFocus && answer == nil && !saving && !mixedSaving
                                  && !question.needsAnswerKey && ["单选", "多选", "判断"].contains(question.kind)) { index in
                chooseOption(index)
            }
            .onReceive(listOptionKeys) { id, index in
                guard id == question.id else { return }
                chooseOption(index)
            }
            .onKeyPress { press in
                guard isActive, answerFocus, press.modifiers.isEmpty,
                      (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable != true else { return .ignored }
                if press.key == .downArrow { onNext(); return .handled }
                if press.key == .upArrow { onPrevious(); return .handled }
                return .ignored
            }
            Divider()
            HStack {
                Label(saving ? "正在保存" : "答题自动保存", systemImage: saving ? "clock" : "checkmark.shield").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if answer != nil { Button("继续练习 ↵", action: onNext).help("回车进入下一题").buttonStyle(PointerButtonStyle(.borderedProminent)).controlSize(.large) }
                else { Button("跳过", systemImage: "forward.end", action: onNext) }
            }.padding(.horizontal, 18).padding(.vertical, 12)
        }.background(Color(nsColor: .textBackgroundColor))
        .environment(\.questionContentTranslationEnabled, showContentTranslation)
        .sheet(isPresented: $correctionPreview) { AnswerCorrectionPreview(question: question, root: store.folder) }
        .sheet(item: $reviewAction) { action in
            DeepSeekDesk(material: action == .hint ? question.prompt : studyMaterial,
                        prompt: CatalogLanguage.format(action.rawValue, locale.identifier),
                        attach: true, guidance: action.instruction)
        }
        .onChange(of: smartEnabled) { if !smartEnabled { reviewAction = nil; generator = nil } }
        .sheet(isPresented:Binding(get:{ generator != nil },set:{ if !$0 { generator=nil } })) {
            if let generator { StudyGenerator(mode:generator,material:[question.prompt, question.explanation, ExchangeQuestion(question:question).displayAnswer, question.options.enumerated().map { String(UnicodeScalar(65 + $0.offset)!) + ". " + $0.element }.joined(separator:"\n")].joined(separator:"\n"),textbook:resource?.subjectTitle ?? question.textbook,store:store,chapter:question.chapter,source:question.sourceReference ?? question.prompt) }
        }
        .background(ThreeFingerSwipe(active: isActive && !noteSheet, next: onNext, previous: onPrevious))
        .onChange(of: noteRequest) { noteSheet = true }
        .sheet(isPresented: $noteSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text("本题批注").font(.headline)
                QuestionTranslation(question: question, source: question.prompt) { Text(verbatim: $0) }.lineLimit(2).foregroundStyle(.secondary)
                StudyTextEditor(text: $annotation.note).disabled(!loaded).frame(minHeight: 140)
                HStack { NoteActions(title: question.prompt, context: question.chapter, text: $annotation.note); Spacer(); Button("保存并关闭") { save(); noteSheet = false }.disabled(!loaded) }
            }.padding(20).frame(width: 440)
        }
        .onKeyPress(.return, phases: .down) { press in
            guard isActive, answer != nil, !saving, press.modifiers.isEmpty,
                  NSApp.keyWindow?.attachedSheet == nil,
                  (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable != true else { return .ignored }
            onNext()
            return .handled
        }
        .onChange(of: answer) { _, value in
            if value != nil && isActive && (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable != true { answerFocus = true }
        }
        .task(id: question.id) {
            guard question.kind != "单选", answer != nil else { return }
            do {
                if let response = try await store.latestStructuredResponse(for: question.id), !Task.isCancelled {
                    mixedChoices = response.choices; written = response.text
                }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
        .task(id: question.id) { glossary = (try? await PublicGlossary.shared.matches(question,store:store)) ?? [:] }
        .task(id: question.id) {
            do { inMistakes = try await store.isMistake(question.id); annotation = try await store.annotation(question.id); baseline = annotation.note; loaded = true; if autofocus && !(NSApp.keyWindow?.firstResponder is NSTextView) { answerFocus = true } }
            catch { self.error = error.localizedDescription }
        }
        .onReceive(NotificationCenter.default.publisher(for:Store.mistakeChanged)) { event in
            guard event.object == nil || event.object as? String == question.id else { return }
            Task { do { inMistakes = try await store.isMistake(question.id) } catch { self.error = error.localizedDescription } }
        }
        .onChange(of: isActive) { if !isActive && loaded && annotation.note != baseline { save() } }
        .onDisappear { if loaded && annotation.note != baseline { let value = annotation; Task { do { try await store.saveAnnotation(question.id, value: value) } catch { onSaveFailure(error.localizedDescription) } } } }
        .alert("操作未完成", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好") { error = nil } } message: { Text(error ?? "") }
    }
    @ViewBuilder private var knowledgeActions: some View {
        Button("关联知识点", systemImage: "text.book.closed") { onKnowledge(false) }
            .disabled(answer == nil && !inMistakes && !retainedForReview)
        Button("为本题写知识点", systemImage: "square.and.pencil") { onKnowledge(true) }
    }
    private func chooseOption(_ index: Int) {
        guard isActive, answer == nil, !saving, !mixedSaving, !question.needsAnswerKey, question.options.indices.contains(index) else { return }
        if question.kind == "单选" { onAnswer(index) }
        else if ["多选","判断"].contains(question.kind) { MixedQuestionPractice.choose(index, kind: question.kind, selected: &mixedChoices) }
    }
    private var studyMaterial: String {
        let row = ExchangeQuestion(question:question)
        let indices = question.kind == "单选" ? answer.map { [$0] } ?? [] : mixedChoices.sorted()
        let selected = ["单选","多选","判断"].contains(question.kind)
            ? indices.filter(question.options.indices.contains).map { question.options[$0] }.joined(separator: "、")
            : written
        return ([question.prompt] + question.options + ["参考答案：" + row.displayAnswer,question.explanation,"学生选择：" + (selected.isEmpty ? "未提供" : selected)]).joined(separator:"\n")
    }
    private func badge(_ text: String, tint: Color) -> some View { CatalogLabel(text).font(.caption.weight(.medium)).foregroundStyle(tint).padding(.horizontal, 8).padding(.vertical, 4).background(tint.opacity(0.08), in: Capsule()) }
    private func option(_ index: Int) -> some View {
        let correct = answer != nil && index == question.answer
        let wrong = answer == index && index != question.answer
        let tint: Color = correct ? .green : wrong ? .orange : .secondary
        return Button { onAnswer(index) } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(String(UnicodeScalar(65 + index)!)).font(.body.weight(.semibold)).frame(width: 29, height: 29).background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                QuestionTranslation(question: question, source: question.options[index]) { Text(verbatim: $0) }.font(.body).multilineTextAlignment(.leading).lineSpacing(4)
                Spacer(minLength: 12)
                if correct || wrong { Image(systemName: correct ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(tint) }
                else if answer == nil { Text("\(index + 1)").font(.caption.monospaced()).foregroundStyle(.tertiary) }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Color.primary)
                .background((correct || wrong ? tint.opacity(0.055) : Color(nsColor: .controlBackgroundColor)), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(correct || wrong ? tint.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(HoverButtonStyle()).disabled(answer != nil || saving).accessibilityLabel("选项 \(index + 1)：\(question.options[index])")
    }
    private func save() {
        let value = annotation
        Task { do { try await store.saveAnnotation(question.id, value: value); baseline = value.note; onPersonalChange() } catch { self.error = error.localizedDescription } }
    }
}

struct PrivateContributionControl: View {
    let question: Question
    let store: Store
    var body: some View {
        CommunitySubmission(kind: "question", saveDraft: { source in
            _ = try await store.prepareContribution(question, source: source, rightsConfirmed: true)
        }) {
            var item = ExchangeQuestion(question: question)
            item.textbook = String(question.textbook.dropFirst("私人 · ".count))
            item.sourceReference = nil
            item.translations = nil
            try item.validate()
            return try JSONEncoder().encode(item)
        }.id(question.id)
    }
}

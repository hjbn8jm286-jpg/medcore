import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MedCoreCore

struct KnowledgeView:View{
    let refreshID: UUID
    var homeRequest: UUID? = nil
    @FocusState private var knowledgeSearchFocused: Bool
    let command: WorkspaceCommand?
    let commandToken: UUID
    @State private var filtersVisible = true
    @AppStorage("knowledge.overview.separators") private var showSeparators = false
    let onPracticeTopic: (String, StudyTopic) -> Void
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    @State private var matchReasons: [String:String] = [:]
    private var combinedLinked: Bool { linkedOnly && !linkedQuestion.isEmpty }
    private var readOnlyDisplay: Bool { publicLayer || combinedLinked }
    private func identity(_ p:KnowledgePoint)->String { LocalKnowledgeMatcher.Match.identity(p) }
    @State private var relatedPoint: KnowledgePoint?
    @State private var quizPoint: KnowledgePoint?
    @State private var showTopics = false
    @State private var showPublicImages = false
    @StateObject private var aiSelection = OriginalSelection()
    @State private var aiExcerpt: OriginalAIExcerpt?
    @State private var aiSelectionError = false
    let findRequest: UUID
    let store:Store
    let books:[String]
    let resources:[InstalledResource]
    let currentQuestion:Question?
    let active:Bool
    let linkedQuestion:String
    var linkedRequest=UUID()
    let createRequest:UUID
    let privateRequest:UUID?
    let onOpenQuestion:(Question)->Void
    @State private var bulkEditing = false
    @State private var editingNew=false
    @StateObject private var requestLifecycle=KnowledgeLoadLifecycle()
    @State private var inlinePoint: KnowledgePoint?
    @State private var overview=true
    @State private var moreAvailable=false
    @State private var sourceIndex=0
    @State private var pageCursor=""
    private var sections:[TextbookSection] {
        let installed = TextbookSection.build(books.filter{!publicLayer || !$0.hasPrefix("私人 · ")},resources:resources, publicKnowledge:publicLayer)

        let byTitle = Dictionary(uniqueKeysWithValues: installed.map { ($0.id,$0) })
        let catalog = SubjectResourcePlan.builtIn.map(\.title)
        return catalog.map { byTitle[$0] ?? TextbookSection(id:$0, chapters:[]) } + installed.filter { !catalog.contains($0.id) }
    }
    private func whole(_ section:TextbookSection)->String { "全教材/"+section.id }
    private var section:TextbookSection? { sections.first{whole($0)==textbook || $0.id == textbook || $0.chapters.contains(where:{$0.id==textbook})} }
    private var publicOverviewFlow: Bool { publicLayer && !combinedLinked }
    private var orderedPublicBrowse: Bool { publicOverviewFlow && section != nil && search.isEmpty && !linkedOnly }
    private struct ReadingRow: Identifiable {
        let point: KnowledgePoint
        let chapterStart: Bool
        var id: String { LocalKnowledgeMatcher.Match.identity(point) }
    }
    private var readingRows: [ReadingRow] {
        rows.enumerated().map { index, point in
            ReadingRow(point: point, chapterStart: index == 0 || rows[index - 1].chapter != point.chapter)
        }
    }
    private var sources: [String] {
        guard let section else { return [textbook] }
        if !publicLayer { return textbook == section.id ? Array(Set([section.id] + section.chapters.map(\.id))).sorted() : [textbook] }
        return section.chapters.filter { $0.hasSource && (textbook == whole(section) || $0.id == textbook) }.map(\.id)
    }
    private var emptyMessage: String {
        if requestLifecycle.failure != nil { return "知识点加载未完成，请重试。" }
        if combinedLinked { return "两库暂无可靠匹配；未强行关联。" }
        if publicLayer && sources.isEmpty { return "当前范围尚无已安装的公共知识点" }
        return "当前范围暂无匹配的知识点"
    }
    @State private var publicLayer=true
    @State private var textbook=""
    @State private var search=""
    @State private var linkedOnly=false
    @State private var rows:[KnowledgePoint]=[]
    @State private var selected:String?
    @State private var draft=KnowledgePoint()
    @State private var baseline=KnowledgePoint()
    @State private var cameraOpen = false
    @State private var reviewPhoto = false
    @State private var extractedText = ""
    @State private var preview:[KnowledgePoint]=[]
    @State private var message=""
    @State private var error:String?
    @State private var busy=false
    @State private var file:URL?
    private var dirty:Bool{draft.title != baseline.title || draft.body != baseline.body || draft.textbook != baseline.textbook || draft.chapter != baseline.chapter || draft.questionReferences != baseline.questionReferences}
    @ViewBuilder private var knowledgeFilters:some View {

                KnowledgeBookPicker(titles: sections.map(\.id), selected: section?.id, publicLayer: publicLayer) { name in
                    if let chosen = sections.first(where: { $0.id == name }) {
                        textbook = publicLayer ? whole(chosen) : chosen.id
                    } else { textbook = "" }
                }
                if let section, !section.chapters.isEmpty {
                    Picker("章节",selection:$textbook){
                        Text("全部章节").tag(publicLayer ? whole(section) : section.id)
                        ForEach(section.chapters){ item in HStack { CatalogLabel(item.title); if !item.hasSource { Text("暂无内容") } }.tag(item.id) }
                    }.frame(maxWidth:280)
                }
                if publicOverviewFlow {
                    Picker("阅读方式",selection:$overview){Text("总览").tag(true);Text("分条").tag(false)}.pickerStyle(.segmented).fixedSize()
                } else {
                    Picker("阅读方式",selection:$overview){Text("总览").tag(true);Text("分条").tag(false)}.pickerStyle(.segmented).fixedSize().contextMenu { Toggle("显示总览分隔线", isOn:$showSeparators) }.help("右键设置总览分隔线")
                }
                if !linkedQuestion.isEmpty{Toggle("只看当前题目关联",isOn:$linkedOnly).toggleStyle(.checkbox)}
    }
    private var studyActionBar:some View {
        ViewThatFits(in:.horizontal) {
            HStack {selectionActions;Spacer();resultStatus}
            VStack(alignment:.leading,spacing:6) {selectionActions;resultStatus}
        }.padding(.vertical,8)
        .overlay(alignment:.bottom) {Divider()}
    }
    private var selectionActions:some View {
        HStack(spacing:10) {
            Button("询问 AI",systemImage:"sparkles") {askSelectedKnowledge()}
                .keyboardShortcut("a",modifiers:[.command,.shift]).disabled(!active)
                .help("选中正文后询问 AI（⌘⇧A）；发送前先预览")
            Button("AI 出题",systemImage:"questionmark.square") {askSelectedKnowledge(quiz:true)}.disabled(!active)
                .help("只根据选中文字出题；发送前先预览")
            Button {filtersVisible.toggle()} label: {Image(systemName:"line.3.horizontal.decrease.circle")}
                .accessibilityLabel(Text("筛选"))
                .help("显示或隐藏筛选")
        }.controlSize(.small)
    }
    private var resultStatus:some View {
        HStack(spacing:5) {
            Text("已载入 \(rows.count) 条").monospacedDigit()
            if moreAvailable {Text("· 还有更多")}
        }.font(.caption).foregroundStyle(.secondary)
            .accessibilityElement(children:.combine)
    }
    private var emptyResults:some View {
        VStack(alignment:.leading,spacing:12) {
            Label("暂无匹配的知识点",systemImage:"text.magnifyingglass").font(.headline)
            Text(LocalizedStringKey(emptyMessage)).foregroundStyle(.secondary)
            if let section {CatalogLabel(section.id).font(.caption).foregroundStyle(.secondary)}
            if !search.isEmpty {
                Button("清除搜索") {search=""}
            } else if !combinedLinked,let section,textbook != whole(section),textbook != section.id {
                Button("全部章节") {textbook=publicLayer ? whole(section) : section.id}
            }
        }.padding(24).frame(maxWidth:.infinity,alignment:.leading)
    }
    private var workspaceContent:some View{
        VStack(alignment:.leading,spacing:12){
            HStack(alignment:.center) {
                Label("知识点",systemImage:"books.vertical").font(.title2.bold())
                if publicLayer && !combinedLinked {
                    Button("图片资源", systemImage: "photo.on.rectangle") { showPublicImages = true }
                        .help("公共知识点库的本机图片资源")
                }
                Spacer()
                if !readOnlyDisplay { Button("新建",systemImage:"plus") {Task{await newPoint()}}.disabled(busy) }
                Menu {
                    Button("考点汇总"){showTopics=true}
                    Button("本条 PDF") {
                        let point=readOnlyDisplay ? rows.first(where:{identity($0)==selected}) : draft
                        if let point {do {file=try DocumentBridge.openPDF(text:[point.title,point.textbook,point.chapter,PublicKnowledgePresentation.documentBody(point)].joined(separator:"\n\n"),name:"知识点")}catch{self.error=error.localizedDescription}}
                    }.disabled(readOnlyDisplay ? selected==nil : draft.body.isEmpty)
                    if !readOnlyDisplay {
                        Divider()
                        Button("编辑") {Task {do {if dirty && !draft.isPublic {try await store.saveKnowledge(draft);baseline=draft};bulkEditing=true}catch{self.error=error.localizedDescription}}}
                        Button("从文件导入…"){importFile()}.disabled(busy)
                        Button("拍照提取文字"){cameraOpen=true}.disabled(busy)
                    }
                    Divider()
                    Button("导出私人知识点…"){exportPrivate()}.disabled(busy)
                } label: {Label("更多",systemImage:"ellipsis.circle")}
            }
            KnowledgeSourceBar(publicLayer: $publicLayer) {
                TextField("搜索知识点",text:$search).textFieldStyle(.roundedBorder).focused($knowledgeSearchFocused).onChange(of:findRequest){ if active { knowledgeSearchFocused=true } }
                VoiceSearchButton(query:$search,active:active)
            }.disabled(combinedLinked)
            if combinedLinked { Text("当前题目 · 同时检索公共与私人知识点 · 仅本机匹配，不自动保存绑定").font(.callout).foregroundStyle(.secondary) }
            SearchCompletions(query: $search, context: textbook, focused: knowledgeSearchFocused)
            if combinedLinked { Button("返回普通知识库浏览") { linkedOnly=false } }
            if filtersVisible && !combinedLinked {
                ViewThatFits(in:.horizontal) {
                    HStack(alignment:.center,spacing:12) { knowledgeFilters }
                    VStack(alignment:.leading,spacing:10) { knowledgeFilters }
                }
            }
            studyActionBar
            if !preview.isEmpty{HStack{Text("预览通过：\(preview.count) 条，确认后进入私人库");Button("确认导入"){Task{do{let n=try await store.importKnowledge(preview);preview=[];publicLayer=false;message="已导入 \(n) 条";await load()}catch{self.error=error.localizedDescription}}};Button("取消"){preview=[]}}.font(.callout)}
            if requestLifecycle.initialLoading {
                ProgressView("正在读取并匹配本机知识点…").frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if overview {
                ScrollView { LazyVStack(alignment:.leading,spacing:16){
                    if rows.isEmpty {emptyResults}
                    ForEach(readingRows){row in
                        let point = row.point
                        if publicOverviewFlow && row.chapterStart && !point.chapter.isEmpty {
                            CatalogLabel(point.chapter).font(.title3.bold()).padding(.top, 10)
                                .accessibilityAddTraits(.isHeader)
                        }
                        VStack(alignment:.leading,spacing:publicOverviewFlow ? 6 : 12){
                            HStack {
                                if !publicOverviewFlow && !point.chapter.isEmpty {CatalogLabel(point.chapter).font(.caption).foregroundStyle(.secondary)}
                                if combinedLinked { Text(point.isPublic ? "公共" : "私人").font(.caption.bold()) }
                                Spacer()
                                if !readOnlyDisplay && !point.isPublic {
                                    Button("编辑", systemImage: "pencil") { inlinePoint = point }
                                        .controlSize(.small)
                                }
                            }
                            Button { selected=identity(point);overview=false } label: { KnowledgeLocalText(localOnly:combinedLinked, source:point.title) { highlighted($0, query:search, context:textbook) } }.buttonStyle(HoverButtonStyle()).font(.headline).fixedSize(horizontal:false,vertical:true)
                            if let reason=matchReasons[identity(point)],combinedLinked { Text(reason).font(.caption).foregroundStyle(.secondary) }
                            KnowledgeLocalText(localOnly:combinedLinked, source:PublicKnowledgePresentation.body(point)) { SelectableOriginalText(text:$0,fontSize:15,selection:aiSelection,page:0,highlight:search) }
                        }.padding(publicOverviewFlow ? 0 : 18)
                            .background {
                                if !publicOverviewFlow { RoundedRectangle(cornerRadius:12).fill(Color(nsColor:.controlBackgroundColor)) }
                            }
                            .overlay {
                                if !publicOverviewFlow { RoundedRectangle(cornerRadius:12).stroke(Color.primary.opacity(0.08),lineWidth:1) }
                            }
                        if !publicOverviewFlow && showSeparators { Divider() }
                    }
                    if moreAvailable { ProgressView().task(id:"\(sourceIndex)|\(pageCursor)|\(textbook)"){await load(more:true)} }
                }.padding().frame(maxWidth:.infinity,alignment:.leading) }
            } else { HSplitView{
                VStack{
                    List(readingRows,selection:$selected){row in let p = row.point; VStack(alignment:.leading,spacing:5){KnowledgeLocalText(localOnly:combinedLinked, source: p.title) { Text(verbatim: $0) }.font(.headline);HStack { CatalogLabel(p.chapter); CatalogLabel(p.isPublic ? "公共只读":p.origin=="imported" ? "外部导入":"自行编写") }.font(.caption).foregroundStyle(.secondary)}.padding(.vertical,5).tag(identity(p))}
                    .focusedValue(\.copyQuestions, { guard let p=rows.first(where:{identity($0)==selected}) else{return}; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(p.title+"\n"+PublicKnowledgePresentation.documentBody(p),forType:.string) })
                    .focusedValue(\.pasteQuestions, readOnlyDisplay ? nil : { do { guard let text=NSPasteboard.general.string(forType:.string) else{return}; preview=try KnowledgeExchange.decode(Data(text.utf8),format:"txt") } catch { self.error=error.localizedDescription } })
                    if moreAvailable{Button("加载更多"){Task{await load(more:true)}}}
                }.frame(minWidth:170,idealWidth:230,maxWidth:300)
                ScrollView{VStack(alignment:.leading,spacing:16){
                    if readOnlyDisplay{
                        if let p=rows.first(where:{identity($0)==selected}){Label(p.isPublic ? "公共知识点 · 只读" : "私人知识点 · 关联阅读",systemImage:"lock").foregroundStyle(.secondary);KnowledgeLocalText(localOnly:combinedLinked, source:p.title) { Text(verbatim:$0) }.font(.title2.bold()).fixedSize(horizontal:false,vertical:true);Divider();KnowledgeLocalText(localOnly:combinedLinked, source:PublicKnowledgePresentation.body(p)) { SelectableOriginalText(text:$0,fontSize:15,selection:aiSelection,page:0,highlight:search) };links(p)}
                        else{emptyResults}
                    }else{
                        Label("私人知识点",systemImage:"square.and.pencil").font(.caption).foregroundStyle(.secondary)
                        TextField("知识点标题",text:$draft.title).font(.title3.bold()).textFieldStyle(.roundedBorder)
                        StudyTextEditor(text:$draft.body).frame(minHeight:230).padding(8).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
                        KnowledgeBinding(point:$draft, store: store).textFieldStyle(.roundedBorder)
                        if !linkedQuestion.isEmpty, let q=currentQuestion, q.id == linkedQuestion {Button("绑定当前题目"){if !draft.questionReferences.contains(q.id){draft.questionReferences.append(q.id)};if draft.textbook.isEmpty{draft.textbook=q.textbook};if draft.chapter.isEmpty{draft.chapter=q.chapter}}}
                        if selected != nil, !dirty, !draft.isPublic {
                            CommunitySubmission(kind: "knowledge") {
                                try draft.validate()
                                return try JSONEncoder().encode(["textbook":draft.textbook,"chapter":draft.chapter,"title":draft.title,"body":draft.body])
                            }.id(draft.id)
                        }
                        links(draft)
                        HStack{NoteActions(title:draft.title,context:draft.chapter,text:$draft.body);Button("保存"){Task{await save()}}.studyShortcut("保存知识点").buttonStyle(PointerButtonStyle(.borderedProminent)).disabled(busy || draft.title.isEmpty || draft.body.isEmpty);if selected != nil{Button("删除…",role:.destructive){remove()}};if dirty{Text("尚未保存").font(.caption).foregroundStyle(.secondary)}}
                    }
                }.padding(24).frame(maxWidth:.infinity,alignment:.leading)}.frame(minWidth:260)
            }
            }
            if let file{SystemFileActions(url:file)}
            if requestLifecycle.failure != nil {Button("重新读取知识点") {Task {await load()}}}
            if !message.isEmpty {Text(message).font(.caption).foregroundStyle(.secondary)}
        }
    }
    private var presentedContent:some View {
        workspaceContent.id(homeRequest).padding(16).background(Color(nsColor:.textBackgroundColor))
        .task(id:"\(publicLayer)|\(textbook)|\(search)|\(linkedOnly)|\(linkedQuestion)|\(linkedRequest)|\(active)|\(refreshID)") {
            guard active else {requestLifecycle.cancel();return}
            await stash()
            guard !Task.isCancelled else{return}
            if !combinedLinked && publicLayer && textbook.isEmpty,let first=sections.first {
                textbook=whole(first);return // The changed request key starts exactly one replacement.
            }
            await load()
        }
        .onDisappear { requestLifecycle.cancel(); aiSelection.textView = nil; showPublicImages = false }
        .sheet(isPresented: $showPublicImages) {
            if publicLayer && !combinedLinked { PublicKnowledgeImagesView() }
        }
        .onChange(of: active) { if !active { showPublicImages = false } }
        .onChange(of: combinedLinked) { if combinedLinked { showPublicImages = false } }
        .sheet(item:$aiExcerpt) { excerpt in
            if excerpt.quiz { KnowledgeExcerptQuizView(source:excerpt.text) }
            else { TextbookSelectionAIView(excerpt:excerpt.text,sourcePage:0,knowledgeSelection:true) }
        }
        .alert("请先选中知识点正文",isPresented:$aiSelectionError) { Button("好",role:.cancel) {} } message: { Text("仅选中的1–4000字会进入预览；不会附带其他知识点、备注或记录。") }
        .onChange(of:selected) { aiSelection.textView = nil }
        .onChange(of:overview) { aiSelection.textView = nil }
        .onChange(of:publicLayer) { aiSelection.textView = nil; showPublicImages = false }
        .sheet(isPresented: $cameraOpen) {
            QuestionCamera { data in
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        extractedText = try await Task.detached { try QuestionOCR.recognize(data) }.value
                        reviewPhoto = true
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
        .sheet(isPresented: $reviewPhoto) {
            VStack(alignment: .leading) {
                Text("校对识别文字").font(.headline)
                Text("首行作为标题，单独一行 --- 可分隔多条知识点。").font(.caption)
                StudyTextEditor(text: $extractedText)
                HStack {
                    Button("取消") { reviewPhoto = false }
                    Spacer()
                    Button("预览") {
                        do {
                            preview = try KnowledgeExchange.decode(Data(extractedText.utf8), format: "txt").map {
                                var point = $0; point.textbook = textbook; return point
                            }
                            reviewPhoto = false
                        } catch { self.error = error.localizedDescription }
                    }.disabled(extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding().frame(minWidth: 460, minHeight: 320)
        }
        .sheet(item: $relatedPoint) { point in
            RelatedQuestionsView(store:store,point:point,books:books,resources:resources) { q in
                relatedPoint=nil
                Task { await stash(); onOpenQuestion(q) }
            } unlink: { ref in
                if draft.id == point.id && !draft.isPublic { draft.questionReferences.removeAll { $0 == ref } }
            }
        }
        .sheet(item: $quizPoint) { point in
            StudyGenerator(mode: .quiz, material: point.title + "\n" + point.body,
                           textbook: resources.first { $0.displayTitle == point.textbook }?.subjectTitle ?? point.textbook,
                           store: store, chapter: point.chapter, source: point.title)
        }
        .sheet(isPresented: $showTopics) {
            TopicReviewView(store: store, books: books.filter { $0.hasPrefix("私人 · ") != publicLayer }, initial: textbook, resources: resources) { source, point in
                showTopics=false; onPracticeTopic(source,point)
            }
        }
        .sheet(isPresented: $bulkEditing) {
            BatchRemovalView(title: "私人知识点", load: {
                try await store.privateKnowledgeTitles(search: search, textbook: textbook, question: linkedOnly ? linkedQuestion : "")
                    .map { RemovalRow(id: $0.id, title: $0.title) }
            }, remove: { ids in
                try await store.deletePrivateKnowledge(ids: ids)
                if ids.contains(draft.id) { draft = KnowledgePoint(); baseline = draft; editingNew = false; selected = nil }
                await load()
            })
        }
        .sheet(item: $inlinePoint) { point in
            PrivatePointEditor(point: point, store: store) { saved in
                if draft.id == saved.id { draft = saved; baseline = saved }
                if let index = rows.firstIndex(where: { $0.id == saved.id }) { rows[index] = saved }
                message = "已保存私人知识点"
                Task { await load() }
            }
        }
    }
    var body:some View {
        presentedContent
        .onChange(of: homeRequest) { Task { @MainActor in
                await stash()
                overview = true; showTopics = false; filtersVisible = true
                linkedOnly = false; publicLayer = true; selected = nil
                search = ""; knowledgeSearchFocused = false
                textbook = sections.first.map(whole) ?? ""
            } }
        .onChange(of:commandToken) {
            guard active, !busy, let command else { return }
            switch command {
            case .open,.importing: importFile()
            case .exporting: exportPrivate()
            case .printQuestions:
                let point = readOnlyDisplay ? rows.first { identity($0) == selected } : draft
                if let point, !point.body.isEmpty { NativePrint.run(title:point.title,text:point.title + "\n\n" + PublicKnowledgePresentation.documentBody(point)) }
            case .previous,.next:
                Task {
                    guard let index = rows.firstIndex(where:{ identity($0) == selected }) else { return }
                    let next = index + (command == .next ? 1 : -1)
                    if next == rows.count && moreAvailable { await load(more:true) }
                    if rows.indices.contains(next) { selected=identity(rows[next]); overview=false }
                }
            case .filters: filtersVisible.toggle()
            default: break
            }
        }
        .onChange(of:overview) { _, showingOverview in
            if showingOverview { Task { await stash() } }
        }
        .onChange(of:publicLayer){_,isPublic in
            linkedOnly=false
            textbook=isPublic ? sections.first.map(whole) ?? "" : ""
            selected=nil
        }
        .onChange(of:selected){_,value in Task{await stash();if let p=rows.first(where:{identity($0)==value}){editingNew=false;draft=p;baseline=p}}}
        .onChange(of: privateRequest, initial: true) { _, request in
            guard request != nil else { return }
            publicLayer = false
            textbook = ""
            linkedOnly = false
            search = ""
            overview = true
        }
        .onChange(of:createRequest){Task{publicLayer=false;linkedOnly=false;await newPoint(bind:!linkedQuestion.isEmpty)}}
        .onChange(of:linkedQuestion,initial:true){_,value in linkedOnly = !value.isEmpty}
        .onChange(of:linkedRequest){ linkedOnly = !linkedQuestion.isEmpty }
        .onChange(of:active) { _, isActive in handleActiveChange(isActive) }
        .alert("知识点操作未完成",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){Button("好"){error=nil}}message:{Text(error ?? "")}
    }
    @ViewBuilder private func links(_ point:KnowledgePoint)->some View{
        if smartEnabled && !point.body.isEmpty { Button("用这个知识点测验") { quizPoint = point } }
        if !point.title.isEmpty || !point.questionReferences.isEmpty {
            Button("查看关联题目") { relatedPoint = point }
        }
    }
    private func handleActiveChange(_ isActive: Bool) {
        if !isActive { Task { await stash() } }
    }
    private func askSelectedKnowledge(quiz: Bool = false) {
        guard active else { return }
        let editor = NSApp.keyWindow?.firstResponder as? NSTextView
        let view: NSTextView?
        if !readOnlyDisplay && !overview, let editor, editor.string == draft.body { view = editor }
        else { view = aiSelection.textView }
        guard let view, view.window === NSApp.keyWindow else { aiSelectionError = true; return }
        let range = view.selectedRange()
        guard range.length > 0, NSMaxRange(range) <= (view.string as NSString).length else { aiSelectionError = true; return }
        let text = (view.string as NSString).substring(with:range)
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, text.count <= 4000 else { aiSelectionError = true; return }
        aiExcerpt = OriginalAIExcerpt(text:text,page:0,quiz:quiz)
    }
    private func load(more:Bool=false)async{
        guard active,!Task.isCancelled else{return}
        let token=requestLifecycle.begin(more:more)
        if !more {error=nil;rows=[];selected=nil;message=""}
        defer {requestLifecycle.finish(token)}
        do {
            if combinedLinked {
                guard let q=currentQuestion,q.id==linkedQuestion else { rows=[];selected=nil;message="当前题目不可用，请返回题目重新打开关联。";return }
                let matches=try await LocalKnowledgeLookup.matches(question:q,store:store,resources:resources)
                guard requestLifecycle.accepts(token,cancelled:Task.isCancelled) else{return}
                rows=matches.map(\.point);matchReasons=Dictionary(uniqueKeysWithValues:matches.map{($0.id,$0.reason)})
                moreAvailable=false;selected=rows.first.map(identity)
                if let p=rows.first {draft=p;baseline=p}
                message=matches.isEmpty ? "两库均未找到可靠关联。未根据干扰选项或泛词强行匹配，可取消关联筛选后手动查找。" : "公共 \(rows.filter(\.isPublic).count) 条 · 私人 \(rows.filter{!$0.isPublic}.count) 条；建议不代表已保存绑定。"
                return
            }
            matchReasons=[:]
            let packages=sources
            let useChapterOrder = orderedPublicBrowse
            var index=more ? sourceIndex:0
            var cursor=more ? pageCursor:""
            var updated=more ? rows:[]
            var seen=Set(updated.map(\.id))
            repeat {
                guard index<packages.count else{break}
                let pkg=packages[index]
                let page:[KnowledgePoint]
                if publicLayer {page=pkg.isEmpty ? [] : try await store.publicKnowledge(textbook:pkg,search:search,question:linkedOnly ? linkedQuestion:"",after:cursor)}
                else {page=try await store.privateKnowledge(search:search,textbook:pkg,question:linkedOnly ? linkedQuestion:"",after:cursor)}
                guard requestLifecycle.accepts(token,cancelled:Task.isCancelled) else{return}
                let before=updated.count
                updated.append(contentsOf:page.filter{seen.insert($0.id).inserted})
                if page.count<50 || page.last?.id == cursor {index+=1;cursor=""}else{cursor=page.last!.id}
                if updated.count>before && !useChapterOrder {break}
            }while index<packages.count
            guard requestLifecycle.accepts(token,cancelled:Task.isCancelled) else{return}
            sourceIndex=index;pageCursor=cursor;moreAvailable=index<packages.count
            if useChapterOrder {
                var editions: [String: String] = [:]
                for (name, group) in Dictionary(grouping: resources, by: \.displayTitle) {
                    let ids = Set(group.compactMap(\.catalogEditionID))
                    if group.allSatisfy({ $0.catalogEditionID != nil }), ids.count == 1, let edition = ids.first { editions[name] = edition }
                }
                rows = PublicKnowledgePresentation.ordered(updated, editions: editions)
            } else { rows = updated }
            if editingNew && !publicLayer{return};if !rows.contains(where:{identity($0)==selected}){selected=rows.first.map(identity)};if let p=rows.first(where:{identity($0)==selected}){draft=p;baseline=p}}
        catch {
            guard requestLifecycle.fail(error,token:token,cancelled:Task.isCancelled) else{return}
            rows=[];selected=nil;message="知识点读取失败，请重试。";self.error=error.localizedDescription
        }
    }
    private func stash()async{if !draft.isPublic && dirty && !draft.title.isEmpty && !draft.body.isEmpty{await save(reload:false)}}
    private func save(reload:Bool=true)async{do{try await store.saveKnowledge(draft);baseline=draft;message="已保存本机，已加入待同步队列（云同步未接通）";if reload{editingNew=true;selected=identity(draft);await load()}}catch{self.error=error.localizedDescription}}
    private func newPoint(bind:Bool=false)async{await stash();overview=false;editingNew=true;selected=nil;draft=KnowledgePoint(textbook:bind ? currentQuestion?.textbook ?? "" : section?.id ?? textbook,chapter:bind ? currentQuestion?.chapter ?? "" : "",questionReferences:bind ? currentQuestion.map{[$0.id]} ?? []:[]);baseline=draft}
    private func remove(){Task{guard await NativePanels.confirm(title:"删除私人知识点？",detail:"删除只影响私人记录，不会修改公共资料。",action:"删除")else{return};do{try await store.deleteKnowledge(draft);baseline=draft;editingNew=false;selected=nil;draft=KnowledgePoint();await load()}catch{self.error=error.localizedDescription}}}
    private func importFile(){Task{guard let url=await NativePanels.open(types:[.json,.commaSeparatedText,.plainText]+[UTType(filenameExtension:"docx")].compactMap{$0})else{return};do{let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}};guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)<=10_000_000 else{throw StoreError.invalidInput};let ext=url.pathExtension.lowercased();let data=ext=="docx" ? Data(try DocumentBridge.readText(url).utf8):try Data(contentsOf:url);preview=try KnowledgeExchange.decode(data,format:ext);message="请确认导入内容；Word/TXT 以首行为标题，独立 --- 行分隔多条。"}catch{self.error=error.localizedDescription}}}
    private func exportPrivate(){Task{do{var points:[KnowledgePoint]=[];var cursor="";while true{let page=try await store.privateKnowledge(after:cursor);if page.isEmpty{break};points+=page;guard points.count<=10_000 else{throw StoreError.invalidInput};cursor=page.last!.id};guard let url=await NativePanels.save(name:"MedCore私人知识点.json",types:[.json])else{return};try JSONEncoder().encode(points).write(to:url,options:.atomic);file=url}catch{self.error=error.localizedDescription}}}
}

struct KnowledgeBookPicker: View {
    let titles: [String]
    let selected: String?
    let publicLayer: Bool
    let choose: (String?) -> Void
    @State private var showing = false
    @State private var query = ""
    @FocusState private var typing: Bool
    @Environment(\.locale) private var locale

    private var matches: [String] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return titles.filter { term.isEmpty || $0.localizedStandardContains(term) ||
            CatalogLanguage.title($0, locale.identifier).localizedStandardContains(term) }
    }
    private func select(_ title: String?) {
        choose(title)
        showing = false
    }
    var body: some View {
        Button {
            query = ""
            showing = true
        } label: {
            HStack {
                CatalogLabel(selected ?? (publicLayer ? "选择教材" : "全部教材")).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption)
            }
        }.accessibilityLabel(Text("教材"))
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("搜索教材", text: $query).textFieldStyle(.roundedBorder).focused($typing)
                    .onSubmit { if let title = matches.first { select(title) } }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if !publicLayer && query.isEmpty { row(nil) }
                        ForEach(matches, id: \.self) { row($0) }
                        if matches.isEmpty { Text("没有匹配的教材").foregroundStyle(.secondary).padding(5) }
                    }
                }
            }.padding(10).frame(width: 260, height: 290)
            .onAppear { typing = true }
            .onExitCommand { showing = false }
        }
    }
    private func row(_ title: String?) -> some View {
        Button { select(title) } label: {
            HStack {
                CatalogLabel(title ?? "全部教材")
                Spacer()
                if selected == title { Image(systemName: "checkmark") }
            }.padding(5).contentShape(Rectangle())
        }.buttonStyle(HoverButtonStyle())
    }
}

private struct KnowledgeLocalText<Content: View>: View {
    let localOnly: Bool
    let source: String
    @ViewBuilder let content: (String) -> Content
    var body: some View {
        if localOnly { content(source) }
        else { StudyTranslation(source:source,content:content) }
    }
}



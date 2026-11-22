import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MedCoreCore

struct PersonalCenterView: View {
    var refreshID = UUID()
    var homeRequest: UUID? = nil
    let store: Store
    let onOpen: (Question) -> Void
    let onPrivateBank: (String) -> Void
    @State private var privateBanks = [String]()
    let onPrivateKnowledge: () -> Void
    let onRestore: () -> Void
    var embedded = false
    var isActive = true
    var onClose: (() -> Void)? = nil
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    private enum PersonalPane: String, CaseIterable { case banks = "私人题库", records = "错题与笔记", history = "学习记录", drafts = "我的投稿", sync = "同步冲突" }
    @State private var pane = PersonalPane.records
    @State private var summary: PersonalSummary?
    @State private var filter = PersonalFilter.all
    @State private var report: PracticeReport?
    @State private var targetedPractice = false
    var focusedPractice: FocusedPractice?
    @State private var coachMaterial = ""
    @State private var askCoach = false
    @AppStorage(RubricReview.enabledKey) private var smartEnabled = true
    @State private var records: [PersonalRecord] = []
    @State private var attempts: [AttemptRecord] = []
    @State private var drafts: [ContributionDraft] = []
    @State private var message = ""
    @State private var error: String?
    @State private var busy = false
    @State private var exportURL: URL?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    centerTitle.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    workspaceActions.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 8) {
                    centerTitle
                    workspaceActions
                }
            }
            if let summary {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], alignment: .leading, spacing: 8) {
                    Button { pane = .banks } label: { metric("私人题目", summary.privateQuestions) }.buttonStyle(HoverButtonStyle())
                    Button(action: onPrivateKnowledge) { metric("私人知识点", summary.privateKnowledge) }.buttonStyle(HoverButtonStyle()).help("查看导入与自写的私人知识点")
                    metric("答题次数", summary.attempts)
                    metric("错题", summary.mistakes)
                    metric("收藏", summary.favorites)
                    metric("备注", summary.notes)
                }
            }
            ViewThatFits(in: .horizontal) {
                panePicker.pickerStyle(.segmented).frame(minWidth: 530, maxWidth: 580)
                panePicker.pickerStyle(.menu)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if pane == .records {
                ViewThatFits(in: .horizontal) {
                    recordPicker.pickerStyle(.segmented).frame(minWidth: 450, maxWidth: 500)
                    recordPicker.pickerStyle(.menu)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if pane == .sync {
                SyncConflictPanel(active:isActive && pane == .sync,onResolved:{Task{await reload()};onRestore()})
            } else {
            List {
                if pane == .banks {
                    if privateBanks.isEmpty { Text("尚无私人题目") }
                    ForEach(privateBanks, id: \.self) { book in
                        Button { onPrivateBank(book) } label: { HStack { Text(verbatim: book); Spacer(); Image(systemName: "chevron.right") }.contentShape(Rectangle()) }.buttonStyle(HoverButtonStyle())
                    }
                }
                if pane == .records { Section("错题、收藏与备注") {
                    if records.isEmpty { Text("暂无符合条件的记录").foregroundStyle(.secondary) }
                    ForEach(records) { record in
                        PersonalRecordRow(record: record, store: store, active: isActive, onOpen: { openReference(record.id) })
                    }
                    if records.count >= 50 { Button("加载更多记录") { Task { await loadMore() } }.disabled(busy) }
                }
                }
                if pane == .history, smartEnabled {
                    FocusReviewCard(store: store, book: focusedPractice?.questions.first?.textbook, revision: attempts.count, allHistory: true)
                }
                if pane == .history, let report {
                    Section("最近完成的 100 次作答") {
                        Text("答对 \(100-report.totalErrors) / 100")
                        if report.errors > 0 {
                            Text(verbatim: report.topic + " · " + report.book).font(.headline)
                            Text("该考点错 \(report.errors) / 作答 \(report.attempts)，占这组全部错答的 \(Int((100*report.share).rounded()))%。")
                            DisclosureGroup("各考点失分分布") {
                                ForEach(report.distribution.indices, id: \.self) { i in
                                    let row = report.distribution[i]
                                    VStack(alignment: .leading) {
                                        Text(verbatim: row.book + " · " + row.topic)
                                        Text("错答率 \(row.errors)/\(row.attempts)（\(100 * row.errors / row.attempts)%），占全部错答 \(row.errors)/\(report.totalErrors)（\(100 * row.errors / report.totalErrors)%）").font(.caption)
                                    }
                                }
                                let unknown = report.totalErrors - report.distribution.reduce(0) { $0 + $1.errors }
                                if unknown > 0 { Text("其中 \(unknown) 次错答无法定位考点") }
                            }
                            if smartEnabled {
                                HStack {
                                    Button("复盘错因") { openCoach(report, quiz: false) }
                                    Button("针对这个考点出题") { openCoach(report, quiz: true) }
                                }
                            }
                        }
                    }
                }
                if pane == .history { Section("最近 100 次答题") {
                    if attempts.isEmpty { Text("暂无答题记录") }
                    ForEach(attempts) { attempt in
                        HStack {
                            Label(attempt.correct ? "正确" : "错误 / 未答", systemImage: attempt.correct ? "checkmark.circle" : "xmark.circle")
                            Text(attempt.created.formatted(.dateTime.locale(locale)) + " · " + Duration.seconds(attempt.elapsed).formatted(.units(allowed: [.seconds], width: .abbreviated).locale(locale))).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("查看") { openReference(attempt.questionReference) }
                        }
                    }
                }
                }
                if pane == .drafts { MySubmissions(); Section("投稿草稿（最近 100 条）") {
                    if drafts.isEmpty { Text("暂无投稿草稿") }
                    ForEach(drafts) { draft in VStack(alignment: .leading) { Text(draft.source).lineLimit(2); (Text("本地草稿") + Text(verbatim: " · ") + Text(draft.created, format: .dateTime.locale(locale))).font(.caption).foregroundStyle(.secondary)
                        CommunitySubmission(kind: "question", source: draft.source) {
                            try await JSONEncoder().encode(store.contributionQuestion(draftID: draft.id))
                        }
                    } }
                }
                }
            }.id(homeRequest)
            }
            Divider()
            if busy { ProgressView().controlSize(.small) }
            DisclosureGroup("备份范围与隐私说明") {
                Text("包含私人知识点（导入与自写）、私人题目、答题与错题、收藏、备注、待同步事件和投稿草稿。备份是明文 SQLite 文件；公共教材另行下载，云同步尚未接入。").font(.caption).foregroundStyle(.secondary).padding(.top, 6)
            }.font(.caption)
            if let exportURL { SystemFileActions(url: exportURL) }
            Text(verbatim: CatalogLanguage.current(message)).font(.callout).foregroundStyle(.secondary)
        }.padding(embedded ? 18 : 24).background(Color(nsColor: .textBackgroundColor)).frame(width: embedded ? nil : 850, height: embedded ? nil : 700).frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $askCoach) {
            DeepSeekDesk(material: coachMaterial, prompt: "结合我的实际作答和题库依据，区分已观察到的错误和可能原因，然后问我一个有助于区分这些原因的问题。", attach: true)
        }
        .sheet(isPresented: $targetedPractice) {
            if let report {
                StudyGenerator(mode:.quiz, material:coachMaterial,textbook:report.book,store:store,chapter:"",source:report.topic)
            }
        }
        .onChange(of: isActive) { if isActive { Task { await reload() } } }
        .onChange(of: homeRequest) { pane = .records; filter = .all }
        .task(id: refreshID) { if isActive { await reload() } }
        .task(id: filter) { await reload() }
        .alert("操作未完成", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好") { error = nil } } message: { Text(verbatim: CatalogLanguage.current(error ?? "")) }
    }
    private var centerTitle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("个人管理").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("记录每一次积累，让复习有迹可循。").font(.callout).foregroundStyle(.secondary)
        }
    }
    private var workspaceActions: some View {
        HStack(spacing: 8) {
            Menu("数据管理") {
                Button("完整私人备份…") { backup() }
                Button("从备份恢复…") { restore() }
            }.disabled(busy)
            Button(embedded ? "返回学习" : "关闭") { closeWorkspace() }.disabled(busy)
        }
    }
    private var panePicker: some View {
        Picker("管理内容", selection: $pane) {
            ForEach(PersonalPane.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
        }
    }
    private var recordPicker: some View {
        Picker("个人记录", selection: $filter) {
            ForEach(PersonalFilter.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
        }
    }
    private func openCoach(_ report: PracticeReport, quiz: Bool) {
        Task {
            do {
                coachMaterial = try await store.mistakeMaterial(book: report.book, topic: report.topic)
                if coachMaterial.isEmpty { message = "最近记录中没有可核对的错答。"; return }
                if quiz { targetedPractice = true } else { askCoach = true }
            } catch { self.error = error.localizedDescription }
        }
    }
    private func closeWorkspace() {
        if let onClose { onClose() } else { dismiss() }
    }
    private func openReference(_ reference: String) {
        Task {
            do {
                if let question = try await store.resolveQuestion(reference) { onOpen(question); closeWorkspace() }
                else { message = "对应公共资源尚未安装；个人记录仍保留。" }
            } catch { self.error = error.localizedDescription }
        }
    }
    private func metric(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) { Text(value.formatted()).font(.title2.weight(.semibold).monospacedDigit()); Text(LocalizedStringKey(title)).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }
    private func reload() async {
        let requested = filter
        do {
            summary = try await store.personalSummary()
            report = try await store.practiceReport()

            privateBanks = try await store.textbooks().filter { $0.hasPrefix("私人 · ") }
            let rows = try await store.personalRecords(filter: requested)
            guard requested == filter, !Task.isCancelled else { return }
            records = rows; attempts = try await store.recentAttempts(); drafts = try await store.contributionDrafts()
        } catch { self.error = error.localizedDescription }
    }
    private func loadMore() async {
        busy = true; defer { busy = false }
        let requested = filter
        do { let rows = try await store.personalRecords(filter: requested, after: records.last?.id ?? ""); if requested == filter { records += rows } } catch { self.error = error.localizedDescription }
    }
    private func backup() {
        Task {
            guard let url = await NativePanels.save(name: "MedCore私人备份.sqlite", types: [UTType(filenameExtension: "sqlite") ?? .data]) else { return }
            busy = true; defer { busy = false }
            do { try await store.writePersonalBackup(to: url); exportURL = url; message = "私人备份已保存。" }
            catch { self.error = error.localizedDescription }
        }
    }
    private func restore() {
        Task {
            guard let url = await NativePanels.open(types: [UTType(filenameExtension: "sqlite") ?? .data]) else { return }
            guard await NativePanels.confirm(title: "恢复并替换当前私人数据？", detail: "恢复前会自动创建安全备份。当前私人题目、记录、备注与草稿将被选中的备份替换。新备份同时替换试卷、模板与考试作答；旧备份不含试卷时保留现有试卷。请先关闭考试窗口；公共教材资源保留。", action: "恢复") else { return }
            busy = true; defer { busy = false }
            do {
                let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("MedCoreSafetyBackups")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let safety = folder.appendingPathComponent(UUID().uuidString + ".sqlite")
                try await store.writePersonalBackup(to: safety)
                message = CatalogLanguage.current("恢复前安全备份：") + safety.path
                let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                try await store.restorePersonalBackup(from: url)
                message = CatalogLanguage.current("恢复完成。安全备份：") + safety.path
                await reload(); onRestore()
            } catch { self.error = error.localizedDescription }
        }
    }

}

private struct PersonalRecordRow: View {
    let record: PersonalRecord
    let store: Store
    let active: Bool
    let onOpen: () -> Void
    @State private var title = "题目资源未安装"
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: record.mastered ? "checkmark.seal" : record.mistake ? "arrow.triangle.2.circlepath" : "bookmark").foregroundStyle(record.mastered ? Color.green : .accentColor).padding(.top, 3)
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.callout.weight(.medium)).lineLimit(2)
                if !record.note.isEmpty { Text(record.note).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                HStack(spacing: 8) { if record.mistake { Text("错题") }; if record.favorite { Label("收藏", systemImage: "star.fill") }; if record.mastered { Text("已掌握") } }.font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button("查看题目", action: onOpen).controlSize(.small)
        }.padding(.vertical, 8)
        .task(id: "\(record.id)|\(active)") {
            guard active else { return }
            do { title = try await store.resolveQuestion(record.id)?.prompt ?? "题目资源未安装，个人记录仍保留" } catch { title = "暂时无法读取题目" }
        }
    }
}

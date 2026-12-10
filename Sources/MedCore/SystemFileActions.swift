import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Launch Services and the system sharing extensions decide which apps accept each file.
struct SystemFileActions: View {
    let url: URL
    @AppStorage(DocumentEditor.preferenceKey) private var preferredEditor = ""
    @State private var applications: [URL] = []
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(url.lastPathComponent, systemImage: "doc")
                    .lineLimit(1).truncationMode(.middle)
                    .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                Spacer()
                ShareLink(item: url) { Label("共享文件…", systemImage: "square.and.arrow.up") }
                Button("一键编辑") { Task { do { try await DocumentEditor.open(url, bundleID: preferredEditor) } catch { self.error = error.localizedDescription } } }
                Menu("打开方式") {
                    Button("默认应用") { if !NSWorkspace.shared.open(url) { error = "无法打开文件，请确认关联应用和文件是否仍存在。" } }
                    Divider()
                    ForEach(applications, id: \.self) { application in
                        Button(application.deletingPathExtension().lastPathComponent) { open(application) }
                    }
                    Divider()
                    Button("其他应用…") { chooseApplication() }
                    Menu("设为常用编辑器") {
                        Button("跟随系统默认") { preferredEditor = "" }
                        ForEach(applications, id: \.self) { application in
                            Button(application.deletingPathExtension().lastPathComponent) { if let id = Bundle(url: application)?.bundleIdentifier { preferredEditor = id } }
                        }
                        Button("选择其他应用…") { if let editor = DocumentEditor.choose() { preferredEditor = editor.id } }
                    }
                }
                Menu("更多") {
                    ForEach(socialApps, id: \.self) { app in
                        Button("复制文件并打开 \(FileManager.default.displayName(atPath: app.path))") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([url as NSURL])
                            NSWorkspace.shared.openApplication(at: app,configuration: .init()) { _, failure in
                                if let failure { Task { @MainActor in error = failure.localizedDescription } }
                            }
                        }
                    }
                    Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            }
        }
        .task(id: url) { applications = NSWorkspace.shared.urlsForApplications(toOpen: url).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } }
        .alert("无法打开文件", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("好") { error = nil } } message: { Text(verbatim: CatalogLanguage.current(error ?? "")) }
    }
    private var socialApps: [URL] {
        ["com.tencent.xinWeChat","com.tencent.qq","com.tencent.mqq","com.xingin.discover","com.ss.iphone.ugc.Aweme","com.bytedance.douyin.desktop"].compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0) }
    }
    private func chooseApplication() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.applicationBundle]; panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let application = panel.url else { return }
        open(application)
    }
    private func open(_ application: URL) {
        NSWorkspace.shared.open([url], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration()) { _, failure in
            if let failure { let message = failure.localizedDescription; Task { @MainActor in error = message } }
        }
    }
}

struct SystemTextShare: View {
    let text: String
    var body: some View {
        ShareLink(item: text) { Label("共享文字到其他应用", systemImage: "note.text") }
    }
}

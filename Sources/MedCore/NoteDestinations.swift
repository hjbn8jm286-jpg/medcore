import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Only user-initiated transfers leave the private notebook.
struct NoteActions: View {
    let title: String
    let context: String
    @Binding var text: String
    @State private var error: String?
    @State private var notice: String?
    @State private var sharePicker: NSSharingServicePicker?

    /// 在窗口中央弹出系统共享面板；菜单关闭后调用，锚点用内容视图即可。
    private func presentSharePicker() {
        let picker = NSSharingServicePicker(items: [document])
        sharePicker = picker
        guard let view = NSApp.keyWindow?.contentView else { return }
        picker.show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1),
                    of: view, preferredEdge: .minY)
    }
    private var document: String { [title, context, text].filter { !$0.isEmpty }.joined(separator: "\n\n") }
    private struct Target {
        let name: String
        let ids: [String]
        let ext: String
        var app: URL? { ids.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first }
    }
    private let targets = [
        Target(name:"Obsidian", ids:["md.obsidian"], ext:"md"),
        Target(name:"Bear", ids:["net.shinyfrog.bear"], ext:"md"),
        Target(name:"Goodnotes", ids:["com.goodnotesapp.x"], ext:"pdf"),
        Target(name:"Notability", ids:["com.gingerlabs.NotabilityMac","com.gingerlabs.Notability"], ext:"pdf"),
        Target(name:"MarginNote", ids:["QReader.MarginStudy.Mac","QReader.MarginStudyMac","com.marginnote.MarginNote4","QReader.MarginStudyMac3","QReader.MarginStudyMac4"], ext:"pdf"),
        Target(name:"Notion", ids:["notion.id"], ext:"md"),
        Target(name:"Evernote", ids:["com.evernote.Evernote"], ext:"html"),
        Target(name:"OneNote", ids:["com.microsoft.onenote.mac"], ext:"pdf")
    ]
    var body: some View {
        Menu {
            Menu("插入复习提纲") {
                ForEach(["辨证要点\n证候：\n病机：\n治法：","方剂速记\n组成：\n功用：\n主治：","易混辨析\n易混点：\n鉴别：\n记忆提示："],id: \.self) { template in
                    Button(String(template.prefix { $0 != "\n" })) { text += (text.isEmpty ? "" : "\n\n") + template }
                }
            }
            Button("从笔记文件插入…") { Task { await insertFile() } }
            Divider()
            let notes = NSSharingService(named: .init("com.apple.Notes.SharingExtension"))
            if let notes, notes.canPerform(withItems: [document]) {
                Button(notes.title) { notes.perform(withItems: [document]) }.disabled(text.isEmpty)
            }
            // sharingServices(forItems:) 在 macOS 13 起弃用；改用 NSSharingServicePicker，
            // 由系统菜单列出全部可用目标，避免自己枚举已弃用的服务列表。
            Button("共享到其他 App…") { presentSharePicker() }.disabled(text.isEmpty)
            ForEach(targets, id: \.name) { target in
                if let app = target.app {
                    Button(target.name + (["Obsidian","Bear"].contains(target.name) ? " · 新建笔记" : " · 传送文件")) {
                        Task { await send(target, app: app) }
                    }.disabled(text.isEmpty)
                }
            }
            Button("存储 Markdown…") {
                Task {
                    guard let url = await NativePanels.save(name:"MedCore笔记.md",types:[UTType(filenameExtension:"md") ?? .plainText]) else { return }
                    do { try document.write(to:url,atomically:true,encoding:.utf8) } catch { self.error = error.localizedDescription }
                }
            }
        } label: { Label("笔记工具", systemImage:"square.and.arrow.up") }.fixedSize()
        .alert("已复制笔记",isPresented:Binding(get:{notice != nil},set:{if !$0 { notice=nil }})) { Button("好") {} } message: { Text(notice ?? "") }
        .alert("笔记操作未完成",isPresented:Binding(get:{error != nil},set:{if !$0 { error=nil }})) { Button("好") {} } message: { Text(error ?? "") }
    }
    private func insertFile() async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["md","txt","rtf","docx","pdf","html"].compactMap { UTType(filenameExtension:$0) }
        guard await panel.begin() == .OK, let url = panel.url else { return }
        do {
            let value = try url.pathExtension.lowercased() == "md" ? String(contentsOf:url,encoding:.utf8) : DocumentBridge.readText(url)
            text += (text.isEmpty ? "" : "\n\n") + value
        } catch { self.error = error.localizedDescription }
    }
    private func send(_ target: Target, app: URL) async {
        do {
            let url: URL
            if ["Obsidian","Bear"].contains(target.name) {
                let obsidian = target.name == "Obsidian"
                var route = URLComponents(string: obsidian ? "obsidian://new" : "bear://x-callback-url/create")!
                route.queryItems = [.init(name:obsidian ? "name" : "title",value:String(title.prefix(80)).replacingOccurrences(of:"/",with:"-")), .init(name:obsidian ? "content" : "text",value:document)]
                guard let link = route.url else { throw CocoaError(.fileWriteInvalidFileName) }
                url = link
            } else {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                url = folder.appendingPathComponent("MedCore笔记." + target.ext)
                if target.ext == "md" { try document.write(to:url,atomically:true,encoding:.utf8) }
                else { try DocumentBridge.write(document,to:url) }
                if !NSWorkspace.shared.urlsForApplications(toOpen:url).contains(where: { $0.standardizedFileURL == app.standardizedFileURL }) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([document as NSString])
                    _ = try await NSWorkspace.shared.openApplication(at:app,configuration:.init())
                    notice = "此版本未注册该文件类型。笔记已复制，可在目标笔记中粘贴。"
                    return
                }
            }
            _ = try await NSWorkspace.shared.open([url],withApplicationAt:app,configuration:.init())
        } catch { self.error = error.localizedDescription }
    }
}

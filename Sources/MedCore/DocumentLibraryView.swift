import SwiftUI
import MedCoreCore
import UniformTypeIdentifiers
import PDFKit

struct DocumentLibraryView: View {
    @AppStorage("account.apple.userID") private var user = ""
    @AppStorage("account.apple.origin") private var origin = ""
    @AppStorage("sync.endpoint") private var endpoint = MedCoreRuntimeProfile.defaultEndpoint
    @State private var library: PrivateDocumentLibrary?
    @State private var rows: [PrivateDocumentEntry] = []
    @State private var conflicts: [PrivateDocumentEntry] = []
    @State private var importing = false
    @State private var busy = false
    @State private var message = ""
    private struct OpenDocument: Identifiable {
        let entry: PrivateDocumentEntry
        let file: URL
        var id: String { entry.id }
    }
    @Environment(\.colorScheme) private var systemAppearance
    @State private var selection: OpenDocument?
    private var size: Int { rows.first { $0.id == "reader-font" }?.value ?? 16 }
    private func preference(_ key: String, name: String) -> Binding<Int> {
        Binding(get: { rows.first { $0.id == key }?.value ?? 0 }, set: { value in
            var row = rows.first { $0.id == key } ?? .init(id:key,name:name,kind:"preference")
            row.value = value
            Task { await edit(row) }
        })
    }
    private var appearance: ColorScheme? {
        switch rows.first(where: { $0.id == "reader-appearance" })?.value {
        case 1: .light
        case 2: .dark
        default: nil
        }
    }
    private var documents: [PrivateDocumentEntry] {
        let descending = rows.first { $0.id == "library-sort" }?.value == 1
        return rows.filter { $0.kind != "preference" }.sorted {
            let result = $0.name.localizedStandardCompare($1.name)
            if result == .orderedSame { return $0.id < $1.id }
            return descending ? result == .orderedDescending : result == .orderedAscending
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Button("导入教材或图片") { importing = true }
                Button("同步与恢复") { Task { await sync() } }
            }.disabled(library == nil || busy)
            Stepper("书目字号  \(size)", value:Binding(get:{size}, set:{ n in
                Task {
                    var row = rows.first { $0.id == "reader-font" } ?? .init(id:"reader-font",name:"书目字号",kind:"preference")
                    row.value = n; await edit(row)
                }
            }),in:10...42).disabled(library == nil || busy)
            Picker("阅读外观",selection:preference("reader-appearance",name:"阅读外观")) {
                Text("跟随系统").tag(0); Text("浅色").tag(1); Text("深色").tag(2)
            }.disabled(library == nil || busy)
            Picker("书目排序",selection:preference("library-sort",name:"书目排序")) {
                Text("名称升序").tag(0); Text("名称降序").tag(1)
            }.disabled(library == nil || busy)
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            ForEach(conflicts) { remote in
                VStack(alignment:.leading) {
                    Text(remote.name + " · 云端值 " + String(remote.value))
                    HStack {
                        Button("采用本机修改") { Task { await resolve(remote, keepLocal:true) } }
                        Button("采用云端修改") { Task { await resolve(remote, keepLocal:false) } }
                    }
                }.disabled(busy)
            }
            ScrollView {
                LazyVStack(alignment:.leading) {
                    ForEach(documents) { row in
                        Button {
                            Task {
                                do { guard let library else { return }; let url = try await library.localFile(row)
                                    selection = OpenDocument(entry:row,file:url)
                                } catch { message = "文件下载失败，请恢复网络后重试。" }
                            }
                        } label: {
                            Label(row.name,systemImage:row.kind == "pdf" ? "book.closed" : "photo").font(.system(size:CGFloat(size)))
                        }
                    }
                }
            }
        }.padding().fileImporter(isPresented:$importing,allowedContentTypes:[.pdf,.image]) { result in
            Task {
                do {
                    let url = try result.get()
                    let permitted = url.startAccessingSecurityScopedResource(); defer { if permitted { url.stopAccessingSecurityScopedResource() } }
                    guard let library else { return }
                    try await library.add(url,kind:url.pathExtension.lowercased() == "pdf" ? "pdf" : "image")
                    rows = try await library.entries(); await sync()
                } catch { message = "导入失败，请检查文件大小与读取权限。" }
            }
        }.sheet(item:$selection) { doc in
            PrivateDocumentReader(url:doc.file,entry:doc.entry) { page in
                guard var row = rows.first(where:{$0.id == doc.id}) else { return }
                if row.value != page { row.value = page; await edit(row) }
            }.environment(\.colorScheme, appearance ?? systemAppearance)
        }.task(id:user+"|"+origin+"|"+endpoint) {
            rows = []; conflicts = []; library = nil; selection = nil
            guard !user.isEmpty, endpoint == origin, let url = URL(string:origin) else { return }
            do {
                guard let data = try await KeychainStore().read("sync-token:"+user) else { return }
                let store = try PrivateDocumentLibrary.forAccount(endpoint:url,user:user,token:String(decoding:data,as:UTF8.self))
                try Task.checkCancellation(); library = store; rows = try await store.entries()
                while !Task.isCancelled { await sync(); try await Task.sleep(for:.seconds(30)) }
            } catch { if !Task.isCancelled { message = "私人云空间暂不可用。" } }
        }
    }
    private func edit(_ row: PrivateDocumentEntry) async {
        do { guard let library else { return }; try await library.edit(row); rows = try await library.entries(); await sync() }
        catch { message = "保存失败，请重新打开后再试。" }
    }
    private func resolve(_ row: PrivateDocumentEntry, keepLocal: Bool) async {
        do { try await library?.resolve(row,keepLocal:keepLocal); await sync() }
        catch { message = "版本已变化，请重新同步后选择。" }
    }
    private func sync() async {
        guard !busy, let library else { return }
        busy = true; defer { busy = false }
        do { try await library.synchronize(); try Task.checkCancellation(); rows = try await library.entries(); conflicts = []; message = "已同步" }
        catch NetworkError.status(409) { conflicts = await library.conflictedEntries(); if let current = try? await library.entries() { rows = current }; message = "此项在另一台设备上已修改。本机版本已保留。" }
        catch { if !Task.isCancelled { message = "同步待重试，已下载和本机导入的文件仍可使用。" } }
    }
}

private struct PrivateDocumentReader: View {
    let url: URL, entry: PrivateDocumentEntry
    let save: (Int) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var doc: PDFDocument?
    @State private var page = 1
    var body: some View {
        VStack {
            HStack { Text(entry.name).lineLimit(1); Spacer(); Button("完成") { Task { if entry.kind == "pdf" { await save(page) }; dismiss() } } }
            if let doc, let p = doc.page(at:page-1) {
                GeometryReader { g in
                    #if os(macOS)
                    Image(nsImage:p.thumbnail(of:g.size,for:.mediaBox)).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
                    #else
                    Image(uiImage:p.thumbnail(of:g.size,for:.mediaBox)).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)
                    #endif
                }
                HStack {
                    Button("上一页") { page -= 1 }.disabled(page <= 1)
                    Text("第 \(page) / \(doc.pageCount) 页").monospacedDigit()
                    Button("下一页") { page += 1 }.disabled(page >= doc.pageCount)
                }
            } else if entry.kind == "image" {
                #if os(macOS)
                if let img = NSImage(contentsOf:url) { Image(nsImage:img).resizable().scaledToFit() }
                #else
                if let img = UIImage(contentsOfFile:url.path) { Image(uiImage:img).resizable().scaledToFit().accessibilityLabel("私人图片预览") }
                #endif
            }
        }.padding().interactiveDismissDisabled(entry.kind == "pdf").onAppear {
            if entry.kind == "pdf" { doc = PDFDocument(url:url); page = max(1,min(entry.value,doc?.pageCount ?? 1)) }
        }
    }
}

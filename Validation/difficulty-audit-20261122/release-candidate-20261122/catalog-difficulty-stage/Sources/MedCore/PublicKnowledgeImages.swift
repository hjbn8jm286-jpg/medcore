import SwiftUI
import AppKit
import CryptoKit
import PDFKit

/// Only explicitly packaged, hash-checked artwork. No database, remote URL or import fallback.
enum PublicKnowledgeImageCatalog {
    struct Item: Codable, Identifiable { let id:String; let language:String; let title:String; let attribution:String; let file:String; let sha256:String }
    struct Manifest: Codable { let version:Int; let items:[Item] }
    static let order = ["systemic-arteries", "systemic-veins"]
    static func assetLanguage(_ language:String)->String? {
        switch language { case "en":return "en"; case "zh-Hans","zh-Hant":return "zh-Hans"; default:return nil }
    }
    static func select(_ data:Data, language:String)throws->[Item] {
        let m=try JSONDecoder().decode(Manifest.self,from:data)
        guard m.version == 1,m.items.count <= 4 else { throw CocoaError(.fileReadCorruptFile) }
        var seen=Set<String>()
        for i in m.items {
            guard order.contains(i.id),["en","zh-Hans"].contains(i.language),seen.insert(i.id+":"+i.language).inserted,
                  !i.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,!i.attribution.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  i.file == (i.file as NSString).lastPathComponent,!i.file.contains("\\"),!i.file.contains(".."),!i.file.isEmpty,
                  ["png","jpg","jpeg","pdf"].contains((i.file as NSString).pathExtension.lowercased()),
                  i.sha256.count == 64,i.sha256.allSatisfy({"0123456789abcdef".contains($0)}) else {throw CocoaError(.fileReadCorruptFile)}
        }
        guard let code=assetLanguage(language) else {return []}
        return m.items.filter{$0.language == code}.sorted{order.firstIndex(of:$0.id)! < order.firstIndex(of:$1.id)!}
    }
    static func read(_ url:URL,limit:Int)throws->Data {
        let attrs=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard attrs.isRegularFile == true,attrs.isSymbolicLink != true,let size=attrs.fileSize,size>0,size<=limit else{throw CocoaError(.fileReadCorruptFile)}
        let data=try Data(contentsOf:url);guard data.count==size else{throw CocoaError(.fileReadCorruptFile)};return data
    }
    static let approvedManifestSHA256="05544f1b9e19281ddd4775a1e542fd88cf6370aaa32fdb8c4b14f1032a28113b"
    static func root()->URL? { Bundle.main.resourceURL?.appendingPathComponent("PublicKnowledgeImages",isDirectory:true) }
    static func load(language:String)throws->[Item] {
        guard let root=root(),FileManager.default.fileExists(atPath:root.path) else{return []}
        let directory=root.standardizedFileURL
        guard try directory.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else{throw CocoaError(.fileReadCorruptFile)}
        let manifest=try read(directory.appendingPathComponent("manifest.json"),limit:64_000)
        guard SHA256.hash(data:manifest).map({String(format:"%02x",$0)}).joined()==approvedManifestSHA256 else{throw CocoaError(.fileReadCorruptFile)}
        return try select(manifest,language:language)
    }
    static func image(_ item:Item)throws->NSImage {
        guard let root=root() else{throw CocoaError(.fileNoSuchFile)}
        let directory=root.standardizedFileURL
        let file=directory.appendingPathComponent(item.file).standardizedFileURL
        guard item.file==file.lastPathComponent,file.path.hasPrefix(directory.path+"/") else{throw CocoaError(.fileReadCorruptFile)}
        let data=try read(file,limit:40_000_000)
        let digest=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        guard digest==item.sha256 else{throw CocoaError(.fileReadCorruptFile)}
        if item.file.lowercased().hasSuffix(".pdf") {
            guard let pdf=PDFDocument(data:data),pdf.pageCount==1,let page=pdf.page(at:0) else{throw CocoaError(.fileReadCorruptFile)}
            let box=page.bounds(for:.mediaBox)
            guard box.width>0,box.height>0,let rep=NSPDFImageRep(data:data) else{throw CocoaError(.fileReadCorruptFile)}
            let image=NSImage(size:rep.bounds.size)
            image.addRepresentation(rep)
            guard image.size.width>0,image.size.height>0 else{throw CocoaError(.fileReadCorruptFile)}
            return image
        }
        guard let image=NSImage(data:data),image.size.width>0,image.size.height>0 else{throw CocoaError(.fileReadCorruptFile)}
        return image
    }
}

struct PublicKnowledgeImagesView:View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("study.language") private var language="zh-Hans"
    @State private var items:[PublicKnowledgeImageCatalog.Item]=[]
    @State private var selected="systemic-arteries"
    @State private var image:NSImage?
    @State private var failed=false
    @State private var zoom=1.0
    private var english:Bool {language == "en"}
    private var current:PublicKnowledgeImageCatalog.Item? {items.first{$0.id==selected}}
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label(english ? "Image resources" : "图片资源",systemImage:"photo.on.rectangle").font(.title2.bold())
                Spacer()
                Button(english ? "Close" : "关闭"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Text(english ? "Public knowledge · local images" : "公共知识点库 · 本机图片").font(.caption).foregroundStyle(.secondary)
            if language == "zh-Hant" {Text("当前显示：简体中文图片").font(.caption).foregroundStyle(.secondary)}
            if !items.isEmpty {
                Picker(english ? "Image" : "图片",selection:$selected) {ForEach(items){Text(verbatim:$0.title).tag($0.id)}}
                HStack {Text(english ? "Zoom" : "缩放");Slider(value:$zoom,in:1...4);Text("\(Int(zoom*100))%").monospacedDigit();Button(english ? "Fit" : "适合窗口"){zoom=1}}
                if let image {
                    GeometryReader { geo in
                        ScrollView([.horizontal,.vertical]) {
                            Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                                .frame(width:max(1,geo.size.width)*zoom)
                                .background(.white)
                                .accessibilityLabel(current?.title ?? "")
                        }
                    }
                } else {empty}
                if let item=current {ScrollView {Text(verbatim:item.attribution).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}.frame(maxHeight:70)}
            } else {empty}
        }.padding(20).frame(minWidth:360,idealWidth:800,minHeight:340,idealHeight:700)
        .onChange(of:language,initial:true){reload()}
        .onChange(of:selected){loadImage()}
    }
    private var empty:some View {
        VStack(spacing:12) {
            Image(systemName:"photo").font(.largeTitle).accessibilityHidden(true)
            Text(failed ? (english ? "Image resource missing or invalid" : "图片资源缺失或校验未通过") : PublicKnowledgeImageCatalog.assetLanguage(language)==nil ? "此界面语言暂无已核对图片，请切换为简体中文或 English。" : (english ? "No image resources added yet" : "暂无图片资源"))
                .multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
        }.foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func reload() {
        image=nil;failed=false;zoom=1
        do {items=try PublicKnowledgeImageCatalog.load(language:language);if !items.contains(where:{$0.id==selected}){selected=items.first?.id ?? "systemic-arteries"};loadImage()}
        catch {items=[];failed=true}
    }
    private func loadImage(){image=nil;failed=false;zoom=1;guard let item=current else{return};do{image=try PublicKnowledgeImageCatalog.image(item)}catch{failed=true}}
}

func checkPublicKnowledgeImageCatalog()throws {
    if CommandLine.arguments.contains("--reviewed-bundle-checks") { try checkBundledPublicKnowledgeImages() }
    func require(_ b:Bool)throws{if !b{throw CocoaError(.validationMissingMandatoryProperty)}}
    func row(_ id:String,_ lang:String,_ file:String="fixture.png")->[String:String]{["id":id,"language":lang,"title":"Synthetic","attribution":"Synthetic fixture only","file":file,"sha256":String(repeating:"a",count:64)]}
    func data(_ rows:[[String:String]])throws->Data{try JSONSerialization.data(withJSONObject:["version":1,"items":rows])}
    let rows=[row("systemic-veins","en"),row("systemic-arteries","zh-Hans"),row("systemic-arteries","en")]
    let fixture=try data(rows)
    try require(try PublicKnowledgeImageCatalog.select(fixture,language:"en").map(\.id)==PublicKnowledgeImageCatalog.order)
    try require(try PublicKnowledgeImageCatalog.select(fixture,language:"zh-Hant").map(\.language)==["zh-Hans"])
    try require(try PublicKnowledgeImageCatalog.select(fixture,language:"fr").isEmpty)
    for invalid in [[rows[0],rows[0]],[row("systemic-arteries","en","../escape.png")],[row("systemic-arteries","en","https://invalid/image.png")]] {
        var rejected=false;do{_ = try PublicKnowledgeImageCatalog.select(data(invalid),language:"en")}catch{rejected=true};try require(rejected)
    }
    print("Public image catalog: locale isolation/order/Hant explicit fallback/unsupported locale/duplicate/path rejection passed; synthetic metadata only")
}

/// Early CLI only: reads approved bundle assets, never opens a window or Store.
func checkBundledPublicKnowledgeImages() throws {
    guard let root=PublicKnowledgeImageCatalog.root() else{throw CocoaError(.fileNoSuchFile)}
    let manifest=try PublicKnowledgeImageCatalog.read(root.appendingPathComponent("manifest.json"),limit:64_000)
    guard SHA256.hash(data:manifest).map({String(format:"%02x",$0)}).joined()==PublicKnowledgeImageCatalog.approvedManifestSHA256 else{throw CocoaError(.fileReadCorruptFile)}
    for language in ["en","zh-Hans","zh-Hant"] {
        let rows=try PublicKnowledgeImageCatalog.load(language:language)
        guard rows.map(\.id)==PublicKnowledgeImageCatalog.order, rows.allSatisfy({$0.language==PublicKnowledgeImageCatalog.assetLanguage(language)}) else{throw CocoaError(.fileReadCorruptFile)}
        for row in rows {
            _ = try PublicKnowledgeImageCatalog.image(row)
            let data=try PublicKnowledgeImageCatalog.read(root.appendingPathComponent(row.file),limit:40_000_000)
            guard let pdf=PDFDocument(data:data),pdf.pageCount==1,let page=pdf.page(at:0) else{throw CocoaError(.fileReadCorruptFile)}
            let box=page.bounds(for:.mediaBox)
            guard abs(box.width-595.276)<2,abs(box.height-841.89)<2 else{throw CocoaError(.fileReadCorruptFile)}
        }
    }
    for language in ["fr","ar","de","ja","ko","pt","ru","es"] {
        guard try PublicKnowledgeImageCatalog.load(language:language).isEmpty else{throw CocoaError(.fileReadCorruptFile)}
    }
    print("Bundle.main public images: four pinned PDFs decoded, single-page A4, exact language/order and unsupported-language isolation passed; no visual UI")
}

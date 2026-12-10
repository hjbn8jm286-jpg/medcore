import Foundation
import PDFKit
import AppKit
import CryptoKit
struct SourceManifest:Decodable {
    struct Entry:Decodable {let id,language,title,attribution,file,sha256: String}
    let version:Int
    let items:[Entry]
}
struct HandOff:Encodable {
    let id,language,title,attribution,file,sha256,originalSha256: String
    let localStudyOnly: Bool
}
func sha(_ x:Data)->String { SHA256.hash(data:x).map{String(format:"%02x",$0)}.joined() }
let args=CommandLine.arguments
guard args.count==3 else { fatalError("Provide known installed Mac assets and a private output directory") }
let origin=URL(fileURLWithPath:args[1],isDirectory:true)
let output=URL(fileURLWithPath:args[2],isDirectory:true)
guard origin.standardizedFileURL != output.standardizedFileURL else {fatalError("Separate output required")}
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
func fixedRead(_ url:URL,max:Int)throws->Data {
    let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
    guard v.isRegularFile == true && v.isSymbolicLink != true,let n=v.fileSize,n>0,n<=max else {throw CocoaError(.fileReadCorruptFile)}
    let d=try Data(contentsOf:url);guard d.count==n else {throw CocoaError(.fileReadCorruptFile)}
    return d
}
let manifest=try fixedRead(origin.appendingPathComponent("manifest.json"),max:64_000)
guard sha(manifest)=="05544f1b9e19281ddd4775a1e542fd88cf6370aaa32fdb8c4b14f1032a28113b" else { fatalError("Installed Mac source does not match approved manifest") }
let m=try JSONDecoder().decode(SourceManifest.self,from:manifest)
let expected=Set(["arteries-en.pdf","arteries-zh.pdf","veins-en.pdf","veins-zh.pdf"])
guard m.version==1,m.items.count==4,Set(m.items.map(\.file))==expected else { fatalError("Wrong source entries") }
var rows=[HandOff]()
for e in m.items {
    let data=try fixedRead(origin.appendingPathComponent(e.file),max:1_000_000)
    guard sha(data)==e.sha256,let pdf=PDFDocument(data:data),pdf.pageCount==1,let page=pdf.page(at:0) else { fatalError("Source PDF failed validation") }
    let thumbnail=page.thumbnail(of:NSSize(width:2130,height:3000),for:.mediaBox)
    guard let rep=thumbnail.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)),rep.pixelsWide>1400,rep.pixelsHigh>2000,
       let png=rep.representation(using:.png,properties:[:]),png.count<16_000_000 else { fatalError("Failed to render exact image") }
    let name=e.file.replacingOccurrences(of:".pdf",with:".png")
    try png.write(to:output.appendingPathComponent(name),options:.atomic)
    rows.append(HandOff(id:e.id,language:e.language,title:e.title,attribution:e.attribution,file:name,
        sha256:sha(png),originalSha256:e.sha256,localStudyOnly:e.id=="systemic-veins"))
}
let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
try encoder.encode(rows).write(to:output.appendingPathComponent("manifest.json"),options:.atomic)
print("Verified and prepared",rows.count,"assets in both languages (",rows.filter(\.localStudyOnly).count,"local study only )")

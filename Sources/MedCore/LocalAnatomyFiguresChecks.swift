#if DEBUG
import Foundation
import AppKit

func checkLocalAnatomyFigures() throws {
    let fm=FileManager.default
    let root=fm.temporaryDirectory.appendingPathComponent("MedCore-AnatomyOverlay-"+UUID().uuidString)
    defer{try? fm.removeItem(at:root)}
    let text=Data("第20页\nSynthetic reference\n\nExact unchanged paragraph.\n第21页\nNext page".utf8)
    let hash=LocalAnatomyFigures.digest
    guard try LocalAnatomyFigures.load(bookData:text,root:root).isEmpty else{throw OriginalTextError.invalid("Missing overlay blocks text")}
    try fm.createDirectory(at:root.appendingPathComponent("figures"),withIntermediateDirectories:true)
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:4,pixelsHigh:4,bitsPerSample:8,samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let png=rep.representation(using:.png,properties:[:])!
    try png.write(to:root.appendingPathComponent("figures/a.png"))
    let record=LocalIllustratedTextbook.ImageRecord(page:20,caption:"Synthetic diagram",file:"figures/a.png",sha256:hash(png))
    func write(_ rows:[LocalIllustratedTextbook.ImageRecord],edition:String=LocalAnatomyFigures.edition) throws -> Data {
        let d=try JSONEncoder().encode(LocalAnatomyFigures.Manifest(editionID:edition,textSHA256:hash(text),figures:rows))
        try d.write(to:root.appendingPathComponent("manifest.json"));return d
    }
    func run(_ data:Data,book:Data?=nil) throws -> [LocalAnatomyFigures.Figure] {try LocalAnatomyFigures.validatedLoad(root:root,bookData:book ?? text,accepted:[hash(data)],textPin:hash(text))}
    func reject(_ fn:()throws->Void) throws {do{try fn()}catch{return};throw OriginalTextError.invalid("Overlay failed closed regression")}
    let valid=try write([record]);let figures=try run(valid)
    guard figures.count==1,figures[0].page==20 else {throw OriginalTextError.invalid("Wrong page grouping")}
    try reject{_=try run(valid,book:Data("changed".utf8))}
    try reject{_=try LocalAnatomyFigures.load(bookData:text,root:root)} // unapproved production hash
    try reject{_=try run(write([record],edition:LocalIllustratedTextbook.edition))}
    try reject{_=try run(write([record,record]))}
    try reject{_=try run(write([.init(page:22,caption:"No page",file:record.file,sha256:record.sha256)]))}
    try reject{_=try run(write([.init(page:20,caption:"Escape",file:"figures/../a.png",sha256:record.sha256)]))}
    _=try write([record]);try Data("changed".utf8).write(to:root.appendingPathComponent(record.file));try reject{_=try run(valid)}
    try fm.removeItem(at:root.appendingPathComponent(record.file));try fm.createSymbolicLink(at:root.appendingPathComponent(record.file),withDestinationURL:root.appendingPathComponent("manifest.json"));try reject{_=try run(valid)}
    let receiptParent = root.appendingPathComponent("receipt-test")
    try fm.createDirectory(at:receiptParent,withIntermediateDirectories:true)
    let approval=LocalAnatomyFigures.Approval(version:1,editionID:LocalAnatomyFigures.edition,textSHA256:LocalTextbookOriginal.cleanReadingSHA,manifestSHA256:[hash(valid)])
    try JSONEncoder().encode(approval).write(to:receiptParent.appendingPathComponent(LocalAnatomyFigures.approvalFilename))
    guard try LocalAnatomyFigures.approved(in:receiptParent).contains(hash(valid)) else {throw OriginalTextError.invalid("Explicit receipt ignored")}
    let wrong=LocalAnatomyFigures.Approval(version:1,editionID:LocalIllustratedTextbook.edition,textSHA256:LocalTextbookOriginal.cleanReadingSHA,manifestSHA256:[hash(valid)])
    try JSONEncoder().encode(wrong).write(to:receiptParent.appendingPathComponent(LocalAnatomyFigures.approvalFilename))
    try reject{_=try LocalAnatomyFigures.approved(in:receiptParent)}
    // A receipt supplied inside an archive is not consulted by its parent lookup.
    try JSONEncoder().encode(approval).write(to:root.appendingPathComponent(LocalAnatomyFigures.approvalFilename))
    let emptyParent=root.appendingPathComponent("empty-parent")
    try fm.createDirectory(at:emptyParent,withIntermediateDirectories:true)
    guard try !LocalAnatomyFigures.approved(in:emptyParent).contains(hash(valid)) else {throw OriginalTextError.invalid("Package receipt trusted")}
    // Evidence remains entirely a function of the unchanged text, not the overlay.
    let document=try LocalTextbookOriginal.parse(text)
    let link=VerifiedTextbookLink(questionID:"synthetic",questionHash:"key",edition:LocalTextbookOriginal.edition,page:20,heading:"Synthetic reference",anchor:"Exact unchanged",paragraphHash:VerifiedTextbookLinks.hash("Exact unchanged paragraph."))
    try TextbookEvidenceSet(links:[link]).validate(document:document)
    print("Anatomy optional overlay: missing/approved/page grouping/edition/changed text/unapproved/duplicate/missing page/traversal/changed PNG/symlink and unchanged citation checks passed; temp only")
}
#endif

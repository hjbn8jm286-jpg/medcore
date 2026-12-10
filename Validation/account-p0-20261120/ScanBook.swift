import Foundation
import AppKit
import PDFKit

@main struct ScanBook {
    static func main() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        setbuf(stdout, nil)
        let count = 128
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdf = CGContext(url as CFURL, mediaBox: &bounds, nil) else { throw CocoaError(.fileWriteUnknown) }
        for index in 1...count {
            try autoreleasepool {
                guard let raster = CGContext(data: nil, width: 612, height: 792, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { throw CocoaError(.fileWriteUnknown) }
                raster.setFillColor(NSColor.white.cgColor)
                raster.fill(bounds)
                let label = String(format: "Page %03d", index)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: raster, flipped: false)
                (label as NSString).draw(at: NSPoint(x: 60, y: 680), withAttributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black])
                NSGraphicsContext.restoreGraphicsState()
                guard let image = raster.makeImage() else { throw CocoaError(.fileWriteUnknown) }
                pdf.beginPDFPage(nil)
                pdf.draw(image, in: bounds)
                pdf.endPDFPage()
            }
        }
        pdf.closePDF()
        guard let source = PDFDocument(url: url), source.pageCount == count else { throw CocoaError(.fileReadCorruptFile) }
        let start = Date()
        let book = try PDFQuizBook.load(url)
        let retrieved = book.passages.filter { $0.text.contains(String(format: "%03d", $0.page)) }
        print("pages", count, "recognized with correct page marker", retrieved.count, "unreadable", book.unreadablePages, "seconds", Date().timeIntervalSince(start))
        print("Examples of differing markers", book.passages.filter { !$0.text.contains(String(format: "%03d", $0.page)) }.prefix(5).map { [$0.text, String($0.page)] })
        guard Set(book.passages.map(\.page)).count == count, book.unreadablePages == 0 else { exit(1) }
    }
}

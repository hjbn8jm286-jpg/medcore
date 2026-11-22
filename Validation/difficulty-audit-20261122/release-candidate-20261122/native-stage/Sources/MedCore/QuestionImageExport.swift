import Foundation
import CoreText
import ImageIO
import UniformTypeIdentifiers
import MedCoreCore

/// One bitmap at a time. All dimensions below are logical points at 2× output.
enum QuestionImageExport {
    private static let width = 720
    private static let height = 960
    private static let margin: CGFloat = 44
    private static let bottom: CGFloat = 46

    private struct Line {
        let text: CTLine
        let ascent: CGFloat
        let height: CGFloat
    }

    private static func lines(_ string: String, bold: Bool) -> [Line] {
        let font = CTFontCreateWithName((bold ? "PingFangSC-Semibold" : "PingFangSC-Regular") as CFString, bold ? 18 : 16, nil)
        let attributed = NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.12, alpha: 1)
        ])
        let setter = CTTypesetterCreateWithAttributedString(attributed)
        var result = [Line]()
        var index = 0
        while index < attributed.length {
            let count = max(1, CTTypesetterSuggestLineBreak(setter, index, CGFloat(width) - 2 * margin))
            let line = CTTypesetterCreateLine(setter, CFRange(location: index, length: count))
            var ascent: CGFloat = 0, descent: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            result.append(Line(text: line, ascent: ascent, height: ceil(ascent + descent) + 5))
            index += count
        }
        return result
    }

    static func write(_ questions: [ExchangeQuestion], teacher: Bool, in parent: URL, language: String = "zh-Hans") throws -> URL {
        guard !questions.isEmpty else { throw ExchangeError.invalid("当前范围没有题目。") }
        let manager = FileManager.default
        let token = UUID().uuidString
        let stage = parent.appendingPathComponent(".MedCore-" + token, isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        guard let context = CGContext(data: nil, width: width * 2, height: height * 2, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        context.scaleBy(x: 2, y: 2)
        func blank() {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        var y = CGFloat(height) - margin
        var page = 1
        func flush() throws {
            try autoreleasepool {
                let name = String(format: "MedCore-%05d.png", page)
                let file = stage.appendingPathComponent(name)
                guard let image = context.makeImage(),
                      let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
                else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(output, image, nil)
                guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
            }
            page += 1
            y = CGFloat(height) - margin
            blank()
        }
        blank()
        for (index, question) in questions.enumerated() {
            try autoreleasepool {
                let title = language == "zh-Hans" ? "\(index + 1)." : ExportPresentation.heading(index + 1, language: language)
                var block = lines(title + "  " + question.prompt, bold: true)
                for (i, option) in question.options.enumerated() {
                    let label = i < 26 ? String(UnicodeScalar(65 + i)!) : String(i + 1)
                    block += lines(label + ".  " + option, bold: false)
                }
                if teacher {
                    block += lines(language == "zh-Hans" ? "答案：" + question.displayAnswer : ExportPresentation.referenceAnswer(question.displayAnswer, language: language), bold: false)
                    if !question.explanation.isEmpty { block += lines(ExportPresentation.explanation(question.explanation, language: language), bold: false) }
                }
                if y < CGFloat(height) - margin && block.reduce(CGFloat(0), { $0 + $1.height }) > y - bottom {
                    try flush()
                }
                for line in block {
                    if y - line.height < bottom { try flush() }
                    context.textPosition = CGPoint(x: margin, y: y - line.ascent)
                    CTLineDraw(line.text, context)
                    y -= line.height
                }
                y -= 16
            }
        }
        try flush()
        let folder = parent.appendingPathComponent("MedCore-PNG-" + String(token.prefix(8)), isDirectory: true)
        try manager.moveItem(at: stage, to: folder)
        return folder.appendingPathComponent("MedCore-00001.png")
    }
}

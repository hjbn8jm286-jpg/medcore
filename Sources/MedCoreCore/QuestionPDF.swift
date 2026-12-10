import Foundation
import CoreGraphics
import CoreText

/// 题目 PDF 渲染（E4b）。
///
/// 只用 CoreGraphics + CoreText，不依赖 AppKit/UIKit，因此 macOS 与 iOS 共用同一份实现：
/// iOS 用它替代 `NSPrintOperation`（打印 → 导出 PDF 再走系统分享），macOS 也可以复用。
///
/// 排版策略：把整本书的题目拼成一条属性字符串，用 `CTFramesetter` 逐页取"可见范围"，
/// 画完一页从上次结束的位置继续——中文换行与分页都交给 CoreText，避免手写断行。
public enum QuestionPDF {
    public static let defaultPageSize = CGSize(width: 595, height: 842)   // A4 @72dpi
    private static let margin: CGFloat = 48

    /// 渲染整本教材的题目。
    public static func render(book: String, questions: [Question],
                              pageSize: CGSize = defaultPageSize) -> Data {
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output) else { return Data() }
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return Data() }

        let text = attributed(book: book, questions: questions)
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        var offset = 0
        let total = (text.string as NSString).length
        repeat {
            context.beginPDFPage(nil)
            let frame = CGRect(x: margin, y: margin, width: pageSize.width - margin * 2,
                               height: pageSize.height - margin * 2)
            let path = CGPath(rect: frame, transform: nil)
            let page = CTFramesetterCreateFrame(framesetter, CFRangeMake(offset, 0), path, nil)
            CTFrameDraw(page, context)
            let visible = CTFrameGetVisibleStringRange(page)
            context.endPDFPage()
            offset += visible.length
            // 一页都放不下时（例如字号异常）直接结束，避免死循环。
            if visible.length == 0 { break }
        } while offset < total
        context.closePDF()
        return output as Data
    }

    private static func attributed(book: String, questions: [Question]) -> NSAttributedString {
        let titleFont = CTFontCreateUIFontForLanguage(.system, 20, "zh-Hans" as CFString)
            ?? CTFontCreateWithName("Helvetica" as CFString, 20, nil)
        let bodyFont = CTFontCreateUIFontForLanguage(.system, 11, "zh-Hans" as CFString)
            ?? CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        let output = NSMutableAttributedString()

        func append(_ value: String, font: CTFont) {
            output.append(NSAttributedString(string: value, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0, alpha: 1),
            ]))
        }

        append(book + "\n\n", font: titleFont)
        if questions.isEmpty {
            append("这本教材暂无题目。\n", font: bodyFont)
            return output
        }
        for (index, question) in questions.enumerated() {
            append("\(index + 1). \(question.prompt)\n", font: bodyFont)
            for (option, value) in question.options.enumerated() {
                append("   \(String(UnicodeScalar(65 + option) ?? "A")). \(value)\n", font: bodyFont)
            }
            let answer = question.answer >= 0 && question.answer < question.options.count
                ? String(UnicodeScalar(65 + question.answer) ?? "A") : "见解析"
            append("   答案：\(answer)\n", font: bodyFont)
            if !question.explanation.isEmpty {
                append("   解析：\(question.explanation)\n", font: bodyFont)
            }
            append("\n", font: bodyFont)
        }
        return output
    }
}

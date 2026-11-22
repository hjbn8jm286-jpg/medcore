import AppKit
import CoreText
import Foundation

let json = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let labels = try JSONDecoder().decode([String:String].self, from: json)
let paragraph = NSMutableParagraphStyle()
paragraph.baseWritingDirection = .rightToLeft
paragraph.alignment = .right
paragraph.lineBreakMode = .byWordWrapping
let font = CTFontCreateWithName("Helvetica" as CFString, 13, nil)
let attr: [NSAttributedString.Key: Any] = [
    .paragraphStyle: paragraph, NSAttributedString.Key(kCTFontAttributeName as String): font
]
var maxLines: [Int:Int] = [:]
for width in [220, 340] {
    var rows = 0
    for value in labels.values {
        let attributed = NSAttributedString(string:value, attributes:attr)
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(attributed), CFRange(location:0,length:0),
            CGPath(rect:CGRect(x:0,y:0,width:width,height:300),transform:nil),nil)
        let range = CTFrameGetVisibleStringRange(frame)
        precondition(range.location == 0 && range.length == attributed.length)
        let lines = CTFrameGetLines(frame) as NSArray
        precondition(lines.count > 0 && lines.count <= 10)
        maxLines[width] = max(maxLines[width,default:0],lines.count)
        rows += 1
    }
    precondition(rows == labels.count)
    print("RTL typesetting width \(width) pt: \(rows) labels fit offscreen CoreText frame, max \(maxLines[width]!) lines; not a production GUI test")
}

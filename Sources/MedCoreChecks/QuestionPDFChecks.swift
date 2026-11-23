import CoreGraphics
import Foundation
import MedCoreCore

/// 题目 PDF 渲染检查（E4b）。
///
/// 只验证可自动判定的部分：是合法 PDF、页数符合预期、内容非空。
/// 版式观感需要人工看渲染结果，不做像素断言。
func questionPDFChecks() throws {
    // Question 没有公开的成员初始化器，测试里走同一条解码路径。
    func question(_ index: Int) -> Question {
        let json = """
        {"developmentOnly":false,"medicallyReviewed":false,"packageNamespace":"fixture","localID":\(index),"textbook":"合成教材",
         "prompt":"第\(index)题：膝关节由股骨下端与胫骨上端构成，属于滑车关节。",
         "options":["对","错"],"answer":0,
         "explanation":"合成解析，用于验证 PDF 渲染链路，不作为医学内容。",
         "chapter":"第一章","knowledge":"膝关节","kind":"单选","difficulty":1}
        """
        return try! JSONDecoder().decode(Question.self, from: Data(json.utf8))
    }

    // 1. 单题：合法 PDF 头，可被 CoreGraphics 打开。
    let single = QuestionPDF.render(book: "合成教材", questions: [question(1)])
    try verify(single.count > 1_000)
    try verify(single.prefix(5) == Data("%PDF-".utf8))
    guard let provider = CGDataProvider(data: single as CFData),
          let document = CGPDFDocument(provider) else {
        throw NSError(domain: "QuestionPDFCheck", code: 1, userInfo: [NSLocalizedDescriptionKey: "生成的 PDF 无法解析"])
    }
    try verify(document.numberOfPages >= 1)

    // 2. 大量题目必须分页，而不是全部挤在一页。
    let many = (1...60).map(question)
    let multi = QuestionPDF.render(book: "合成教材", questions: many)
    guard let multiProvider = CGDataProvider(data: multi as CFData),
          let multiDocument = CGPDFDocument(multiProvider) else {
        throw NSError(domain: "QuestionPDFCheck", code: 2, userInfo: [NSLocalizedDescriptionKey: "多页 PDF 无法解析"])
    }
    try verify(multiDocument.numberOfPages >= 3)

    // 3. 空教材也要产出可打开的 PDF（不能崩、不能是空文件）。
    let empty = QuestionPDF.render(book: "空教材", questions: [])
    try verify(empty.prefix(5) == Data("%PDF-".utf8))
    try verify(CGPDFDocument(CGDataProvider(data: empty as CFData)!)?.numberOfPages ?? 0 >= 1)

    // 可选：把样例写到指定路径，便于人工检查排版与中文渲染。
    if let samplePath = ProcessInfo.processInfo.environment["MEDCORE_PDF_SAMPLE"] {
        try multi.write(to: URL(fileURLWithPath: samplePath), options: .atomic)
        print("  样例已写入 \(samplePath)")
    }

    print("PASS: question PDF (valid header, \(document.numberOfPages) page single, \(multiDocument.numberOfPages) pages for 60 questions, empty book safe)")
}

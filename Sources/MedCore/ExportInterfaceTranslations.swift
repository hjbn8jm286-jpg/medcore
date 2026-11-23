import Foundation
import MedCoreCore

enum ExportInterfaceTranslations {
    static let entries: [String:[String:String]] = [
        "MedCore试卷|MedCore 試卷|MedCore Exam|Examen MedCore|اختبار MedCore|Экзамен MedCore|Examen MedCore|Prova MedCore|MedCore 試験問題|MedCore 시험지|MedCore-Prüfung",
        "试卷信息：题数 %lld · 总分 %lld · 时限 %lld 分钟|試卷資訊：題數 %lld・總分 %lld・時限 %lld 分鐘|Exam details: %lld questions · %lld points · %lld minutes|Examen : %lld questions · %lld points · %lld minutes|بيانات الاختبار: الأسئلة %lld · الدرجة %lld · الدقائق %lld|Параметры экзамена: заданий %lld · баллов %lld · минут %lld|Examen: %lld preguntas · %lld puntos · %lld minutos|Prova: %lld questões · %lld pontos · %lld minutos|試験情報：%lld 問・%lld 点・%lld 分|시험 정보: %lld문제 · %lld점 · %lld분|Prüfung: %lld Fragen · %lld Punkte · %lld Minuten",
        "第%lld题|第 %lld 題|Question %lld|Question %lld|السؤال %lld|Задание %lld|Pregunta %lld|Questão %lld|第 %lld 問|문제 %lld|Frage %lld",
        "分值 %lld|配分 %lld|Points: %lld|Points : %lld|الدرجة: %lld|Баллы: %lld|Puntos: %lld|Pontos: %lld|配点：%lld|배점: %lld|Punkte: %lld",
        "参考答案：|參考答案：|Answer: |Réponse : |الإجابة: |Ответ: |Respuesta: |Resposta: |解答：|정답: |Lösung: ",
        "解析：|解析：|Explanation: |Explication : |الشرح: |Объяснение: |Explicación: |Explicação: |解説：|해설: |Erklärung: ",
        "学生版|學生版|Student Edition|Version élève|نسخة الطالب|Версия для учащихся|Versión para estudiantes|Versão do aluno|受験者用|학생용|Schülerausgabe"
    ].reduce(into: [:]) { result, line in
        let strings = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let locales = ["zh-Hans","zh-Hant","en","fr","ar","ru","es","pt","ja","ko","de"]
        precondition(strings.count == locales.count)
        result[strings[0]] = Dictionary(uniqueKeysWithValues: zip(locales, strings))
    }
}

/// Presentation only: labels are localized independently from payload and
/// cannot be used as a serializer for the import-compatible exchange formats.
enum ExportPresentation {
    static func text(_ key: String, language: String) -> String {
        ExportInterfaceTranslations.entries[key]?[language] ?? InterfaceLanguage.text(key, language)
    }
    static func number(_ key: String, language: String, _ values: Int...) -> String {
        String(format: text(key, language: language), locale: Locale(identifier: language),
               arguments: values.map { Int64($0) as CVarArg })
    }
    static func heading(_ index: Int, language: String) -> String {
        number("第%lld题", language: language, index)
    }
    static func referenceAnswer(_ value: String, language: String) -> String {
        text("参考答案：", language: language) + value
    }
    static func explanation(_ value: String, language: String) -> String {
        text("解析：", language: language) + value
    }
    static func questions(_ rows: [ExchangeQuestion], teacher: Bool, language: String) -> String {
        rows.enumerated().map { index, row in
            var lines = [heading(index + 1, language: language) + "  " + row.prompt]
            lines += options(row.options)
            if teacher {
                lines.append(referenceAnswer(row.displayAnswer, language: language))
                if !row.explanation.isEmpty { lines.append(explanation(row.explanation, language: language)) }
            }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
    static func options(_ rows: [String]) -> [String] {
        rows.enumerated().map { index, value in
            let letter = index < 26 ? String(UnicodeScalar(65 + index)!) : String(index + 1)
            return letter + ". " + value
        }
    }
}

extension FixedExam {
    func presentationDocument(teacher: Bool, language: String) -> String {
        if language == "zh-Hans" { return document(teacher: teacher) }
        let summary = ExportPresentation.number("试卷信息：题数 %lld · 总分 %lld · 时限 %lld 分钟",
                                                 language: language, items.count, total, rules.minutes)
        let blocks = items.enumerated().map { index, item -> String in
            let q = item.question
            let kind = InterfaceLanguage.text(q.kind, language)
            let points = ExportPresentation.number("分值 %lld", language: language, item.points)
            var lines = [ExportPresentation.heading(index + 1, language: language) + "  [\(kind) · \(points)] " + q.prompt]
            lines += ExportPresentation.options(q.options)
            if teacher {
                lines.append(ExportPresentation.referenceAnswer(ExchangeQuestion(question: q).displayAnswer, language: language))
                if !q.explanation.isEmpty { lines.append(ExportPresentation.explanation(q.explanation, language: language)) }
                lines += (q.scoringPoints ?? []).map { "• " + $0 }
            }
            return lines.joined(separator: "\n")
        }
        return ([rules.name.isEmpty ? ExportPresentation.text("MedCore试卷", language: language) : rules.name, summary] + blocks)
            .joined(separator: "\n\n")
    }
}

#if os(macOS)
func checkExportInterfaceLocalization() throws {
    let row = ExchangeQuestion(textbook: "原版教材α", prompt: "照抄题干β", options: ["原选项γ","原选项δ"], answer: 1, explanation: "解析原字ε")
    for language in InterfaceLanguage.codes {
        let student = ExportPresentation.questions([row], teacher: false, language: language)
        let teacher = ExportPresentation.questions([row], teacher: true, language: language)
        guard student.contains("照抄题干β"), student.contains("A. 原选项γ"), student.contains("B. 原选项δ"),
              !student.contains("解析原字ε"),
              teacher.contains(ExportPresentation.referenceAnswer(row.displayAnswer, language: language)),
              teacher.contains(ExportPresentation.explanation("解析原字ε", language: language)) else {
            throw ExchangeError.invalid("Localized print payload regression: " + language)
        }
        for format in [QuestionExchange.Format.json, .csv, .tsv] {
            let encoded = try QuestionExchange.encode([row], format: format, teacher: true)
            let back = try QuestionExchange.decode(encoded, format: format)
            guard back.count == 1, back[0].textbook == row.textbook, back[0].prompt == row.prompt, back[0].options == row.options,
                  back[0].answer == row.answer, back[0].explanation == row.explanation else {
                throw ExchangeError.invalid("Canonical exchange regression: " + language + " / " + format.rawValue)
            }
        }
        let html = DocumentBridge.htmlDocument("教材原字α <x> & \"原文\"", language: language)
        let htmlLanguage = language == "zh-Hans" ? "zh-CN" : language
        guard html.contains("lang=\"\(htmlLanguage)\""),
              html.contains("教材原字α &lt;x&gt; &amp; &quot;原文&quot;"),
              html.contains("<title>" + (language == "zh-Hans" ? "MedCore 试题" : ExportPresentation.text("MedCore试卷", language: language)) + "</title>") else {
            throw ExchangeError.invalid("Localized HTML metadata or payload regression: " + language)
        }
        let legacyTXT = String(decoding: try QuestionExchange.encode([row], format: .txt, teacher: true), as: UTF8.self)
        guard legacyTXT.contains("答案："), legacyTXT.contains("解析：解析原字ε") else {
            throw ExchangeError.invalid("Legacy text headings regression")
        }
    }
    print("Export localization: 11 presentation locales and 33 canonical in-memory round trips checked; stable TXT headings")
}
#endif

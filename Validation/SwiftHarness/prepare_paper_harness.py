from pathlib import Path
v=Path(__file__).resolve().parent;project=v.parents[1];app=project/'Sources/MedCore';pr=project/'Sources/MedCoreCore'
s=(v/'Harness.swift').read_text().replace('try await runHarness()','')
s=s.replace('''    func executeForTest(_ sql:String)throws''','''    var testQuestions:[String:Question]=[:]
    func setQuestionForTest(_ q:Question){testQuestions[q.id]=q}
    func resolveQuestion(_ reference:String)throws->Question?{testQuestions[reference]}
    func executeForTest(_ sql:String)throws''')
source=(pr/'QuestionExchange.swift').read_text();s+=source[source.index('extension ExchangeQuestion {\n    public var displayAnswer'):source.index('extension ExchangeQuestion {\n    /// Generic stems')]
s+=(app/'ExamDefinition.swift').read_text().replace('import MedCoreCore','')
s+='''\npublic enum PersonalExamArchive {
private static let lock=NSRecursiveLock()
public static func coordinated<T>(_ body:()throws->T)rethrows->T{lock.lock();defer{lock.unlock()};return try body()}
}
@MainActor struct ExamShelf { static let paperSaved=Notification.Name("MedCore.paperSaved") }
'''
s+=(app/'PaperSyncAdapter.swift').read_text().replace('import MedCoreCore','')
s+=(v/'PaperTests.swift').read_text();(v/'PaperHarness.swift').write_text(s)

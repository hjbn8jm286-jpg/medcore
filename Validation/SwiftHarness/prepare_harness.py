from pathlib import Path
v=Path(__file__).resolve().parent;project=v.parents[1];r=project/'Sources/MedCoreCore/Sync';pr=project/'Sources/MedCoreCore'
s=(v/'Stubs.swift').read_text()
a=s.index('public struct ExchangeQuestion:');b=s.index('public enum QuestionIdentity',a)
source=(pr/'QuestionExchange.swift').read_text();model=source[source.index('public struct ExchangeQuestion:'):source.index('public enum QuestionExchange')];model+=source[source.index('extension ExchangeQuestion {\n    /// Generic stems'):]
question=(pr/'Store.swift').read_text();question=question[question.index('public struct Question:'):question.index('public enum QuestionIdentity')]
s=s[:a]+'public struct LocalizedQuestion:Codable,Sendable{}\n'+question+model+s[b:]
s=s.replace('''    public func capturePage(after:String)async throws->String? {nil}''','''    public var unsupportedRowCount:Int {0}
    public func capturePage(after:String)async throws->String? {nil}''')
s=s.replace('''        sqlite3_busy_timeout(handle,10000)
''','''        sqlite3_busy_timeout(handle,10000)
        try Self.topicSchema(handle,temporary:false)
''')
topic=(pr/'TopicCatalog.swift').read_text();topic=topic[topic.index('public struct StudyTopic:'):topic.index('    static func indexTopics')]+'}\n'
recorded=(pr/'StructuredAnswer.swift').read_text();recorded=recorded[recorded.index('struct RecordedResponse:'):recorded.index('extension Store')]
(v/'ModelStubs.swift').write_text(s+'\n'+topic+'\n'+recorded)
parts=[v/'ModelStubs.swift']+[r/n for n in ['SyncProtocol.swift','SyncLedger.swift','SyncUploadBatch.swift','SyncEngine.swift','BusinessSyncAdapter.swift']]+[v/'Tests.swift']
(v/'Harness.swift').write_text('\n'.join(p.read_text() for p in parts))

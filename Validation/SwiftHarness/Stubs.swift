// Linux harness only: app models/platform crypto are minimal substitutes.
// This is NOT a macOS production build or validation of the substituted models.
import Foundation
import CSQLite
public enum StoreError: Error { case invalidInput }
final class SQLiteConnection: @unchecked Sendable {
    let handle: OpaquePointer?
    init(_ handle: OpaquePointer?) { self.handle=handle }
    deinit { sqlite3_close(handle) }
}
enum DatabaseMigrations {
    static func execute(_ db:OpaquePointer?, _ sql:String) throws {
        guard sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK else { throw StoreError.invalidInput }
    }
}
public enum CryptoService {
    public static func sha256(_ data:Data)->String {
        let process=Process(); process.executableURL=URL(fileURLWithPath:"/usr/bin/sha256sum")
        let input=Pipe(),output=Pipe(); process.standardInput=input;process.standardOutput=output
        try! process.run(); input.fileHandleForWriting.write(data);try! input.fileHandleForWriting.close()
        let bytes=output.fileHandleForReading.readDataToEndOfFile();process.waitUntilExit()
        return String(decoding:bytes,as:UTF8.self).components(separatedBy:" ")[0]
    }
}
public struct ExchangeQuestion:Codable,Sendable {
    var textbook:String;var prompt:String;var options:[String];var answer:Int;var explanation:String;var knowledge:String?
    var contentHash:String { CryptoService.sha256(Data((prompt+options.joined()+String(answer)+explanation).utf8)) }
    func validate(allowPendingAnswer:Bool=false)throws { guard !prompt.isEmpty else{throw StoreError.invalidInput} }
}
public struct Question:Sendable {let id:String}
public enum QuestionIdentity {
    public static func reference(package:String,localID:Int64)->String { CryptoService.sha256(Data(package.utf8))+":"+String(localID) }
}
struct PrivateQuestionReference {
    init?(_ text:String) { let p=text.split(separator:":");guard p.count==3,p[0]=="private",p[1].count==64,p[2].count==64 else{return nil} }
}
public enum PublicQuestionSyncReference {
    public static func validate(_ text:String)throws {
        let p=text.split(separator:":");guard p.count==2,UUID(uuidString:String(p[0])) != nil,Int64(p[1]) != nil else{throw SyncFailure.invalidRecord}
    }
}
public actor Store {
    let connection:SQLiteConnection
    var db:OpaquePointer? {connection.handle}
    public nonisolated let folder:URL
    init(directory:URL)throws {
        folder=directory;try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var handle:OpaquePointer?;guard sqlite3_open(directory.appendingPathComponent("business.sqlite").path,&handle)==SQLITE_OK else{throw StoreError.invalidInput};connection=SQLiteConnection(handle)
        sqlite3_busy_timeout(handle,10000)
        try DatabaseMigrations.execute(handle,"""
        CREATE TABLE IF NOT EXISTS attempts(id TEXT PRIMARY KEY,question_id TEXT NOT NULL,choice INTEGER NOT NULL,correct INTEGER NOT NULL,created REAL NOT NULL,elapsed REAL NOT NULL,response TEXT);
        CREATE TABLE IF NOT EXISTS mistakes(question_id TEXT PRIMARY KEY,updated REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS annotations(question_id TEXT PRIMARY KEY,note TEXT NOT NULL,favorite INTEGER NOT NULL,mastered INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS private_questions(id INTEGER PRIMARY KEY AUTOINCREMENT,textbook TEXT NOT NULL,prompt TEXT NOT NULL,options TEXT NOT NULL,answer INTEGER NOT NULL,explanation TEXT NOT NULL,stem_hash TEXT NOT NULL,payload TEXT,UNIQUE(textbook,stem_hash));
        """)
    }
    func executeForTest(_ sql:String)throws {try DatabaseMigrations.execute(db,sql)}
    func portablePrivateReference(_ local:String)throws->String? { try syncMappedReference(local) }
}
public actor KnowledgeSyncAdapter:PrivateSyncAdapter {
    public init(store:Store,ledger:SyncLedger,userID:String,deviceID:String){}
    public func capturePage(after:String)async throws->String? {nil}
    public func applyRemote(_ record:SyncRecord,expectedLocalRevision:UUID?)async throws {throw SyncFailure.unsupportedEntity}
    public func copyForConflict(_ record:SyncRecord)async throws->SyncRecord {throw SyncFailure.unsupportedEntity}
}

import Foundation
import CSQLite

public struct KnowledgePoint: Identifiable, Codable, Sendable {
    public var medicallyReviewed: Bool? = nil
    public var editionID: String?
    public var reviewSource: String? = nil
    public var id: String
    public var title: String
    public var body: String
    public var textbook: String
    public var chapter: String
    public var questionReferences: [String]
    public var origin: String
    public var isPublic: Bool
    public init(id: String = UUID().uuidString, title: String = "", body: String = "", textbook: String = "", chapter: String = "", questionReferences: [String] = [], origin: String = "manual", isPublic: Bool = false, editionID: String? = nil) {
        self.editionID = editionID
        self.id=id; self.title=title; self.body=body; self.textbook=textbook; self.chapter=chapter; self.questionReferences=questionReferences; self.origin=origin; self.isPublic=isPublic
    }
    public func validate() throws {
        guard !id.isEmpty, !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, title.count<=500, body.count<=100_000, questionReferences.count<=1000, ["manual","imported"].contains(origin) else { throw StoreError.invalidInput }
    }
}
extension Store {
    public func privateKnowledge(search: String = "", textbook: String = "", chapter: String = "", question: String = "", after: String = "") throws -> [KnowledgePoint] {
        try queryPrivateKnowledge(search: search, textbook: textbook, chapter: chapter, question: question, after: after, columns: "id,title,body,textbook,chapter,question_refs,origin,edition_id") { s in
            func t(_ i: Int32) -> String { String(cString: sqlite3_column_text(s,i)) }
            return KnowledgePoint(id:t(0), title:t(1), body:t(2), textbook:t(3), chapter:t(4), questionReferences:try JSONDecoder().decode([String].self,from:Data(t(5).utf8)), origin:t(6), editionID: sqlite3_column_text(s,7).map { String(cString:$0) })
        }
    }

    public func privateKnowledgeTitles(search: String, textbook: String, question: String) throws -> [(id: String, title: String)] {
        try queryPrivateKnowledge(search: search, textbook: textbook, chapter: "", question: question, after: nil, columns: "id,title") { s in
            (String(cString: sqlite3_column_text(s,0)), String(cString: sqlite3_column_text(s,1)))
        }
    }

    private func queryPrivateKnowledge<Row>(search: String, textbook: String, chapter: String, question: String, after: String?, columns: String, decode: (OpaquePointer?) throws -> Row) throws -> [Row] {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        let plan = MedicalSearch.predicate(search, context: textbook, field: "lower(title||' '||body||' '||chapter)", first: 7, visibility: "personal")
        let base = "SELECT \(columns) /*rank*/ FROM private_knowledge WHERE deleted=0 AND (\(plan.0)) AND (?3='' OR textbook=?3) AND (?4='' OR chapter=?4) AND (?5='' OR EXISTS(SELECT 1 FROM json_each(question_refs) WHERE value=?5 OR value=?6))"
        let sql: String
        if after != nil {
            sql = MedicalSearch.ordered(base,cursor:"?1",emptyCursor:"''",id:"id",terms:plan.1,first:7,fields:[("title",10),("chapter",10),("body",2)])
        } else {
            sql = base.replacingOccurrences(of: "/*rank*/", with: "") + " ORDER BY id"
        }
        guard sqlite3_prepare_v2(db,sql,-1,&s,nil)==SQLITE_OK else { throw StoreError.invalidInput }
        for (i,v) in [after ?? "",search,textbook,chapter,question,try portablePrivateReference(question) ?? question].enumerated() { _ = v.withCString { sqlite3_bind_text(s,Int32(i+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) } }
        for (i,value) in plan.1.enumerated() { _ = value.withCString { sqlite3_bind_text(s,Int32(7+i),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) } }
        var rows: [Row] = []
        var status = sqlite3_step(s)
        while status == SQLITE_ROW {
            try Task.checkCancellation()
            rows.append(try decode(s))
            status = sqlite3_step(s)
        }
        guard status == SQLITE_DONE else { throw StoreError.invalidInput }
        return rows
    }
    public func saveTextbookSelectionIfNew(_ point: KnowledgePoint) throws -> Bool {
        guard !point.isPublic, point.id.hasPrefix("reader-mark-"), point.editionID != nil else { throw StoreError.invalidInput }
        try point.validate()
        try DatabaseMigrations.execute(db, "BEGIN IMMEDIATE")
        do {
            var exists = false
            do {
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }
                guard sqlite3_prepare_v2(db, "SELECT 1 FROM private_knowledge WHERE id=?", -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
                _ = point.id.withCString { sqlite3_bind_text(statement, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                let result = sqlite3_step(statement)
                guard result == SQLITE_ROW || result == SQLITE_DONE else { throw StoreError.invalidInput }
                exists = result == SQLITE_ROW
            }
            if !exists { try writeKnowledge(point, deleted: false, enqueue: false) }
            try DatabaseMigrations.execute(db, "COMMIT")
            return !exists
        } catch {
            try? DatabaseMigrations.execute(db, "ROLLBACK")
            throw error
        }
    }
    public func saveKnowledge(_ point: KnowledgePoint) throws {
        guard !point.isPublic else { throw ExchangeError.invalid("公共知识点只读，请新建私人知识点。") }
        try point.validate()
        try DatabaseMigrations.execute(db,"BEGIN IMMEDIATE")
        do { try writeKnowledge(point,deleted:false); try DatabaseMigrations.execute(db,"COMMIT") }
        catch { try? DatabaseMigrations.execute(db,"ROLLBACK"); throw error }
    }
    public func deleteKnowledge(_ point: KnowledgePoint) throws {
        guard !point.isPublic else { throw ExchangeError.invalid("公共知识点不可单独删除。") }
        try point.validate()
        try DatabaseMigrations.execute(db,"BEGIN IMMEDIATE")
        do { try writeKnowledge(point,deleted:true); try DatabaseMigrations.execute(db,"COMMIT") }
        catch { try? DatabaseMigrations.execute(db,"ROLLBACK"); throw error }
    }
    public func deletePrivateKnowledge(ids: Set<String>) throws {
        try DatabaseMigrations.execute(db, "BEGIN IMMEDIATE")
        do {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql = "SELECT title,body,textbook,chapter,question_refs,origin,edition_id FROM private_knowledge WHERE id=? AND deleted=0"
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw StoreError.invalidInput }
            for id in ids {
                sqlite3_reset(statement)
                sqlite3_bind_text(statement, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                let result = sqlite3_step(statement)
                if result == SQLITE_DONE { continue }
                guard result == SQLITE_ROW else { throw StoreError.invalidInput }
                func field(_ i: Int32) -> String { String(cString: sqlite3_column_text(statement, i)) }
                let refs = try JSONDecoder().decode([String].self, from: Data(field(4).utf8))
                let point = KnowledgePoint(id: id, title: field(0), body: field(1), textbook: field(2), chapter: field(3), questionReferences: refs, origin: field(5), editionID: sqlite3_column_text(statement,6).map { String(cString:$0) })
                try writeKnowledge(point, deleted: true)
            }
            try DatabaseMigrations.execute(db, "COMMIT")
        } catch {
            try? DatabaseMigrations.execute(db, "ROLLBACK")
            throw error
        }
    }
    func writeKnowledge(_ point:KnowledgePoint,deleted:Bool,enqueue:Bool=true) throws {
        var s:OpaquePointer?;defer{sqlite3_finalize(s)}
        let refs=String(decoding:try JSONEncoder().encode(point.questionReferences),as:UTF8.self)
        guard sqlite3_prepare_v2(db,"INSERT INTO private_knowledge(id,title,body,textbook,chapter,question_refs,origin,updated,deleted,revision,edition_id) VALUES(?,?,?,?,?,?,?,?,?,1,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,body=excluded.body,textbook=excluded.textbook,chapter=excluded.chapter,question_refs=excluded.question_refs,origin=excluded.origin,updated=excluded.updated,deleted=excluded.deleted,edition_id=excluded.edition_id,revision=private_knowledge.revision+1",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        for(i,v) in [point.id,point.title,point.body,point.textbook,point.chapter,refs,point.origin].enumerated(){_ = v.withCString{sqlite3_bind_text(s,Int32(i+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}}
        let now=Date().timeIntervalSince1970;sqlite3_bind_double(s,8,now);sqlite3_bind_int(s,9,deleted ? 1:0)
        if let edition = point.editionID { _ = edition.withCString { sqlite3_bind_text(s,10,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) } }
        guard sqlite3_step(s)==SQLITE_DONE else{throw StoreError.invalidInput}
        guard enqueue else{return}
        let event=UUID().uuidString
        let pointData=try JSONEncoder().encode(point)
        let payload=String(decoding:try JSONEncoder().encode(["kind":deleted ? "knowledge_delete":"knowledge_upsert","point":String(decoding:pointData,as:UTF8.self)]),as:UTF8.self).replacingOccurrences(of:"'",with:"''")
        try DatabaseMigrations.execute(db,"INSERT INTO outbox VALUES('\(event)','\(payload)',\(now))")
    }
    public func importKnowledge(_ points:[KnowledgePoint]) throws->Int {
        guard !points.isEmpty,points.count<=10_000 else{throw StoreError.invalidInput}
        for p in points{guard !p.isPublic else{throw StoreError.invalidInput};try p.validate()}
        try DatabaseMigrations.execute(db,"BEGIN IMMEDIATE")
        do{
            var inserted=0
            for var p in points{
                let data=try JSONEncoder().encode([p.title,p.body,p.textbook,p.chapter]+p.questionReferences.sorted())
                p.id="import-"+CryptoService.sha256(data);p.origin="imported"
                var s:OpaquePointer?
                guard sqlite3_prepare_v2(db,"SELECT 1 FROM private_knowledge WHERE id=?",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput}
                _ = p.id.withCString{sqlite3_bind_text(s,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}
                let exists=sqlite3_step(s)==SQLITE_ROW;sqlite3_finalize(s)
                if !exists{try writeKnowledge(p,deleted:false);inserted+=1}
            }
            try DatabaseMigrations.execute(db,"COMMIT");return inserted
        }catch{try? DatabaseMigrations.execute(db,"ROLLBACK");throw error}
    }
    public func publicKnowledge(textbook:String,search:String="",question:String="",after:String="") throws->[KnowledgePoint]{
        guard !textbook.hasPrefix("私人 · ") else{return []};try activate(textbook)
        var s:OpaquePointer?;defer{sqlite3_finalize(s)}
        guard sqlite3_prepare_v2(db,"SELECT 1 FROM publicbank.sqlite_master WHERE type='table' AND name='knowledge_points'",-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        guard sqlite3_step(s)==SQLITE_ROW else{return []};sqlite3_finalize(s);s=nil
        let prefix=activeNamespace ?? String(QuestionIdentity.reference(package:textbook,localID:0).dropLast(2))
        let plan = MedicalSearch.predicate(search, context: textbook, field: "lower(title||' '||body||' '||chapter)", first: 5, visibility: "published")
        let base = "SELECT id,title,body,chapter,question_ids /*rank*/ FROM publicbank.knowledge_points WHERE (\(plan.0)) AND (?3='' OR EXISTS(SELECT 1 FROM json_each(question_ids) WHERE (?4||':'||value)=?3))"
        let sql = MedicalSearch.ordered(base,cursor:"?1",emptyCursor:"''",id:"id",terms:plan.1,first:5,fields:[("title",10),("chapter",10),("body",2)])
        guard sqlite3_prepare_v2(db,sql,-1,&s,nil)==SQLITE_OK else{throw StoreError.invalidInput}
        for(i,v)in[after,search,question,prefix].enumerated(){_ = v.withCString{sqlite3_bind_text(s,Int32(i+1),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))}}
        for (i,value) in plan.1.enumerated() { _ = value.withCString { sqlite3_bind_text(s,Int32(5+i),$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) } }
        var rows:[KnowledgePoint]=[]
        while sqlite3_step(s)==SQLITE_ROW{
            func t(_ i:Int32)->String{String(cString:sqlite3_column_text(s,i))}
            let refs=try JSONDecoder().decode([Int64].self,from:Data(t(4).utf8)).map{prefix+":"+String($0)}
            if question.isEmpty || refs.contains(question){
                var point=KnowledgePoint(id:t(0),title:t(1),body:t(2),textbook:textbook,chapter:t(3),questionReferences:refs,origin:"manual",isPublic:true)
                point.medicallyReviewed=activeMedicallyReviewed
                point.reviewSource=activeMedicallyReviewed ? "用户确认已通过医学审核" : nil
                rows.append(point)
            }
        };return rows
    }
}

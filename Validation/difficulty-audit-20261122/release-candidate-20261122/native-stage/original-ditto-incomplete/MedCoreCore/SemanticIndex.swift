import NaturalLanguage
import CSQLite

/// Derived cache, physically separated by visibility. Text is keyed by content and model revision.
final class SemanticIndex {
    private let model: NLEmbedding
    private let cache: OpaquePointer
    private let revision: String
    private var query = ""
    private var queryVector: [Float] = []

    init?(directory: URL, visibility: String) {
        guard let model = NLEmbedding.sentenceEmbedding(for: .simplifiedChinese) else { return nil }
        self.model = model
        revision = String(model.revision)
        var handle: OpaquePointer?
        let url = directory.appendingPathComponent("search-" + visibility + ".sqlite")
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else { sqlite3_close(handle); return nil }
        cache = handle
        guard sqlite3_exec(handle,"CREATE TABLE IF NOT EXISTS vectors(key TEXT PRIMARY KEY, embedding BLOB NOT NULL)",nil,nil,nil) == SQLITE_OK else { return nil }
    }
    deinit { sqlite3_close(cache) }

    private func encode(_ text: String) -> [Float] {
        guard let vector = model.vector(for: String(text.prefix(512))) else { return [] }
        let norm = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        return norm > 0 ? vector.map { Float($0 / norm) } : []
    }

    func matches(_ input: String, text: String) -> Bool {
        if query != input { query = input; queryVector = encode(input) }
        guard !queryVector.isEmpty else { return false }
        let key = revision + "-" + CryptoService.sha256(Data(text.prefix(512).utf8))
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(cache,"SELECT embedding FROM vectors WHERE key=?",-1,&statement,nil) == SQLITE_OK else { return false }
        let copy = unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        sqlite3_bind_text(statement,1,key,-1,copy)
        var vector: [Float] = []
        if sqlite3_step(statement) == SQLITE_ROW, let blob = sqlite3_column_blob(statement,0), sqlite3_column_bytes(statement,0) == queryVector.count * MemoryLayout<Float>.size {
            vector = Array(UnsafeBufferPointer(start: blob.assumingMemoryBound(to:Float.self),count:queryVector.count))
        }
        sqlite3_finalize(statement)
        if vector.isEmpty {
            vector = encode(text)
            guard vector.count == queryVector.count else { return false }
            if sqlite3_prepare_v2(cache,"INSERT OR REPLACE INTO vectors VALUES(?,?)",-1,&statement,nil) == SQLITE_OK {
                sqlite3_bind_text(statement,1,key,-1,copy)
                _ = vector.withUnsafeBytes { sqlite3_bind_blob(statement,2,$0.baseAddress,Int32($0.count),copy) }
                sqlite3_step(statement)
            }
            sqlite3_finalize(statement)
        }
        return zip(vector,queryVector).reduce(Float(0)) { $0 + $1.0 * $1.1 } >= 0.82
    }

    static func register(db: OpaquePointer?, directory: URL, visibility: String) {
        let index = SemanticIndex(directory: directory, visibility: visibility)
        let ptr = index.map { Unmanaged.passRetained($0).toOpaque() }
        sqlite3_create_function_v2(db,"semantic_" + visibility,2,SQLITE_UTF8,ptr,{ ctx,_,args in
            guard let ptr = sqlite3_user_data(ctx), let args, let q = sqlite3_value_text(args[0]), let t = sqlite3_value_text(args[1]) else { sqlite3_result_int(ctx,0); return }
            let index = Unmanaged<SemanticIndex>.fromOpaque(ptr).takeUnretainedValue()
            sqlite3_result_int(ctx,index.matches(String(cString:q),text:String(cString:t)) ? 1 : 0)
        },nil,nil,{ if let ptr = $0 { Unmanaged<SemanticIndex>.fromOpaque(ptr).release() } })
    }
}

import Foundation

/// Translates display segments only. Printed-page markers and table separators
/// never enter the translator. Translated fragments use a separate local cache; canonical source is never replaced.
enum ReaderContentSegments {
    struct Piece {let source:String;let translatedIndex:Int?}
    struct Plan {let pieces:[Piece];let requests:[String]}
    static func plan(_ source:String)->Plan {
        var pieces=[Piece](), requests=[String]()
        func add(_ text:String,translate:Bool) {
            if translate && !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                pieces.append(Piece(source:text,translatedIndex:requests.count));requests.append(text)
            } else {pieces.append(Piece(source:text,translatedIndex:nil))}
        }
        let lines=source.components(separatedBy:"\n")
        for (i,line) in lines.enumerated() {
            if line.trimmingCharacters(in:.whitespaces).hasPrefix("|") {
                let cells=line.components(separatedBy:"|")
                for (j,cell) in cells.enumerated() {
                    let rule=cell.allSatisfy{$0 == "-" || $0 == ":" || $0.isWhitespace}
                    add(cell,translate:!rule)
                    if j<cells.count-1 {add("|",translate:false)}
                }
            } else {add(line,translate:!line.trimmingCharacters(in:.whitespaces).isEmpty)}
            if i<lines.count-1 {add("\n",translate:false)}
        }
        return Plan(pieces:pieces,requests:requests)
    }
    static func assemble(_ plan:Plan,values:[String]) throws->String {
        guard values.count==plan.requests.count else {throw OriginalTextError.invalid("Translation segment count mismatch")}
        return plan.pieces.map {piece in
            guard let index=piece.translatedIndex else{return piece.source}
            return values[index].replacingOccurrences(of:"\r\n",with:" ").replacingOccurrences(of:"\n",with:" ")
        }.joined()
    }
    @MainActor static func translate(_ source:String,target:String) async throws->String {
        if target == "zh-Hans" {return source}
        let plan=plan(source)
        var values=[String]()
        for start in stride(from:0,to:plan.requests.count,by:24) {
            try Task.checkCancellation()
            values += try await ContentTranslationCache.shared.translate(texts:Array(plan.requests[start..<min(start+24,plan.requests.count)]),target:target)
        }
        try Task.checkCancellation()
        return try assemble(plan,values:values)
    }
}
func checkReaderContentSegments() throws {
 let source="合成甲\n\n|甲|乙|\n|---|---|\n|一|二|"
 let plan=ReaderContentSegments.plan(source)
 let output=try ReaderContentSegments.assemble(plan,values:plan.requests.map{"译"+$0})
 guard source.filter({$0=="|"}).count==output.filter({$0=="|"}).count,
       output.contains("|---|---|"),source.filter({$0=="\n"}).count==output.filter({$0=="\n"}).count,
       (try? ReaderContentSegments.assemble(plan,values:[]))==nil else {throw OriginalTextError.invalid("Reader translation structure regression")}
 print("Reader content translation: synthetic table separators/line layout/count failure preserved; source immutable")
}

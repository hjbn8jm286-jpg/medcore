import Foundation
import MedCoreCore
@testable import MedCore

@_cdecl("quiz_qa_main")
func verifyMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32 {
    let path = URL(fileURLWithPath: String(cString: argv[1]!))
    func bytes(_ name: String) throws -> Data { try Data(contentsOf: path.appendingPathComponent(name)) }
    do {
        let rows = try JSONDecoder().decode(ReviewedQuizLocalizations.Pack.self, from: bytes("new-rows.json"))
        let pack = try JSONDecoder().decode(ReviewedQuizLocalizations.Pack.self, from: bytes("ReviewedQuizLocalizations.candidate.json"))
        precondition(!pack.items.contains { $0.questionID == "E1CB0001-0000-4000-8000-000000000001:190" })
        let qs = try JSONDecoder().decode([Question].self, from: bytes("source-fixture.json"))
        let diffs = try JSONSerialization.jsonObject(with:bytes("raw-vs-effective.json")) as! [String:[String:[String:Any]]]
        var checked = 0
        var moved = 0, aeMoved = 0, afMoved = 0, agMoved = 0, ahMoved = 0, aiMoved = 0
        var nNeg = 0
        var oNeg = 0
        var oMoved = 0
        var pNeg = 0
        var pMoved = 0
        var qNeg = 0
        var xMoved = 0, xNeg = 0
        var yMoved = 0, yNeg = 0
        var wMoved = 0, wNeg = 0
        var vMoved = 0, vNeg = 0
        var uMoved = 0, uNeg = 0
        var tMoved = 0, tNeg = 0
        var sMoved = 0, sNeg = 0
        var rMoved = 0, rNeg = 0
        var qMoved = 0
        for row in rows.items {
            let q = qs.first { $0.id == row.questionID }!
            let inputs = [q.prompt, q.explanation] + q.options + [q.answerText].compactMap { $0 }
            let v = row.value
            let outputs = [v.prompt, v.explanation] + v.options + [v.answerText].compactMap { $0 }
            precondition(inputs.count == outputs.count)
            for (input, output) in zip(inputs, outputs) {
                precondition(ReviewedQuizLocalizations.resolve(input, question:q, language:row.language, pack:pack) == output, "Resolution failed \(row.questionID) \(row.language)")
                checked += 1
            }
            precondition(ReviewedQuizLocalizations.resolve(q.prompt, question:q, language:"zh-Hans", pack:pack) == nil)
            var wrong = q
            wrong.catalogEditionID = "wrong-edition"
            precondition(ReviewedQuizLocalizations.resolve(q.prompt, question:wrong, language:row.language, pack:pack) == nil)
            var wrongKey = q
            wrongKey.answerIndices = [42]
            precondition(ReviewedQuizLocalizations.resolve(q.prompt, question:wrongKey, language:row.language, pack:pack) == nil)
            if [271,272,276,278,280,281,282,283,284,286,287,288,289,277,279,66,69,53].contains(q.localID) {
                let keys: [Int64:[Int]] = [271:[0,1,2,3], 272:[1,2,3], 276:[0,2,3,4], 278:[0,1,2,3,4], 280:[1,2,3,4], 281:[2,3,4], 282:[1,2,4], 283:[0,2,3,4], 284:[0,1,2,3], 286:[0,1,2,3], 287:[0,1,2,3,4], 288:[0,1,2,3], 289:[0,2,3,4],277:[0,2,3],279:[0,1,3],66:[0,2,3,4],69:[0,3,4],53:[0,1,2,4]]
                let full = keys[q.localID]!
                precondition(q.answer == full.first && q.answerIndices == full)
                for wrongIndices in [Array(full.dropLast()), [q.answer]] {
                    var truncated=q
                    truncated.answerIndices=wrongIndices
                    precondition(ReviewedQuizLocalizations.resolve(q.prompt, question:truncated, language:row.language, pack:pack) == nil)
                }
                if full.count < q.options.count {
                    var extra=q
                    extra.answerIndices = [66,69,53].contains(q.localID) ? (full + [q.options.indices.first { !full.contains($0) }!]).sorted() : Array(q.options.indices)
                    precondition(ReviewedQuizLocalizations.resolve(q.prompt, question:extra, language:row.language, pack:pack) == nil)
                }
            }
            if [247,249,250,251,252,253,254,255,257,258,259,262,263,265,266,267,268,269,271,272,276,278,280,281,282,283,284,286,287,288,289,205,211,225,264,277,279,193,195,203,229,232,238,101,175,178,191,192,223,208,216,218,221,227,197,199,202,209,226,230,200,204,231,233,235,239,66,69,213,217,228,237,53,201,215,222].contains(q.localID) {
                let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as! [String:Any]
                for (key, value) in [("answer", ((q.answer + 1) % q.options.count) as Any), ("explanation", q.explanation + " changed" as Any)] {
                    var changed = raw
                    changed[key] = value
                    let bad = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject:changed))
                    precondition(ReviewedQuizLocalizations.resolve(q.prompt, question:bad, language:row.language, pack:pack) == nil)
                }
            }
            if [250,266,268,271,272,276,278,280,281,282,283,284,286,287,288,289,205,211,225,264,277,279,193,195,203,229,232,238,101,175,178,191,192,223,208,216,218,221,227,197,199,202,209,226,230,200,204,231,233,235,239,66,69,213,217,228,237,53,201,215,222].contains(q.localID) {
                var raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as! [String:Any]
                for field in ["prompt","options","explanation","answer","answerIndices"] { if let old=diffs[String(q.localID)]?[field]?["raw"] { raw[field]=old } }
                let old = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject:raw))
                precondition(ReviewedQuizLocalizations.resolve(old.prompt, question:old, language:row.language, pack:pack) == nil)
            }
            if [205,211,225,264,277,279,193,195,203,229,232,238,101,175,178,191,192,223,208,216,218,221,227,197,199,202,209,226,230,200,204,231,233,235,239,66,69,213,217,228,237,53,201,215,222].contains(q.localID) {
                var shuffled = q.options
                shuffled.swapAt(0,1)
                var payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as! [String:Any]
                payload["options"] = shuffled
                let rearranged = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject:payload))
                precondition(ReviewedQuizLocalizations.resolve(rearranged.prompt, question:rearranged, language:row.language, pack:pack) == nil)
                if [201,215,222].contains(q.localID) && ["it","id"].contains(row.language) { yMoved += 1; yNeg += 8 } else if [66,69,213,217,228,237].contains(q.localID) && ["it","id"].contains(row.language) { xMoved += 1; xNeg += [66,69].contains(q.localID) ? 11 : 8 } else if [197,199,202,209,226,230].contains(q.localID) && ["it","id"].contains(row.language) { wMoved += 1; wNeg += 8 } else if [200,204,231,233,235,239].contains(q.localID) && ["it","id"].contains(row.language) { vMoved += 1; vNeg += 8 } else if [53,201,215,222].contains(q.localID) { uMoved += 1; uNeg += q.localID == 53 ? 11 : 8 } else if [66,69,213,217,228,237].contains(q.localID) { tMoved += 1; tNeg += [66,69].contains(q.localID) ? 11 : 8 } else if [200,204,231,233,235,239].contains(q.localID) { sMoved += 1; sNeg += 8 } else if [197,199,202,209,226,230].contains(q.localID) { rMoved += 1; rNeg += 8 } else if [208,216,218,221,227].contains(q.localID) { qMoved += 1; qNeg += 8 } else if [101,175,178,191,192,223].contains(q.localID) { pMoved += 1; pNeg += 8 } else if [193,195,203,229,232,238].contains(q.localID) { oMoved += 1; oNeg += 8 } else { moved += 1; nNeg += [277,279].contains(q.localID) ? 11 : 8 }
            }
            if [286,287,288,289,271,272,276,278,280,281,282,283,284,250,265,266,267,247,249,252,253,255,251,254,257,258,259].contains(q.localID) && ["it","id"].contains(row.language) {
                var payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(q)) as! [String:Any]
                var shuffled = q.options
                shuffled.swapAt(0,1)
                payload["options"] = shuffled
                let bad = try JSONDecoder().decode(Question.self, from: JSONSerialization.data(withJSONObject:payload))
                precondition(ReviewedQuizLocalizations.resolve(bad.prompt, question:bad, language:row.language, pack:pack) == nil)
                if [286,287,288,289].contains(q.localID) { aeMoved += 1 } else if [250,265,266,267].contains(q.localID) { agMoved += 1 } else if [247,249,252,253,255].contains(q.localID) { ahMoved += 1 } else if [251,254,257,258,259].contains(q.localID) { aiMoved += 1 } else { afMoved += 1 }
            }
            let duplicate = ReviewedQuizLocalizations.Pack(version:1, items:pack.items + [row])
            precondition(ReviewedQuizLocalizations.resolve(q.prompt, question:q, language:row.language, pack:duplicate) == nil)
        }
        print("Native resolver: \(rows.items.count) rows, \(checked) exact field lookups, edition/key/duplicate/fallback gates passed")
        precondition(moved == 72 && nNeg == 648)
        print("N: \(moved) moved-option controls; \(nNeg) exact N negative checks including these moves")
        precondition(oMoved == 72 && oNeg == 576)
        print("O: \(oMoved) moved-option controls; \(oNeg) exact O negative checks including these moves")
        precondition(pMoved == 72 && pNeg == 576)
        print("P: \(pMoved) moved-option controls; \(pNeg) exact P negative checks including these moves")
        precondition(qMoved == 60 && qNeg == 480)
        print("Q: \(qMoved) moved-option controls; \(qNeg) exact Q negative checks including these moves")
        precondition(rMoved == 60 && rNeg == 480)
        print("R: \(rMoved) moved-option controls; \(rNeg) exact R negative checks including these moves")
        precondition(sMoved == 60 && sNeg == 480)
        print("S: \(sMoved) moved-option controls; \(sNeg) exact S negative checks including these moves")
        precondition(tMoved == 60 && tNeg == 540)
        print("T: \(tMoved) moved-option controls; \(tNeg) exact T negative checks including these moves")
        precondition(uMoved == 42 && uNeg == 372)
        print("U: \(uMoved) moved-option controls; \(uNeg) exact U negative checks including these moves")
        precondition(vMoved == 12 && vNeg == 96)
        print("V: \(vMoved) moved-option controls; \(vNeg) exact V negative checks including these moves")
        precondition(wMoved == 12 && wNeg == 96)
        print("W: \(wMoved) moved-option controls; \(wNeg) exact W negative checks including these moves")
        precondition(xMoved == 12 && xNeg == 108)
        print("X: \(xMoved) moved-option controls; \(xNeg) exact X negative checks")
        precondition(yMoved == 6 && yNeg == 48)
        print("Y: \(yMoved) moved-option controls; \(yNeg) exact Y negative checks")
        precondition(aeMoved == 8)
        print("AE: 8 translated multi-choice rows passed option-order and complete-key controls")
        precondition(afMoved == 18)
        print("AF: 18 translated multi-choice rows passed option-order and complete-key controls")
        precondition(agMoved == 8)
        print("AG: 8 single-choice rows passed option-order controls")
        precondition(ahMoved == 10)
        print("AH: 10 single-choice rows passed option-order controls")
        precondition(aiMoved == 10)
        print("AI: 10 single-choice rows passed option-order controls")
        return 0
    } catch {
        print(error)
        return 2
    }
}

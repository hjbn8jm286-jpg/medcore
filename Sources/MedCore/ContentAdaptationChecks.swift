#if DEBUG
import Foundation

/// Isolated strings, ledger directory and injected translator only. No real scan or model.
@MainActor func checkContentAdaptation() async throws {
 func require(_ value: Bool) throws { if !value { throw OriginalTextError.invalid("Synthetic content adaptation regression") } }
 typealias Q=ContentAdaptationCoordinator.Queue
 let root=FileManager.default.temporaryDirectory.appendingPathComponent("adaptation-synthetic-"+UUID().uuidString)
 defer {try? FileManager.default.removeItem(at:root)}
 var calls=0;var cache=Set<String>()
 let q=Q(root:root,cached:{texts,_ in texts.allSatisfy{cache.contains($0)}}) {texts,_ in calls+=1; for t in texts {cache.insert(t)} }
 func wait(_ q:Q) async throws {for _ in 0..<1000 {if q.pendingCount==0{return};try await Task.sleep(for:.milliseconds(2))};throw OriginalTextError.invalid("Synthetic adaptation queue timeout")}
 q.pause();q.enqueue(identity:"question:a",texts:["synthetic A"],language:"en",group:"same-content");q.enqueue(identity:"question:b",texts:["synthetic A"],language:"en",group:"same-content")
 try require(calls==0 && q.summary.pending==1 && q.physicalRecordCount==2)
 q.resume();try await wait(q);try require(q.summary.complete==1)
 let initial=calls
 let restarted=Q(root:root,cached:{texts,_ in texts.allSatisfy{cache.contains($0)}}) {texts,_ in calls+=1; for t in texts {cache.insert(t)} }
 try require(restarted.record(identity:"question:a",language:"en")?.status == .complete)
 restarted.enqueue(identity:"question:a",texts:["synthetic A"],language:"en");try await wait(restarted);try require(calls==initial)
 cache.removeAll() // OS purge/corrupt cache returns no valid fields, not trusted ledger.
 restarted.enqueue(identity:"question:a",texts:["synthetic A"],language:"en");try await wait(restarted);try require(calls==initial+1)
 restarted.enqueue(identity:"question:a",texts:["synthetic edited"],language:"en");try await wait(restarted)
 try require(restarted.record(identity:"question:a",language:"en")?.sourceHash != q.record(identity:"question:b",language:"en")?.sourceHash)
 var failedCalls=0
 let unavailable=Q(root:root.appendingPathComponent("unavailable")){_,_ in failedCalls+=1;throw OnDeviceContentTranslation.Failure.modelUnavailable}
 unavailable.enqueue(identity:"x",texts:["X"],language:"fr");try await wait(unavailable)
 for i in 0..<30 {unavailable.enqueue(identity:"x-\(i)",texts:["X"],language:"fr")}
 try require(failedCalls==1 && unavailable.summary.unavailable==31 && unavailable.pendingCount==0)
 var continuation:CheckedContinuation<Void,Never>?
 let stale=Q(root:root.appendingPathComponent("stale")){texts,_ in if texts==["OLD"] {await withCheckedContinuation{continuation=$0}} }
 stale.enqueue(identity:"same",texts:["OLD"],language:"en")
 while continuation==nil {await Task.yield()}
 stale.enqueue(identity:"same",texts:["NEW"],language:"en");try await wait(stale)
 continuation?.resume();await Task.yield()
 try require(stale.record(identity:"same",language:"en")?.sourceHash==Q.sourceHash(["NEW","same"]))
 let bytes=try Data(contentsOf:root.appendingPathComponent(Q.digest(Data("question:a\u{1e}en".utf8))).appendingPathExtension("json"))
 try require(!String(decoding:bytes,as:UTF8.self).contains("synthetic edited"))
 print("PASS synthetic: pause/resume, distinct aliases, restart/cache hit, cache purge recovery, edited source, unavailable no-spin, stale completion rejected, no source text in ledger")
}
#endif

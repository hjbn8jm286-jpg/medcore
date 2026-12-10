import Foundation
import Combine
import MedCoreCore

/// Shared by the SwiftUI loader and its deterministic race regression.
@MainActor final class KnowledgeLoadLifecycle: ObservableObject {
    private var generation=UUID()
    @Published private(set) var initialLoading=false
    @Published private(set) var failure:String?
    func begin(more:Bool=false)->UUID {
        generation=UUID();initialLoading = !more;failure=nil;return generation
    }
    func accepts(_ token:UUID,cancelled:Bool)->Bool { generation==token && !cancelled }
    func finish(_ token:UUID) { if generation==token {initialLoading=false} }
    func cancel() { generation=UUID();initialLoading=false }
    func fail(_ error:Error,token:UUID,cancelled:Bool)->Bool {
        guard accepts(token,cancelled:cancelled), !(error is CancellationError) else{return false}
        failure=error.localizedDescription;return true
    }
}

@MainActor func checkKnowledgeLoadLifecycle() async throws {
    func require(_ value:Bool,_ label:String)throws {if !value {throw OriginalTextError.invalid("Knowledge lifecycle: "+label)}}
    let state=KnowledgeLoadLifecycle()
    let q=try BundledUrinaryQuestions.all()[0]
    let p=KnowledgePoint(id:"synthetic",title:"肾的结构",body:"Synthetic only",textbook:"人体解剖学",chapter:"泌尿系统",editionID:"9787524700302")
    func matches()->[LocalKnowledgeMatcher.Match] {LocalKnowledgeMatcher.matches(question:q,points:[p],subject:"人体解剖学",editionID:"9787524700302")}
    let initial=state.begin();try require(state.initialLoading,"loading not empty")
    let latest=state.begin();var result=[LocalKnowledgeMatcher.Match]()
    if state.accepts(latest,cancelled:false){result=matches()};state.finish(latest)
    try require(result.count==1 && !state.initialLoading,"first open after context restart returns match")
    try require(!state.fail(CancellationError(),token:initial,cancelled:true) && result.count==1 && state.failure==nil,"stale cancellation cannot clear new result")
    let real=OriginalTextError.invalid("Synthetic read failure")
    try require(!state.fail(real,token:initial,cancelled:false),"stale real error ignored")
    state.cancel();try require(!state.accepts(latest,cancelled:false),"navigation away invalidates")
    for _ in 0..<3 {let token=state.begin();if state.accepts(token,cancelled:false){result=matches()};state.finish(token);try require(result.count==1,"repeat and reenter")}
    let empty=state.begin();if state.accepts(empty,cancelled:false){result=[]};state.finish(empty)
    try require(result.isEmpty && state.failure==nil && !state.initialLoading,"true empty distinct")
    let failure=state.begin();try require(state.fail(real,token:failure,cancelled:false),"real error actionable");state.finish(failure)
    try require(state.failure != nil && !state.initialLoading,"failure not false empty")
    try require(!state.fail(CancellationError(),token:empty,cancelled:true) && state.failure != nil,"old cancellation preserves newer error")
    let cancelledToken=state.begin()
    let cancelled=Task { @MainActor in
        do {try await Task.sleep(nanoseconds:30_000_000)}
        catch {if state.fail(error,token:cancelledToken,cancelled:Task.isCancelled){result=[]}}
    }
    cancelled.cancel()
    let winner=state.begin();result=matches();state.finish(winner)
    await cancelled.value
    try require(result.count==1 && state.failure==nil,"actual cancelled task cannot clear winner")
    let staleToken=state.begin()
    let staleFailure=Task { @MainActor in
        await Task.yield()
        if state.fail(real,token:staleToken,cancelled:false){result=[]}
    }
    let newest=state.begin();result=matches();state.finish(newest)
    await staleFailure.value
    try require(result.count==1 && state.failure==nil,"actual delayed stale failure ignored")
    print("Knowledge lifecycle: context restart/repeat/reenter/stale cancellation/stale error/loading/true-empty/real-error checks passed; native harness, not visual UI")
}

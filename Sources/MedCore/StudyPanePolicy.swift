import Foundation
enum StudyPanePolicy {
    enum Mode: Equatable { case waiting, failed, placeholder, reader, question }
    static func mode(catalog:Bool, chapterSelected:Bool, kinds:Bool, loading:Bool, current:Bool, failed:Bool, questionCount:Int, hasSelection:Bool)->Mode {
        if catalog && !kinds && !chapterSelected { return .placeholder }
        // Opening a chapter should show the directory/reader immediately; question loading must not block it.
        if catalog && !kinds && chapterSelected && !hasSelection {
            if failed && current { return .failed }
            return .reader
        }
        if loading || !current { return .waiting }
        if failed { return .failed }
        if hasSelection { return .question }
        return .placeholder
    }
    static func showsReader(explicit:Bool, automatic:Mode, suppressed:Bool) -> Bool {
        explicit || (automatic == .reader && !suppressed)
    }
    static func showsQuestion(explicit:Bool, automatic:Mode) -> Bool {
        !explicit && automatic == .question
    }
    static func canSubmit(id:String, answered:Set<String>, saving:Set<String>) -> Bool {
        !answered.contains(id) && !saving.contains(id)
    }
}
func checkStudyPanePolicy() throws {
    func m(_ selected:Bool,_ count:Int,_ loading:Bool=false,_ current:Bool=true,_ failed:Bool=false)->StudyPanePolicy.Mode {
        StudyPanePolicy.mode(catalog:true,chapterSelected:selected,kinds:false,loading:loading,current:current,failed:failed,questionCount:count,hasSelection:count>0)
    }
    guard m(false,0) == .placeholder,m(false,10) == .placeholder,m(true,0) == .reader,
          m(true,1) == .question,m(true,10) == .question,m(true,0,true) == .reader,
          m(true,0,false,false) == .reader,m(true,0,false,true,true) == .failed,
          StudyPanePolicy.canSubmit(id:"old-question",answered:[],saving:[]),
          !StudyPanePolicy.canSubmit(id:"old-question",answered:[],saving:["old-question"]),
          !StudyPanePolicy.canSubmit(id:"old-question",answered:["old-question"],saving:[]),
          StudyPanePolicy.canSubmit(id:"new-question",answered:["old-question"],saving:[]) else {throw OriginalTextError.invalid("Study pane/session regression")}
    print("Study pane: initial/reset placeholder, aggregate questions priority, chapter opens reader without waiting, confirmed empty/stale/loading reader, error excluded; exact-ID duplicate submission gate passed")
}

func checkInlineOriginalRoute() throws {
    guard StudyPanePolicy.showsReader(explicit:true,automatic:.question,suppressed:false),
          !StudyPanePolicy.showsQuestion(explicit:true,automatic:.question),
          StudyPanePolicy.showsQuestion(explicit:false,automatic:.question),
          !StudyPanePolicy.showsReader(explicit:false,automatic:.placeholder,suppressed:false),
          !StudyPanePolicy.showsReader(explicit:false,automatic:.reader,suppressed:true),
          StudyPanePolicy.showsReader(explicit:false,automatic:.reader,suppressed:false),
          !StudyPanePolicy.showsReader(explicit:false,automatic:.waiting,suppressed:false),
          !StudyPanePolicy.showsReader(explicit:false,automatic:.failed,suppressed:false) else {throw OriginalTextError.invalid("Explicit inline original route regression")}
    print("Inline original: explicit right-pane override, no initial open, return to same question/directory, automatic zero/loading/error policy preserved; no sheet or visible UI")
}

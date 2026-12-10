import SwiftUI
import MedCoreCore

/// Inject only after authenticating and binding both actors to the same private account.
struct PrivateSyncSession:Sendable,Identifiable {
    let id=UUID()
    let ledger:SyncLedger
    let engine:SyncEngine
}
private struct PrivateSyncSessionKey:EnvironmentKey {
    static let defaultValue:PrivateSyncSession?=nil
}
extension EnvironmentValues {
    var privateSyncSession:PrivateSyncSession? {
        get{self[PrivateSyncSessionKey.self]}
        set{self[PrivateSyncSessionKey.self]=newValue}
    }
}

struct SyncConflictPanel:View {
    @Environment(\.privateSyncSession) private var session
    let active:Bool
    let onResolved:()->Void
    @State private var conflicts:[SyncConflict]=[]
    @State private var status:SyncStatus?
    @State private var selection:SyncConflict?
    @State private var loadedSession:UUID?
    @State private var busy=false
    @State private var message=""
    @State private var error:String?
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text("同步冲突").font(.headline)
                Spacer()
                if let status {Text("待同步 \(status.pending) · 冲突 \(status.conflicts)").font(.caption).foregroundStyle(.secondary)}
                Button("刷新"){Task{await reload()}}.disabled(session==nil || busy)
            }
            if session==nil {
                ContentUnavailableView("云同步尚未接入",systemImage:"icloud.slash",description:Text("账号与云服务配置完成后，这里会显示私人数据的同步冲突。本机数据仍可正常使用。"))
            } else if loadedSession != session?.id {
                ProgressView("正在读取冲突…")
            } else {
                if let last=status?.lastSuccess {Text("上次同步："+last.formatted()).font(.caption).foregroundStyle(.secondary)}
                if let lastError=status?.lastError {Text(lastError).font(.caption).foregroundStyle(.orange)}
                List(conflicts){conflict in
                    HStack {
                        VStack(alignment:.leading,spacing:4){
                            Text(title(conflict.local)).lineLimit(1)
                            Text("本机："+conflict.local.modifiedAt.formatted()+" · 云端："+conflict.remote.modifiedAt.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("比较与处理"){selection=conflict}.disabled(busy)
                    }
                }.overlay{if conflicts.isEmpty {Text("暂无待处理冲突").foregroundStyle(.secondary)}}
                if (status?.conflicts ?? 0)>100 {Text("每次显示前 100 条，处理后刷新可继续查看。").font(.caption).foregroundStyle(.secondary)}
            }
            if busy {ProgressView().controlSize(.small)}
            Text(message).font(.callout).foregroundStyle(.secondary)
        }
        .task(id:"\(session?.id.uuidString ?? "none")-\(active)") {
            selection=nil;conflicts=[];status=nil;loadedSession=nil;message=""
            if active{await reload()}
        }
        .sheet(item:$selection){conflict in
            ConflictComparison(conflict:conflict,busy:busy){choice in
                Task{await resolve(conflict,choice:choice)}
            }
        }
        .alert("冲突尚未处理",isPresented:Binding(get:{error != nil},set:{if !$0{error=nil}})){
            Button("好"){error=nil}
        }message:{Text(error ?? "")}
    }
    private func title(_ record:SyncRecord)->String {
        if record.entity == .privateKnowledge,let payload=try? JSONDecoder().decode(KnowledgeSyncPayload.self,from:record.payload){return payload.point.title}
        return "私人数据冲突"
    }
    @MainActor private func reload()async {
        guard let current=session,!busy else{return}
        busy=true;defer{busy=false}
        do {
            let rows=try await current.ledger.conflicts()
            let value=try await current.ledger.status()
            guard session?.id==current.id,!Task.isCancelled else{return}
            conflicts=rows;status=value;loadedSession=current.id
        }catch{if session?.id==current.id{self.error="无法读取同步冲突，请重试。本机数据仍保留。"}}
    }
    @MainActor private func resolve(_ conflict:SyncConflict,choice:SyncEngine.Resolution)async {
        guard let current=session,loadedSession==current.id,!busy else{return}
        busy=true
        do {
            try await current.engine.resolve(conflict,choice:choice)
            guard session?.id==current.id else{busy=false;return}
            selection=nil;message="冲突已处理。本机选择产生的变更将在后续同步时上传。";onResolved()
        }catch{
            if session?.id==current.id{selection=nil;self.error="处理未完成：数据可能已更新或同步正在进行，请刷新后重试。本机数据仍保留。"}
        }
        busy=false
        await reload()
    }
}

private struct ConflictComparison:View {
    let conflict:SyncConflict
    let busy:Bool
    let resolve:(SyncEngine.Resolution)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var choice=SyncEngine.Resolution.cloud
    @State private var confirming=false
    var body:some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("比较冲突版本").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    Button("取消"){dismiss()}.disabled(busy)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("比较冲突版本").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Button("取消"){dismiss()}.disabled(busy)
                }
            }
            Text(conflict.local.entity == .privateKnowledge ? "选择保留的版本。保留两份会将本机内容保存为独立私人知识点，原记录采用云端版本。" : "比较内容后选择保留本机或云端版本。此类记录不支持保留两份。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) {
                        version("本机",conflict.local).frame(minWidth: 300)
                        version("云端",conflict.remote).frame(minWidth: 300)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        version("本机",conflict.local)
                        version("云端",conflict.remote)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { choices; Spacer(minLength: 0) }
                VStack(alignment: .leading, spacing: 8) { choices }
            }
            .disabled(busy)
            if busy { ProgressView().controlSize(.small).accessibilityLabel("正在处理冲突") }
        }
        .padding(18)
        .frame(minWidth: 360, idealWidth: 750, minHeight: 360, idealHeight: 530)
        .interactiveDismissDisabled(busy)
        .confirmationDialog(confirmationTitle,isPresented:$confirming,titleVisibility:.visible){
            Button(confirmationTitle){resolve(choice)}
            Button("取消",role:.cancel){}
        }message:{Text("将按所选方式更新私人数据。若内容已变化，会保留冲突并提示刷新。")}
    }
    @ViewBuilder private var choices: some View {
        Button("保留云端"){choice = .cloud;confirming=true}
        Button("保留本机"){choice = .local;confirming=true}
        Button("保留两份"){choice = .both;confirming=true}.disabled(conflict.local.entity != .privateKnowledge)
    }

    private var confirmationTitle:String {
        switch choice {
        case .cloud:return "确认保留云端版本"
        case .local:return "确认保留本机版本"
        case .both:return "确认保留两份"
        }
    }
    private func preview(_ record:SyncRecord)->String {
        if record.entity == .customPaper,let payload=try? JSONDecoder().decode(PaperSyncPayload.self,from:record.payload),let rules=try? JSONDecoder().decode(ExamRules.self,from:payload.rules) {
            return "\(payload.kind == "paper" ? "试卷" : "模板")：\(rules.name)\n教材：\(rules.book)\n\(payload.items.count) 道题 · \(rules.minutes) 分钟"
        }
        guard let object=(try? JSONSerialization.jsonObject(with:record.payload)) as? [String:Any],let values=object["values"] as? [String:Any] else{return "该类数据暂未提供内容预览。"}
        func text(_ key:String)->String{values[key] as? String ?? ""}
        let output:String
        switch record.entity {
        case .annotation: output="备注："+text("note")+"\n已掌握："+(text("mastered")=="1" ? "是":"否")
        case .favorite: output="收藏题目："+text("question_id")
        case .privateTextbook: output="私人教材来源："+text("title")+"\n说明："+text("summary")
        case .mistake: output="错题："+text("question_id")+"\n变更时间："+text("updated")
        case .attempt: output="题目："+text("question_id")+"\n作答："+text("choice")+"\n用时："+text("elapsed")+" 秒\n"+text("response")
        case .privateQuestion: output="题干："+text("prompt")+"\n选项："+text("options")+"\n答案序号："+text("answer")+"\n解析："+text("explanation")
        default: output="该类数据暂未提供内容预览。"
        }
        return output.count>10000 ? String(output.prefix(10000))+"\n（预览已截断；原数据未截断）" : output
    }
    private func version(_ label:String,_ record:SyncRecord)->some View {
        VStack(alignment:.leading,spacing:8){
            Text(label).font(.headline).accessibilityAddTraits(.isHeader)
            Text(record.modifiedAt.formatted()).font(.caption).foregroundStyle(.secondary)
            if record.isDeleted{Label("此版本已删除",systemImage:"trash").foregroundStyle(.orange)}
            if let payload=try? JSONDecoder().decode(KnowledgeSyncPayload.self,from:record.payload),record.entity == .privateKnowledge {
                VStack(alignment:.leading,spacing:10){
                    Text(payload.point.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text([payload.point.textbook,payload.point.chapter].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                    Text(payload.point.body).frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal: false, vertical: true)
                }.textSelection(.enabled)
            }else{Text(preview(record)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
        }.frame(maxWidth:.infinity,alignment:.topLeading).padding(12).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
    }
}

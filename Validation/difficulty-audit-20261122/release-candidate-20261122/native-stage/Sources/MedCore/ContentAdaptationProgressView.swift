import SwiftUI
struct ContentAdaptationProgressView: View {
    var refresh: () -> Void
    @AppStorage(StudyLanguage.preference) private var language="zh-Hans"
    private func ui(_ key:String)->String {InterfaceLanguage.text(key,language)}
    var body: some View {
        TimelineView(.periodic(from:.now,by:1)) { _ in
            let queue=ContentAdaptationCoordinator.shared
            let status=queue.summary
            VStack(alignment:.leading,spacing:10) {
                Text(ui("翻译进度")).font(.headline)
                Text(verbatim:StudyLanguage.choices.first(where:{$0.0==status.language})?.1 ?? status.language).font(.subheadline)
                Text(ui("当前语言优先；原文和答案不变。")).font(.caption)
                Text(verbatim:InterfaceLanguage.format("已完成 %lld / %lld",language,Int64(status.complete),Int64(status.complete+status.pending+status.unavailable+status.failed)))
                Text(verbatim:InterfaceLanguage.format("等待 %lld · 缺少模型 %lld · 失败 %lld",language,Int64(status.pending),Int64(status.unavailable),Int64(status.failed))).font(.caption)
                if status.scanning {Text(ui("正在本机适配新内容…")).font(.caption)}
                if status.paused {Text(ui("后台翻译已暂停")).font(.caption)}
                HStack {
                    Button(ui(status.paused ? "继续后台翻译":"暂停后台翻译")) {if status.paused {queue.resume()} else {queue.pause()}}
                    Button(ui("重新检查可用模型")) {ContentAdaptationCoordinator.retryUnavailable();refresh()}
                }
                Text(ui("未下载任何语言模型。")).font(.caption)
                Text(ui("机器译文未经人工医学审校。")).font(.caption).foregroundStyle(.secondary)
            }.padding().frame(width:360,alignment:.leading)
        }
    }
}

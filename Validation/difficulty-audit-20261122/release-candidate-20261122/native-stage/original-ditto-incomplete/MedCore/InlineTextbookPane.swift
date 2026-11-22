import SwiftUI
import MedCoreCore
struct InlineTextbookPane: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    let edition: String
    let heading: String
    let active: Bool
    let markStore: Store?
    @State private var detached = false
    @State private var target: Target?
    @State private var message = "请选择教材。"
    struct Target { let edition:String; let heading:String; let page:Int?; var id:String { edition+"|"+heading } }
    private var request: String { edition+"|"+heading+"|"+String(detached)+"|"+String(active) }
    var body: some View {
        Group {
            if let target {
                TextbookOriginalView(editionID:target.edition, initialPage:target.page, showsClose:false,
                    onDetachedChange:{detached=$0}, navigationRequest:target.page, markStore: markStore).id(target.edition)
            } else { ContentUnavailableView(InterfaceLanguage.text("教材原文",language),systemImage:"book.pages",description:Text(verbatim:InterfaceLanguage.text(message,language))) }
        }.task(id:request) {
            guard active, !detached, !edition.isEmpty else { return }
            do {
                let editionID = edition
                let chapterHeading = heading
                let doc = try await Task.detached(priority: .userInitiated) {
                    try TextbookChapterNavigation.document(edition: editionID)
                }.value
                let page: Int?
                if chapterHeading.isEmpty { page=nil }
                else {
                    guard let exact=TextbookChapterNavigation.page(title:chapterHeading,document:doc) else {
                        target=nil;message="本机有此版原文，但该章/节未找到唯一可靠标题定位。未跳转到第1页；可从教材原文入口按页码或查找正文。";return
                    }
                    page=exact
                }
                let next=Target(edition:edition,heading:chapterHeading,page:page)
                if target?.id != next.id { target=next }
            } catch {target=nil;message="此版教材原文未能载入："+error.localizedDescription}
        }
    }
}

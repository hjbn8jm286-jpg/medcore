import SwiftUI

enum NavigationPage: String, CaseIterable {
    case practice = "题库资源", mistakes = "错题复习", favorites = "我的收藏"
    case knowledge = "知识点", resources = "教材资源库", personal = "个人管理", search = "查找"

    var shortcut: KeyEquivalent {
        switch self {
        case .practice: "1"
        case .mistakes: "2"
        case .favorites: "3"
        case .knowledge: "4"
        case .resources: "5"
        case .personal: "6"
        case .search: "f"
        }
    }
}

private struct NavigateMedCoreKey: FocusedValueKey {
    typealias Value = (NavigationPage) -> Void
}
extension FocusedValues {
    var navigateMedCore: ((NavigationPage) -> Void)? {
        get { self[NavigateMedCoreKey.self] }
        set { self[NavigateMedCoreKey.self] = newValue }
    }
}

enum WorkspaceCommand: String, CaseIterable {
    case open = "打开题目文件…", importing = "导入题目", exporting = "导出题目…", printQuestions = "打印题目…"
    case paper = "组卷模考", filters = "展开或收起筛选", previous = "上一题", next = "下一题"
    case newKnowledge = "新建私人知识点"

    case mistake = "当前题加入错题本", archive = "归档当前题", archived = "显示或隐藏归档题", note = "批注当前题…", chapter = "打开章节筛选"

    var shortcut: KeyEquivalent {
        switch self {
        case .mistake: "+"
        case .archive: "a"
        case .archived: "s"
        case .note: "n"
        case .chapter: "f"
        case .open: "o"
        case .importing: "i"
        case .exporting: "e"
        case .printQuestions: "p"
        case .paper: "t"
        case .filters: "f"
        case .previous: "["
        case .next: "]"
        case .newKnowledge: "n"
        }
    }
    var modifiers: EventModifiers {
        switch self {
        case .archive, .note, .chapter: .option
        case .importing, .exporting, .paper, .filters, .newKnowledge: [.command,.shift]
        default: .command
        }
    }
}
struct WorkspaceActions {
    let enabled: (WorkspaceCommand) -> Bool
    let perform: (WorkspaceCommand) -> Void
}
private struct WorkspaceActionsKey: FocusedValueKey { typealias Value = WorkspaceActions }
extension FocusedValues {
    var workspaceActions: WorkspaceActions? {
        get { self[WorkspaceActionsKey.self] }
        set { self[WorkspaceActionsKey.self] = newValue }
    }
}
struct NavigationMenu: Commands {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    @FocusedValue(\.navigateMedCore) private var navigate

    @FocusedValue(\.workspaceActions) private var actions
    private func item(_ command: WorkspaceCommand) -> some View {
        Button(InterfaceLanguage.text(command.rawValue, language)) { actions?.perform(command) }
            .studyShortcut(command.rawValue)
            .disabled(actions?.enabled(command) != true)
    }
    var body: some Commands {
        CommandGroup(after: .newItem) {
            item(.open)
            Button(InterfaceLanguage.text("用常用编辑器编辑文档…", language)) { DocumentEditor.openExisting() }.studyShortcut("编辑外部文档")
            item(.importing)
            item(.exporting)
            item(.printQuestions)
        }
        CommandMenu(InterfaceLanguage.text("学习", language)) {
            item(.previous); item(.next); item(.filters); item(.chapter)
            item(.mistake); item(.archive); item(.archived); item(.note)
            Divider()
            item(.newKnowledge); item(.paper)
        }
        CommandMenu(InterfaceLanguage.text("导航", language)) {
            ForEach(NavigationPage.allCases, id: \.self) { page in
                if page == .search { Divider() }
                Button(InterfaceLanguage.text(page.rawValue, language)) { navigate?(page) }
                    .studyShortcut(page.rawValue)
                    .disabled(navigate == nil)
            }
        }
    }
}

import AppKit
import SwiftUI

/// Send editing commands to the key window's responder chain, including sheet field editors.
struct NativeEditingCommands: Commands {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    @FocusedValue(\.copyQuestions) private var copyQuestions
    @FocusedValue(\.pasteQuestions) private var pasteQuestions
    var body: some Commands {
        CommandGroup(replacing: .pasteboard) {
            action("剪切", "cut:", "x")
            Button(InterfaceLanguage.text("复制", language)) {
                if let copyQuestions, !(NSApp.keyWindow?.firstResponder is NSTextView) { copyQuestions() }
                else { NSApp.sendAction(NSSelectorFromString("copy:"), to: nil, from: nil) }
            }.studyShortcut("复制")
            Button(InterfaceLanguage.text("粘贴", language)) {
                if let pasteQuestions, !(NSApp.keyWindow?.firstResponder is NSTextView) { pasteQuestions() }
                else { NSApp.sendAction(NSSelectorFromString("paste:"), to: nil, from: nil) }
            }.studyShortcut("粘贴")
            action("粘贴并匹配样式", "pasteAsPlainText:", "v", [.command, .option, .shift])
            Divider()
            action("全选", "selectAll:", "a")
        }
    }

    private func action(_ title: String, _ selector: String, _ key: KeyEquivalent,
                        _ modifiers: EventModifiers = .command) -> some View {
        Button(InterfaceLanguage.text(title, language)) { NSApp.sendAction(NSSelectorFromString(selector), to: nil, from: nil) }
            .studyShortcut(title)
    }
}

private struct QuestionCopyKey: FocusedValueKey {
    typealias Value = () -> Void
}
extension FocusedValues {
    var copyQuestions: (() -> Void)? {
        get { self[QuestionCopyKey.self] }
        set { self[QuestionCopyKey.self] = newValue }
    }
}

private struct QuestionPasteKey: FocusedValueKey {
    typealias Value = () -> Void
}
extension FocusedValues {
    var pasteQuestions: (() -> Void)? {
        get { self[QuestionPasteKey.self] }
        set { self[QuestionPasteKey.self] = newValue }
    }
}

/// AppKit owns the standard menu groups. Update only known menu groups and
/// standard command selectors, never window/document entries or responder targets.
struct NativeMenuLocalization: View {
    let language: String
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onAppear { NativeMenuLocalizer.refresh(language) }
            .onChange(of: language) { _, value in NativeMenuLocalizer.refresh(value) }
            // Only watch items being added. Title changes and menu tracking must not
            // call refresh: setTitle posts didChangeItem, which used to queue another
            // refresh and stall the main thread long enough for the wait cursor.
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didAddItemNotification)) { _ in
                NativeMenuLocalizer.schedule(language)
            }
    }
}

@MainActor enum NativeMenuLocalizer {
    private static var refreshing = false
    private static let groups = ["文件", "编辑", "显示", "窗口", "帮助", "学习", "导航"]
    private static let extraAliases = ["显示": ["顯示", "顯示方式"], "帮助": ["幫助", "說明"], "导航": ["導航"]]
    private static let actions = [
        "cut:": "剪切", "copy:": "复制", "paste:": "粘贴", "pasteAsPlainText:": "粘贴并匹配样式", "selectAll:": "全选",
        "undo:": "撤销", "redo:": "重做", "performClose:": "关闭窗口", "performMiniaturize:": "最小化",
        "performZoom:": "缩放", "arrangeInFront:": "全部置于顶层", "orderFrontStandardAboutPanel:": "关于 MedCore",
        "hide:": "隐藏 MedCore", "hideOtherApplications:": "隐藏其他", "unhideAllApplications:": "全部显示", "terminate:": "退出 MedCore"
    ]
    private static var scheduledLanguage: String?

    /// Coalesce structure-change notifications so SwiftUI adding a menu item
    /// does not run a full walk in the same turn as the insertion.
    static func schedule(_ language: String) {
        if refreshing { return }
        let first = scheduledLanguage == nil
        scheduledLanguage = language
        guard first else { return }
        DispatchQueue.main.async {
            let value = scheduledLanguage
            scheduledLanguage = nil
            if let value { refresh(value) }
        }
    }

    static func refresh(_ language: String, menu: NSMenu? = nil) {
        guard !refreshing, let root = menu ?? NSApp?.mainMenu else { return }
        refreshing = true
        defer { refreshing = false }
        func matches(_ title: String, _ key: String) -> Bool {
            title == key || MenuInterfaceTranslations.entries[key]?.values.contains(title) == true || extraAliases[key]?.contains(title) == true
        }
        func set(_ item: NSMenuItem, _ key: String) {
            let title = InterfaceLanguage.text(key, language)
            if item.title != title { item.title = title }
        }
        func visit(_ menu: NSMenu, appMenu: Bool) {
            for item in menu.items {
                if let action = item.action {
                    let selector = NSStringFromSelector(action)
                    if selector == "toggleFullScreen:" {
                        set(item, NSApp?.keyWindow?.styleMask.contains(.fullScreen) == true ? "退出全屏幕" : "进入全屏幕")
                    } else if let key = actions[selector] { set(item, key) }
                }
                if appMenu {
                    if matches(item.title, "设置…") || ["Settings…", "Preferences…", "偏好设置…", "偏好設定…", "設定…"].contains(item.title) { set(item, "设置…") }
                    if matches(item.title, "服务") { set(item, "服务") }
                }
                // Service providers, recent documents and dynamic Window lists are not translated.
            }
        }
        for (index, item) in root.items.enumerated() {
            if let key = groups.first(where: { matches(item.title, $0) }) {
                set(item, key)
                if let sub = item.submenu { if sub.title != item.title { sub.title = item.title }; visit(sub, appMenu: false) }
            } else if index == 0, let sub = item.submenu { visit(sub, appMenu: true) }
        }
    }
}

/// Confirm a menu refresh settles instead of queuing another title rewrite
/// on every didChangeItem notification (the wait-cursor loop).
@MainActor func checkNativeMenuLocalization() throws {
    let root = NSMenu()
    for group in ["文件", "编辑", "显示", "窗口", "帮助", "学习", "导航"] {
        let item = NSMenuItem(title: group, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: group)
        if group == "编辑" {
            sub.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
            sub.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
            sub.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        }
        item.submenu = sub
        root.addItem(item)
    }
    var changeCount = 0
    let observer = NotificationCenter.default.addObserver(
        forName: NSMenu.didChangeItemNotification, object: nil, queue: .main
    ) { _ in
        MainActor.assumeIsolated { changeCount += 1 }
    }
    defer { NotificationCenter.default.removeObserver(observer) }

    NativeMenuLocalizer.refresh("zh-Hans", menu: root)
    let firstChanges = changeCount
    var trailing = 0
    var guardCount = 0
    while guardCount < 8 {
        guardCount += 1
        let before = changeCount
        NativeMenuLocalizer.refresh("zh-Hans", menu: root)
        trailing += changeCount - before
        if changeCount == before { break }
    }
    if trailing > 0 {
        throw CocoaError(.coderInvalidValue, userInfo: [NSLocalizedDescriptionKey: "第二次刷新仍在改菜单标题（\(trailing)）"])
    }
    print("NATIVE_MENU_LOCALIZATION_OK firstChanges=\(firstChanges) trailing=\(trailing)")
}

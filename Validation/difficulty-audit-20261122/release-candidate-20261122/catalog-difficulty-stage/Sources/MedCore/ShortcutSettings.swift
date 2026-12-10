import SwiftUI
import MedCoreCore

private struct BindingKeys: Codable, Equatable {
    var key: String
    var flags: Int
    init(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command) {
        self.key = String(key.character)
        flags = modifiers.rawValue
    }
    var modifiers: EventModifiers { .init(rawValue: flags) }
    var equivalent: KeyEquivalent { KeyEquivalent(key.first ?? " ") }
    var label: String {
        let names: [KeyEquivalent:String] = [.leftArrow:"←", .rightArrow:"→", .upArrow:"↑", .downArrow:"↓", .return:"↩", .space:"␣", .tab:"⇥"]
        return [(EventModifiers.control,"⌃"),(.option,"⌥"),(.shift,"⇧"),(.command,"⌘")].compactMap {
            modifiers.contains($0.0) ? $0.1 : nil
        }.joined() + (names[equivalent] ?? key.uppercased())
    }
}

private enum Bindings {
    static let storage = "input.customShortcuts.v1"
    static let defaults: [(String, BindingKeys)] =
        WorkspaceCommand.allCases.map { ($0.rawValue, BindingKeys($0.shortcut, $0.modifiers)) } +
        NavigationPage.allCases.map { ($0.rawValue, BindingKeys($0.shortcut)) } + [
            ("刷新当前页面", .init("r")), ("后退", .init(.leftArrow)), ("前进", .init(.rightArrow)),
            ("编辑外部文档", .init("o", [.command,.shift])), ("收藏题目", .init("d")), ("保存知识点", .init("s")),
            ("剪切", .init("x")), ("复制", .init("c")), ("粘贴", .init("v")), ("全选", .init("a")),
            ("粘贴并匹配样式", .init("v", [.command,.option,.shift]))
        ]
    static func overrides(_ data: Data) -> [String:BindingKeys] {
        (try? JSONDecoder().decode([String:BindingKeys].self, from: data)) ?? [:]
    }
}

private struct LiveShortcut: ViewModifier {
    let name: String
    @AppStorage(Bindings.storage) private var data = Data()
    func body(content: Content) -> some View {
        if let value = Bindings.overrides(data)[name] ?? Bindings.defaults.first(where: { $0.0 == name })?.1 {
            content.keyboardShortcut(value.equivalent, modifiers: value.modifiers)
        } else { content }
    }
}
extension View {
    func studyShortcut(_ name: String) -> some View { modifier(LiveShortcut(name: name)) }
}

struct ShortcutSettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Bindings.storage) private var data = Data()
    @State private var recording: String?
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    @State private var conflictCommand: String?
    private func ui(_ key: String) -> String { ShortcutInterfaceTranslations.text(key, language) }
    var body: some View {
        VStack(alignment: .leading) {
            Text(ui("自定义快捷键")).font(.title2.bold())
            Text(ui("点选组合后按新快捷键。Esc 取消录入。")).foregroundStyle(.secondary)
            List {
                ForEach(Bindings.defaults, id: \.0) { name, original in
                    HStack {
                        let label = recording == name ? ui("请按快捷键…") : (Bindings.overrides(data)[name] ?? original).label
                        Text(ui(name)); Spacer()
                        Button(label) {
                            recording = name; conflictCommand = nil
                        }
                        .help(ShortcutInterfaceTranslations.format("%@：%@", language, ui(name), label))
                        .accessibilityLabel(ShortcutInterfaceTranslations.format("%@：%@", language, ui(name), label))
                    }
                }
            }
            if let recording {
                ShortcutCapture { keys in
                    guard let keys else { self.recording = nil; return }
                    var overrides = Bindings.overrides(data)
                    if let conflict = Bindings.defaults.first(where: {
                        $0.0 != recording && (overrides[$0.0] ?? $0.1) == keys &&
                        Set([$0.0, recording]) != Set(["保存知识点", WorkspaceCommand.archived.rawValue])
                    }) { conflictCommand = conflict.0; return }
                    overrides[recording] = keys
                    if let encoded = try? JSONEncoder().encode(overrides) { data = encoded }
                    self.recording = nil; conflictCommand = nil
                }.frame(width: 1, height: 1)
            }
            if let conflictCommand {
                Text(ShortcutInterfaceTranslations.format("此组合已用于「%@」", language, ui(conflictCommand)))
                    .foregroundStyle(.orange)
            }
            HStack {
                Button(ui("恢复默认")) { data = Data(); recording = nil; conflictCommand = nil }
                    .disabled(Bindings.overrides(data).isEmpty)
                Spacer(); Button(ui("完成")) { dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(recording != nil)
            }
        }.padding(18).frame(width: 470, height: 520)
    }
}

private struct ShortcutCapture: NSViewRepresentable {
    var receive: (BindingKeys?) -> Void
    final class Capture: NSView {
        var receive: ((BindingKeys?) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self else { return false }
            keyDown(with: event); return true
        }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { receive?(nil); return }
            var modifiers: EventModifiers = []
            for (flag, modifier) in [(NSEvent.ModifierFlags.command, EventModifiers.command), (.option,.option), (.control,.control), (.shift,.shift)] where event.modifierFlags.contains(flag) { modifiers.insert(modifier) }
            guard !modifiers.intersection([.command,.option,.control]).isEmpty,
                  let chars = event.characters(byApplyingModifiers: []), let first = chars.lowercased().first else { NSSound.beep(); return }
            if event.charactersIgnoringModifiers == "+" {
                modifiers.remove(.shift); receive?(BindingKeys("+", modifiers))
            } else { receive?(BindingKeys(KeyEquivalent(first), modifiers)) }
        }
    }
    func makeNSView(context: Context) -> Capture { Capture() }
    func updateNSView(_ view: Capture, context: Context) { view.receive = receive }
}


func checkShortcutInterfaceLocalization() throws {
    let command = WorkspaceCommand.mistake.rawValue
    let chosen = BindingKeys("z", [.command, .shift])
    let encoded = try JSONEncoder().encode([command: chosen])
    for language in InterfaceLanguage.codes {
        for (key, _) in Bindings.defaults {
            let value = ShortcutInterfaceTranslations.text(key, language)
            guard !value.isEmpty,
                  language == "zh-Hans" || (ShortcutInterfaceTranslations.entries[key]?[language] ?? InterfaceLanguage.entries[key]?[language]) != nil else {
                throw ExchangeError.invalid("Shortcut label missing for " + language + ": " + key)
            }
        }
        let display = ShortcutInterfaceTranslations.text(command, language)
        let warning = ShortcutInterfaceTranslations.format("此组合已用于「%@」", language, display)
        guard warning.contains(display), Bindings.overrides(encoded)[command] == chosen,
              Bindings.overrides(encoded).keys.sorted() == [command], chosen.label == "⇧⌘Z",
              WorkspaceCommand.mistake.shortcut.character == "+" else {
            throw ExchangeError.invalid("Shortcut registration or encoded binding changed: " + language)
        }
    }
    print("Shortcut editor: labels, conflicts and unchanged command IDs and saved bindings checked in 11 locales")
}

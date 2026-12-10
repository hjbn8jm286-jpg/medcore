import AppKit
import SwiftUI

enum AnswerOptionKey {
    static func index(for characters: String, modifiers: EventModifiers, count: Int) -> Int? {
        guard modifiers.subtracting([.shift, .capsLock, .numericPad]).isEmpty,
              characters.utf8.count == 1, let key = characters.utf8.first else { return nil }
        let index: Int
        switch key {
        case 65...90: index = Int(key - 65)
        case 97...122: index = Int(key - 97)
        case 49...57: index = Int(key - 49)
        default: return nil
        }
        return index < count ? index : nil
    }
}

extension View {
    func answerOptionKeys(count: Int, enabled: Bool, select: @escaping (Int) -> Void) -> some View {
        onKeyPress(phases: .down) { press in
            guard enabled, let window = NSApp.keyWindow, window.attachedSheet == nil,
                  (window.firstResponder as? NSTextView)?.isEditable != true,
                  let index = AnswerOptionKey.index(for: press.characters, modifiers: press.modifiers, count: count)
            else { return .ignored }
            select(index)
            return .handled
        }
    }
}

// A sheet can receive its keys through the parent window. Handle answer keys within
// the active exam sheet without making the entire scroll area a keyboard control.
struct ExamOptionKeys: NSViewRepresentable {
    let count: Int
    let select: (Int) -> Void
    final class Marker: NSView {
        var count = 0
        var select: ((Int) -> Void)?
        var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in self?.handle(event) ?? event }
        }
        func handle(_ event: NSEvent) -> NSEvent? {
                guard count > 0, !event.isARepeat, !isHiddenOrHasHiddenAncestor,
                      let window, window.attachedSheet == nil, let key = NSApp.keyWindow,
                      key === window || key.attachedSheet === window,
                      event.window == nil || event.window === window || event.window?.attachedSheet === window,
                      (window.firstResponder as? NSTextView)?.isEditable != true,
                      event.modifierFlags.intersection([.command, .control, .option, .function]).isEmpty,
                      let characters = event.charactersIgnoringModifiers,
                      let index = AnswerOptionKey.index(for: characters, modifiers: [], count: count),
                      let select else { return event }
                select(index)
                return nil
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
    }
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.count = count; view.select = select }
    static func dismantleNSView(_ view: Marker, coordinator: ()) { view.stop() }
}

@MainActor func checkHiddenExamKeys() throws {
    let marker=ExamOptionKeys.Marker();var selected=[Int]()
    marker.count=0;marker.select={selected.append($0)}
    defer {marker.stop()}
    for key in ["1","a","A"] {
        let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,characters:key,charactersIgnoringModifiers:key,isARepeat:false,keyCode:0)!
        guard marker.handle(event) === event else {throw OriginalTextError.invalid("Hidden exam consumed input")}
    }
    guard selected.isEmpty else {throw OriginalTextError.invalid("Hidden exam changed answer")}
    print("Hidden exam: actual marker handler passes 1/a/A unchanged with inactive count=0; no answers or OS events emitted")
}

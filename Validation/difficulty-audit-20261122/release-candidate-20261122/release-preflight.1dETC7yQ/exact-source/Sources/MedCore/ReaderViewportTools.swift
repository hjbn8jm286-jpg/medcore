import SwiftUI
import AppKit

enum ReaderViewportMath {
    static func zoom(_ value: Double) -> Double { min(2.5, max(0.75, value)) }
    static func origin(start: CGPoint, delta: CGPoint, document: CGSize, viewport: CGSize) -> CGPoint {
        CGPoint(x: min(max(0, start.x-delta.x),max(0,document.width-viewport.width)),
                y: min(max(0, start.y+delta.y),max(0,document.height-viewport.height)))
    }
}

/// Only consumes mouse gestures inside this reader while the explicit hand tool is ON.
/// No clipboard access, global monitor, or accessibility permission.
struct ReaderPanSurface: NSViewRepresentable {
    var enabled: Bool
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.enabled = enabled }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.finish() }
    final class Surface: NSView {
        var enabled = false { didSet { if !enabled { active = nil } } }
        private var monitor: Any?
        private weak var active: NSScrollView?
        private var start = CGPoint.zero
        private var origin = CGPoint.zero
        override init(frame: NSRect) {
            super.init(frame:frame)
            monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseDragged,.leftMouseUp]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }
        required init?(coder:NSCoder) { fatalError() }
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
        func finish() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor=nil;active=nil }
        isolated deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
        func handle(_ event:NSEvent) -> NSEvent? {
            guard enabled, let window, event.window === window else { return event }
            if event.type == .leftMouseDown {
                guard bounds.contains(convert(event.locationInWindow,from:nil)),
                      let content=window.contentView else { return event }
                var hit=content.hitTest(content.convert(event.locationInWindow,from:nil))
                while let view=hit, !(view is NSScrollView) { hit=view.superview }
                guard let scroll=hit as? NSScrollView else { return event }
                active=scroll;start=event.locationInWindow;origin=scroll.contentView.bounds.origin
                return nil
            }
            guard let scroll=active else { return event }
            if event.type == .leftMouseUp { active=nil;return nil }
            let delta=CGPoint(x:event.locationInWindow.x-start.x,y:event.locationInWindow.y-start.y)
            let next=ReaderViewportMath.origin(start:origin,delta:delta,document:scroll.documentView?.bounds.size ?? .zero,viewport:scroll.contentView.bounds.size)
            scroll.contentView.scroll(to:next);scroll.reflectScrolledClipView(scroll.contentView)
            return nil
        }
    }
}
func checkReaderViewport() throws {
    guard ReaderViewportMath.zoom(0)==0.75, ReaderViewportMath.zoom(8)==2.5,
          ReaderViewportMath.zoom(1)==1,
          ReaderViewportMath.origin(start:CGPoint(x:50,y:80),delta:CGPoint(x:20,y:30),document:CGSize(width:500,height:800),viewport:CGSize(width:100,height:200))==CGPoint(x:30,y:110),
          ReaderViewportMath.origin(start:.zero,delta:CGPoint(x:100,y:-100),document:CGSize(width:50,height:50),viewport:CGSize(width:100,height:100)) == .zero else { throw OriginalTextError.invalid("Reader viewport regression") }
    print("Reader viewport: zoom bounds and two-axis pan clamp passed; no GUI or real data")
}

@MainActor func checkReaderPanNative() throws {
    let window=NSWindow(contentRect:NSRect(x:0,y:0,width:300,height:240),styleMask:[.titled],backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    let container=NSView(frame:NSRect(x:0,y:0,width:300,height:240));window.contentView=container
    let scroll=NSScrollView(frame:container.bounds);scroll.hasHorizontalScroller=true;scroll.hasVerticalScroller=true
    let text=NSTextView(frame:NSRect(x:0,y:0,width:1000,height:1200));text.string="synthetic selectable text";text.isEditable=false
    scroll.documentView=text;container.addSubview(scroll)
    let surface=ReaderPanSurface.Surface(frame:container.bounds);container.addSubview(surface)
    defer {surface.finish();window.close()}
    scroll.contentView.scroll(to:CGPoint(x:100,y:100))
    func event(_ type:NSEvent.EventType,_ point:CGPoint)->NSEvent {
        NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
    }
    surface.enabled=true
    let before=scroll.contentView.bounds.origin
    guard surface.handle(event(.leftMouseDown,CGPoint(x:150,y:120)))==nil,
          surface.handle(event(.leftMouseDragged,CGPoint(x:120,y:140)))==nil,
          scroll.contentView.bounds.origin.x > before.x else {throw OriginalTextError.invalid("Native pan did not move scroll clip")}
    _=surface.handle(event(.leftMouseUp,CGPoint(x:120,y:140)))
    surface.enabled=false;text.setSelectedRange(NSRange(location:0,length:9))
    let selection=text.selectedRange(), normal=event(.leftMouseDown,CGPoint(x:150,y:120))
    guard surface.handle(normal) === normal, text.selectedRange()==selection, !window.isVisible else {throw OriginalTextError.invalid("Selection mode or hidden-window regression")}
    print("Native pan: hidden AppKit scroll clip moved; opt-out passes selection events unchanged; no visible GUI")
}

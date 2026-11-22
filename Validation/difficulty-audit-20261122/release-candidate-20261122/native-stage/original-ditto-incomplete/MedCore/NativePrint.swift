import AppKit

@MainActor enum NativePrint {
    static func run(title: String, text: String) {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.topMargin = 36; info.bottomMargin = 36; info.leftMargin = 36; info.rightMargin = 36
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        let width = max(1, info.paperSize.width - info.leftMargin - info.rightMargin)
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 1))
        view.textColor = .black; view.drawsBackground = false
        view.string = title + "\n\n" + text; view.font = .systemFont(ofSize: 12)
        view.textContainerInset = NSSize(width: 0, height: 0)
        view.isVerticallyResizable = true
        view.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        if let container = view.textContainer, let manager = view.layoutManager { view.setFrameSize(NSSize(width: width, height: max(1, manager.usedRect(for: container).height))) }
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title; operation.showsPrintPanel = true; operation.run()
    }
}

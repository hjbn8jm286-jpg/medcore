import AppKit
import SwiftUI

/// 全局配色：清爽冷白/灰。
///
/// 只用于容器底色与强调色，正文与控件颜色仍交给系统语义色，
/// 这样深色模式、辅助功能对比度都能自动生效。
enum AppPalette {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    /// 侧边栏：比内容区略深一点点的冷灰。
    static let sidebar = dynamic(light: rgb(244, 246, 250), dark: rgb(28, 30, 34))
    /// 内容区：接近白，但带一点冷调，避免纯白的刺眼感。
    static let content = dynamic(light: rgb(252, 253, 255), dark: rgb(22, 24, 28))
    /// 列表/卡片：用于分组与悬停。
    static let card = dynamic(light: rgb(238, 241, 246), dark: rgb(36, 39, 44))
    /// 分隔线：低调但可见。
    static let border = dynamic(light: rgb(226, 231, 240), dark: rgb(51, 55, 62))
    /// 强调色：冷蓝。
    static let accent = dynamic(light: rgb(37, 99, 235), dark: rgb(110, 168, 254))
}

import Foundation
import SwiftUI

/// iOS 专属界面的英文条目。
///
/// 共享视图走 `InterfaceLanguage` 的完整翻译表；这里只补齐 macOS 上没有、
/// 只出现在移动端界面的字符串。繁体按字形自动转换（见 InterfaceLanguage.text）。
enum MobileInterfaceTranslations {
    static let entries: [String: [String: String]] = [
        "邮箱登录": ["en": "Email sign-in"],
        "邮箱": ["en": "Email"],
        "验证方式": ["en": "Method"],
        "密码": ["en": "Password"],
        "验证码": ["en": "Code"],
        "六位验证码": ["en": "Six-digit code"],
        "发送验证码": ["en": "Send code"],
        "验证并登录": ["en": "Verify and sign in"],
        "登录": ["en": "Sign in"],
        "登录未完成。请检查网络和验证信息后重试。": ["en": "Sign-in failed. Check your connection and credentials, then try again."],
        "请查看邮箱中的验证码。": ["en": "Check your email for the code."],
        "通过 Apple 登录": ["en": "Sign in with Apple"],
        "题库": ["en": "Library"],
        "私人云空间": ["en": "Private cloud"],
        "账号": ["en": "Account"],
        "用户 ID": ["en": "User ID"],
        "退出登录": ["en": "Sign out"],
        "退出失败，请重试。": ["en": "Sign-out failed. Please try again."],
        "正在打开学习空间": ["en": "Opening your library"],
        "无法打开账号学习空间。": ["en": "Could not open the account library."],
        "同步待重试，本机学习记录已保留。": ["en": "Sync will retry. Your local records are kept."],
        "私人文件待同步，请在私人云空间查看。": ["en": "Private files pending sync — see Private cloud."],
        "已同步": ["en": "Synced"],
        "下一题": ["en": "Next question"],
        "提交答案": ["en": "Submit answer"],
        "我的作答": ["en": "Your answer"],
        "自评正确": ["en": "Mark correct"],
        "自评错误": ["en": "Mark incorrect"],
        "回答正确": ["en": "Correct"],
        "回答错误": ["en": "Incorrect"],
        "作答保存失败，请重试。": ["en": "Could not save your answer. Please try again."],
        "已到最后一题": ["en": "This is the last question"],
        "当前教材暂无题目": ["en": "No questions in this textbook yet"],
        "题目读取失败": ["en": "Could not load questions"],
        "题目读取失败，请重试。": ["en": "Could not load questions. Please try again."],
        "选择一本教材": ["en": "Choose a textbook"],
        "导入题库文件": ["en": "Import questions"],
        "题库导入": ["en": "Question import"],
        "已导入 %lld 题。": ["en": "Imported %lld questions."],
        "导入失败：请确认文件为 JSON / CSV / TSV 格式。": ["en": "Import failed. Use JSON, CSV, or TSV."],
        "导出 PDF": ["en": "Export PDF"],
        "导出 PDF 失败，请重试。": ["en": "Could not export the PDF. Please try again."],
        "好": ["en": "OK"]
    ]
}

/// 界面语言：跟随系统首选语言，限制在 InterfaceLanguage 支持的集合内。
enum MobileLanguage {
    static var resolved: String {
        let preferred = (Locale.preferredLanguages.first ?? "zh-Hans").lowercased()
        if preferred.hasPrefix("zh") {
            return (preferred.contains("hant") || preferred.contains("tw") || preferred.contains("hk")) ? "zh-Hant" : "zh-Hans"
        }
        let code = String(preferred.prefix(2))
        return InterfaceLanguage.codes.contains(code) ? code : "en"
    }
}

/// iOS 专属字符串的查表入口。
///
/// 刻意**不并入** `InterfaceLanguage.entries`：共享语料要求每个 key 都有 11 种语言，
/// 而移动端字符串只需要中/英（繁体按字形转换）。并入会让 macOS 的完整性检查失败。
enum MobileStrings {
    static func text(_ key: String, _ language: String) -> String {
        if let value = MobileInterfaceTranslations.entries[key]?[language] { return value }
        return InterfaceLanguage.text(key, language)
    }
}

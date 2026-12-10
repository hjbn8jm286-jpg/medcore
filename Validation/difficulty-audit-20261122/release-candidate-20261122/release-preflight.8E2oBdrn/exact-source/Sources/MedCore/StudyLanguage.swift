import SwiftUI
import CryptoKit
@preconcurrency import Translation

enum StudyLanguage {
    static let preference = "study.language"
    static let choices = [("zh-Hans","简体中文"),("zh-Hant","正體中文"),("en","English"),("fr","Français"),("ar","العربية"),("ru","Русский"),("es","Español"),("pt","Português"),("ja","日本語"),("ko","한국어"),("de","Deutsch"),("it","Italiano"),("id","Bahasa Indonesia")]
    // New locales use reviewed content only until their study coverage expands.
    static let reviewedOnly = Set(InterfaceLanguage.previewCodes)
    static let unavailableReviewedContentKey = "此内容暂无已核验译文，显示原文"
    static let fixed = Set(["zh-Hans","zh-Hant","en"])
    static let source = Locale.Language(identifier: "zh-Hans")
}

@available(macOS 15.0, *)
struct LanguageDownloads: View {
    @AppStorage(StudyLanguage.preference) private var active = "zh-Hans"
    var body: some View {
        Picker(InterfaceLanguage.text("语言",active),selection:$active) {
            ForEach(StudyLanguage.choices,id:\.0) {code,name in Text(verbatim:name).tag(code)}
        }
    }
}

/// Keep source text and answer identities immutable. Translations are presentation only.
struct StudyTranslation<Content: View>: View {
    let source: String
    @ViewBuilder let content: (String) -> Content
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    var body: some View {
        if language == "zh-Hant" {
            content(source.applyingTransform(StringTransform("Hans-Hant"), reverse:false) ?? source)
        } else if language == "en" {
            content(BuiltInEnglish.translation(source) ?? source)
        } else if #available(macOS 15.0, *), language != "zh-Hans", !StudyLanguage.reviewedOnly.contains(language), !source.isEmpty {
            TranslatedStudyString(source: source, language: language, content: content)
                .id(language + "\u{0}" + source)
        } else { content(source) }
    }
}

@available(macOS 15.0, *)
private struct TranslatedStudyString<Content: View>: View {
    let source: String
    let language: String
    let content: (String) -> Content
    @State private var translated: String?
    @State private var failed = false
    @State private var localModelReady = false
    private var key: NSString { (language + "\u{0}" + source) as NSString }
    @MainActor private static var cache: NSCache<NSString, NSString> { TranslationMemory.cache }
    var body: some View {
        if let value = translated ?? Self.cache.object(forKey: key).map({ $0 as String }) {
            content(value)
        } else if !localModelReady {
            content(source).task(id:language) {
                let state = await LanguageAvailability().status(from:StudyLanguage.source,to:.init(identifier:language))
                localModelReady = state == .installed
            }
        } else {
            content(source)
                .redacted(reason: failed ? [] : .placeholder)
                .translationTask(source: StudyLanguage.source, target: .init(identifier: language)) { session in
                    do {
                        let value = try await session.translate(source).targetText
                        Self.cache.setObject(value as NSString, forKey: key, cost: source.utf8.count + value.utf8.count)
                        translated = value
                    } catch { if !Task.isCancelled { failed = true } }
                }
        }
    }
}

@MainActor private enum TranslationMemory {
    static let cache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
}

enum BuiltInEnglish {
    private static let entries: [String:String] = {
        guard let url = Bundle.main.url(forResource:"StudyEnglish",withExtension:"lzfse"),
              let data = try? NSData(contentsOf:url,options:.mappedIfSafe).decompressed(using:.lzfse),
              let entries = try? JSONDecoder().decode([String:String].self,from:data as Data) else { return [:] }
        return entries
    }()
    static func translation(_ source: String) -> String? {
        let key = SHA256.hash(data:Data(source.utf8)).map { String(format:"%02x",$0) }.joined()
        return entries[key]
    }
}

struct FixedLanguagePicker: View {
    @AppStorage(StudyLanguage.preference) private var language = "zh-Hans"
    var body: some View {
        Picker(InterfaceLanguage.text("语言",language),selection:$language) {
            ForEach(StudyLanguage.choices,id:\.0) { code,name in Text(verbatim:name).tag(code) }
        }
    }
}

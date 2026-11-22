import Foundation
enum StudyLanguage { static let preference = "test"; static let reviewedOnly = Set(["it","id"]) }
enum LocalAssets {
    static func read<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
enum CatalogLanguage {
    static let english = LocalAssets.read("CatalogEnglish", as: [String:String].self) ?? [:]
    private final class BundleCache: @unchecked Sendable {
        private let lock = NSLock()
        private var bundles: [String: Bundle] = [:]
        func bundle(for code: String) -> Bundle? {
            lock.lock()
            if let existing = bundles[code] { lock.unlock(); return existing }
            lock.unlock()
            let found = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
            lock.lock()
            defer { lock.unlock() }
            if let existing = bundles[code] { return existing }
            if let found { bundles[code] = found }
            return found
        }
    }
    private static let cache = BundleCache()
    static func current(_ key: String, _ args: CVarArg...) -> String {
        let code = UserDefaults.standard.string(forKey: StudyLanguage.preference) ?? "zh-Hans"
        let template = format(key, code)
        return args.isEmpty ? template : String(format: template, locale: Locale(identifier: code), arguments: args)
    }
    static func format(_ key: String, _ code: String) -> String {
        cache.bundle(for: code)?.localizedString(forKey: key, value: key, table: nil) ?? key
    }
    static func catalogEntry(_ key: String, _ code: String) -> String? {
        guard let bundle = cache.bundle(for: code) else { return nil }
        let missing = "__medcore_missing_catalog_entry__"
        let value = bundle.localizedString(forKey: key, value: missing, table: "TextbookCatalog")
        return value == missing ? nil : value
    }
    static func title(_ text: String, _ code: String) -> String {
        if let entry = catalogEntry(text, code) { return entry }
        let localized = format(text, code)
        if localized != text { return localized }
        if code == "zh-Hant" { return text.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? text }
        if StudyLanguage.reviewedOnly.contains(code) { return title(text, "en") }
        guard code == "en" else { return text }
        if let title = english[text] { return title }
        if let path = Bundle.main.path(forResource: "en", ofType: "lproj"), let bundle = Bundle(path: path) {
            let value = bundle.localizedString(forKey: text, value: text, table: nil)
            if value != text { return value }
        }
        if text.hasPrefix("第"), let space = text.firstIndex(of: " "), let unit = text[..<space].last, "章节".contains(unit) {
            let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "zh_CN"); formatter.numberStyle = .spellOut
            if let n = formatter.number(from: String(text[..<space].dropFirst().dropLast())) {
                return (unit == "章" ? "Chapter " : "Section ") + n.stringValue + " · " + title(String(text[text.index(after: space)...]), code)
            }
        }
        return text
    }
}

let expected = try JSONDecoder().decode([String:String].self,from:Data(contentsOf: URL(fileURLWithPath:CommandLine.arguments[1])))
let before = try JSONDecoder().decode([String:String].self,from:Data(contentsOf: URL(fileURLWithPath:CommandLine.arguments[2])))
let code = CommandLine.arguments[3]
let stage = CommandLine.arguments[4] == "stage"
let observed = expected.filter { CatalogLanguage.title($0.key,code) == $0.value }
let direct = expected.filter { CatalogLanguage.catalogEntry($0.key,code) == $0.value }
precondition(expected.count == (code=="ar" ? 46 : 49))
if stage {
  precondition(observed.count == expected.count && direct.count == expected.count)
} else {
  precondition(direct.isEmpty)
  precondition(observed.count == 0)
}
precondition(before.allSatisfy { CatalogLanguage.catalogEntry($0.key,code) == $0.value })
print("\(code) \(stage ? "staged" : "baseline"): \(observed.count)/\(expected.count) exact target labels, \(direct.count) direct catalog keys, \(before.count) unrelated keys preserved")

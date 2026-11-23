import Foundation

/// Interface strings only. Never call this for textbook paragraphs, user questions,
/// answer keys or source identities. All supported UI translations are offline.
enum InterfaceLanguage {
    static let codes = ["zh-Hans","zh-Hant","en","fr","ar","ru","es","pt","ja","ko","de"]
    static let entries: [String:[String:String]] = {
        var result = ReaderInterfaceTranslations.entries
        for table in [NavigationInterfaceTranslations.entries,MenuInterfaceTranslations.entries,ExamInterfaceTranslations.entries,AdvancedAIInterfaceTranslations.entries,ReviewAIInterfaceTranslations.entries,CloudInterfaceTranslations.entries,ExportInterfaceTranslations.entries,ImportInterfaceTranslations.entries,ContentTranslationInterfaceTranslations.entries,ShortcutInterfaceTranslations.entries, ContentAdaptationInterfaceTranslations.entries, SettingsMainStrings.entries, SettingsAppearanceStrings.entries, SettingsAccountStrings.entries] {
            result.merge(table,uniquingKeysWith: { first, second in first.merging(second,uniquingKeysWith: { value,_ in value }) })
        }
        return result
    }()
    static func text(_ key:String,_ language:String)->String {
        if language == "zh-Hans" {return key}
        if let translated=entries[key]?[language] {return translated}
        let fallback = CatalogLanguage.format(key,language)
        // 缺少繁体条目时按字形转换，避免繁体用户看到简体原文。
        if fallback == key, language == "zh-Hant" {
            return key.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? key
        }
        return fallback
    }
    static func format(_ key:String,_ language:String,_ arguments:CVarArg...)->String {
        String(format:text(key,language),locale:Locale(identifier:language),arguments:arguments)
    }
    static func pageNumber(_ input:String)->Int? {
        let trimmed=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty,trimmed.count<=5 else{return nil}
        var result=0
        for char in trimmed {guard let digit=char.wholeNumberValue,(0...9).contains(digit) else{return nil};result=result*10+digit}
        return result
    }
    static func export(to url:URL) throws {
        try JSONSerialization.data(withJSONObject:entries,options:[.prettyPrinted,.sortedKeys]).write(to:url,options:.atomic)
    }
}

#if os(macOS)
func checkInterfaceLanguage() throws {
    func tokens(_ value:String)->[String] {
        let pattern = #"%(?:[0-9]+\$)?(?:lld|ld|d|@|\.\df|f)"#
        let regex=try! NSRegularExpression(pattern:pattern)
        return regex.matches(in:value,range:NSRange(value.startIndex...,in:value)).map{String(value[Range($0.range,in:value)!])}.sorted()
    }
    let entries=InterfaceLanguage.entries
    guard !entries.isEmpty else {throw OriginalTextError.invalid("No interface translations")}
    for (key,values) in entries {
        for code in InterfaceLanguage.codes where code != "zh-Hans" {
            guard let translated=values[code],!translated.isEmpty,tokens(translated)==tokens(key) else {
                throw OriginalTextError.invalid("Interface translation/format missing: \(code) \(key)")
            }
            guard CatalogLanguage.format(key,code)==translated else {throw OriginalTextError.invalid("Packaged interface resource mismatch: \(code) \(key)")}
        }
    }
    guard InterfaceLanguage.pageNumber("١١١")==111,InterfaceLanguage.pageNumber("１２")==12,InterfaceLanguage.pageNumber("12x")==nil else {throw OriginalTextError.invalid("Localized page parsing")}
    print("Interface: \(entries.count) keys across 11 UI languages; nonempty translations and format placeholders verified; no machine translation or content writes")
}
#endif

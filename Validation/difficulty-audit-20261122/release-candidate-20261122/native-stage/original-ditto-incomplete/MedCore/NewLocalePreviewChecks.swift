import Foundation
import MedCoreCore

func checkNewLocalePreview() throws {
    func require(_ condition: Bool, _ name: String) throws {
        guard condition else { throw OriginalTextError.invalid("New locale preview: " + name) }
    }
    let labels = Dictionary(uniqueKeysWithValues: StudyLanguage.choices)
    try require(labels.count == InterfaceLanguage.codes.count + 2, "picker coverage")
    let keys: [(String,String,String)] = [
        ("语言", "Lingua", "Bahasa"),
        (StudyLanguage.unavailableReviewedContentKey,
          "Traduzione verificata non disponibile. Viene mostrato il testo originale.",
          "Terjemahan terverifikasi belum tersedia. Teks asli ditampilkan."),
    ]
    for (index, code) in InterfaceLanguage.previewCodes.enumerated() {
        try require(labels[code] == ["Italiano", "Bahasa Indonesia"][index], "self-name")
        try require(StudyLanguage.reviewedOnly.contains(code), "reviewed-only mode")
        try require(Bundle.main.path(forResource: code, ofType: "lproj") != nil, "bundled locale")
        for (key,it,id) in keys {
            try require(InterfaceLanguage.text(key, code) == (index == 0 ? it : id), "translated label and source fallback")
        }
        let sample = InterfaceLanguage.format("翻译未完成：%@",code,"sample")
        try require(sample.contains("sample") && !sample.contains("%@") && !sample.hasPrefix("翻译未完成"), "formatted diagnostic")
    }
    print("Italian/Indonesian preview: picker, bundled strings, placeholder substitution and original fallback passed")
}

import SwiftUI
import MedCoreCore

func highlighted(_ source: String, query: String, context: String) -> Text {
    var text = AttributedString(source)
    guard !query.isEmpty else { return Text(text) }
    for word in Set(MedicalSearch.highlights(query, context: context)) where !word.isEmpty {
        var start = text.startIndex
        while let range = text[start...].range(of: word, options: .caseInsensitive) {
            text[range].backgroundColor = Color.yellow.opacity(0.35)
            start = range.upperBound
        }
    }
    return Text(text)
}

import Foundation
import MedCoreCore
@main enum NativeRows {
    static func main() async throws {
        let s = try Store(directory: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
        let titles = try JSONDecoder().decode([String].self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[2])))
        var rows: [Question]=[]
        for title in titles.sorted() {
            var after: Int64=0
            while true {
                let page=try await s.browse(textbook:title,after:after)
                if page.isEmpty { break }
                precondition(page.allSatisfy { $0.packageNamespace != nil && $0.textbook == title && $0.localID > after })
                rows += page
                after=page.last!.localID
            }
        }
        precondition(Set(rows.map(\.id)).count==rows.count && ReviewedPublicCorrections.count>0)
        let enc=JSONEncoder()
        enc.outputFormatting=[.sortedKeys]
        FileHandle.standardOutput.write(try enc.encode(rows))
        let tags = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, ExchangeQuestion(question:$0).contentHash) })
        try enc.encode(tags).write(to: URL(fileURLWithPath:CommandLine.arguments[3]))
        let installed = try await s.installedResources()
        try enc.encode(installed.map(\.displayTitle)).write(to: URL(fileURLWithPath:CommandLine.arguments[4]))
    }
}

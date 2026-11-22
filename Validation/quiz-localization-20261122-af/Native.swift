import Foundation
import MedCoreCore
@main enum NativeRows {
    static func main() async throws {
        let s = try Store(directory: URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true))
        let book = "人体解剖学 · 第一节 运动系统"
        let result = try await [271,272,276,278,280,281,282,283,284].asyncRead(s,book)
        guard ReviewedPublicCorrections.count > 0 else { throw CocoaError(.fileReadCorruptFile) }; let data = try JSONEncoder().encode(result)
        let anchors = Dictionary(uniqueKeysWithValues: result.map { (String($0.localID), ReviewedPublicCorrections.locators($0) ?? []) })
        
        guard anchors.count == 9 && anchors.values.allSatisfy({ !$0.isEmpty }) else {throw CocoaError(.fileReadCorruptFile)}
        try JSONEncoder().encode(anchors).write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
        FileHandle.standardOutput.write(data)
    }
}
extension Array where Element == Int {
    func asyncRead(_ s:Store,_ book:String) async throws -> [Question] {
        var result:[Question]=[]
        for id in self {
            guard let q = try await s.browse(textbook:book,after:Int64(id-1)).first, q.localID==id else {throw CocoaError(.fileReadCorruptFile)}
            result.append(q)
        }
        return result
    }
}

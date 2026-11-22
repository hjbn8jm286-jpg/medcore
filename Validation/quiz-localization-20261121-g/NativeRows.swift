import Foundation
import MedCoreCore
@main enum NativeRows {
    static func main() async throws {
        let s = try Store(directory: URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true))
        let book = "人体解剖学 · 第一节 运动系统"
        let result = try await [252,253,255].asyncRead(s,book)
        let data = try JSONEncoder().encode(result)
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

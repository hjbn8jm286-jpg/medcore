import Foundation

/// Shipped in the signed public payload or supplied by the author of a private import.
public struct LocalizedQuestion: Codable, Sendable {
    public let sourceDigest: String
    public let prompt: String
    public let options: [String]
    public let explanation: String
    public let answerText: String?
    public let references: [URL]

    public static func digest(prompt:String, options:[String], explanation:String, answerText:String?) -> String {
        let fields = [prompt] + options + [explanation,answerText ?? ""]
        return CryptoService.sha256(Data(fields.map { "\($0.utf8.count):\($0)" }.joined().utf8))
    }
}

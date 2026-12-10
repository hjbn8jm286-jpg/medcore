import Foundation
import CryptoKit

func sha256File(_ path: String) -> String? {
    guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
        let data = handle.readData(ofLength: 1 << 20)
        if data.isEmpty { break }
        hasher.update(data: data)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: veltrix-verify-native <file> [--json]\n".data(using: .utf8)!)
    exit(2)
}
let path = args[1]
guard FileManager.default.fileExists(atPath: path) else {
    FileHandle.standardError.write("error: file not found: \(path)\n".data(using: .utf8)!)
    exit(2)
}
guard let digest = sha256File(path) else {
    FileHandle.standardError.write("error: cannot read: \(path)\n".data(using: .utf8)!)
    exit(2)
}
if args.contains("--json") {
    print("{\"path\":\"\(path)\",\"algorithm\":\"sha256\",\"digest\":\"\(digest)\"}")
} else {
    print("\(digest)  \(path)")
}

import Foundation

/// Compatibility for CFB containers whose WordDocument stream is HTML, not a Word FIB.
/// No HTML renderer or network loads are used.
public enum LegacyWordHTML {
    public static func text(from data: Data) throws -> String? {
        let b = [UInt8](data)
        guard b.count >= 512, Array(b.prefix(8)) == [208,207,17,224,161,177,26,225] else { return nil }
        func u16(_ p: Int) -> Int { Int(b[p]) | Int(b[p+1])<<8 }
        func u32(_ p: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(b[p+$1]) << ($1*8) } }
        let shift = u16(30); guard shift == 9 || shift == 12 else { return nil }; let size = 1 << shift
        func sector(_ n: UInt32) throws -> [UInt8] {
            let offset = (Int(n)+1)*size
            guard offset >= 0, offset+size <= b.count else { throw StoreError.invalidInput }
            return Array(b[offset..<offset+size])
        }
        func words(_ a: [UInt8]) -> [UInt32] { stride(from: 0, to: a.count, by: 4).map { i in (0..<4).reduce(0) { $0 | UInt32(a[i+$1]) << ($1*8) } } }
        var fatSectors = (0..<109).map { u32(76+$0*4) }.filter { $0 < 0xfffffffa }
        var next = u32(68); var seenD = Set<UInt32>()
        while next < 0xfffffffa {
            guard seenD.insert(next).inserted else { throw StoreError.invalidInput }
            let entries = words(try sector(next)); fatSectors += entries.dropLast().filter { $0 < 0xfffffffa }; next = entries.last!
        }
        var fat: [UInt32] = []; for n in fatSectors { fat += words(try sector(n)) }
        func chain(_ first: UInt32) throws -> [UInt8] {
            var n = first; var seen = Set<UInt32>(); var out: [UInt8] = []
            while n < 0xfffffffa { guard Int(n)<fat.count, seen.insert(n).inserted, out.count <= 10_000_000 else { throw StoreError.invalidInput }; out += try sector(n); n = fat[Int(n)] }
            return out
        }
        let directory = try chain(u32(48))
        for offset in stride(from: 0, to: directory.count-127, by: 128) {
            let entry = Array(directory[offset..<offset+128])
            let length = Int(entry[64]) | Int(entry[65])<<8
            guard (2...64).contains(length), String(data: Data(entry.prefix(length-2)), encoding: .utf16LittleEndian) == "WordDocument" else { continue }
            func word(_ p: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(entry[p+$1]) << ($1*8) } }
            let count = Int(word(120)); guard count >= 4096, count <= 10_000_000 else { return nil }
            let bytes = try chain(word(116)); guard count <= bytes.count, let html = String(data: Data(bytes.prefix(count)), encoding: .utf8), html.lowercased().hasPrefix("<!doctype html") || html.lowercased().hasPrefix("<html") else { return nil }
            var text = html.replacingOccurrences(of: #"(?is)<(script|style)\b[^>]*>.*?</\1>"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"(?i)</(?:p|div|tr|li|h[1-6])>|<br\s*/?>"#, with: "\n", options: .regularExpression).replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            for (key,value) in [("&nbsp;"," "),("&lt;","<"),("&gt;",">"),("&quot;","\""),("&#39;","'"),("&amp;","&")] { text = text.replacingOccurrences(of: key, with: value) }
            return text
        }
        return nil
    }
}

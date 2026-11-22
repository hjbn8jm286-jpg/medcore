import Foundation
import MedCoreCore
struct OriginalSearchHit: Identifiable {
    let page: Int
    let offset: Int
    let snippet: String
    var id: String { "\(page):\(offset)" }
}
enum OriginalReadingTools {
    static func search(_ query: String, pages: [Int:String]) -> [OriginalSearchHit] {
        let q = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return pages.keys.sorted().flatMap { page -> [OriginalSearchHit] in
            let text = pages[page]! as NSString
            var hits: [OriginalSearchHit] = []; var start = 0
            while start < text.length {
                let range = text.range(of:q, options:.caseInsensitive, range:NSRange(location:start,length:text.length-start))
                if range.location == NSNotFound { break }
                let lower = max(0,range.location-20), upper = min(text.length,NSMaxRange(range)+35)
                hits.append(OriginalSearchHit(page:page,offset:range.location,snippet:text.substring(with:NSRange(location:lower,length:upper-lower)).replacingOccurrences(of:"\n",with:" ")))
                start = NSMaxRange(range)
            }
            return hits
        }
    }
    private static func resumeKey(_ edition: String, _ defaults: UserDefaults) -> String {
        guard let user = defaults.string(forKey: "account.apple.userID"), !user.isEmpty else { return "original." + edition }
        let origin = defaults.string(forKey: "account.apple.origin") ?? ""
        let identity = CryptoService.sha256(Data((origin + "\u{0}" + user).utf8))
        return "original." + identity + "." + edition
    }
    static func saved(edition: String, defaults: UserDefaults) -> (page:Int,font:Double) {
        let p = defaults.integer(forKey:resumeKey(edition, defaults) + ".page")
        let f = defaults.double(forKey:resumeKey(edition, defaults) + ".font")
        return (max(1,p),f == 0 ? 18 : min(28,max(14,f)))
    }
    static func save(page:Int,font:Double,edition:String,defaults:UserDefaults,preserveExisting:Bool = false) {
        guard !preserveExisting else { return }
        defaults.set(page,forKey:resumeKey(edition, defaults) + ".page"); defaults.set(font,forKey:resumeKey(edition, defaults) + ".font")
    }
}
func checkOriginalReadingTools() throws {
    let hits = OriginalReadingTools.search("术语",pages:[4:"术语一，术语二",2:"第二页术语"])
    guard hits.map(\.page)==[2,4,4], OriginalReadingTools.search(" ",pages:[1:"a"]).isEmpty else { throw OriginalTextError.invalid("Search regression") }
    let name="MedCoreSyntheticReader-"+UUID().uuidString; let defaults=UserDefaults(suiteName:name)!
    defer { defaults.removePersistentDomain(forName:name) }
    OriginalReadingTools.save(page:137,font:22,edition:"synthetic",defaults:defaults)
    OriginalReadingTools.save(page:99,font:18,edition:"synthetic",defaults:defaults,preserveExisting:true)
    let a=OriginalReadingTools.saved(edition:"synthetic",defaults:defaults),b=OriginalReadingTools.saved(edition:"other",defaults:defaults)
    guard a.page==137,a.font==22,b.page==1,b.font==18 else { throw OriginalTextError.invalid("Resume regression") }
    defaults.set("fixture-a",forKey:"account.apple.userID")
    OriginalReadingTools.save(page:48,font:19,edition:"synthetic",defaults:defaults)
    defaults.set("fixture-b",forKey:"account.apple.userID")
    guard OriginalReadingTools.saved(edition:"synthetic",defaults:defaults).page == 1 else { throw OriginalTextError.invalid("Cross-account reading position") }
    defaults.set("fixture-a",forKey:"account.apple.userID")
    guard OriginalReadingTools.saved(edition:"synthetic",defaults:defaults).page == 48 else { throw OriginalTextError.invalid("Reading position lost") }
    print("PASS account switch preserves each reader position")
    print("Reader tools: search ordering/multiple hits/empty query and isolated per-edition resume / evidence-return bookmark preservation passed")
}

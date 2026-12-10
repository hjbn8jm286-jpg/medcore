import Foundation
import MedCoreCore

/// Human-audited locator metadata for the first approved TCM question pack.
/// No original question, answer or textbook body is persisted here.
enum ApprovedTCMEvidence {
    private static let namespace = "E1CB0039-0000-4000-8000-000000000001"
    private struct Locator {
        let page: Int
        let locator: String
        let paragraphHash: String
    }
    private struct Entry {
        let questionHash: String
        let refs: [Locator]
    }
    static func links(for question: Question) -> [VerifiedTextbookLink]? {
        guard question.packageNamespace == namespace, question.catalogEditionID == LocalIllustratedTextbook.edition,
              let entry = audited[question.localID], entry.questionHash == VerifiedTextbookLinks.fingerprint(question) else { return nil }
        return entry.refs.map {
            VerifiedTextbookLink(questionID: question.id, questionHash: entry.questionHash,
                                 edition: LocalIllustratedTextbook.edition, page: $0.page, heading: $0.locator,
                                 anchor: $0.locator, paragraphHash: $0.paragraphHash)
        }
    }
    // These exact phrases are unique in the verified page; they also serve as
    // the visible local content locator where an actual heading is on a different page.
    private static let audited: [Int64:Entry] = [
        1: .init(questionHash: "afeaa68e919c30b0fd0036c88f94c21e436854d59e1b673f862d30be10052174", refs: [.init(page: 163, locator: "在阴虚的基础上又出现阳虚", paragraphHash: "a772a1dbbc4cef858fbb98fb371ac96ae1f633d18d0fdc6ff0c265e948883eed")]),
        2: .init(questionHash: "99df60d312a2625d6fea37828c1182a9a122a3f6e18a8a38c1ef1771320fefe6", refs: [.init(page: 31, locator: "木火刑金", paragraphHash: "e0a78a8b73ff96618fa3c26dc2512e7ebff8795ebe0234f9a83ab119177d148b"), .init(page: 29, locator: "五行相侮的次序与相克相反", paragraphHash: "30b71b0568b8b9d8350501a4dbe215778c6390e93ddeb650120acaecc0e6bd7b")]),
        3: .init(questionHash: "15ad1c0161482a0f12ac216cc8f7a213f6d6687a811530ace48cc9160e6c6620", refs: [.init(page: 52, locator: "升举内脏", paragraphHash: "50a5fbbd4c970b4b3a7dd89958d007b22243783e67e3ed56b9170a714fe4c164"), .init(page: 51, locator: "脾主升", paragraphHash: "af3bc8700517ff92e60e5624b282e091501915cf9900ed07f92e3b7f2c76350c")]),
        4: .init(questionHash: "f35049759eaa3795f0a257bd1d05b2227b2e5180d4ad153af411d4fb0605ea1b", refs: [.init(page: 60, locator: "肾不纳气", paragraphHash: "bba6c51f557175d3fafc1da990177d92805e44da563c9865bc2b688d8cad7e0c")]),
        5: .init(questionHash: "c55070f89d61563b85658afa7d8c12b6bedd4d78fbf485d4a771c2968ccaad55", refs: [.init(page: 169, locator: "血脱则气无所依而随之散脱", paragraphHash: "ed17637fd4b065ae453c44bca167fb31b18b185922ba620d202579a642c259d3")]),
        6: .init(questionHash: "f7a4b580083b58b2cf6f49c326393f2cb40dfda1bd53f7f6ae82b1931b280b2d", refs: [.init(page: 93, locator: "夺血者无汗", paragraphHash: "3bc2863879ef174baaaee942558a9ac2c3eea7b23ac8bf7a66404f6f6670f44d")]),
        7: .init(questionHash: "322287a9d081822519f3d5b6aa7609d20ab9d21a2cd515ed5331481a255b5e2a", refs: [.init(page: 98, locator: "鼻翼旁", paragraphHash: "1ea7349c287d92dda94f0d49e76810ebfd16d9e6c79e7f348b32e4a2a3a71eff")]),
        8: .init(questionHash: "7b43af8b047922d22b7f95baeb7f9ea15c1fa44c626b8410deadc20133669f98", refs: [.init(page: 171, locator: "热极生风，又称热甚动风", paragraphHash: "256c0fa3a5dedef057404d13a54eb85d421e1d207de3ff9bf333ec352d0ec45e"), .init(page: 139, locator: "角弓反张", paragraphHash: "968926b9b5f675e357cf5372b9e64d45d5d9a7c8ddce7a7b67bc02b52a86d508")]),
        9: .init(questionHash: "7083065d7ea791146220a7f4ffc72b7d48fc03a13f59ed62254f09f34ab145f8", refs: [.init(page: 161, locator: "真实假虚，又称为“大实有羸状”", paragraphHash: "dc5ee1c10a2838acf36f166e571ad2294796dc7452e177b417cfbaecab1f6325")]),
        10: .init(questionHash: "26b3902d1e515b4c2a6ea0019a1e6fff46700ad5c133b58b3537190f345c199f", refs: [.init(page: 184, locator: "寒因寒用即以寒治寒", paragraphHash: "7cf1b812a5f0591f3b65ddfd83dd2f1a60a08c04b70c9e2fa1f3390ac5080861"), .init(page: 188, locator: "热因热用", paragraphHash: "6d5484fbbcc8a459b3bc5dad9bc4df63644d40e5a5ff9a280a501fd1f96b115e")]),
        11: .init(questionHash: "3729feb7ca8734c092f7a376758cec70764e5a2099c633ea0be5416dd6583064", refs: [.init(page: 18, locator: "对立双方属性", paragraphHash: "47100e80b621bd7b2ed3a113501ef9a905ce45f5ab5ef43fb4dface42c8d19a3")]),
        12: .init(questionHash: "5dd1ec2c65a91561908f05f7652f0622d27c177a7566028eeb4bca3f84079564", refs: [.init(page: 21, locator: "阳根于阴", paragraphHash: "0f88cbf03f991d571b274ab3a962bd0860ba31e441ece2d12c30243aa3b5c895")]),
        13: .init(questionHash: "45d4a8aec4612dc09eaa1eaee31a10ce418b4513c006fd6ecb1bb0fc9556249d", refs: [.init(page: 21, locator: "阴阳消长，指阴阳双方不是静止不变的", paragraphHash: "4ff23b25e1a4eb180611d729d4413486b3a7c01a50fcbd25d5194c7fda1f7241"), .init(page: 22, locator: "阴阳消长的意义，在于维持", paragraphHash: "aa21a4d0b0c4a7248504fea70044dce0fee2f7a0215331bead167e2859eab81f")]),
        14: .init(questionHash: "7c43203f0665243b2c68a62a910196f6370b4d3cf863728370da814566920c9e", refs: [.init(page: 29, locator: "所胜一行的过度制约或克制", paragraphHash: "274b45bd3313810a2d80a0c1bb2c05fb368f4539d992e10b460e20f906bc2de9")]),
        15: .init(questionHash: "28bcfe879ef937123744ce7f8e94ebc6d4c8b25f779e46391af367f3628f4dc2", refs: [.init(page: 29, locator: "所不胜一行的反向制约和克制", paragraphHash: "30b71b0568b8b9d8350501a4dbe215778c6390e93ddeb650120acaecc0e6bd7b")]),
        16: .init(questionHash: "dd12961e70d77c67bf0d9a0572c82f5ee95afa6e8b398df459e87914918d53b4", refs: [.init(page: 42, locator: "是指藏于体内的脏腑及其表现于外", paragraphHash: "2acf967284ff52b1a30efc6798a987ef742b4c6247db6c5c86aa130531007fee")]),
        17: .init(questionHash: "66c724e5fbff242615ce5b382961443457f5a63a767c30fa4515e068e0756a0f", refs: [.init(page: 52, locator: "运化谷食和运化水饮", paragraphHash: "20869e73d475b6a788448b53ebbab783cca514193e456bebf688bfb53e701209")]),
        18: .init(questionHash: "b1726980f535e39104031036ba1e72f83563128a8706fea8dcbac7c592e6a58b", refs: [.init(page: 55, locator: "肝主疏泄的中心环节是调畅气机", paragraphHash: "ac80fec8a03349c3d291a74551dd38b567660014a7b7ed0af1bff9b2bdad39ee")]),
        19: .init(questionHash: "03d6aa5709e4feb3c15fe7537b33015b7938532eb4e3a51d3f679860ae9a7b62", refs: [.init(page: 58, locator: "封藏精气", paragraphHash: "a127ef538409683e0d24e10e37c340cb6cf31de61e7fd8c080f4b30507df75fd")]),
        20: .init(questionHash: "c117602a652dd47dd64e8090e3988ba62b7616c7bf1905865a3124bf5d036ae1", refs: [.init(page: 80, locator: "气的运动称为气机", paragraphHash: "0698949e57a3d0855205f43e20bcaf99f09f1c03445e56fe5671e3b815deffe1")]),
        21: .init(questionHash: "9e82d8a637c6e1e85e8b916a54cfb3729fbd8d3c89110e410d39f2ceac1c3aab", refs: [.init(page: 81, locator: "气的运动所产生", paragraphHash: "58b90739fcf576e488528400891b43e7f1ef1c21eda830a21583e77188725501")]),
        22: .init(questionHash: "86a6c147db3ff483c4b6c9a2f3c1ebf780f640b6aae99bfba1a32fe799e08964", refs: [.init(page: 87, locator: "一切正常水液", paragraphHash: "4ed554ed0a2b8e7c3b18650e418fa89116ebf93b501f4e01657558eead167463")]),
        23: .init(questionHash: "6f246b75ffb5e21c8b626d6930984c598ace77ea6eb5eac56b369caa5b9c7e7a", refs: [.init(page: 135, locator: "六种外感病邪", paragraphHash: "66cd1af4c30c8f4328ab3b3842c79c6e83fef0504c2a401866f251b512e7f270")]),
        24: .init(questionHash: "6354e5bf15a0c8f8c89366696889323338d4d5e5ab6b42528f99783584cfe8f5", refs: [.init(page: 153, locator: "病机，即疾病发生、发展、变化的机理", paragraphHash: "659521ffc22f7d276acbf4c260287a472dc152291bc8a3c6958f4eec05d80940")]),
        25: .init(questionHash: "3e9c6cb09d78edb6a7a68ad194d6b8ede210ce121e8d5c36573fd2b7c2610a47", refs: [.init(page: 183, locator: "治病必求于本", paragraphHash: "e8ad4eb09a61b3f3afdc925e238e8f593f840cf85e228f51c02ecc1666dfbda2")]),
    ]
}

func checkApprovedTCMEvidence(questions: [Question]) throws {
    let edition = try LocalIllustratedTextbook.load()
    guard questions.count == 25, Set(questions.map(\.localID)) == Set((1...25).map(Int64.init)) else {
        throw OriginalTextError.invalid("Approved TCM evidence fixture count or IDs mismatch")
    }
    var count = 0
    for question in questions {
        guard let links = ApprovedTCMEvidence.links(for: question), !links.isEmpty else {
            throw OriginalTextError.invalid("Approved TCM evidence identity or fingerprint mismatch: " + question.id)
        }
        try TextbookEvidenceSet(links: links).validate(document: edition.document)
        count += links.count
        var stale = question
        stale.answerText = (question.answerText ?? "") + " stale fixture"
        guard ApprovedTCMEvidence.links(for: stale) == nil else {
            throw OriginalTextError.invalid("Changed question key retained TCM evidence")
        }
        stale = question
        stale.catalogEditionID = nil
        guard ApprovedTCMEvidence.links(for: stale) == nil else {
            throw OriginalTextError.invalid("Missing exact edition retained TCM evidence")
        }
    }
    guard count == 30 else { throw OriginalTextError.invalid("Approved TCM paragraph coverage mismatch") }
    print("Approved TCM evidence: 25 exact question fingerprints / 30 native page-and-paragraph anchors verified")
}

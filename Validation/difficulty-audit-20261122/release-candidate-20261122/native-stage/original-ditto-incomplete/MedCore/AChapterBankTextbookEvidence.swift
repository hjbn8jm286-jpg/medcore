import Foundation
import MedCoreCore

// Only reviewed A-origin chapter-bank rows and exact pre-existing equivalents.
// Never use a source caption as identity; the saved-paper namespace remains separate.
enum AChapterBankTextbookEvidence {
    static let namespace = "E1CB0039-0000-4000-8000-000000000001"
    static func links(for question: Question) -> [VerifiedTextbookLink]? {
        guard question.packageNamespace == namespace,
              question.catalogEditionID == LocalIllustratedTextbook.edition,
              question.textbook == "中医基础理论",
              let entry = audited[question.localID], question.chapter == entry.chapter,
              entry.hash == VerifiedTextbookLinks.fingerprint(question) else { return nil }
        return entry.locators.map { ref in
            VerifiedTextbookLink(questionID: question.id, questionHash: entry.hash,
                edition: LocalIllustratedTextbook.edition, page: ref.0, heading: ref.1,
                anchor: ref.1, paragraphHash: ref.2,
                supportNote: question.localID == 278 ? "电子正文定位；未据印刷版核对页码。教材仅支持理论应用与辨析，并非原卷标准答案或诊疗结论。第184页仅补充虚证的教材治则。" : "电子正文定位；未据印刷版核对页码。")
        }
    }
    private static let audited: [Int64: (hash: String, chapter: String, locators: [(Int,String,String)])] = [
        33: ("4c5c13b6a8afbbe2042445195ab5bcbabc65129bc7603d3f30d730b6b7234b91", "第一章 中医学的哲学基础", [(28, "五行制化，指", "1571f50d7ed243b5945b1a4397b669d364897a1aeb5c55afee0c538f2d224393")]),
        40: ("6151534df19e38a239d36e2f29a2dbab5edc647da381f528ed3c9675867f574d", "第一章 中医学的哲学基础", [(18, "阴阳的普遍性", "91c62ab310776f30ad0102975d4cd054719b10b7179d7801040fdedfe74debfe"), (19, "既可以标示相互对立的两种事物或现象", "83bf0f6ea307280a300f099fc266a424ca090bdd21f4b5be0e30e5352dfe17a6"), (19, "阴阳的关联性", "c985850676b66bd3082b067bc8b0bd1d665de69c7b436fad957b2adea34163d5"), (19, "阴阳的规定性", "3ce72d12cdedb38126e9c72ae1df073d8350900182e2b394c1b68306e923396f"), (19, "阴阳的相对性", "66e7d9c5184ec6e3a21ff3c5e6edde307965158b6584ac4f572289c4ed4c9c34"), (19, "其一，阴阳属性可以互相转化", "77db25f6d7537b8431c553e4ae285082349f9a55a4bca6321e2815fe60a0d8ce"), (19, "其二，阴阳之中复有阴阳", "b9de74199e5f84d2ef0083aa17756de5d78610893b12dfb02302d094580267ed"), (19, "其三，阴阳属性随比较对象而变", "3db49a440766bfd7190bef985ad0904a66cb1f81e6e8e0a10bf4d9f6bffdbea7")]),
        269: ("8dbe4c7df62c15d3c3919765ae2fbbc6ce55483e1c67493e40307edbf73cf32c", "第五章 经络", [(64, "手阳明大肠经与手太阴肺经", "a110e1234ee0c10e2ca7cd053b78987d007fc325879af9b2f0aade8498b4e15f"), (98, "足少阳胆经和足厥阴肝经", "7d8ea8362524ed29e2c16aeca8ddfa53bdbcb8703b03a82233c656c5613e0ebd")]),
        270: ("a2cc65665a64e9e7249e423a72301073ed13259921e12483c62d94580f35dcdb", "第七章 病因", [(144, "劳神过度，又称", "954ffea4aeea7e3e6e2ddde5652e6b5b97a0933879cb5bee4f4fecf6f8d2e556")]),
        271: ("a9a4aed96b9d32564a730420b180236eec3cf800f9ad350c38a946bbe0345ce7", "第九章 养生与防治原则", [(185, "缓则治本，急则治标，标本兼治", "b98afcf9e3687ebfd6054cab99cfcb5ca2d3c34b21e43f228d3173f04d2750eb")]),
        272: ("a9ff587a446fa59a98b04892e9fe75f46bde5ac1b2a77c35f1dcb909930a8938", "绪论", [(10, "辨证是在中医理论指导下", "94c8e37812c9f141f1b0994cb7519e52f2c9551a71ee05a2a538719407b09eb0")]),
        273: ("9c7961b7e2de7e232a57c6828767d00918fb4c9b18c8ef43d384fb74f2199abe", "第三章 藏象", [(46, "心主神明，指", "93a9d60e57d6aa44c6196950a0bc44af0a058c989168c391dffe8a669ebd63fe")]),
        274: ("c64248e5f476f072c634552f11aa10870ade5396a53a8dc2b6264690cf3c781f", "第八章 病机", [(164, "阴阳格拒，指", "e68a9e1fcf1ce51a7b4c86eaf66c3f16c4dcad1c0cf8e00676dee5d5cb8c0e20")]),
        275: ("a50e6b1f04befb2b6b36e3be7cd52945b2abfb83df0dc273e832b205be3764de", "第九章 养生与防治原则", [(184, "塞因塞用即以补开塞", "ed2c6e0829a6f285e1b8db045bbd0160064e795bb3e1407db970077a0683ff2f")]),
        276: ("05bb9c020b16400d588a405f46e2306d9431ce731e3d52b5ab573a39ea9e17e8", "第三章 藏象", [(53, "脾在体合肉，主四肢", "3691d1dd063903c6e61a38ac415615755255358ed914415b74033431bad10228")]),
        277: ("334c94907c0d61911205d4d9401ae37562d240f00f90e314593afb685dee7ade", "第五章 经络", [(98, "相表里的阴经与阳经", "7d8ea8362524ed29e2c16aeca8ddfa53bdbcb8703b03a82233c656c5613e0ebd"), (98, "同名的手足阳经", "1ea7349c287d92dda94f0d49e76810ebfd16d9e6c79e7f348b32e4a2a3a71eff"), (98, "足、手阴经在胸中", "7e457cc62e9b7232495ff87b477e5c73b14728e2f93c7cefd177cb5e2b1d765a")]),
        278: ("3a3159ccd260c257459bb69287762f5298cb85fca0b849b2e850f440fa796ae5", "第三章 藏象", [(47, "心血不足", "5f8f1db9f7a7ab8a39ec179ad919cf47c1c7b75bedc14f920902930cdc0c3499"), (69, "心肝血虚", "362861dde9e82206906b16cb8a3256f9eddf9e908ad6a790ab498d0a584fe484"), (184, "虚则补之指用补益方药或具有补益功效的措施治疗虚性病证", "66266891013a1bae045cebd04778a65d0aad5be0389a88712b23d3ef357abcdb")]),
    ]
}

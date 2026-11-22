import Foundation
import MedCoreCore

// Fingerprints and locators only; reviewed against the pinned local original.
enum AExamTextbookEvidence {
    static let namespace = "BA2721F4-26C7-5AD9-AE12-299AF686369F"
    static func links(for question: Question) -> [VerifiedTextbookLink]? {
        guard question.packageNamespace == namespace, question.catalogEditionID == LocalIllustratedTextbook.edition,
              let entry = audited[question.localID], entry.0 == VerifiedTextbookLinks.fingerprint(question) else { return nil }
        return entry.1.map { ref in
            VerifiedTextbookLink(questionID: question.id, questionHash: entry.0, edition: LocalIllustratedTextbook.edition,
                page: ref.0, heading: ref.1, anchor: ref.1, paragraphHash: ref.2,
                supportNote: question.localID == 55 ? "电子正文定位；未据印刷版核对页码。教材仅支持理论应用与辨析，并非原卷标准答案或诊疗结论。" : "电子正文定位；未据印刷版核对页码。")
        }
    }
    private static let audited: [Int64: (String, [(Int,String,String)])] = [
        43: ("ec33c620e15e0ed9bbe57edf8e93ec3f30450b14cc90cd671a273fe901c2ef8a", [(64, "手阳明大肠经与手太阴肺经", "a110e1234ee0c10e2ca7cd053b78987d007fc325879af9b2f0aade8498b4e15f"), (98, "足少阳胆经和足厥阴肝经", "7d8ea8362524ed29e2c16aeca8ddfa53bdbcb8703b03a82233c656c5613e0ebd")]),
        44: ("4f2d4603f6d4b245b9b03615fa68a1d56d91a249a680db41ccc016d8f08ceb45", [(144, "劳神过度，又称", "954ffea4aeea7e3e6e2ddde5652e6b5b97a0933879cb5bee4f4fecf6f8d2e556")]),
        45: ("6f05108d86f5c029321defc4d7c3a904343f448b9c443f53fd4abc8f02e0d7d0", [(185, "缓则治本，急则治标，标本兼治", "b98afcf9e3687ebfd6054cab99cfcb5ca2d3c34b21e43f228d3173f04d2750eb")]),
        46: ("7906abb5ea5190f1255b41b7f272e4c94893dff9405b058565084c3acdd5721a", [(10, "辨证是在中医理论指导下", "94c8e37812c9f141f1b0994cb7519e52f2c9551a71ee05a2a538719407b09eb0")]),
        47: ("7bed9dd1fbb677f083e6338fba3a090e900c99077eab66c2913422fdcbf528d6", [(28, "五行制化，指", "1571f50d7ed243b5945b1a4397b669d364897a1aeb5c55afee0c538f2d224393")]),
        48: ("890a224c1ff82cdf2d0cedf04c7bb46e8d1a7501b64405e910f215511542beba", [(46, "心主神明，指", "93a9d60e57d6aa44c6196950a0bc44af0a058c989168c391dffe8a669ebd63fe")]),
        49: ("47c1339c774cec714273e62b8994a5ea43ebc5d9daa4f3f782a998b00099a8de", [(164, "阴阳格拒，指", "e68a9e1fcf1ce51a7b4c86eaf66c3f16c4dcad1c0cf8e00676dee5d5cb8c0e20")]),
        50: ("573d4376310f6f3a8cf1f5e117fd46e2d46d77420bb3b1d417c9d212bb07586c", [(184, "塞因塞用即以补开塞", "ed2c6e0829a6f285e1b8db045bbd0160064e795bb3e1407db970077a0683ff2f")]),
        51: ("235f806000dfae99eda42d2c71878302a77444714ba28ba14d26e3e20beaa088", [(18, "阴阳的普遍性", "91c62ab310776f30ad0102975d4cd054719b10b7179d7801040fdedfe74debfe"), (19, "阴阳的关联性", "c985850676b66bd3082b067bc8b0bd1d665de69c7b436fad957b2adea34163d5"), (19, "阴阳的规定性", "3ce72d12cdedb38126e9c72ae1df073d8350900182e2b394c1b68306e923396f"), (19, "阴阳的相对性", "66e7d9c5184ec6e3a21ff3c5e6edde307965158b6584ac4f572289c4ed4c9c34")]),
        52: ("562c21f6b1ef5a02acb631623340498227aa152b3f452a5bb26df433fe01fce0", [(53, "脾在体合肉，主四肢", "3691d1dd063903c6e61a38ac415615755255358ed914415b74033431bad10228")]),
        53: ("c5a8fd350da6e81874e24be8f5c0f1b069aa8037e7ba68ec0cd521b7e33516e2", [(98, "相表里的阴经与阳经", "7d8ea8362524ed29e2c16aeca8ddfa53bdbcb8703b03a82233c656c5613e0ebd"), (98, "同名的手足阳经", "1ea7349c287d92dda94f0d49e76810ebfd16d9e6c79e7f348b32e4a2a3a71eff"), (98, "足、手阴经在胸中", "7e457cc62e9b7232495ff87b477e5c73b14728e2f93c7cefd177cb5e2b1d765a")]),
        55: ("2567998c8b3eeed7080f67e2e19baddc1298e941980861364a1176be6500c084", [(47, "心血不足", "5f8f1db9f7a7ab8a39ec179ad919cf47c1c7b75bedc14f920902930cdc0c3499"), (69, "心肝血虚", "362861dde9e82206906b16cb8a3256f9eddf9e908ad6a790ab498d0a584fe484")]),
    ]
}

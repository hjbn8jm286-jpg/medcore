import Foundation

// Locator metadata only. Textbook prose remains in the owner's separate local reader.
// Seven printed page labels verified; three exact paragraph locators carry inferred-page provenance.
enum PublicPracticeEvidence {
    static func fingerprint(_ item: PublicPracticeItem) -> String {
        VerifiedTextbookLinks.hash([item.id, String(item.revision), item.title, item.prompt,
            item.options.joined(separator: "\u{1f}"), String(item.answer), item.explanation].joined(separator: "\u{1e}"))
    }
    static func link(for item: PublicPracticeItem) -> VerifiedTextbookLink? {
        let matches = audited.filter { $0.questionID == item.id && $0.questionHash == fingerprint(item) }
        return matches.count == 1 ? matches[0] : nil
    }
    static func inferredPageStatus(for item: PublicPracticeItem) -> String? {
        guard let expected = inferredHashes[item.id], expected == fingerprint(item) else { return nil }
        return "原文段落已核对 · 页码据对页推定；将定位已核对段落，不表示照片中的印刷页码已核验。"
    }
    private static let inferredHashes = [
        "public/anatomy-urinary-set01/q03": "39d22d46c4a5f4ccd510a141409007ec385977a217132df0f0d26c7c63da6d26",
        "public/anatomy-urinary-set01/q05": "7494d51f986be23a2f5cfb1d786c322cc11b6fdf95dfdc3663e5feb562d72aad",
        "public/anatomy-urinary-set01/q09": "3b28ae11439dfb4ea94896e5f950e0510ef082a3e867698df9c91c185039654a",
    ]
    static let audited: [VerifiedTextbookLink] = [
        .init(questionID:"public/anatomy-urinary-set01/q03", questionHash:"39d22d46c4a5f4ccd510a141409007ec385977a217132df0f0d26c7c63da6d26", edition:"9787524700302", page:100, heading:"三、肾的位置", anchor:"故比左肾约低半个椎体的高度", paragraphHash:"233aab4eaba435aaace4b111e64d170177b4d91815aa5ed0f6c98ede4f553a74", pageNumberInferred:true),
        .init(questionID:"public/anatomy-urinary-set01/q05", questionHash:"7494d51f986be23a2f5cfb1d786c322cc11b6fdf95dfdc3663e5feb562d72aad", edition:"9787524700302", page:102, heading:"二、输尿管的分部和狭窄", anchor:"中狭窄位于小骨盆入口处", paragraphHash:"e6d1ff17d1151ef04fe100d048bb013299ef9f1f7ba1065dc1eaeba9b2b9f6f8", pageNumberInferred:true),
        .init(questionID:"public/anatomy-urinary-set01/q09", questionHash:"3b28ae11439dfb4ea94896e5f950e0510ef082a3e867698df9c91c185039654a", edition:"9787524700302", page:102, heading:"二、膀胱的位置", anchor:"膀胱前下壁直接与腹前壁相接触", paragraphHash:"42caba8d703fc3cf401cc61f36fa961071dcff7411e3d6dadff9bc5a7139beef", pageNumberInferred:true),
        .init(questionID:"public/anatomy-urinary-set01/q01", questionHash:"ad904522debcd69e6176d57970bef1abbe46bd35b826bd7167d850939fa4ee3f", edition:"9787524700302", page:99, heading:"二、肾的结构", anchor:"伸入肾锥体之间的皮质", paragraphHash:"982a21f9a97a0be1d2a6e33d2848bfbf405eafca548b3b9cc737581ffb77b015"),
        .init(questionID:"public/anatomy-urinary-set01/q02", questionHash:"97796bb1734050de606369574994967cb8e14e087e1bd452df72b8865297b784", edition:"9787524700302", page:99, heading:"一、肾的形态", anchor:"内侧缘中部的凹陷", paragraphHash:"42f2c9b0cbee7dae7278f1e4fff18a7609e7fdba9d45d592906c3f4ec54ebe5c"),
        .init(questionID:"public/anatomy-urinary-set01/q04", questionHash:"898e6b944dd88557faf3e6c8d1b1a78f1e689c95359791b5247ff3f78917acd2", edition:"9787524700302", page:101, heading:"肾筋膜", anchor:"在肾的下方两层互相分离", paragraphHash:"27dee3a91e6c0e869fa8c0ff42b2c9854218607d253d6cd832d99902e36885b4"),
        .init(questionID:"public/anatomy-urinary-set01/q06", questionHash:"aa534aa414bd53376370242d789452e5f178475749528665fb3500982f7f338d", edition:"9787524700302", page:101, heading:"一、输尿管的位置", anchor:"从子宫动脉的后下方经过", paragraphHash:"863cf152d37f1243f52890b88b1860860ba44858f5f66c2911484263e452d3ee"),
        .init(questionID:"public/anatomy-urinary-set01/q07", questionHash:"7af9311b26c23066c0115d990b9b722d52b101287498529a03ce4c5e8a4dadd6", edition:"9787524700302", page:101, heading:"一、输尿管的位置", anchor:"阻止尿液逆流入输尿管", paragraphHash:"ab306022e1063401f340d699c40324c5a08f0929ae205acdc8e854d06766d068"),
        .init(questionID:"public/anatomy-urinary-set01/q08", questionHash:"d14639b8e7c03d2f16eb87adc2cebd544d797bc085032eba9da1057c2efbd74f", edition:"9787524700302", page:103, heading:"三、膀胱壁的构造", anchor:"无论膀胱充盈或空虚", paragraphHash:"c0bfc8befd0f4b568df751cc14d4a41e7e8db650e43ea589a05e2c049827af2c"),
        .init(questionID:"public/anatomy-urinary-set01/q10", questionHash:"cccab24ca8c90e34f796fe78b3df6e4ee25f398ca871278bcf702402f0482992", edition:"9787524700302", page:103, heading:"第五节　尿道", anchor:"较男性尿道短、宽、直", paragraphHash:"5e09955693ad77a70bd8fe73111c806af47ab8d80f6c0187d920db52dc6c4f25"),
    ]
}

func checkPublicPracticeEvidence(bookData: Data? = nil) throws {
    let rows = try PublicPracticeCatalog.approved().items
    func require(_ value: Bool) throws {
        if !value { throw OriginalTextError.invalid("Public evidence regression") }
    }
    try require(rows.compactMap { PublicPracticeEvidence.link(for: $0) }.count == 10)
    try require(rows.compactMap { PublicPracticeEvidence.inferredPageStatus(for: $0) }.count == 3)
    for item in rows {
        let link = PublicPracticeEvidence.link(for: item)
        try require(link != nil)
        try require((link?.pageNumberInferred == true) == [3,5,9].contains(item.ordinal))
        let expectedPages = [99,99,100,101,102,101,101,103,102,103]
        try require(link?.page == expectedPages[item.ordinal - 1])
        let changed = PublicPracticeItem(id: item.id, revision: item.revision + 1, ordinal: item.ordinal, title: item.title,
            prompt: item.prompt, options: item.options, answer: item.answer, explanation: item.explanation)
        try require(PublicPracticeEvidence.link(for: changed) == nil)
        try require(PublicPracticeEvidence.inferredPageStatus(for: changed) == nil)
    }
    if let bookData {
        try require(VerifiedTextbookLinks.hash(String(decoding: bookData, as: UTF8.self)) == LocalTextbookOriginal.cleanReadingSHA)
        let document = try LocalTextbookOriginal.parse(bookData)
        for link in PublicPracticeEvidence.audited { _ = try VerifiedTextbookLinks.paragraph(link, document: document) }
        print("Public evidence: ten actual local paragraphs verified; no Store or writes")
    }
    print("Public evidence: ten paragraph links, three explicitly inferred pages, expected target pages and stale revision rejection passed")
}


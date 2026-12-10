import Foundation

/// A device-only presentation preference. It lives outside Exams so backup and
/// cloud paths neither persist it nor see it. Nothing in this type writes files.
enum LocalSavedPaperVisibility {
    static let markerName = ".medcore-hidden-paper-ids.json"
    static let maxBytes = 16_384
    static func hiddenIDs(root: URL) -> Set<UUID> {
        let url = root.appendingPathComponent(markerName, isDirectory: false)
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink == false,
              let size = info.fileSize, (2...maxBytes).contains(size),
              let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: maxBytes + 1), data.count <= maxBytes,
              let ids = try? JSONDecoder().decode([UUID].self, from: data),
              Set(ids).count == ids.count else { return [] }
        return Set(ids)
    }
    static func visible(_ papers: [FixedExam], excluding hidden: Set<UUID>) -> [FixedExam] {
        papers.filter { !hidden.contains($0.id) }
    }
}

@MainActor func checkLocalSavedPaperVisibility() throws {
    func check(_ ok: Bool, _ step: String) throws {
        guard ok else { throw NSError(domain: "Local paper visibility: " + step, code: 1) }
    }
    let fm=FileManager.default, root=fm.temporaryDirectory.appendingPathComponent("MedCore-Shelf-QA-" + UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let shelf = ExamShelf(root: root)
    let papers = (0..<5).map { i in
        var rules = ExamRules(); rules.name = "Synthetic course \(i)"
        return FixedExam(rules: rules, items: [])
    }
    for paper in papers { try shelf.save(paper) }
    var attempt = ExamAttempt(paper: papers[0]); attempt.cursor = 3
    try shelf.save(&attempt)
    var recordedAttempt = ExamAttempt(paper: papers[1]); recordedAttempt.submitted = true; recordedAttempt.recorded = true
    try shelf.save(&recordedAttempt)
    var template=ExamRules(); template.name="Synthetic template"; try shelf.saveTemplate(template)
    _ = try shelf.all(.papers, as: FixedExam.self)
    let exams = root.appendingPathComponent("Exams")
    let paths = try ["papers","templates","attempts"].flatMap { name in
        try fm.contentsOfDirectory(at: exams.appendingPathComponent(name), includingPropertiesForKeys: nil)
    }
    let before = try paths.map { try Data(contentsOf: $0) }
    try check(LocalSavedPaperVisibility.hiddenIDs(root: root).isEmpty,"missing preference")
    let marker=root.appendingPathComponent(LocalSavedPaperVisibility.markerName)
    let hidden=papers.prefix(4).map(\.id)
    try JSONEncoder().encode(hidden).write(to:marker,options:.atomic)
    let set=LocalSavedPaperVisibility.hiddenIDs(root:root)
    let all=try shelf.all(.papers, as: FixedExam.self)
    let past=try shelf.all(.attempts, as: ExamAttempt.self)
    let templates=try shelf.all(.templates, as: ExamRules.self)
    try check(LocalSavedPaperVisibility.visible(all,excluding:set).map(\.id)==[papers[4].id],"only four quick buttons hidden")
    try check(all.count==5 && past.count==2 && templates.map(\.id)==[template.id],"full shelf, template and attempts")
    try check(past.contains {$0.id==attempt.id && !$0.submitted && $0.cursor==3} && past.contains {$0.id==recordedAttempt.id && $0.submitted && $0.recorded} && past.allSatisfy {a in all.contains{$0.id==a.paperID}},"attempt resume, history and loss lookup")
    try check(try paths.map { try Data(contentsOf: $0) } == before,"paper and attempt bytes unchanged")
    try check(try Set(fm.contentsOfDirectory(atPath:exams.path))==Set(["papers","templates","attempts"]),"archive directory unchanged")
    try Data("[\"invalid\"]".utf8).write(to:marker,options:.atomic)
    try check(LocalSavedPaperVisibility.hiddenIDs(root:root).isEmpty,"malformed UUID")
    try JSONEncoder().encode([hidden[0],hidden[0]]).write(to:marker,options:.atomic)
    try check(LocalSavedPaperVisibility.hiddenIDs(root:root).isEmpty,"duplicate UUID")
    try Data(repeating:32,count:LocalSavedPaperVisibility.maxBytes+1).write(to:marker,options:.atomic)
    try check(LocalSavedPaperVisibility.hiddenIDs(root:root).isEmpty,"oversized marker")
    try fm.removeItem(at:marker)
    let other=root.appendingPathComponent("other.json")
    try JSONEncoder().encode(hidden).write(to:other)
    try fm.createSymbolicLink(at:marker,withDestinationURL:other)
    try check(LocalSavedPaperVisibility.hiddenIDs(root:root).isEmpty,"symbolic link")
    try fm.removeItem(at:marker)
    try check(LocalSavedPaperVisibility.visible(all,excluding:LocalSavedPaperVisibility.hiddenIDs(root:root)).count==5,"marker removal restores all buttons")
    print("Local shelf visibility: four quick buttons hidden; paper bytes, templates, history, resume and archive directories unchanged; invalid marker and restoration passed")
}

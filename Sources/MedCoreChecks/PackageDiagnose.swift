import Foundation
import MedCoreCore

func packageDiagnose() async throws {
    let bundle = URL(fileURLWithPath: "Sources/MedCoreCore/BundledContent", isDirectory: true)
    let profile = URL(fileURLWithPath: NSString(string: "~/Library/Containers/app.medcore.mac/Data/Library/Application Support/MedCore/Profiles/eaab7f91ee9290cf64460fe331c88f24a1de43a9e9fdc2bb276ca3fbed837f14").expandingTildeInPath)
    let key = Data(base64Encoded: "9Rx/O37N1KvPJw06jpZDRIGGhgdP2+DL9pOnpSv43zE=")!

    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    for f in try FileManager.default.contentsOfDirectory(at: profile, includingPropertiesForKeys: nil) {
        if f.pathExtension == "sqlite" || f.pathExtension == "sqlite-wal" || f.pathExtension == "sqlite-shm" {
            try? FileManager.default.copyItem(at: f, to: tmp.appendingPathComponent(f.lastPathComponent))
        }
    }
    let store = try Store(directory: tmp)
    let resources = try await store.installedResources()
    print("已复制库，现有包数:", resources.count)

    for db in try FileManager.default.contentsOfDirectory(at: bundle, includingPropertiesForKeys: nil)
        where db.pathExtension == "sqlite" && db.lastPathComponent.hasPrefix("Merge-") {
        let base = db.deletingPathExtension().lastPathComponent
        let man = bundle.appendingPathComponent(base + ".manifest")
        let sig = bundle.appendingPathComponent(base + ".sig")
        guard let m = try? Data(contentsOf: man), let s = try? Data(contentsOf: sig) else { continue }
        do {
            let installed = try await store.installPackage(database: db, manifest: m, signature: s, trustedPublisherKey: key)
            print("OK   \(base) -> v\(installed.contentVersion) \(installed.questionCount) 题")
        } catch {
            print("FAIL \(base): \(error)")
        }
    }
}

import Foundation
import CSQLite

extension Store {
    /// 安装内置的「人体解剖学」分章练习包。
    ///
    /// 每个章节一个包（Chapter-<章名>.sqlite/manifest/sig），逐章安装；
    /// 已装同版本或更高版本时跳过，不触发 downgrade。
    public func installBundledAnatomyPractice() throws {
        let resources = Bundle.main.url(forResource: "MedCore_MedCoreCore", withExtension: "bundle")
            .flatMap(Bundle.init(url:)) ?? Bundle.module
        guard let databases = resources.urls(forResourcesWithExtension: "sqlite", subdirectory: nil) else { return }
        let chapters = databases
            .filter { $0.lastPathComponent.hasPrefix("Merge-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !chapters.isEmpty else { return }
        // 内置分章包由同一把发布密钥签名。
        let publicKey = Data(base64Encoded: "9Rx/O37N1KvPJw06jpZDRIGGhgdP2+DL9pOnpSv43zE=")!
        // 先清掉旧版误建的「标本与应用练习」单包（3CA2E291…），否则它的题目会让合并包查重失败。
        let obsolete = UUID(uuidString: "3CA2E291-3F60-47B7-9BBF-CA5A47830C66")!
        var installed = (try? installedResources()) ?? []
        if installed.contains(where: { $0.id == obsolete }) {
            try? removePackage(obsolete)
            installed = (try? installedResources()) ?? []
        }
        for database in chapters {
            let base = database.deletingPathExtension().lastPathComponent
            guard let manifestURL = resources.url(forResource: base, withExtension: "manifest"),
                  let signatureURL = resources.url(forResource: base, withExtension: "sig"),
                  let manifest = try? Data(contentsOf: manifestURL),
                  let signature = try? Data(contentsOf: signatureURL) else { continue }
            guard let info = try? JSONDecoder().decode(PackageManifest.self, from: manifest) else { continue }
            if installed.contains(where: { $0.id == info.packageID && $0.fileAvailable && $0.version >= info.contentVersion }) {
                continue
            }
            do { _ = try installPackage(database: database, manifest: manifest, signature: signature, trustedPublisherKey: publicKey) }
            catch {
                let line = "[\(Date())] \(base): \(error)\n"
                if let data = line.data(using: .utf8) {
                    let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("bundled-install.log")
                    if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(data); try? handle.close() }
                    else { try? data.write(to: url) }
                }
            }
        }
    }
}

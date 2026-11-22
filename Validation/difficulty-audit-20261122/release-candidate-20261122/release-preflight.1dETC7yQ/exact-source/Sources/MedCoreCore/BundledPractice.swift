import Foundation
import CSQLite

extension Store {
    /// Install this edition supplement once per library. A later manual removal is respected.
    public func installBundledAnatomyPractice() throws {
        let marker = "bundled-anatomy-applied-v1"
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM migration_log WHERE name=?", -1, &query, nil) == SQLITE_OK else {
            throw PackageError.invalidDatabase
        }
        _ = marker.withCString { sqlite3_bind_text(query, 1, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        let status = sqlite3_step(query)
        sqlite3_finalize(query)
        if status == SQLITE_ROW { return }
        guard status == SQLITE_DONE else { throw PackageError.invalidDatabase }

        let resources = Bundle.main.url(forResource: "MedCore_MedCoreCore", withExtension: "bundle")
            .flatMap(Bundle.init(url:)) ?? Bundle.module
        func asset(_ suffix: String) throws -> URL {
            guard let url = resources.url(forResource: "AnatomyApplied", withExtension: suffix) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return url
        }
        let bytes = try Data(contentsOf: asset("manifest"))
        let signature = try Data(contentsOf: asset("sig"))
        let database = try asset("sqlite")
        // This key is pinned to the immutable bundled release only.
        let publicKey = Data(base64Encoded: "ldMsP/gpbWS9EVM2mIVFairiwFhbLrKFhlIX9NWfZCQ=")!
        do {
            _ = try installPackage(database: database, manifest: bytes, signature: signature, trustedPublisherKey: publicKey)
        } catch PackageError.downgrade {
            // The package may already be present after a restore or an interrupted first launch.
            let manifest = try JSONDecoder().decode(PackageManifest.self, from: bytes)
            guard try installedResources().contains(where: {
                $0.id == manifest.packageID && $0.version >= manifest.contentVersion && $0.fileAvailable
            }) else { throw PackageError.invalidDatabase }
        }
        try DatabaseMigrations.execute(db, "INSERT OR IGNORE INTO migration_log(name) VALUES('\(marker)')")
    }
}

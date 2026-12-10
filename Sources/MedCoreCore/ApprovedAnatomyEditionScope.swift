import Foundation

/// The owner confirmed these eight audited public packages use Shao Shuijin's sixth edition.
/// This is display/filter scope for old unlabelled rows; never rewrite the signed payload or a declared edition.
enum ApprovedAnatomyEditionScope {
    static let isbn = "9787524700302"
    private static let packages: Set<String> = [
        "E1CB0001-0000-4000-8000-000000000001",
        "E1CB0002-0000-4000-8000-000000000011",
        "E1CB0002-0000-4000-8000-000000000012",
        "E1CB0002-0000-4000-8000-000000000014",
        "E1CB0010-0000-4000-8000-000000000011",
        "E1CB0010-0000-4000-8000-000000000012",
        "E1CB0021-0000-4000-8000-000000000001",
        "F1CB0001-0000-4000-8000-000000000701",
    ]
    static func resolve(_ declared: String?, namespace: String?, developmentOnly: Bool) -> String? {
        if let declared { return declared }
        guard !developmentOnly, let namespace, packages.contains(namespace) else { return nil }
        return isbn
    }
}

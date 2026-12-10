import Foundation

/// Process/bundle isolation for official vs isolated QA builds.
/// QA never shares the everyday keychain service or (if unsandboxed) the everyday store folder.
public enum MedCoreRuntimeProfile {
    public static let defaultEndpoint = "https://api.getmedcore.com"
    public static let productionKeychainService = "app.medcore.keys"
    public static let qaKeychainService = "app.medcore.keys.qa"
    public static let productionStoreFolderName = "MedCore"
    public static let qaStoreFolderName = "MedCore-QA"
    public static let qaBundleIdentifier = "app.medcore.mac.qa"

    public static var isQA: Bool {
        if ProcessInfo.processInfo.environment["MEDCORE_QA_PROFILE"] == "1" { return true }
        if CommandLine.arguments.contains("--qa-profile") { return true }
        if Bundle.main.bundleIdentifier == qaBundleIdentifier { return true }
        if Bundle.main.object(forInfoDictionaryKey: "MedCoreQAProfile") as? Bool == true { return true }
        return false
    }

    public static var keychainService: String { isQA ? qaKeychainService : productionKeychainService }
    public static var applicationSupportName: String { isQA ? qaStoreFolderName : productionStoreFolderName }
}

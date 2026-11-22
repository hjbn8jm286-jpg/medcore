import Foundation

extension Foundation.Bundle {
    static nonisolated let module: Bundle = {
        let mainPath = Bundle.main.bundleURL.appendingPathComponent("MedCore_MedCoreCore.bundle").path
        let buildPath = "/Users/dangzihao/Documents/ChatGPT/MedCore/Validation/difficulty-audit-20261122/release-candidate-20261122/native-stage/.build-isolated/arm64-apple-macosx/debug/MedCore_MedCoreCore.bundle"

        let preferredBundle = Bundle(path: mainPath)

        guard let bundle = preferredBundle ?? Bundle(path: buildPath) else {
            // Users can write a function called fatalError themselves, we should be resilient against that.
            Swift.fatalError("could not load resource bundle: from \(mainPath) or \(buildPath)")
        }

        return bundle
    }()
}
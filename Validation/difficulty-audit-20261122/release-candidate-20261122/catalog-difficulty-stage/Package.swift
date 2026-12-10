// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MedCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "MedCoreCore", targets: ["MedCoreCore"]),
        .executable(name: "MedCore", targets: ["MedCore"]),
        .executable(name: "MedCoreChecks", targets: ["MedCoreChecks"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "MedCoreCore", dependencies: ["CSQLite"], resources: [.process("BundledContent")]),
        .executableTarget(name: "MedCore", dependencies: ["MedCoreCore"]),
        .executableTarget(name: "MedCoreChecks", dependencies: ["MedCoreCore", "CSQLite"])
    ]
)

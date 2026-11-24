// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MedCore",
    products: [
        .library(name: "MedCoreCore", targets: ["MedCoreCore"]),
        .executable(name: "smoke", targets: ["smoke"])
    ],
    dependencies: [
        .package(path: "./swift-crypto")
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "MedCoreCore", dependencies: [
            "CSQLite",
            .product(name: "Crypto", package: "swift-crypto")
        ], resources: [.process("BundledContent")]),
        .executableTarget(name: "smoke", dependencies: ["MedCoreCore"])
    ]
)

// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VeltrixMobile",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "VeltrixMobileCore", targets: ["VeltrixMobileCore"]),
    ],
    targets: [
        .target(name: "VeltrixMobileCore", path: "Sources/VeltrixMobileCore"),
        // XCTest 需完整 Xcode；CLI `swift test` 在部分环境缺 XCTest，故不强制 test target
    ]
)

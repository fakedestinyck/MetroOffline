// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "MetroOffline",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "MetroCore", targets: ["MetroCore"]),
        .library(name: "MetroStore", targets: ["MetroStore"]),
        .library(name: "MetroUpdate", targets: ["MetroUpdate"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.11.1")
    ],
    targets: [
        .target(name: "MetroCore"),
        .target(name: "MetroStore", dependencies: ["MetroCore", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "MetroUpdate", dependencies: ["MetroCore", "MetroStore"]),
        .testTarget(name: "MetroTests", dependencies: ["MetroCore", "MetroStore", "MetroUpdate", .product(name: "GRDB", package: "GRDB.swift")])
    ],
    swiftLanguageModes: [.v6]
)

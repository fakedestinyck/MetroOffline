// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "MetroOffline",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "MetroCore", targets: ["MetroCore"]),
        .library(name: "MetroRouting", targets: ["MetroRouting"]),
        .library(name: "MetroMapUI", targets: ["MetroMapUI"]),
        .library(name: "MetroStore", targets: ["MetroStore"]),
        .library(name: "MetroUpdate", targets: ["MetroUpdate"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.11.1")
    ],
    targets: [
        .target(name: "MetroCore"),
        .target(name: "MetroRouting", dependencies: ["MetroCore"]),
        .target(name: "MetroMapUI", dependencies: ["MetroCore", "MetroRouting"]),
        .target(name: "MetroStore", dependencies: ["MetroCore", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "MetroUpdate", dependencies: ["MetroCore", "MetroStore"]),
        .testTarget(name: "MetroTests", dependencies: ["MetroCore", "MetroStore", "MetroUpdate", "MetroRouting", "MetroMapUI", .product(name: "GRDB", package: "GRDB.swift")])
    ],
    swiftLanguageModes: [.v6]
)

// swift-tools-version: 6.2
import PackageDescription

// Laterly's engine: no interface code. LaterlyCore parses and extracts pages, cleans links, imports
// and exports; LaterlyStore keeps the library in SQLite with FTS5 (GRDB); LaterlyFetch downloads
// pages and images politely; LaterlyServices ties them together (saving, the fetch queue, retries).
let package = Package(
    name: "LaterlyKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LaterlyCore", targets: ["LaterlyCore"]),
        .library(name: "LaterlyStore", targets: ["LaterlyStore"]),
        .library(name: "LaterlyFetch", targets: ["LaterlyFetch"]),
        .library(name: "LaterlyServices", targets: ["LaterlyServices"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.0"),
    ],
    targets: [
        .target(name: "LaterlyCore"),
        .target(name: "LaterlyStore", dependencies: ["LaterlyCore", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "LaterlyFetch", dependencies: ["LaterlyCore"]),
        .target(name: "LaterlyServices", dependencies: ["LaterlyCore", "LaterlyStore", "LaterlyFetch"]),
        .testTarget(name: "LaterlyCoreTests", dependencies: ["LaterlyCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "LaterlyStoreTests", dependencies: ["LaterlyCore", "LaterlyStore"]),
        .testTarget(name: "LaterlyServicesTests", dependencies: ["LaterlyCore", "LaterlyStore", "LaterlyFetch", "LaterlyServices"]),
    ],
    swiftLanguageModes: [.v6]
)

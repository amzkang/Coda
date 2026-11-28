// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Coda",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "CodaCore", targets: ["CodaCore"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "CodaCore",
            dependencies: [],
            path: "Sources/Coda",
            exclude: ["Resources"],
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ]
        ),
    ]
)

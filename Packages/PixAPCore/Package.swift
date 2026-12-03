// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PixAPCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "PixAPCore",
            targets: ["PixAPCore"]
        ),
    ],
    targets: [
        .target(
            name: "PixAPCore",
            resources: [
                .copy("Resources/Demo"),
                .copy("Resources/Images"),
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedLibrary("z"),
            ]
        ),
        .testTarget(
            name: "PixAPCoreTests",
            dependencies: ["PixAPCore"]
        ),
    ]
)

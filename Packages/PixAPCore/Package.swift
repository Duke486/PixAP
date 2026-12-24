// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PixAPCore",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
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
                .copy("Resources/HolidayStickers"),
                .copy("Resources/LICENSE.txt"),
                .process("Resources/Localizable.xcstrings"),
                .copy("Resources/PixAPFestiveDetector.mlpackage"),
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
    ],
    swiftLanguageModes: [.v5]
)

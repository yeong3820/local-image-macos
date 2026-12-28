// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LocalImageMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LocalImageMac", targets: ["LocalImageMac"])
    ],
    targets: [
        .executableTarget(
            name: "LocalImageMac",
            path: "Sources/LocalImageMac",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        )
    ]
)

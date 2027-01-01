// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Elsewhen",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Elsewhen", targets: ["Elsewhen"]),
        .library(name: "ElsewhenCore", targets: ["ElsewhenCore"])
    ],
    targets: [
        .target(
            name: "ElsewhenCore",
            path: "Sources/ElsewhenCore",
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "Elsewhen",
            dependencies: ["ElsewhenCore"],
            path: "Sources/Elsewhen",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("Network"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "ElsewhenCoreTests",
            dependencies: ["ElsewhenCore"],
            path: "Tests/ElsewhenCoreTests"
        )
    ]
)

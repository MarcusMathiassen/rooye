// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "rooye",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "RooyeCore",
            targets: ["RooyeCore"]
        ),
        .executable(
            name: "rooye",
            targets: ["rooye"]
        )
    ],
    targets: [
        .target(
            name: "RooyeCore",
            path: "Sources/RooyeCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "rooye",
            dependencies: ["RooyeCore"],
            path: "Sources/rooye",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "RooyeTests",
            dependencies: ["RooyeCore"],
            path: "Tests/RooyeTests"
        )
    ]
)

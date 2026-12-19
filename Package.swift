// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CalmEye",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "CalmEyeCore",
            targets: ["CalmEyeCore"]
        ),
        .executable(
            name: "CalmEye",
            targets: ["CalmEye"]
        )
    ],
    targets: [
        .target(
            name: "CalmEyeCore",
            path: "Sources/CalmEyeCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "CalmEye",
            dependencies: ["CalmEyeCore"],
            path: "Sources/CalmEye",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "CalmEyeTests",
            dependencies: ["CalmEyeCore"],
            path: "Tests/CalmEyeTests"
        )
    ]
)

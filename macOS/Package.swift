// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OneMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MacRemoteCore",
            targets: ["MacRemoteCore"]
        ),
        .executable(
            name: "OneMac",
            targets: ["OneMac"]
        )
    ],
    dependencies: [],
    targets: [
        .target(
            name: "MacRemoteCore",
            dependencies: [],
            path: "Sources/MacRemoteAgent",
            exclude: ["App/MacRemoteAgentApp.swift"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("Network"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("Security"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("WebKit")
            ]
        ),
        .executableTarget(
            name: "OneMac",
            dependencies: ["MacRemoteCore"],
            path: "Sources/MacRemoteAgent/App",
            sources: ["MacRemoteAgentApp.swift"]
        ),
        .executableTarget(
            name: "MacRemoteSelfTest",
            dependencies: ["MacRemoteCore"],
            path: "Sources/MacRemoteSelfTest"
        ),
        .testTarget(
            name: "MacRemoteAgentTests",
            dependencies: ["MacRemoteCore"],
            path: "Tests/MacRemoteAgentTests"
        )
    ]
)

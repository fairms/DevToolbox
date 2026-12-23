// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DevToolbox",
    platforms: [
        // Liquid Glass (glassEffect, GlassEffectContainer, .glass button style)
        // requires macOS 26 or later.
        .macOS("26.0")
    ],
    targets: [
        .executableTarget(
            name: "DevToolbox",
            path: "Sources/DevToolbox",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

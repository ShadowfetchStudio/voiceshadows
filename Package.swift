// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VoiceShadows",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "VoiceShadows", targets: ["VoiceShadows"])
    ],
    targets: [
        .executableTarget(
            name: "VoiceShadows",
            path: "Sources/VoiceShadows"
        ),
        .testTarget(name: "VoiceShadowsTests", dependencies: ["VoiceShadows"], path: "TestsSwift")
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "XiaoAudioStage",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "XiaoAudioStage", targets: ["XiaoAudioStage"])
    ],
    targets: [
        .executableTarget(
            name: "XiaoAudioStage",
            path: "Sources/XiaoAudioStage",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AppKit")
            ]
        )
    ]
)

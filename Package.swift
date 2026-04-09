// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SoundCase",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SoundCase",
            targets: ["SoundCase"]
        )
    ],
    targets: [
        .target(
            name: "SoundCase",
            path: "Sources/SoundCase",
            exclude: ["Info.plist"]
        ),
        .executableTarget(
            name: "SoundCaseApp",
            dependencies: ["SoundCase"],
            path: "Sources/SoundCaseApp"
        ),
        .testTarget(
            name: "SoundCaseTests",
            dependencies: ["SoundCase"],
            path: "Tests/SoundCaseTests"
        )
    ]
)

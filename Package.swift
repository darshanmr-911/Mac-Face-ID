// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacFaceChecks",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MacFaceCore", path: "MacFaceAI",
                exclude: ["MacFaceAIApp.swift", "Resources"]),
        .testTarget(name: "MacFaceAITests", dependencies: ["MacFaceCore"], path: "MacFaceAITests")
    ]
)

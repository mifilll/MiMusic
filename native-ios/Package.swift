// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MiMusicCore",
    platforms: [.iOS(.v16)],
    products: [.library(name: "MiMusicCore", targets: ["MiMusicCore"])],
    targets: [
        .target(
            name: "MiMusicCore",
            path: "Sources/MiMusic",
            exclude: ["MiMusicApp.swift"]
        )
    ]
)

// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BelugaBuddy",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "BelugaBuddy", targets: ["BelugaBuddy"])
    ],
    targets: [
        .executableTarget(
            name: "BelugaBuddy",
            resources: [
                .copy("Resources/Clips")
            ]
        )
    ]
)

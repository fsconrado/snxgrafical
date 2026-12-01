// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SNXMac",
    defaultLocalization: "pt-BR",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "SNXMac",
            targets: ["SNXMac"]
        )
    ],
    targets: [
        .executableTarget(
            name: "SNXMac",
            path: "Sources/SNXMac"
        ),
        .testTarget(
            name: "SNXMacTests",
            dependencies: ["SNXMac"],
            path: "Tests/SNXMacTests"
        )
    ]
)

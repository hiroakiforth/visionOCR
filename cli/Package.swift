// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "visionOCR",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "visionOCR", targets: ["visionOCR"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0")
    ],
    targets: [
        .executableTarget(
            name: "visionOCR",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ],
            path: "Sources"
        )
    ]
)

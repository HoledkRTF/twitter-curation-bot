// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CurationCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "CurationCore", targets: ["CurationCore"]),
    ],
    targets: [
        .target(name: "CurationCore"),
        .testTarget(
            name: "CurationCoreTests",
            dependencies: ["CurationCore"]
        ),
    ]
)

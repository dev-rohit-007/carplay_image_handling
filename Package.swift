// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "CarPlayImages",
    platforms: [
        .iOS(.v14)
    ],
    products: [
        .library(
            name: "CarPlayImages",
            targets: ["CarPlayImages"]
        )
    ],
    targets: [
        .target(
            name: "CarPlayImages",
            path: "Sources/CarPlayImages"
        )
    ]
)

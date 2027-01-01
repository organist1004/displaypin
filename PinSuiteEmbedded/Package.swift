// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PinSuiteEmbedded",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "PinSuiteEmbedded", targets: ["PinSuiteEmbedded"])
    ],
    targets: [
        .target(
            name: "PinSuiteEmbedded",
            path: "Sources",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Foundation")
            ]
        )
    ]
)

// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "OllupiProtocol",
    platforms: [
        .macOS(.v15),
        .iOS(.v27),
    ],
    products: [
        .library(name: "OllupiProtocol", targets: ["OllupiProtocol"]),
    ],
    targets: [
        .executableTarget(
            name: "OllupiProtocolCodegen",
            path: "Sources/OllupiProtocolCodegen"
        ),
        .target(
            name: "OllupiProtocol",
            path: "Sources/OllupiProtocol"
        ),
        .testTarget(
            name: "OllupiProtocolTests",
            dependencies: ["OllupiProtocol"],
            resources: [
                .copy("Fixtures"),
            ]
        ),
    ]
)
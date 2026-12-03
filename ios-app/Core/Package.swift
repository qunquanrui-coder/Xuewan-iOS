// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LightboxProtocol",
    products: [.library(name: "LightboxProtocol", targets: ["LightboxProtocol"])],
    targets: [
        .target(name: "LightboxProtocol"),
        .testTarget(name: "LightboxProtocolTests", dependencies: ["LightboxProtocol"]),
    ]
)

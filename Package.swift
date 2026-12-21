// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SlimSkydive",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SlimSkydiveCore", targets: ["SlimSkydiveCore"]),
        .executable(name: "SlimSkydive", targets: ["SlimSkydive"]),
    ],
    targets: [
        .target(name: "SlimSkydiveCore"),
        .executableTarget(name: "SlimSkydive", dependencies: ["SlimSkydiveCore"]),
        .executableTarget(name: "SlimSkydiveChecks", dependencies: ["SlimSkydiveCore"]),
    ],
    swiftLanguageModes: [.v6]
)

// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "AgeSignal",
    platforms: [.iOS(.v13), .macOS(.v13)],
    products: [.library(name: "AgeSignal", targets: ["AgeSignal"])],
    targets: [
        .target(name: "AgeSignal"),
        .testTarget(name: "AgeSignalTests", dependencies: ["AgeSignal"]),
    ]
)

// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OCleaner",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "OCleaner", targets: ["OCleaner"])
    ],
    targets: [
        .target(name: "OCleanerCore"),
        .executableTarget(name: "OCleaner", dependencies: ["OCleanerCore"])
    ]
)

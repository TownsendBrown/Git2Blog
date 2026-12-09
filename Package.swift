// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Git2BlogCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "Git2BlogCore", targets: ["Git2BlogCore"])],
    targets: [
        .target(
            name: "Git2BlogCore",
            path: "Git2Blog",
            exclude: ["Assets.xcassets", "ContentView.swift", "MyApp.swift", "Views"],
            sources: ["Core", "Controllers"]
        ),
        .testTarget(name: "Git2BlogCoreTests", dependencies: ["Git2BlogCore"], path: "Tests/Git2BlogCoreTests")
    ],
    swiftLanguageModes: [.v5]
)

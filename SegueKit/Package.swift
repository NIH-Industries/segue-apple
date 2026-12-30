// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SegueKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "SegueKit", targets: ["SegueKit"])],
    targets: [
        .target(name: "SegueKit"),
        .testTarget(name: "SegueKitTests", dependencies: ["SegueKit"],
                    resources: [.copy("playing-rules.json")]),
    ],
    swiftLanguageModes: [.v5]
)

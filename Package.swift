// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DisplayDeck",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "CPrivate",
            path: "Sources/CPrivate",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreGraphics")]
        ),
        .executableTarget(
            name: "DisplayDeck",
            dependencies: ["CPrivate"],
            path: "Sources/DisplayDeck",
            linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("ServiceManagement")]
        ),
    ]
)

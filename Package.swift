// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Snapuma",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Snapuma", targets: ["Snapuma"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.8.0")
    ],
    targets: [
        // Everything that can be tested without a screen: the document model,
        // drawing, file names, geometry and encoding.
        .target(name: "SnapumaCore"),
        .executableTarget(
            name: "Snapuma",
            dependencies: ["SnapumaCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(name: "SnapumaCoreTests", dependencies: ["SnapumaCore"]),
    ],
    swiftLanguageModes: [.v5]
)

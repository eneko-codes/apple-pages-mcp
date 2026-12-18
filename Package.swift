// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-pages-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "PagesMCPCore"),
        .executableTarget(
            name: "apple-pages-mcp",
            dependencies: ["PagesMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "PagesMCPCoreTests", dependencies: ["PagesMCPCore"]),
    ]
)

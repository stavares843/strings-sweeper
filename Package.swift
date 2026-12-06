// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "strings-sweeper",
    platforms: [.macOS(.v12)],
    products: [
        .executable(name: "strings-sweeper", targets: ["strings-sweeper"]),
        .library(name: "StringsSweeperKit", targets: ["StringsSweeperKit"]),
    ],
    targets: [
        .target(name: "StringsSweeperKit"),
        .executableTarget(name: "strings-sweeper", dependencies: ["StringsSweeperKit"]),
        .testTarget(
            name: "StringsSweeperKitTests",
            dependencies: ["StringsSweeperKit"],
            exclude: ["Fixtures"]
        ),
    ]
)

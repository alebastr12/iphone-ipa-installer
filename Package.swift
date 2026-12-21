// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IPAInstaller",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "IPAInstallerCore", targets: ["IPAInstallerCore"]),
    ],
    targets: [
        .target(name: "IPAInstallerCore", path: "Sources/IPAInstallerCore"),
        .testTarget(name: "IPAInstallerTests", dependencies: ["IPAInstallerCore"], path: "Tests/IPAInstallerTests"),
    ]
)

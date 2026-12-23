// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IPAInstaller",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "IPAInstallerCore", targets: ["IPAInstallerCore"]),
        .executable(name: "IPAInstaller", targets: ["IPAInstaller"]),
    ],
    targets: [
        .target(name: "IPAInstallerCore", path: "Sources/IPAInstallerCore"),
        .executableTarget(name: "IPAInstaller", dependencies: ["IPAInstallerCore"], path: "Sources/IPAInstaller"),
        .testTarget(name: "IPAInstallerTests", dependencies: ["IPAInstallerCore"], path: "Tests/IPAInstallerTests"),
        .testTarget(name: "IPAInstallerAppTests", dependencies: ["IPAInstaller"], path: "Tests/IPAInstallerAppTests"),
    ]
)

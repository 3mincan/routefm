// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RouteFMKit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "FileCore", targets: ["FileCore"]),
        .library(name: "AICore", targets: ["AICore"]),
        .library(name: "RemoteCore", targets: ["RemoteCore"]),
        .library(name: "DeviceCore", targets: ["DeviceCore"]),
        .library(name: "LinkCore", targets: ["LinkCore"]),
    ],
    dependencies: [
        // SFTP. Pinned exactly: 0.12.1 swapped its SSH layer for an unrelated contributor's fork;
        // 0.12.0 uses the Citadel maintainer's own swift-nio-ssh.
        .package(url: "https://github.com/orlandos-nl/Citadel.git", exact: "0.12.0"),
    ],
    targets: [
        // Platform-independent file system model, listing and access management.
        .target(name: "FileCore"),
        // On-device (Foundation Models) and cloud AI features. Depends on FileCore for item models.
        .target(name: "AICore", dependencies: ["FileCore"]),
        // Remote file sources (SFTP, SMB, WebDAV, S3).
        .target(name: "RemoteCore", dependencies: ["FileCore", .product(name: "Citadel", package: "Citadel")]),
        // Photos and videos on a connected iPhone/iPad or camera (ImageCaptureCore).
        .target(name: "DeviceCore", dependencies: ["LinkCore"]),
        // Wireless Mac ↔ iPhone link between RouteFM apps on the same Apple Account (TLS-PSK over Bonjour).
        .target(name: "LinkCore"),
        .testTarget(name: "FileCoreTests", dependencies: ["FileCore"]),
        .testTarget(name: "DeviceCoreTests", dependencies: ["DeviceCore"]),
        .testTarget(name: "LinkCoreTests", dependencies: ["LinkCore"]),
        .testTarget(name: "AICoreTests", dependencies: ["AICore"]),
        .testTarget(name: "RemoteCoreTests", dependencies: ["RemoteCore"]),
    ]
)

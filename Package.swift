// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "ATVRemoteMapper",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "atv-remote-mapper", targets: ["ATVRemoteMapper"])
    ],
    targets: [
        .executableTarget(
            name: "ATVRemoteMapper",
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("GameController"),
                .linkedFramework("IOKit"),
                .linkedFramework("Security"),
                .linkedFramework("LocalAuthentication"),
                .unsafeFlags(["-F/System/Library/PrivateFrameworks"]),
                .linkedFramework("MultitouchSupport")
            ]
        ),
        .testTarget(name: "ATVRemoteMapperTests", dependencies: ["ATVRemoteMapper"])
    ]
)

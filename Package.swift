// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "SmartLight",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SmartLight", targets: ["SmartLight"])
    ],
    targets: [
        .executableTarget(
            name: "SmartLight",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("UserNotifications")
            ]
        )
    ]
)

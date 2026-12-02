// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "vapor-datacircle",
    platforms: [
        .macOS(.v10_15),
    ],
    products: [
        .library(name: "VaporDatacircle", targets: ["VaporDatacircle"]),
    ],
    dependencies: [
        .package(url: "https://github.com/vapor/vapor.git", from: "4.110.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.65.0"),
        .package(url: "https://github.com/apple/swift-nio-extras.git", from: "1.20.0"),
    ],
    targets: [
        .target(
            name: "VaporDatacircle",
            dependencies: [
                .product(name: "Vapor", package: "vapor"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOHTTPCompression", package: "swift-nio-extras"),
            ]
        ),
        .testTarget(
            name: "VaporDatacircleTests",
            dependencies: [
                "VaporDatacircle",
                .product(name: "XCTVapor", package: "vapor"),
            ]
        ),
    ]
)

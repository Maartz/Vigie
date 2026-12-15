// swift-tools-version: 6.3

import Foundation
import PackageDescription

// Set this only when developing the framework repositories together.
let ecosystem = ProcessInfo.processInfo.environment["ROOST_ECOSYSTEM_PATH"]
let frameworkPath = ProcessInfo.processInfo.environment["ROOST_FRAMEWORK_PATH"]
    ?? ecosystem.map { "\($0)/Roost" }
let frameworkDependency: Package.Dependency = frameworkPath.map {
    .package(name: "swift-roost", path: $0)
} ?? .package(url: "https://github.com/roost-framework/swift-roost.git", from: "4.2.0")
let eswPath = ProcessInfo.processInfo.environment["ROOST_ESW_PATH"]
    ?? ecosystem.map { "\($0)/esw" }
let eswDependency: Package.Dependency = eswPath.map {
    .package(name: "esw", path: $0)
} ?? .package(url: "https://github.com/roost-framework/ESW.git", from: "1.16.0")

let package = Package(
    name: "Vigie",
    platforms: [
        .macOS(.v15),
    ],
    dependencies: [
        frameworkDependency,
        eswDependency,
        // Already in Roost's dependency graph; Vigie uses them to read TLS certificates.
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.106.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.38.0"),
        // Tests only: they mint the certificate a local TLS server presents.
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.21.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.15.0"),
    ],
    targets: [
        .executableTarget(
            name: "Vigie",
            dependencies: [
                .product(name: "Roost", package: "swift-roost"),
                .product(name: "ESW", package: "esw"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
                .product(name: "NIOTLS", package: "swift-nio"),
            ],
            resources: [
                .copy("Migrations/SQL"),
            ],
            // Until the first ESW and Roost releases with assignAsync.
            swiftSettings: frameworkPath != nil && eswPath != nil ? [.define("ESW_ASYNC_ASSIGNMENTS")] : [],
            plugins: [
                .plugin(name: "ESWBuildPlugin", package: "esw"),
                // Lists Migrations/ for `migrations: .discovered`.
                .plugin(name: "RoostMigrations", package: "swift-roost"),
            ]
        ),
        .testTarget(
            name: "VigieTests",
            dependencies: [
                "Vigie",
                .product(name: "RoostTest", package: "swift-roost"),
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
    ]
)

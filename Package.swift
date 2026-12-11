// swift-tools-version: 6.3

import Foundation
import PackageDescription

// Set this only when developing the framework repositories together.
let ecosystem = ProcessInfo.processInfo.environment["ROOST_ECOSYSTEM_PATH"]
let frameworkPath = ProcessInfo.processInfo.environment["ROOST_FRAMEWORK_PATH"]
    ?? ecosystem.map { "\($0)/Roost" }
let frameworkDependency: Package.Dependency = frameworkPath.map {
    .package(name: "swift-roost", path: $0)
} ?? .package(url: "https://github.com/roost-framework/swift-roost.git", from: "3.0.0")
let eswPath = ProcessInfo.processInfo.environment["ROOST_ESW_PATH"]
    ?? ecosystem.map { "\($0)/esw" }
let eswDependency: Package.Dependency = eswPath.map {
    .package(name: "esw", path: $0)
} ?? .package(url: "https://github.com/roost-framework/ESW.git", from: "1.9.0")

let package = Package(
    name: "Vigie",
    platforms: [
        .macOS(.v15),
    ],
    dependencies: [
        frameworkDependency,
        eswDependency,
    ],
    targets: [
        .executableTarget(
            name: "Vigie",
            dependencies: [
                .product(name: "Roost", package: "swift-roost"),
                .product(name: "ESW", package: "esw"),
            ],
            resources: [
                .copy("Migrations/SQL"),
            ],
            plugins: [
                .plugin(name: "ESWBuildPlugin", package: "esw"),
            ]
        ),
        .testTarget(
            name: "VigieTests",
            dependencies: [
                "Vigie",
                .product(name: "RoostTest", package: "swift-roost"),
            ]
        ),
    ]
)

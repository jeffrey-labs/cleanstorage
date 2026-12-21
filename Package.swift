// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CleanStorage",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "CleanStorageCore", targets: ["CleanStorageCore"]),
        .library(name: "CleanStorageUI", targets: ["CleanStorageUI"]),
        .executable(name: "cleanstorage", targets: ["cleanstorage"]),
        .executable(name: "CleanStorageApp", targets: ["CleanStorageApp"])
    ],
    targets: [
        .target(name: "CleanStorageCore"),
        .target(
            name: "CleanStorageUI",
            dependencies: ["CleanStorageCore"]
        ),
        .executableTarget(
            name: "cleanstorage",
            dependencies: ["CleanStorageCore"]
        ),
        .executableTarget(
            name: "CleanStorageApp",
            dependencies: ["CleanStorageUI"]
        ),
        .testTarget(
            name: "CleanStorageCoreTests",
            dependencies: ["CleanStorageCore"]
        ),
        .testTarget(
            name: "CleanStorageUITests",
            dependencies: ["CleanStorageUI"]
        )
    ]
)

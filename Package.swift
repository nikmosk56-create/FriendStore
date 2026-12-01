// swift-tools-version: 6.2
import PackageDescription

// The same Foundation modules and XCTest sources can also run on Linux.
let package = Package(
    name: "FriendStoreCore",
    platforms: [.iOS(.v26), .macOS(.v13)],
    products: [.library(name: "FriendStoreKit", targets: ["FriendStoreKit"])],
    targets: [
        .systemLibrary(name: "CZlib", path: "Support/CZlib"),
        .target(name: "FriendStoreRegistry", dependencies: ["FriendStoreProfiles", "FriendStoreKit", "FriendStoreModels", "CZlib"], path: "Registry"),
        .target(name: "FriendStoreProfiles", path: "Profiles"),
        .target(name: "FriendStoreModels", path: "Models"),
        .target(name: "FriendStoreKit", dependencies: ["FriendStoreModels"], path: "Core"),
        .testTarget(name: "FriendStoreCoreTests", dependencies: ["FriendStoreKit", "FriendStoreModels", "FriendStoreProfiles", "FriendStoreRegistry"],
                    path: "Tests/Core")
    ]
)

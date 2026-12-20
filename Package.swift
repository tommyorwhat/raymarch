// swift-tools-version:5.9
import PackageDescription
import Foundation

// The password manager (VaultKit) is a private git submodule. Without it, Raymarch builds without
// the passwords extension and its browser host.
let hasVault = FileManager.default.fileExists(atPath: Context.packageDirectory + "/Vault/Package.swift")
let vault: [Target.Dependency] = hasVault ? [.product(name: "VaultKit", package: "Vault")] : []

let package = Package(
    name: "Raymarch",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "raymarch", targets: ["Raymarch"]),
    ],
    // The password manager, a git submodule: git submodule update --init
    dependencies: hasVault ? [.package(path: "Vault")] : [],
    targets: [
        // Release builds optimize across the two modules, so the app's calls into the core are inlined
        // and its generics specialized as if they were one.
        .target(name: "RayLua"),
        .target(name: "RaymarchCore", dependencies: ["RayLua"], swiftSettings: [
            .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
        ]),
        .executableTarget(name: "Raymarch", dependencies: ["RaymarchCore"] + vault, swiftSettings: [
            .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release)),
        ]),
        .testTarget(name: "RaymarchCoreTests", dependencies: ["RaymarchCore"]),
    ] + (hasVault ? [.testTarget(name: "RaymarchSecurityTests", dependencies: ["Raymarch", "RaymarchCore"] + vault)] : [])
)

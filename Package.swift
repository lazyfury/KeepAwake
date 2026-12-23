// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KeepAwake",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "KeepAwakeApp", targets: ["KeepAwakeApp"]),
        .executable(name: "keepawake", targets: ["HookCLI"]),
    ],
    targets: [
        .target(name: "AppCore"),
        .target(name: "PowerKit", dependencies: ["AppCore", "AgentHookKit"]),
        .target(name: "AgentHookKit", dependencies: ["AppCore"]),
        .target(name: "IntegrationKit", dependencies: ["AppCore", "AgentHookKit"]),
        .target(name: "FeatureKit", dependencies: ["AppCore"]),
        .target(name: "KeepAwakeFeature", dependencies: ["AppCore", "FeatureKit", "IntegrationKit", "PowerKit", "AgentHookKit"]),
        .executableTarget(name: "HookCLI", dependencies: ["AppCore", "AgentHookKit"]),
        .executableTarget(name: "KeepAwakeApp", dependencies: [
            "AppCore", "PowerKit", "AgentHookKit", "IntegrationKit", "FeatureKit", "KeepAwakeFeature",
        ]),
        .testTarget(name: "AppCoreTests", dependencies: ["AppCore"]),
        .testTarget(name: "AgentHookKitTests", dependencies: ["AgentHookKit"]),
        .testTarget(name: "IntegrationKitTests", dependencies: ["IntegrationKit", "AppCore", "AgentHookKit"]),
    ]
)

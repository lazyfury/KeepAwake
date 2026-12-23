// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentHelper",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AgentHelperApp", targets: ["AgentHelperApp"]),
        .executable(name: "agenthelper", targets: ["agenthelper"]),
        .executable(name: "dockui", targets: ["DockUIPrototype"]),
    ],
    targets: [
        .target(name: "AppCore"),
        .target(name: "ToolKit", dependencies: ["AppCore"]),
        .target(name: "AgentHookKit", dependencies: ["AppCore"]),
        .target(name: "PowerKit", dependencies: ["AppCore", "AgentHookKit"]),
        .target(name: "IntegrationKit", dependencies: ["AppCore", "AgentHookKit"]),
        .target(name: "KeepAwakeFeature", dependencies: ["AppCore", "ToolKit", "AgentHookKit", "PowerKit"]),
        .target(name: "HumanFeature", dependencies: ["AppCore", "ToolKit", "AgentHookKit"]),
        .target(name: "AgentsFeature", dependencies: ["AppCore", "ToolKit", "AgentHookKit", "IntegrationKit"]),
        .executableTarget(
            name: "agenthelper",
            dependencies: ["AppCore", "AgentHookKit"],
            path: "Sources/AgentHelperCLI"
        ),
        .executableTarget(name: "AgentHelperApp", dependencies: [
            "AppCore", "ToolKit", "PowerKit", "AgentHookKit", "IntegrationKit",
            "KeepAwakeFeature", "HumanFeature", "AgentsFeature",
        ]),
        .executableTarget(
            name: "DockUIPrototype",
            path: "Sources/DockUIPrototype"
        ),
        .testTarget(name: "AppCoreTests", dependencies: ["AppCore"]),
        .testTarget(name: "AgentHookKitTests", dependencies: ["AgentHookKit"]),
        .testTarget(name: "IntegrationKitTests", dependencies: ["IntegrationKit", "AppCore", "AgentHookKit"]),
        .testTarget(name: "KeepAwakeFeatureTests", dependencies: ["KeepAwakeFeature", "AppCore", "AgentHookKit"]),
        .testTarget(name: "HumanFeatureTests", dependencies: ["HumanFeature", "AppCore", "AgentHookKit"]),
    ]
)

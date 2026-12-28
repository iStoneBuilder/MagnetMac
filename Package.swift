// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MagnetMac",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        // 引擎无关的核心库：Models / Engine 适配 / 工具
        .target(
            name: "MagnetMacCore",
            path: "Sources/MagnetMacCore"
        ),
        // SwiftUI 主程序
        .executableTarget(
            name: "MagnetMac",
            dependencies: ["MagnetMacCore"],
            path: "Sources/MagnetMac",
            // Translation 框架仅 macOS 26+ 存在；弱链保证旧系统上 app 仍可启动
            linkerSettings: [
                .unsafeFlags(["-weak_framework", "Translation"]),
            ]
        ),
        // 无头验收工具：驱动真实引擎跑完整磁力链流程（不进 .app 包）
        .executableTarget(
            name: "EngineSmoke",
            dependencies: ["MagnetMacCore"],
            path: "Sources/EngineSmoke"
        ),
        .testTarget(
            name: "MagnetMacCoreTests",
            dependencies: ["MagnetMacCore"],
            path: "Tests/MagnetMacCoreTests"
        ),
    ]
)

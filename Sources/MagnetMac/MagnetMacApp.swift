import SwiftUI
import AppKit

@main
struct MagnetMacApp: App {
    @State private var settings: AppSettings
    @State private var coordinator: EngineCoordinator

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _coordinator = State(initialValue: EngineCoordinator(settings: settings))
    }

    /// 调试/支持入口：带 --open-settings 启动时直接打开设置窗口
    /// （用于无 GUI 点击能力环境下的验证截图；不影响正常启动行为）
    private func openSettingsWindowIfRequested() {
        guard CommandLine.arguments.contains("--open-settings") else { return }
        Task { @MainActor in
            for _ in 0..<5 {
                NSApp.activate(ignoringOtherApps: true)
                if NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
                    return
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environment(settings)
                .environment(coordinator)
                .onOpenURL { url in
                    // magnet: 协议与 .torrent 文件的统一入口
                    // （app 未运行：经启动参数进入；已运行：系统转发）
                    coordinator.handleIncomingURL(url)
                }
                .task {
                    await coordinator.bootstrap()
                    openSettingsWindowIfRequested()
                }
        }
        .defaultSize(width: 880, height: 560)

        // 菜单栏常驻入口：全局速度 / 进行中任务 / 快速添加磁力 / 打开主窗口
        MenuBarExtra {
            MenuBarQuickView()
                .environment(settings)
                .environment(coordinator)
        } label: {
            MenuBarLabelView()
                .environment(coordinator)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(coordinator)
        }
    }
}

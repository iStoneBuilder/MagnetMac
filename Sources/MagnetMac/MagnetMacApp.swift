import SwiftUI
import AppKit

/// 从环境中捕获官方 openSettings action 供 --open-settings 钩子调用
private struct SettingsOpenerBridge: View {
    @Environment(\.openSettings) private var openSettings
    let capture: (OpenSettingsAction) -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onAppear { capture(openSettings) }
    }
}

@main
struct MagnetMacApp: App {
    @State private var settings: AppSettings
    @State private var coordinator: EngineCoordinator
    /// 由 SettingsOpenerBridge 捕获的官方 openSettings action（--open-settings 用）
    @State private var openSettingsAction: OpenSettingsAction?

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _coordinator = State(initialValue: EngineCoordinator(settings: settings))
        // 在视图 onAppear 之前解析截图钩子（否则 ContentView.onAppear 先于解析执行）
        parseOpenSearchHook()
    }

    /// 调试/支持入口：带 --open-settings 启动时直接打开设置窗口
    /// （用于无 GUI 点击能力环境下的验证截图；不影响正常启动行为）
    private func openSettingsWindowIfRequested() {
        guard CommandLine.arguments.contains(where: {
            $0 == "--open-settings" || $0.hasPrefix("--open-settings=")
        }) else { return }
        Self.hookLog("requested; args=\(CommandLine.arguments)")
        Task { @MainActor in
            for attempt in 0..<6 {
                NSApp.activate(ignoringOtherApps: true)
                let ok = openSettingsWindow()
                Self.hookLog("attempt \(attempt): captured=\(openSettingsAction != nil) ok=\(ok)")
                if ok { return }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }

    /// 截图辅助钩子：--open-search[=<query>] 启动即打开搜索面板并预填查询
    /// （与 --open-settings 同性质，仅用于界面截图/演示，不影响正常启动）
    private func parseOpenSearchHook() {
        guard let arg = CommandLine.arguments.first(where: {
            $0 == "--open-search" || $0.hasPrefix("--open-search=")
        }) else { return }
        let value = arg.hasPrefix("--open-search=")
            ? String(arg.dropFirst("--open-search=".count))
            : ""
        SearchSheetRequest.pendingQuery = value
        Self.hookLog("open-search requested; query=\(value)")
    }

    /// 钩子诊断日志（仅 --open-settings 路径写入）
    static func hookLog(_ message: String) {
        let line = "[\(Date())] \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/magnetmac-hook.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8) ?? Data())
            try? handle.close()
        } else {
            try? line.data(using: .utf8)?.write(to: url)
        }
    }

    /// 打开设置窗口：官方 EnvironmentValues.openSettings action
    @discardableResult
    private func openSettingsWindow() -> Bool {
        guard let openSettingsAction else { return false }
        openSettingsAction()
        return true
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
                .background(
                    SettingsOpenerBridge { action in
                        openSettingsAction = action
                    }
                )
                .task {
                    await coordinator.bootstrap()
                    openSettingsWindowIfRequested()
                    AppIconAppearanceSwitcher.install()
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

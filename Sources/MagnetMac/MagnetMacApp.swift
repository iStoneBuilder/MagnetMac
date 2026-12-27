import SwiftUI

@main
struct MagnetMacApp: App {
    @State private var settings: AppSettings
    @State private var coordinator: EngineCoordinator

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _coordinator = State(initialValue: EngineCoordinator(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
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
                }
        }
        .defaultSize(width: 880, height: 560)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(coordinator)
        }
    }
}

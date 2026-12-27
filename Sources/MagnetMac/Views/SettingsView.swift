import SwiftUI
import AppKit
import MagnetMacCore

/// 设置窗口（⌘,）：默认下载目录 / 全局限速 / 引擎管理
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(EngineCoordinator.self) private var coordinator

    var body: some View {
        @Bindable var settings = settings

        TabView {
            Form {
                Section("下载") {
                    LabeledContent("默认下载目录") {
                        HStack {
                            TextField("下载目录", text: $settings.downloadDirectory)
                                .textFieldStyle(.roundedBorder)
                            Button("选择…") {
                                if let dir = FolderPicker.choose(prompt: "选择") {
                                    settings.downloadDirectory = dir
                                }
                            }
                        }
                    }
                    Text("新任务默认保存到这里；已有任务可在任务右键菜单中单独修改保存目录。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("全局限速") {
                    Toggle("限制下载速度", isOn: $settings.speedLimitDownEnabled)
                    HStack {
                        TextField("下载限速", value: $settings.speedLimitDownKBps, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                            .disabled(!settings.speedLimitDownEnabled)
                        Text("KB/s")
                            .foregroundStyle(.secondary)
                    }

                    Toggle("限制上传速度", isOn: $settings.speedLimitUpEnabled)
                    HStack {
                        TextField("上传限速", value: $settings.speedLimitUpKBps, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                            .disabled(!settings.speedLimitUpEnabled)
                        Text("KB/s")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(20)
            .tabItem { Label("通用", systemImage: "slider.horizontal.3") }
            .onChange(of: settings.downloadDirectory) {
                Task { await coordinator.settingsDidChange() }
            }
            .onChange(of: settings.speedLimitDownEnabled) {
                Task { await coordinator.settingsDidChange() }
            }
            .onChange(of: settings.speedLimitDownKBps) {
                Task { await coordinator.settingsDidChange() }
            }
            .onChange(of: settings.speedLimitUpEnabled) {
                Task { await coordinator.settingsDidChange() }
            }
            .onChange(of: settings.speedLimitUpKBps) {
                Task { await coordinator.settingsDidChange() }
            }

            Form {
                Section("下载引擎") {
                    LabeledContent("状态", value: engineStateText)
                    LabeledContent("daemon 路径", value: settings.customDaemonPath.isEmpty ? "自动探测" : settings.customDaemonPath)

                    TextField("自定义 transmission-daemon 路径（留空 = 自动探测）", text: $settings.customDaemonPath)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        Button("重启引擎") {
                            Task { await coordinator.restartEngine() }
                        }
                        Button("打开引擎日志") {
                            openEngineLog()
                        }
                        .disabled(!FileManager.default.fileExists(atPath: AppPaths.daemonLogFile.path))
                    }

                    Text("引擎为 Homebrew 的 transmission-cli：brew install transmission-cli。\nMagnetMac 以 --foreground 受管子进程方式运行它（原因见 docs/ARCHITECTURE.md §2.3）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .tabItem { Label("引擎", systemImage: "cpu") }
        }
        .frame(width: 520, height: 360)
    }

    private var engineStateText: String {
        switch coordinator.engineState {
        case .stopped: return "未运行"
        case .starting: return "启动中…"
        case .running(let port): return "运行中（端口 \(port)）"
        case .stopping: return "停止中…"
        case .restarting(let attempt): return "重启中（第 \(attempt) 次）"
        case .failed: return "失败"
        }
    }

    private func openEngineLog() {
        guard FileManager.default.fileExists(atPath: AppPaths.daemonLogFile.path) else { return }
        NSWorkspace.shared.open(AppPaths.daemonLogFile)
    }
}

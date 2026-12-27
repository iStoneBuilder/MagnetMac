import SwiftUI
import AppKit
import MagnetMacCore

/// 设置窗口（⌘,）：默认下载目录 / 全局限速 / 引擎管理
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(EngineCoordinator.self) private var coordinator

    // 原生调度（引擎侧）本地镜像
    @State private var altSettings: SessionSettings?
    @State private var altBeginText = "09:00"
    @State private var altEndText = "17:00"
    @State private var altDownText = "50"
    @State private var altUpText = "50"
    // 应用级暂停调度本地文本
    @State private var ruleBeginText = "23:00"
    @State private var ruleEndText = "07:00"
    @State private var altError: String?

    private let weekdayNames = ["日", "一", "二", "三", "四", "五", "六"]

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
                Section("定时限速（引擎原生）") {
                    Toggle("启用时间段限速", isOn: Binding(
                        get: { altSettings?.altSpeedTimeEnabled ?? false },
                        set: { newValue in
                            Task {
                                await coordinator.updateAltSpeedSchedule { $0.altSpeedTimeEnabled = newValue }
                                await reloadAltSettings()
                            }
                        }
                    ))
                    HStack {
                        TextField("开始 HH:MM", text: $altBeginText).frame(width: 90)
                        Text("-")
                        TextField("结束 HH:MM", text: $altEndText).frame(width: 90)
                        Button("应用时间") { commitAltSettings() }
                    }
                    HStack {
                        TextField("限速下载 KB/s", text: $altDownText).frame(width: 110)
                        TextField("限速上传 KB/s", text: $altUpText).frame(width: 110)
                    }
                    if let altError {
                        Text(altError).font(.caption).foregroundStyle(.red)
                    }
                    Text("引擎在窗口内自动切换为上述限速值，App 重启后依然生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("时间段自动暂停（应用调度）") {
                    Toggle("启用", isOn: $settings.scheduleRule.enabled)
                    HStack {
                        TextField("开始 HH:MM", text: $ruleBeginText)
                            .frame(width: 90)
                            .onSubmit(commitRuleTimes)
                        Text("-")
                        TextField("结束 HH:MM", text: $ruleEndText)
                            .frame(width: 90)
                            .onSubmit(commitRuleTimes)
                        Button("应用时间") { commitRuleTimes() }
                    }
                    Toggle("每天", isOn: Binding(
                        get: { settings.scheduleRule.daysOfWeek == 127 },
                        set: { settings.scheduleRule.daysOfWeek = $0 ? 127 : 0 }
                    ))
                    HStack {
                        ForEach(0..<7, id: \.self) { index in
                            Toggle(weekdayNames[index], isOn: dayBinding(index))
                                .toggleStyle(.checkbox)
                        }
                    }
                    if coordinator.scheduleActive {
                        Label("调度窗口生效中：运行中任务已自动暂停", systemImage: "moon.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Text("窗口内自动暂停全部运行中任务；窗口结束后自动恢复（仅恢复由本规则暂停的任务）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .tabItem { Label("调度", systemImage: "calendar.badge.clock") }
            .task {
                await reloadAltSettings()
                ruleBeginText = ScheduleRule.formatMinutes(settings.scheduleRule.beginMinutes)
                ruleEndText = ScheduleRule.formatMinutes(settings.scheduleRule.endMinutes)
            }
            .onChange(of: settings.scheduleRule) {
                Task { await coordinator.scheduleRuleDidChange() }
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

    private func reloadAltSettings() async {
        guard let settings = await coordinator.fetchSessionSettings() else { return }
        altSettings = settings
        altBeginText = ScheduleRule.formatMinutes(settings.altSpeedTimeBeginMinutes)
        altEndText = ScheduleRule.formatMinutes(settings.altSpeedTimeEndMinutes)
        altDownText = String(settings.altSpeedDownKBps)
        altUpText = String(settings.altSpeedUpKBps)
    }

    private func commitAltSettings() {
        guard let begin = ScheduleRule.parseMinutes(altBeginText),
              let end = ScheduleRule.parseMinutes(altEndText),
              let down = Int(altDownText), let up = Int(altUpText),
              down >= 0, up >= 0 else {
            altError = "时间格式应为 HH:MM，限速为非负整数"
            return
        }
        altError = nil
        Task {
            await coordinator.updateAltSpeedSchedule { current in
                current.altSpeedTimeBeginMinutes = begin
                current.altSpeedTimeEndMinutes = end
                current.altSpeedDownKBps = max(down, 1)
                current.altSpeedUpKBps = max(up, 1)
            }
            await reloadAltSettings()
        }
    }

    private func commitRuleTimes() {
        guard let begin = ScheduleRule.parseMinutes(ruleBeginText),
              let end = ScheduleRule.parseMinutes(ruleEndText) else { return }
        settings.scheduleRule.beginMinutes = begin
        settings.scheduleRule.endMinutes = end
    }

    private func dayBinding(_ index: Int) -> Binding<Bool> {
        Binding(
            get: { (settings.scheduleRule.daysOfWeek & (1 << index)) != 0 },
            set: { on in
                var mask = settings.scheduleRule.daysOfWeek
                if on {
                    mask |= (1 << index)
                } else {
                    mask &= ~(1 << index)
                }
                settings.scheduleRule.daysOfWeek = min(max(mask, 0), 127)
            }
        )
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

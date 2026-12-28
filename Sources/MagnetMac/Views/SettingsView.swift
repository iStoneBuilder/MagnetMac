import SwiftUI
import AppKit
import MagnetMacCore

/// 设置窗口（⌘,）：macOS 系统设置风格——侧栏分类 + 分组表单行。
///
/// 设计原则（HIG）：
/// - NavigationSplitView 侧栏分类：通用 / 下载 / 限速 / 调度 / 引擎
/// - 详情区使用 `Form.formStyle(.grouped)`：标签左、控件右、圆角分组盒、统一间距
/// - 文本输入「回车或失焦提交」，避免逐项点「应用」按钮
/// - 深色模式由系统样式自动适配
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(EngineCoordinator.self) private var coordinator

    /// 侧栏分类
    enum Pane: String, CaseIterable, Identifiable {
        case general, downloads, limits, schedule, engine, connection, diagnostics
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return "通用"
            case .downloads: return "下载"
            case .limits: return "限速"
            case .schedule: return "调度"
            case .engine: return "引擎"
            case .connection: return "连接"
            case .diagnostics: return "诊断"
            }
        }

        var symbol: String {
            switch self {
            case .general: return "info.circle"
            case .downloads: return "arrow.down.circle"
            case .limits: return "speedometer"
            case .schedule: return "clock"
            case .engine: return "cpu"
            case .connection: return "antenna.radiowaves.left.and.right"
            case .diagnostics: return "stethoscope"
            }
        }
    }

    /// 初始分类；支持 --open-settings=<pane> 调试参数（截图/支持用）
    @State private var selection: Pane = SettingsView.initialPane()

    static func initialPane() -> Pane {
        let arg = CommandLine.arguments.first { $0.hasPrefix("--open-settings=") }
        guard let arg else { return .general }
        let value = String(arg.dropFirst("--open-settings=".count)).lowercased()
        return Pane(rawValue: value) ?? .general
    }

    var body: some View {
        @Bindable var settings = settings

        NavigationSplitView {
            List(Pane.allCases, selection: $selection) { pane in
                Label(pane.title, systemImage: pane.symbol)
                    .tag(pane)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 180, max: 220)
        } detail: {
            switch selection {
            case .general: GeneralPane()
            case .downloads: DownloadsPane(settings: settings)
            case .limits: LimitsPane(settings: settings)
            case .schedule: SchedulePane(settings: settings, coordinator: coordinator)
            case .engine: EnginePane(coordinator: coordinator, settings: settings)
            case .connection: ConnectionPane(settings: settings)
            case .diagnostics: DiagnosticsPane()
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 760, minHeight: 460)
    }
}

// MARK: - 通用

private struct GeneralPane: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("MagnetMac")
                            .font(.title2)
                            .fontWeight(.semibold)
                        Text("macOS 原生 BitTorrent / 磁力链接下载客户端")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 6)

                LabeledContent("版本") {
                    Text(appVersion)
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
                LabeledContent("下载引擎") {
                    Text("transmission（受管子进程，JSON-RPC 通信）")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("关于")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(short)（build \(build)）"
    }
}

// MARK: - 下载

private struct DownloadsPane: View {
    @Bindable var settings: AppSettings
    @Environment(EngineCoordinator.self) private var coordinator

    var body: some View {
        Form {
            Section {
                LabeledContent("默认下载目录") {
                    HStack(spacing: 8) {
                        TextField("下载目录", text: $settings.downloadDirectory)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 320)
                        Button("选择…") {
                            if let dir = FolderPicker.choose(prompt: "选择") {
                                settings.downloadDirectory = dir
                            }
                        }
                    }
                }
            } header: {
                Text("存储")
            } footer: {
                Text("新任务默认保存到这里；已有任务可在任务右键菜单中单独修改保存目录。")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .onChange(of: settings.downloadDirectory) {
            Task { await coordinator.settingsDidChange() }
        }
    }
}

// MARK: - 限速

private struct LimitsPane: View {
    @Bindable var settings: AppSettings
    @Environment(EngineCoordinator.self) private var coordinator

    @State private var downText = ""
    @State private var upText = ""
    @FocusState private var focusedField: Field?
    private enum Field { case down, up }

    var body: some View {
        Form {
            Section {
                Toggle("限制下载速度", isOn: $settings.speedLimitDownEnabled)
                LabeledContent("下载速度上限") {
                    speedField(text: $downText, field: .down, enabled: settings.speedLimitDownEnabled)
                }
                .disabled(!settings.speedLimitDownEnabled)

                Divider()

                Toggle("限制上传速度", isOn: $settings.speedLimitUpEnabled)
                LabeledContent("上传速度上限") {
                    speedField(text: $upText, field: .up, enabled: settings.speedLimitUpEnabled)
                }
                .disabled(!settings.speedLimitUpEnabled)
            } header: {
                Text("全局限速")
            } footer: {
                Text("作用于所有任务的总带宽；单位 KB/s。回车或移开焦点即提交。")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .task {
            downText = String(settings.speedLimitDownKBps)
            upText = String(settings.speedLimitUpKBps)
        }
        .onChange(of: settings.speedLimitDownEnabled) { push() }
        .onChange(of: settings.speedLimitUpEnabled) { push() }
        .onChange(of: focusedField) { oldValue, _ in
            switch oldValue {
            case .down: commitDown()
            case .up: commitUp()
            case .none: break
            }
        }
    }

    private func speedField(text: Binding<String>, field: Field, enabled: Bool) -> some View {
        HStack(spacing: 6) {
            TextField("1024", text: text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                .multilineTextAlignment(.trailing)
                .disabled(!enabled)
                .focused($focusedField, equals: field)
                .onSubmit { commitField(field) }
            Text("KB/s")
                .foregroundStyle(.secondary)
        }
    }

    private func commitField(_ field: Field) {
        switch field {
        case .down: commitDown()
        case .up: commitUp()
        }
    }

    private func commitDown() {
        guard let value = Int(downText), value >= 0 else { return }
        settings.speedLimitDownKBps = max(value, 1)
        push()
    }

    private func commitUp() {
        guard let value = Int(upText), value >= 0 else { return }
        settings.speedLimitUpKBps = max(value, 1)
        push()
    }

    private func push() {
        Task { await coordinator.settingsDidChange() }
    }
}

// MARK: - 连接优化

private struct ConnectionPane: View {
    @Bindable var settings: AppSettings
    @Environment(EngineCoordinator.self) private var coordinator
    var body: some View {
        Form {
            Section {
                Toggle("端口映射（UPnP）", isOn: $settings.connectionUpnpEnabled)
                Toggle("端口转发（NAT-PMP）", isOn: $settings.connectionPortForwarding)
                Toggle("IPv6 peer", isOn: $settings.connectionPeer6Enabled)
                Toggle("局域网发现（LSD）", isOn: $settings.connectionLsdEnabled)
                Toggle("Tracker 注入（老种子提速）", isOn: $settings.connectionTrackerInjectionEnabled)

                Divider()

                LabeledContent("全局连接上限") {
                    TextField("", value: $settings.connectionPeerLimitGlobal, format: .number)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("单任务连接上限") {
                    TextField("", value: $settings.connectionPeerLimitPerTorrent, format: .number)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("连接优化（提速）")
            } footer: {
                Text("端口映射让外网 peer 主动连入，老种子提升最明显；连接上限决定同时维持的 peer 数。\n修改后自动重启引擎生效（约 2 秒，任务不丢）。")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .onChange(of: settings.connectionUpnpEnabled) { _, _ in reload() }
        .onChange(of: settings.connectionPortForwarding) { _, _ in reload() }
        .onChange(of: settings.connectionPeer6Enabled) { _, _ in reload() }
        .onChange(of: settings.connectionLsdEnabled) { _, _ in reload() }
        .onChange(of: settings.connectionTrackerInjectionEnabled) { _, on in
            if on { Task { await coordinator.injectTrackersToAll() } }
        }
        .onChange(of: settings.connectionPeerLimitGlobal) { _, _ in reload() }
        .onChange(of: settings.connectionPeerLimitPerTorrent) { _, _ in reload() }
    }

    private func reload() {
        Task { await coordinator.connectionSettingsDidChange() }
    }
}

// MARK: - 诊断

private struct DiagnosticsPane: View {
    @Environment(EngineCoordinator.self) private var coordinator
    @State private var info: SessionNetworkInfo?
    @State private var trackerCounts: [Int: Int] = [:]

    var body: some View {
        Form {
            Section {
                LabeledContent("端口转发（配置）") {
                    Text(info?.portForwardingEnabled == true ? "已开启" : "未开启")
                }
                LabeledContent("磁盘缓存") {
                    Text("\(info?.cacheSizeMB ?? 0) MB")
                }
            } header: {
                Text("引擎网络")
            } footer: {
                Text("端口转发开启 ≠ 路由器真映射成功：引擎日志里 Starting→Not forwarded 循环即路由器没回应 UPnP/NAT-PMP。")
            }

            Section("任务") {
                if coordinator.torrents.isEmpty {
                    Text("暂无任务")
                        .foregroundStyle(.secondary)
                }
                ForEach(coordinator.torrents) { t in
                    LabeledContent(t.name) {
                        HStack(spacing: 10) {
                            if coordinator.stalledIDs.contains(t.id) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .help("停滞：长时间 0 peer")
                            }
                            Text("peer \(t.peersConnected)")
                            Text("tracker \(trackerCounts[t.id] ?? 0)")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .task {
            while !Task.isCancelled {
                info = await coordinator.networkInfo()
                trackerCounts = await coordinator.trackerCounts()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }
}

// MARK: - 调度

private struct SchedulePane: View {
    @Bindable var settings: AppSettings
    let coordinator: EngineCoordinator

    @State private var altSettings: SessionSettings?
    @State private var altBeginText = "09:00"
    @State private var altEndText = "17:00"
    @State private var altDownText = "50"
    @State private var altUpText = "50"
    @State private var ruleBeginText = "23:00"
    @State private var ruleEndText = "07:00"
    @State private var altError: String?

    @FocusState private var focusedField: Field?
    private enum Field { case altBegin, altEnd, altDown, altUp, ruleBegin, ruleEnd }

    private let weekdayNames = ["日", "一", "二", "三", "四", "五", "六"]

    var body: some View {
        Form {
            Section {
                Toggle("启用时间段限速", isOn: Binding(
                    get: { altSettings?.altSpeedTimeEnabled ?? false },
                    set: { newValue in
                        Task {
                            await coordinator.updateAltSpeedSchedule { $0.altSpeedTimeEnabled = newValue }
                            await reload()
                        }
                    }
                ))
                LabeledContent("时间段") {
                    HStack(spacing: 6) {
                        timeField(text: $altBeginText, field: .altBegin)
                        Text("至")
                            .foregroundStyle(.secondary)
                        timeField(text: $altEndText, field: .altEnd)
                    }
                }
                LabeledContent("窗口内限速") {
                    HStack(spacing: 6) {
                        TextField("50", text: $altDownText)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .altDown)
                        Text("KB/s 下载")
                            .foregroundStyle(.secondary)
                        TextField("50", text: $altUpText)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .altUp)
                        Text("KB/s 上传")
                            .foregroundStyle(.secondary)
                    }
                }
                if let altError {
                    Text(altError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("时间段限速（引擎原生）")
            } footer: {
                Text("引擎在窗口内自动切换为上述限速值；配置存于引擎，App 重启后依然生效。回车或移开焦点即提交。")
            }

            Section {
                Toggle("启用时间段自动暂停", isOn: $settings.scheduleRule.enabled)
                LabeledContent("时间段") {
                    HStack(spacing: 6) {
                        timeField(text: $ruleBeginText, field: .ruleBegin)
                        Text("至")
                            .foregroundStyle(.secondary)
                        timeField(text: $ruleEndText, field: .ruleEnd)
                    }
                }
                LabeledContent("重复") {
                    HStack(spacing: 10) {
                        Toggle("每天", isOn: Binding(
                            get: { settings.scheduleRule.daysOfWeek == 127 },
                            set: { settings.scheduleRule.daysOfWeek = $0 ? 127 : 0 }
                        ))
                        Divider().frame(height: 16)
                        ForEach(0..<7, id: \.self) { index in
                            Toggle(weekdayNames[index], isOn: dayBinding(index))
                                .toggleStyle(.checkbox)
                        }
                    }
                }
                if coordinator.scheduleActive {
                    Label("调度窗口生效中：运行中任务已自动暂停", systemImage: "moon.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("时间段自动暂停（应用调度）")
            } footer: {
                Text("窗口内自动暂停全部运行中任务；窗口结束后仅恢复由本规则暂停的任务。回车或移开焦点即提交。")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
        .task {
            await reload()
            ruleBeginText = ScheduleRule.formatMinutes(settings.scheduleRule.beginMinutes)
            ruleEndText = ScheduleRule.formatMinutes(settings.scheduleRule.endMinutes)
        }
        .onChange(of: settings.scheduleRule) {
            Task { await coordinator.scheduleRuleDidChange() }
        }
        .onChange(of: focusedField) { oldValue, _ in
            switch oldValue {
            case .altBegin, .altEnd, .altDown, .altUp:
                commitAlt()
            case .ruleBegin, .ruleEnd:
                commitRuleTimes()
            case .none:
                break
            }
        }
    }

    // MARK: 行控件

    private func timeField(text: Binding<String>, field: Field) -> some View {
        TextField("HH:MM", text: text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 76)
            .multilineTextAlignment(.trailing)
            .focused($focusedField, equals: field)
            .onSubmit { commitField(field) }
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

    // MARK: 提交逻辑

    /// 失焦/回车时按字段提交（原生调度：写引擎）
    private func commitField(_ field: Field) {
        switch field {
        case .altBegin: commitAlt()
        case .altEnd: commitAlt()
        case .altDown, .altUp: commitAlt()
        case .ruleBegin, .ruleEnd: commitRuleTimes()
        }
    }

    private func commitAlt() {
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
        }
    }

    private func commitRuleTimes() {
        guard let begin = ScheduleRule.parseMinutes(ruleBeginText),
              let end = ScheduleRule.parseMinutes(ruleEndText) else { return }
        settings.scheduleRule.beginMinutes = begin
        settings.scheduleRule.endMinutes = end
    }

    private func reload() async {
        guard let fetched = await coordinator.fetchSessionSettings() else { return }
        altSettings = fetched
        altBeginText = ScheduleRule.formatMinutes(fetched.altSpeedTimeBeginMinutes)
        altEndText = ScheduleRule.formatMinutes(fetched.altSpeedTimeEndMinutes)
        altDownText = String(fetched.altSpeedDownKBps)
        altUpText = String(fetched.altSpeedUpKBps)
    }
}

// MARK: - 引擎

private struct EnginePane: View {
    let coordinator: EngineCoordinator
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                LabeledContent("状态") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 8, height: 8)
                        Text(engineStateText)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("重启引擎") {
                        Task { await coordinator.restartEngine() }
                    }
                    Button("打开引擎日志") {
                        openEngineLog()
                    }
                    .disabled(!FileManager.default.fileExists(atPath: AppPaths.daemonLogFile.path))
                    Spacer()
                }
            } header: {
                Text("运行状态")
            }

            Section {
                LabeledContent("daemon 路径") {
                    TextField("自动探测", text: $settings.customDaemonPath)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 320)
                }
                Text("留空 = 自动探测（/opt/homebrew、/usr/local、brew --prefix、PATH）。修改后重启引擎生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("高级")
            } footer: {
                Text("引擎为 Homebrew 的 transmission-cli：brew install transmission-cli。MagnetMac 以 --foreground 受管子进程方式运行它（原因见 docs/ARCHITECTURE.md §2.3）。")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 20)
    }

    private var dotColor: Color {
        switch coordinator.engineState {
        case .running: return .green
        case .starting, .restarting: return .orange
        case .failed: return .red
        default: return .gray
        }
    }

    private var engineStateText: String {
        switch coordinator.engineState {
        case .stopped: return "未运行"
        case .starting: return "启动中…"
        case .running(let port): return "运行中（RPC 端口 \(port)）"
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

import SwiftUI
import AppKit
import MagnetMacCore

/// 菜单栏快捷面板：全局速度、进行中任务、快速添加磁力、打开主窗口
struct MenuBarQuickView: View {
    @Environment(EngineCoordinator.self) private var coordinator
    @Environment(\.openWindow) private var openWindow
    @State private var magnetText = ""

    private var activeTasks: [TorrentItem] {
        coordinator.torrents.filter { $0.status.isActive }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 速度摘要 + 引擎状态
            HStack(spacing: 6) {
                Circle()
                    .fill(engineDotColor)
                    .frame(width: 7, height: 7)
                Text("↓ \(DisplayFormatter.speed(bytesPerSecond: coordinator.activeSpeeds.down))")
                    .monospacedDigit()
                Text("↑ \(DisplayFormatter.speed(bytesPerSecond: coordinator.activeSpeeds.up))")
                    .monospacedDigit()
                Spacer()
                Text(engineStateText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .font(.caption)

            Divider()

            // 进行中任务
            if activeTasks.isEmpty {
                Text("没有进行中的任务")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(activeTasks.prefix(6)) { torrent in
                    HStack(spacing: 6) {
                        Text(torrent.name)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(DisplayFormatter.percent(torrent.progress))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if activeTasks.count > 6 {
                    Text("还有 \(activeTasks.count - 6) 个…")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Divider()

            // 快速添加磁力链接
            HStack(spacing: 6) {
                TextField("magnet 链接…", text: $magnetText)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .onSubmit(submitMagnet)
                Button("添加") { submitMagnet() }
                    .controlSize(.small)
                    .disabled(!isMagnetTextValid)
            }

            Button("打开 MagnetMac") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(width: 320)
    }

    // MARK: - 派生状态

    private var isMagnetTextValid: Bool {
        let trimmed = magnetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if case .success = MagnetLink.parse(trimmed) { return true }
        return false
    }

    private var engineDotColor: Color {
        switch coordinator.engineState {
        case .running: return .green
        case .starting, .restarting: return .orange
        case .failed: return .red
        default: return .gray
        }
    }

    private var engineStateText: String {
        switch coordinator.engineState {
        case .stopped: return "引擎未运行"
        case .starting: return "启动中…"
        case .running: return "运行中"
        case .stopping: return "停止中…"
        case .restarting(let attempt): return "重启中(\(attempt))"
        case .failed: return "失败"
        }
    }

    private func submitMagnet() {
        let trimmed = magnetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard case .success = MagnetLink.parse(trimmed) else { return }
        magnetText = ""
        Task { await coordinator.addMagnet(trimmed) }
    }
}

/// 菜单栏 label：图标 + 当前下载速度（有活动时显示）
struct MenuBarLabelView: View {
    @Environment(EngineCoordinator.self) private var coordinator

    var body: some View {
        let speeds = coordinator.activeSpeeds
        HStack(spacing: 3) {
            Image(systemName: "arrow.down.circle.fill")
            if speeds.down > 0 || speeds.up > 0 {
                Text(shortSpeed(speeds.down))
                    .font(.caption2)
                    .monospacedDigit()
            }
        }
    }

    /// 紧凑速度文案：如 "5.2M" / "820K"
    private func shortSpeed(_ bytesPerSecond: Int) -> String {
        guard bytesPerSecond > 0 else { return "0" }
        let mb = Double(bytesPerSecond) / 1_000_000
        if mb >= 1 {
            return String(format: "%.1fM", mb)
        }
        let kb = Double(bytesPerSecond) / 1000
        return String(format: "%.0fK", kb)
    }
}

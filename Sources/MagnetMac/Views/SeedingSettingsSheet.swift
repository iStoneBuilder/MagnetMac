import SwiftUI
import MagnetMacCore

/// 单任务做种设置：做种率目标（达到后引擎自动停止做种）
struct SeedingSettingsSheet: View {
    let torrent: TorrentItem
    @Environment(EngineCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss

    @State private var enabled: Bool
    @State private var ratioText: String

    init(torrent: TorrentItem) {
        self.torrent = torrent
        _enabled = State(initialValue: torrent.seedRatioMode == 1)
        _ratioText = State(initialValue: String(format: "%.1f", torrent.seedRatioLimit ?? 2.0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("做种设置")
                .font(.headline)
            Text(torrent.name)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Toggle("达到做种率目标后自动停止做种", isOn: $enabled)

            HStack {
                Text("目标做种率")
                TextField("做种率", text: $ratioText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                    .disabled(!enabled)
                Text("（1.0 = 上传量达到下载量 1 倍）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!enabled)

            Text("本机默认策略为禁止做种（完成后引擎自动停止）。开启此设置会为该任务做例外，会话内生效。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if torrent.status == .seeding {
                Text("当前：做种率 \(torrent.uploadRatio.map { String(format: "%.2f", $0) } ?? "—") · 已做种 \(DisplayFormatter.eta(seconds: torrent.seedingSeconds))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func save() {
        let normalized = ratioText.replacingOccurrences(of: ",", with: ".")
        let limit = Double(normalized) ?? 2.0
        Task {
            await coordinator.setSeedRatio(id: torrent.id, limit: max(limit, 0), enabled: enabled)
            dismiss()
        }
    }
}

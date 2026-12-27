import SwiftUI
import MagnetMacCore

/// 下载任务行：名称、状态、进度、速度、peer 数、大小、ETA
struct TorrentRowView: View {
    let torrent: TorrentItem

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(torrent.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                StatusBadge(status: torrent.status)
            }

            if torrent.hasMetadata {
                HStack(spacing: 10) {
                    ProgressView(value: torrent.progress)
                        .frame(width: 200)
                    Text(DisplayFormatter.percent(torrent.progress))
                        .monospacedDigit()
                        .frame(width: 54, alignment: .leading)
                    statsStrip
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView(value: torrent.metadataProgress ?? 0)
                        .frame(width: 200)
                    Text("获取元数据…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !torrent.errorString.isEmpty {
                Text(torrent.errorString)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }

            // 做种中：做种率 / 做种时长 / 目标
            if torrent.status == .seeding {
                HStack(spacing: 12) {
                    Label(torrent.uploadRatio.map { String(format: "做种率 %.2f", $0) } ?? "做种率 —",
                          systemImage: "arrow.up.arrow.down")
                    Label("已做种 \(DisplayFormatter.eta(seconds: torrent.seedingSeconds))",
                          systemImage: "clock")
                    if torrent.seedRatioMode == 1, let limit = torrent.seedRatioLimit {
                        Text("目标 \(String(format: "%.1f", limit))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private var statsStrip: some View {
        HStack(spacing: 12) {
            Label(DisplayFormatter.speed(bytesPerSecond: torrent.rateDownload), systemImage: "arrow.down")
            Label(DisplayFormatter.speed(bytesPerSecond: torrent.rateUpload), systemImage: "arrow.up")
            Label("\(torrent.peersConnected)", systemImage: "person.2")
                .help("已连接 peer 数（从我们下载：\(torrent.peersSendingToUs)，传给我们：\(torrent.peersGettingFromUs)）")
            if torrent.sizeTotal > 0 {
                Text(DisplayFormatter.size(bytes: torrent.sizeTotal))
            }
            if torrent.status.isActive, let eta = torrent.etaSeconds {
                Text("剩余 \(DisplayFormatter.eta(seconds: eta))")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// 状态徽标
struct StatusBadge: View {
    let status: TorrentStatus

    var body: some View {
        Text(status.displayName)
            .font(.caption2)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.16), in: Capsule())
            .foregroundStyle(tint)
    }

    private var tint: Color {
        switch status {
        case .downloading: return .blue
        case .seeding: return .green
        case .checking, .checkWait: return .orange
        case .downloadWait, .seedWait: return .secondary
        case .stopped: return .gray
        }
    }
}

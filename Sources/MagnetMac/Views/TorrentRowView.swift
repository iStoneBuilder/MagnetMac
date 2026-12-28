import SwiftUI
import MagnetMacCore

/// 下载任务行（统一模型）：名称、类型徽章、状态、进度、速度、大小、ETA
/// BT 与直链混排同一列表，靠徽章/图标区分
struct TorrentRowView: View {
    @Environment(EngineCoordinator.self) private var coordinator
    let unified: UnifiedDownload
    /// 行内删除按钮回调（ContentView 负责确认弹窗）
    var onDelete: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: unified.kindLabel == "直链" ? "link" : "antenna.radiowaves.left.and.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                KindBadge(label: unified.kindLabel)
                // 双键查缓存：先名称后 info-hash（元数据重命名后名称变、hash 不变）
                let hashKey: String? = {
                    if case .bt(let torrent) = unified { return torrent.hashString }
                    return nil
                }()
                let translated = coordinator.titleTranslationCache[unified.name]
                    ?? hashKey.flatMap { coordinator.titleTranslationCache[$0] }
                Text(translated ?? unified.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(translated != nil ? "原文：\(unified.name)" : unified.name)
                Spacer(minLength: 8)
                StatusBadge(display: unified.displayStatus)
                if case .bt(let torrent) = unified, coordinator.stalledIDs.contains(torrent.id) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .help("停滞：长时间无 peer，已尝试自动重新 announce")
                }
                if let onDelete {
                    Button(role: .destructive, action: onDelete) {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("从列表删除该任务")
                }
            }

            switch unified {
            case .bt(let torrent):
                btBody(torrent)
            case .direct(let item):
                directBody(item)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func btBody(_ torrent: TorrentItem) -> some View {
        if torrent.hasMetadata {
            HStack(spacing: 10) {
                ProgressView(value: torrent.progress)
                    .frame(width: 200)
                Text(DisplayFormatter.percent(torrent.progress))
                    .monospacedDigit()
                    .frame(width: 54, alignment: .leading)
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

    @ViewBuilder
    private func directBody(_ item: HTTPDownloadItem) -> some View {
        HStack(spacing: 10) {
            ProgressView(value: item.progress)
                .frame(width: 200)
            Text(DisplayFormatter.percent(item.progress))
                .monospacedDigit()
                .frame(width: 54, alignment: .leading)
            HStack(spacing: 12) {
                if item.state == .running && item.speedBytesPerSec > 0 {
                    Label(DisplayFormatter.speed(bytesPerSecond: Int(item.speedBytesPerSec)),
                          systemImage: "arrow.down")
                }
                if item.totalBytes > 0 {
                    Text(DisplayFormatter.size(bytes: Int(item.totalBytes)))
                }
                if item.state == .running, let remaining = item.remainingSeconds {
                    Text("剩余 \(DisplayFormatter.eta(seconds: Int(remaining)))")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        if !item.errorString.isEmpty {
            Text(item.errorString)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(1)
        }
    }
}

/// 类型徽章：BT / 直链
struct KindBadge: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .foregroundStyle(Color.accentColor)
    }
}

/// 状态徽标（展示状态口径，见 TorrentDisplayStatus）
struct StatusBadge: View {
    let display: TorrentDisplayStatus

    var body: some View {
        Text(display.displayName)
            .font(.caption2)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.16), in: Capsule())
            .foregroundStyle(tint)
    }

    private var tint: Color {
        switch display {
        case .downloading: return .blue
        case .seeding: return .mint
        case .completed: return .green
        case .checking: return .orange
        case .waiting, .paused: return .secondary
        case .error: return .red
        }
    }
}

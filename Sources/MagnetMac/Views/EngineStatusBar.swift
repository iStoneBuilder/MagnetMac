import SwiftUI
import MagnetMacCore

/// 列表顶部状态条：引擎状态 + 会话统计 + 错误提示
struct EngineStatusBar: View {
    @Environment(EngineCoordinator.self) private var coordinator

    var body: some View {
        VStack(spacing: 0) {
            statusBarRow
            if let error = coordinator.lastError, !error.isEmpty {
                errorBanner(error)
            }
        }
    }

    @ViewBuilder
    private var statusBarRow: some View {
        HStack(spacing: 8) {
            switch coordinator.engineState {
            case .stopped:
                Text("引擎未运行")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("启动引擎") {
                    Task { await coordinator.restartEngine() }
                }
                .controlSize(.small)

            case .starting:
                ProgressView()
                    .controlSize(.small)
                Text("正在启动下载引擎…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()

            case .running(let port):
                Circle()
                    .fill(.green)
                    .frame(width: 7, height: 7)
                Text("引擎运行中 · RPC 端口 \(port)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let stats = coordinator.sessionStats {
                    Text("· 本次会话 下载 \(DisplayFormatter.size(bytes: stats.downloadedBytes)) / 上传 \(DisplayFormatter.size(bytes: stats.uploadedBytes))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer()

            case .restarting(let attempt):
                ProgressView()
                    .controlSize(.small)
                Text("引擎意外退出，正在自动重启（第 \(attempt) 次）…")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Spacer()

            case .stopping:
                Text("正在停止引擎…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()

            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("重试") {
                    Task { await coordinator.restartEngine() }
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.1))
    }
}

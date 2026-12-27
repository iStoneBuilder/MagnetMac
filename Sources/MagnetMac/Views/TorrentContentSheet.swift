import SwiftUI
import AppKit
import MagnetMacCore

/// 任务内容面板：查看任务内文件清单、定位文件、打开保存目录
struct TorrentContentSheet: View {
    let torrent: TorrentItem
    @Environment(EngineCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 660, height: 460)
        .task {
            await coordinator.loadContent(for: torrent.id)
        }
    }

    // MARK: 组件

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder")
                .foregroundStyle(.secondary)
            Text(torrent.name)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            if torrent.progress >= 0.999 {
                Text("已完成")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.16), in: Capsule())
                    .foregroundStyle(.green)
            }
            Spacer()
            Button {
                Task { await coordinator.loadContent(for: torrent.id) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("刷新文件列表")
        }
        .padding()
    }

    @ViewBuilder
    private var content: some View {
        if coordinator.isLoadingContent {
            VStack {
                Spacer()
                ProgressView()
                Spacer()
            }
        } else if let error = coordinator.contentError {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        } else if coordinator.contentFiles.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                Text("没有文件信息（元数据未就绪或任务为空）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        } else {
            List(coordinator.contentFiles) { file in
                fileRow(file)
                    .contextMenu {
                        Button("在 Finder 中显示") {
                            reveal(file)
                        }
                        Divider()
                        Button(file.wanted ? "已勾选下载" : "未勾选下载") {}
                            .disabled(true)
                    }
            }
            .listStyle(.inset)
        }
    }

    private func fileRow(_ file: TorrentFileItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: file.depth > 0 ? "folder" : "doc")
                .foregroundStyle(.secondary)
                .padding(.leading, CGFloat(min(file.depth, 4)) * 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 8) {
                    Text(DisplayFormatter.size(bytes: file.size))
                        .monospacedDigit()
                    if file.isComplete {
                        Text("已完成")
                            .foregroundStyle(.green)
                    } else if file.progress > 0 {
                        Text("\(Int(file.progress * 100))%")
                    }
                    if !file.wanted {
                        Text("未勾选")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button("定位") {
                reveal(file)
            }
            .controlSize(.small)
            .disabled(file.size == 0)
        }
        .padding(.vertical, 2)
    }

    private var footer: some View {
        HStack {
            Text("共 \(coordinator.contentFiles.count) 个文件")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("打开保存目录") {
                guard !torrent.downloadDir.isEmpty else { return }
                NSWorkspace.shared.open(URL(fileURLWithPath: torrent.downloadDir))
            }
            Button("关闭") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding()
    }

    // MARK: 动作

    private func reveal(_ file: TorrentFileItem) {
        let url = URL(fileURLWithPath: file.absolutePath(in: torrent.downloadDir))
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

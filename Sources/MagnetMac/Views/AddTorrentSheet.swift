import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MagnetMacCore

/// 添加任务面板：粘贴磁力链接 / 选择 .torrent 文件
struct AddTorrentSheet: View {
    @Environment(EngineCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @State private var magnetText = ""
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加下载任务")
                .font(.headline)

            Text("粘贴磁力链接（magnet:?xt=...）：")
                .font(.subheadline)
            TextField("magnet:?xt=urn:btih:…", text: $magnetText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submitMagnet)

            if let validationError {
                Label(validationError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("选择 .torrent 文件…") {
                    pickTorrentFile()
                }
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("添加") {
                    submitMagnet()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(magnetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private func submitMagnet() {
        let text = magnetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        switch MagnetLink.parse(text) {
        case .success:
            validationError = nil
            Task {
                await coordinator.addMagnet(text)
                dismiss()
            }
        case .failure(let err):
            validationError = "磁力链接无效：\(err.reason)"
        }
    }

    private func pickTorrentFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if let torrentType = UTType(filenameExtension: "torrent") {
            panel.allowedContentTypes = [torrentType]
        }
        // UTType 解析失败时不限制类型（用户自选的文件仍会被当作 .torrent 处理，
        // 引擎侧解析失败会经 torrent-add 报错）
        panel.begin { response in
            guard response == .OK else { return }
            let urls = panel.urls
            dismiss()
            for url in urls {
                Task { await coordinator.addTorrentFile(url) }
            }
        }
    }
}

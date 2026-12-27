import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MagnetMacCore

/// 添加任务面板：同一入口粘贴 磁力链接 / http(s) 直链 / .torrent 路径，自动识别类型
struct AddTorrentSheet: View {
    @Environment(EngineCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @State private var magnetText = ""
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加下载任务")
                .font(.headline)

            Text("粘贴磁力链接（magnet:?xt=…）、http(s) 直链，或 .torrent 文件路径：")
                .font(.subheadline)
            TextField("magnet:?… / https://… / /path/to/file.torrent", text: $magnetText)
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
        // 自动识别类型：磁力 / 直链 / .torrent 路径
        guard let kind = AddSourceDetector.detect(text) else {
            validationError = "无法识别的链接类型（支持 magnet:? / http(s):// / .torrent 路径）"
            return
        }
        validationError = nil
        Task {
            switch kind {
            case .magnet:
                let result = await MagnetLink.parse(text)
                if case .failure(let err) = result {
                    validationError = "磁力链接无效：\(err.reason)"
                    return
                }
                await coordinator.addMagnet(text)
            case .directURL:
                coordinator.addDirect(urlString: text)
            case .torrentFile:
                await coordinator.addTorrentFile(URL(fileURLWithPath: text))
            }
            dismiss()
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

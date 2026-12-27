import Foundation
import MagnetMacCore

/// 直链下载 + 统一列表动作（BT/直链混排）
extension EngineCoordinator {
    /// 统一列表：BT 与直链混排（BT 在前、直链在后，各自保持快照顺序）
    var unifiedTorrents: [UnifiedDownload] {
        torrents.map(UnifiedDownload.bt) + directTasks.map(UnifiedDownload.direct)
    }

    /// 添加窗统一入口：自动识别 磁力 / http(s) 直链 / .torrent 路径
    @discardableResult
    func addSource(_ text: String) async -> AddSourceKind? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let kind = AddSourceDetector.detect(trimmed) else { return nil }
        switch kind {
        case .magnet:
            await addMagnet(trimmed)
        case .directURL:
            if directManager.add(urlString: trimmed) == nil {
                lastError = "直链 URL 无效（仅支持 http/https）"
            }
        case .torrentFile:
            await addTorrentFile(URL(fileURLWithPath: trimmed))
        }
        return kind
    }

    /// 添加直链任务（添加窗/协议入口共用）
    func addDirect(urlString: String) {
        if directManager.add(urlString: urlString) == nil {
            lastError = "直链 URL 无效（仅支持 http/https）"
        }
    }

    private func splitIds(_ ids: [String]) -> (bt: [Int], direct: [String]) {
        var bt: [Int] = []
        var direct: [String] = []
        for id in ids {
            if id.hasPrefix("bt-") {
                if let n = Int(id.dropFirst(3)) { bt.append(n) }
            } else if id.hasPrefix("direct-") {
                direct.append(String(id.dropFirst(7)))
            }
        }
        return (bt, direct)
    }

    func pauseUnified(_ ids: [String]) async {
        let parts = splitIds(ids)
        if !parts.bt.isEmpty { await pause(parts.bt) }
        parts.direct.forEach { directManager.pause($0) }
    }

    func resumeUnified(_ ids: [String]) async {
        let parts = splitIds(ids)
        if !parts.bt.isEmpty { await resume(parts.bt) }
        parts.direct.forEach { directManager.resume($0) }
    }

    /// 统一删除：BT 走引擎 torrent-remove；直链走下载器（可选连文件删除）
    func removeUnified(_ ids: [String], deleteFiles: Bool) async {
        let parts = splitIds(ids)
        if !parts.bt.isEmpty { await remove(parts.bt, deleteFiles: deleteFiles) }
        if !parts.direct.isEmpty { directManager.remove(parts.direct, deleteFiles: deleteFiles) }
    }

    /// 直链任务按 id 查（视图操作前校验）
    func directItem(_ id: String) -> HTTPDownloadItem? {
        directTasks.first { $0.id == id }
    }
}

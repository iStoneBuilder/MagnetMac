import Foundation

/// 添加任务的参数：磁力链接 / .torrent 数据 / .torrent 文件路径，三选一
public struct AddTorrentParams: Sendable {
    /// 任务来源
    public enum Source: Sendable {
        /// 磁力链接原文（magnet:?xt=...），原样传给引擎
        case magnet(String)
        /// .torrent 文件内容（引擎侧做 base64 后提交）
        case torrentData(Data)
        /// 本地 .torrent 文件路径
        case torrentFile(URL)
    }

    public var source: Source
    /// 下载目录；nil 表示用会话默认目录
    public var downloadDir: String?
    /// 是否暂停添加（true = 添加后不立即开始）
    public var paused: Bool

    public init(source: Source, downloadDir: String? = nil, paused: Bool = false) {
        self.source = source
        self.downloadDir = downloadDir
        self.paused = paused
    }

    public static func magnet(_ link: String, downloadDir: String? = nil, paused: Bool = false) -> AddTorrentParams {
        AddTorrentParams(source: .magnet(link), downloadDir: downloadDir, paused: paused)
    }

    public static func torrent(_ data: Data, downloadDir: String? = nil, paused: Bool = false) -> AddTorrentParams {
        AddTorrentParams(source: .torrentData(data), downloadDir: downloadDir, paused: paused)
    }

    public static func torrentFile(_ url: URL, downloadDir: String? = nil, paused: Bool = false) -> AddTorrentParams {
        AddTorrentParams(source: .torrentFile(url), downloadDir: downloadDir, paused: paused)
    }
}

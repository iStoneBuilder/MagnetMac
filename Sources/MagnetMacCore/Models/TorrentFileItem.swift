import Foundation

/// 任务内单个文件（对应 RPC torrent-get 的 files / fileStats 字段）
public struct TorrentFileItem: Identifiable, Sendable, Equatable {
    /// 文件索引（RPC files 数组下标）
    public let index: Int
    /// 相对路径（含目录层级，分隔符 /）
    public let name: String
    /// 文件大小（字节）
    public let size: Int
    /// 已下载字节
    public let completedBytes: Int
    /// 是否勾选下载（wanted）
    public let wanted: Bool

    public init(index: Int, name: String, size: Int, completedBytes: Int, wanted: Bool) {
        self.index = index
        self.name = name
        self.size = size
        self.completedBytes = completedBytes
        self.wanted = wanted
    }

    public var id: Int { index }

    /// 目录层级深度（用于树形缩进）
    public var depth: Int {
        max(name.split(separator: "/", omittingEmptySubsequences: true).count - 1, 0)
    }

    /// 末段文件名
    public var displayName: String {
        if let slash = name.lastIndex(of: "/") {
            return String(name[name.index(after: slash)...])
        }
        return name
    }

    /// 完成比例 0...1
    public var progress: Double {
        guard size > 0 else { return 0 }
        return min(Double(completedBytes) / Double(size), 1)
    }

    public var isComplete: Bool { size > 0 && completedBytes >= size }

    /// 绝对路径（保存目录 + 相对路径）
    public func absolutePath(in downloadDir: String) -> String {
        guard !downloadDir.isEmpty else { return name }
        return downloadDir.hasSuffix("/") ? downloadDir + name : downloadDir + "/" + name
    }
}

extension TorrentFileItem {
    /// 从 torrent-get 返回的单个任务字典解析文件列表（files + fileStats 按下标合并）
    public static func parse(torrentRaw: [String: Any]) -> [TorrentFileItem] {
        guard let files = torrentRaw["files"] as? [[String: Any]] else { return [] }
        let stats = (torrentRaw["fileStats"] as? [[String: Any]]) ?? []

        return files.enumerated().compactMap { index, entry in
            guard let name = entry["name"] as? String else { return nil }
            let size = (entry["length"] as? NSNumber)?.intValue ?? 0
            let completed = (entry["bytesCompleted"] as? NSNumber)?.intValue ?? 0
            let wanted: Bool
            if index < stats.count, let statWanted = stats[index]["wanted"] as? NSNumber {
                wanted = statWanted.boolValue
            } else {
                wanted = true
            }
            return TorrentFileItem(
                index: index,
                name: name,
                size: size,
                completedBytes: completed,
                wanted: wanted
            )
        }
    }
}

/// 任务列表筛选（UI 与纯逻辑分离，便于测试）
public enum TorrentListFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case active
    case seeding
    case completed

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部"
        case .active: return "下载中"
        case .seeding: return "做种中"
        case .completed: return "已完成"
        }
    }

    public func matches(_ item: TorrentItem) -> Bool {
        switch self {
        case .all:
            return true
        case .active:
            switch item.status {
            case .checking, .checkWait, .downloading, .downloadWait:
                return true
            default:
                return false
            }
        case .seeding:
            return item.status == .seeding
        case .completed:
            return item.progress >= 0.999
        }
    }
}

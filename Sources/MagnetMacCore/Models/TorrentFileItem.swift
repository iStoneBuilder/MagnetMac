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
///
/// 注意：按用户本机策略「不允许做种」，筛选只保留 下载中 / 已完成 两档；
/// 完成的任务会被引擎自动停止做种（seedRatioLimit=0），不再出现「做种中」视图。
public enum TorrentListFilter: String, CaseIterable, Identifiable, Sendable {
    case active
    case completed

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .active: return "下载中"
        case .completed: return "已完成"
        }
    }

    public func matches(_ item: TorrentItem) -> Bool {
        switch self {
        case .active:
            // 「下载中」= 工作视图：未完成任务（含已暂停，便于恢复）
            guard item.progress < 0.999 else { return false }
            switch item.status {
            case .checking, .checkWait, .downloading, .downloadWait, .stopped:
                return true
            case .seeding, .seedWait:
                return false
            }
        case .completed:
            return item.progress >= 0.999
        }
    }
}

/// 本机禁做种策略的纯判定逻辑
public enum SeedPolicy {
    /// 任务是否应被施加「禁止做种」策略：
    /// 正在做种且尚未配置为「模式 1 + 目标 0」（引擎在该配置下会立即停止做种）
    public static func requiresNoSeed(item: TorrentItem) -> Bool {
        item.status == .seeding && !(item.seedRatioMode == 1 && item.seedRatioLimit == 0)
    }

    /// 施加策略的 RPC 参数（seedRatioMode=1 + seedRatioLimit=0；实测引擎立即停止做种）
    public static let noSeedLimit: Double = 0
}

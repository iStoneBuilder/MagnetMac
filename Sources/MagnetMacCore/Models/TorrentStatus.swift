import Foundation

/// 下载任务状态（映射 transmission RPC 的 status 整数值）
public enum TorrentStatus: Int, Sendable, Codable, CaseIterable {
    case stopped = 0        // 用户暂停
    case checkWait = 1      // 排队等待校验
    case checking = 2       // 校验中
    case downloadWait = 3   // 排队等待下载
    case downloading = 4    // 下载中
    case seedWait = 5       // 排队等待做种
    case seeding = 6        // 做种中

    /// 中文展示名
    public var displayName: String {
        switch self {
        case .stopped: return "已暂停"
        case .checkWait: return "等待校验"
        case .checking: return "校验中"
        case .downloadWait: return "等待下载"
        case .downloading: return "下载中"
        case .seedWait: return "等待做种"
        case .seeding: return "做种中"
        }
    }

    /// 是否处于用户暂停状态
    public var isPaused: Bool { self == .stopped }

    /// 是否正在传输或校验
    public var isActive: Bool {
        switch self {
        case .checking, .downloading, .seeding: return true
        default: return false
        }
    }
}

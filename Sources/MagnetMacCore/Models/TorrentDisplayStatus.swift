import Foundation

/// 列表展示状态：把引擎 status + 完成度 + 错误收敛成一档互斥的 UI 文案。
///
/// 背景（用户反馈）：禁做种策略会让已完成任务进入 status=0（引擎停止），
/// 旧实现把 status 0 一律显示为「已暂停」，导致「已完成」列表里出现
/// 100% 却标「已暂停」的误导行。展示状态按以下优先级收敛：
/// 错误 > 已完成（做种中/已完成） > 下载中/校验/等待/做种/已暂停。
public enum TorrentDisplayStatus: Sendable, Equatable {
    case downloading
    case checking
    case waiting
    case seeding
    case completed
    case paused
    case error

    public var displayName: String {
        switch self {
        case .downloading: return "下载中"
        case .checking: return "校验中"
        case .waiting: return "等待中"
        case .seeding: return "做种中"
        case .completed: return "已完成"
        case .paused: return "已暂停"
        case .error: return "错误"
        }
    }

    public static func resolve(_ item: TorrentItem) -> TorrentDisplayStatus {
        // 错误优先：引擎报错时无论完成度都标错误
        if item.errorCode != 0 || !item.errorString.isEmpty {
            return .error
        }
        // 已完成（progress ≈ 1）：做种中或已完成；不再误显「已暂停」
        if item.progress >= 0.999 {
            return item.status == .seeding ? .seeding : .completed
        }
        switch item.status {
        case .downloading:
            return .downloading
        case .checking, .checkWait:
            return .checking
        case .downloadWait:
            return .waiting
        case .seeding, .seedWait:
            return .seeding
        case .stopped:
            return .paused
        }
    }
}

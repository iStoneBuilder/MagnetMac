import Foundation

/// 队列移动方向（对应 RPC queue-move-* 方法）
public enum QueueDirection: String, Sendable, CaseIterable {
    case top = "queue-move-top"
    case up = "queue-move-up"
    case down = "queue-move-down"
    case bottom = "queue-move-bottom"

    public var displayName: String {
        switch self {
        case .top: return "移到顶部"
        case .up: return "上移"
        case .down: return "下移"
        case .bottom: return "移到底部"
        }
    }
}

/// 定时调度执行器：窗口内暂停全部运行中任务，窗口外恢复之前自动暂停的任务。
///
/// - 依赖 `TorrentEngine` 协议（测试可注入 Mock）
/// - `tick(now:)` 边沿触发：只在「进入/离开窗口」状态切换时动作，平时空转
/// - 只恢复「自己暂停过且仍存在」的任务，不动用户手动暂停的任务
public actor ScheduleScheduler {
    /// 当前状态
    public enum State: Equatable, Sendable {
        case idle
        /// 窗口生效中：pausedIDs 为本调度器自动暂停、待恢复的任务
        case active(pausedIDs: [Int])
    }

    public private(set) var state: State = .idle

    private let engine: TorrentEngine
    private var rule: ScheduleRule
    private let calendar: Calendar

    public init(engine: TorrentEngine, rule: ScheduleRule = .nightlyDefault, calendar: Calendar = .current) {
        self.engine = engine
        self.rule = rule
        self.calendar = calendar
    }

    /// 更新规则（设置页改动时调用）。
    /// 不在此处立即评估：评估统一由协调器的周期 tick（带可注入时间）完成，
    /// 保证行为确定、可测试；最多延迟一个轮询周期（~1.5s）生效。
    public func updateRule(_ rule: ScheduleRule) async {
        self.rule = rule
    }

    /// 周期调用（协调器轮询循环内）；按当前时刻评估进/出窗口
    public func tick(now: Date) async {
        let inWindow = rule.isWithinWindow(at: now, calendar: calendar)

        switch state {
        case .idle:
            guard inWindow else { return }
            await enterWindow()
        case .active(let pausedIDs):
            guard !inWindow else { return }
            await exitWindow(previouslyPaused: pausedIDs)
        }
    }

    private func enterWindow() async {
        // 只暂停「正在运行/传输」的任务；用户已暂停的不动
        guard let torrents = try? await engine.torrents() else { return }
        let runningIDs = torrents.filter { !$0.status.isPaused }.map(\.id)
        guard !runningIDs.isEmpty else {
            // 没有运行中任务也进入 active 状态（窗口内新启动的任务由下轮 tick 处理？
            // 不——下轮 tick 在 active 状态不会动作。故此处直接保持 idle 更简单：
            // 窗口内无任务可暂停时无需状态切换）
            return
        }
        for id in runningIDs {
            try? await engine.pauseTorrent(id: id)
        }
        state = .active(pausedIDs: runningIDs)
    }

    private func exitWindow(previouslyPaused: [Int]) async {
        guard let torrents = try? await engine.torrents() else {
            state = .idle
            return
        }
        let existingIDs = Set(torrents.map(\.id))
        for id in previouslyPaused where existingIDs.contains(id) {
            // 只恢复仍处于暂停状态的任务（用户中途手动启动的不动）
            if let torrent = torrents.first(where: { $0.id == id }), torrent.status.isPaused {
                try? await engine.resumeTorrent(id: id)
            }
        }
        state = .idle
    }

    /// 窗口当前是否生效（供 UI 显示提示）
    public func isCurrentlyActive() async -> Bool {
        if case .active = state { return true }
        return false
    }
}

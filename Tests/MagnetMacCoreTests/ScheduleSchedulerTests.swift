import XCTest
@testable import MagnetMacCore

/// 测试用引擎替身：记录调用、可控任务列表
final class MockEngine: TorrentEngine, @unchecked Sendable {
    var torrents: [TorrentItem] = []
    private(set) var pausedIDs: Set<Int> = []
    private(set) var resumedIDs: Set<Int> = []
    private(set) var moved: [(id: Int, direction: QueueDirection)] = []
    private(set) var seedRatioCalls: [(id: Int, limit: Double, enabled: Bool)] = []

    func currentState() async -> EngineState { .running(rpcPort: 1) }
    func start(config: EngineConfig) async throws {}
    func stop() async {}
    func addTorrent(_ params: AddTorrentParams) async throws -> Int { 1 }
    func removeTorrent(id: Int, deleteFiles: Bool) async throws {}
    func pauseTorrent(id: Int) async throws {
        pausedIDs.insert(id)
        if let idx = torrents.firstIndex(where: { $0.id == id }) {
            torrents[idx].status = .stopped
        }
    }
    func resumeTorrent(id: Int) async throws {
        resumedIDs.insert(id)
        pausedIDs.remove(id)
        if let idx = torrents.firstIndex(where: { $0.id == id }) {
            torrents[idx].status = .downloading
        }
    }
    func setTorrentDownloadDir(id: Int, dir: String) async throws {}
    func moveTorrent(id: Int, direction: QueueDirection) async throws { moved.append((id, direction)) }
    func setSeedRatio(id: Int, limit: Double, enabled: Bool) async throws {
        seedRatioCalls.append((id, limit, enabled))
    }
    func torrentFiles(id: Int) async throws -> [TorrentFileItem] { [] }
    func torrents() async throws -> [TorrentItem] { torrents }
    func sessionSettings() async throws -> SessionSettings { SessionSettings() }
    func updateSessionSettings(_ settings: SessionSettings) async throws {}
    func sessionStats() async throws -> SessionStats { SessionStats() }
    func daemonPID() async -> Int32? { nil }
}

final class ScheduleSchedulerTests: XCTestCase {
    private func date(hour: Int, minute: Int) -> Date {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 27 // 周日
        comps.hour = hour
        comps.minute = minute
        return Calendar.current.date(from: comps)!
    }

    private func item(id: Int, paused: Bool) -> TorrentItem {
        TorrentItem(
            id: id,
            name: "task-\(id)",
            status: paused ? .stopped : .downloading
        )
    }

    func testEnterWindowPausesRunningOnly() async {
        let mock = MockEngine()
        mock.torrents = [item(id: 1, paused: false), item(id: 2, paused: true), item(id: 3, paused: false)]
        let scheduler = ScheduleScheduler(
            engine: mock,
            rule: ScheduleRule(enabled: true, beginMinutes: 0, endMinutes: 24 * 60 - 1, daysOfWeek: 127)
        )

        await scheduler.tick(now: date(hour: 12, minute: 0))

        XCTAssertEqual(mock.pausedIDs, [1, 3])          // 只暂停运行中的
        XCTAssertEqual(mock.resumedIDs, [])
        let active = await scheduler.isCurrentlyActive()
        XCTAssertTrue(active)
    }

    func testReenterWindowDoesNotDoublePause() async {
        let mock = MockEngine()
        mock.torrents = [item(id: 1, paused: false)]
        let scheduler = ScheduleScheduler(
            engine: mock,
            rule: ScheduleRule(enabled: true, beginMinutes: 0, endMinutes: 24 * 60 - 1, daysOfWeek: 127)
        )
        await scheduler.tick(now: date(hour: 1, minute: 0))
        await scheduler.tick(now: date(hour: 2, minute: 0))
        XCTAssertEqual(mock.pausedIDs, [1])
    }

    func testExitWindowResumesOnlyAutoPaused() async {
        let mock = MockEngine()
        mock.torrents = [item(id: 1, paused: false), item(id: 2, paused: true)]
        let scheduler = ScheduleScheduler(
            engine: mock,
            rule: ScheduleRule(enabled: true, beginMinutes: 0, endMinutes: 0, daysOfWeek: 127) // begin==end 永不命中? 0<=0 → 窗口 [0,0) 空
        )
        // 先进入窗口（用另一个规则）
        let inWindow = ScheduleScheduler(
            engine: mock,
            rule: ScheduleRule(enabled: true, beginMinutes: 10 * 60, endMinutes: 11 * 60, daysOfWeek: 127)
        )
        _ = inWindow
        await scheduler.tick(now: date(hour: 12, minute: 0)) // 空窗口，不动作
        XCTAssertTrue(mock.pausedIDs.isEmpty)

        // 换规则进入窗口
        await scheduler.updateRule(ScheduleRule(enabled: true, beginMinutes: 10 * 60, endMinutes: 11 * 60, daysOfWeek: 127))
        await scheduler.tick(now: date(hour: 10, minute: 30))
        XCTAssertEqual(mock.pausedIDs, [1])

        // 用户在窗口内手动恢复了 1 号任务 → 退出窗口时不应再「恢复」它
        mock.torrents = [item(id: 1, paused: false), item(id: 2, paused: true)]
        await scheduler.updateRule(ScheduleRule(enabled: true, beginMinutes: 10 * 60, endMinutes: 11 * 60, daysOfWeek: 127))
        await scheduler.tick(now: date(hour: 11, minute: 30)) // 出窗
        XCTAssertEqual(mock.resumedIDs, []) // 1 号已自行恢复，无需动作
        XCTAssertFalse(mock.resumedIDs.contains(2)) // 2 号从未被本调度暂停过

        let active = await scheduler.isCurrentlyActive()
        XCTAssertFalse(active)
    }

    func testExitWindowResumesAutoPausedStillPaused() async {
        let mock = MockEngine()
        mock.torrents = [item(id: 1, paused: false)]
        let scheduler = ScheduleScheduler(
            engine: mock,
            rule: ScheduleRule(enabled: true, beginMinutes: 10 * 60, endMinutes: 11 * 60, daysOfWeek: 127)
        )
        await scheduler.tick(now: date(hour: 10, minute: 30))
        XCTAssertEqual(mock.pausedIDs, [1])
        // 出窗：任务仍处暂停 → 应恢复
        await scheduler.tick(now: date(hour: 12, minute: 0))
        XCTAssertEqual(mock.resumedIDs, [1])
        let active = await scheduler.isCurrentlyActive()
        XCTAssertFalse(active)
    }

    func testQueueDirectionAndSeedRatioReachMock() async {
        let mock = MockEngine()
        // 直接验证协议接线（moveTorrent/setSeedRatio 经引擎透传）
        try? await mock.moveTorrent(id: 5, direction: .top)
        try? await mock.setSeedRatio(id: 5, limit: 1.5, enabled: true)
        XCTAssertEqual(mock.moved.count, 1)
        XCTAssertEqual(mock.moved.first?.id, 5)
        XCTAssertEqual(mock.moved.first?.direction, .top)
        XCTAssertEqual(mock.seedRatioCalls.count, 1)
        XCTAssertEqual(mock.seedRatioCalls.first?.id, 5)
        XCTAssertEqual(mock.seedRatioCalls.first?.limit ?? -1, 1.5)
        XCTAssertEqual(mock.seedRatioCalls.first?.enabled, true)
    }
}

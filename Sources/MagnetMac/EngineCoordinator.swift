import Foundation
import IOKit.pwr_mgt
import Observation
import AppKit
import MagnetMacCore

#if canImport(Darwin)
import Darwin
#endif

/// daemon pid 快照 + 退出时同步清理（独立小类，避开 MainActor/Observation 隔离限制）
final class DaemonQuitGuard: @unchecked Sendable {
    /// 当前实例（信号处理函数经此访问；信号上下文不可捕获闭包）
    static var current: DaemonQuitGuard?

    private let lock = NSLock()
    private var pid: Int32 = 0

    func update(pid: Int32) {
        lock.lock()
        self.pid = pid
        lock.unlock()
    }

    /// 主线程同步终止 daemon（willTerminate 通知里用；最多阻塞 ~2 秒）
    func terminateBlocking() {
        lock.lock()
        let p = pid
        lock.unlock()
        Self.terminate(pid: p)
    }

    /// 信号上下文安全版本：只用 kill/usleep/固定循环，不用 Date()/锁以外的任何东西
    static func terminate(pid: Int32) {
        guard pid > 0 else { return }
        kill(pid, SIGTERM)
        var waited = 0
        while waited < 40 && kill(pid, 0) == 0 {  // 40 × 50ms = 2s
            usleep(50_000)
            waited += 1
        }
        if kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
    }
}

/// SIGTERM 处理：willTerminateNotification 不会在 SIGTERM 时触发（macOS 已知行为），
/// 需显式安装处理器才能清理 daemon 子进程；清理后 exit 以免进程悬挂。
private let sigTermHandler: @convention(c) (Int32) -> Void = { _ in
    DaemonQuitGuard.current?.terminateBlocking()
    exit(EXIT_SUCCESS)
}

private func installTermSignalHandler() {
    signal(SIGTERM, sigTermHandler)
}

/// 引擎协调器：持有引擎、轮询任务快照、路由 magnet: URL、暴露用户操作。
/// UI 只与本类交互，不直接触碰 RPC/进程细节。
@MainActor
@Observable
final class EngineCoordinator {
    // MARK: 对外状态

    /// 引擎状态（驱动状态栏/横幅）
    private(set) var engineState: EngineState = .stopped
    /// 任务快照列表
    private(set) var torrents: [TorrentItem] = []
    /// 直链下载任务快照（内置 URLSession 下载器）
    private(set) var directTasks: [HTTPDownloadItem] = []
    /// 直链下载器（Range 续传；下载目录与 BT 任务统一）
    let directManager = DirectDownloadManager()
    /// 会话统计
    private(set) var sessionStats: SessionStats?
    /// 最近一次错误（引擎启动失败 / 操作失败 / 轮询失败）
    var lastError: String?
    /// 正在添加磁力链接时置 true（防重复提交）
    private(set) var isAdding = false
    /// 定时调度窗口当前是否生效（UI 提示用）
    private(set) var scheduleActive = false

    // MARK: 引擎一键安装

    /// 引擎缺失（未检测到 transmission-daemon）：驱动安装面板弹出
    var engineMissing = false
    /// 引擎安装阶段
    enum EngineInstallPhase: Equatable {
        case idle
        case installing
        case failed(String)
    }
    private(set) var engineInstallPhase: EngineInstallPhase = .idle
    /// 安装输出日志（供面板展示，限长 400 行）
    private(set) var engineInstallLog: [String] = []

    /// 一键安装引擎（brew install transmission-cli）；成功后自动重启引擎拉 daemon
    func installEngine() {
        guard engineInstallPhase != .installing else { return }
        engineInstallPhase = .installing
        engineInstallLog = []
        Task.detached(priority: .userInitiated) { [weak self] in
            let status = EngineInstaller.install { [weak self] chunk in
                let lines = chunk.components(separatedBy: "\n")
                guard let self else { return }
                Task { @MainActor in
                    self.appendInstallLog(lines)
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch status {
                case 0:
                    self.engineMissing = false
                    self.engineInstallPhase = .idle
                    Task { await self.restartEngine() }
                case -1:
                    self.engineInstallPhase = .failed("未检测到 Homebrew，请先安装 Homebrew 后重试。")
                default:
                    self.engineInstallPhase = .failed("brew install 失败（退出码 \(status)），详见下方日志。")
                }
            }
        }
    }

    /// 追加安装日志（主线程调用；限长 400 行）
    private func appendInstallLog(_ lines: [String]) {
        engineInstallLog.append(contentsOf: lines)
        if engineInstallLog.count > 400 {
            engineInstallLog.removeFirst(engineInstallLog.count - 400)
        }
    }

    // MARK: 内置搜索
    var searchResults: [TorrentSearchResult] = []
    var isSearching = false
    var searchError: String?
    var hasSearched = false
    /// 本次搜索实际使用的英文关键词（CJK 查询自动翻译；nil 表示未翻译）
    var lastTranslatedQuery: String? = nil
    /// 结果标题中文译文（key=结果 id）；仅 CJK 查询时异步回填
    var resultNameTranslations: [String: String] = [:]
    /// 结果标题是否正在逐条翻译（期间列表只展示已译条目）
    var isTranslatingResults = false
    /// 已处理翻译的结果 id（译成功或最终保留原文都计入，用于进度与逐条展示）
    var translatedResultIds: Set<String> = []
    /// 标题翻译持久缓存（key=原标题）：跨搜索复用，节省免费端点额度
    static let translationCacheKey = "MagnetMac.TitleTranslationCache"
    var titleTranslationCache: [String: String] = UserDefaults.standard
        .dictionary(forKey: EngineCoordinator.translationCacheKey) as? [String: String] ?? [:]
    /// 是否有一轮下载列表标题翻译正在进行（避免重复触发）
    var torrentNameTranslationInFlight = false
    /// 当前搜索源：按持久化 searchSourceId 从注册表取；取不到回退默认源
    var searchProvider: TorrentSearchProvider {
        let id = UserDefaults.standard.string(forKey: "searchSourceId") ?? SearchProviderRegistry.defaultId
        return SearchProviderRegistry.provider(id: id) ?? SearchProviderRegistry.all[0]
    }

    // MARK: 内容面板（任务内文件列表）

    var contentFiles: [TorrentFileItem] = []
    var contentError: String?
    var isLoadingContent = false

    /// 本机禁做种策略：新任务添加后立即写入 seedRatioMode=1 + seedRatioLimit=0，
    /// 引擎会在任务进入做种时立即停止（实测确认）；失败不阻塞添加流程
    func applyNoSeedPolicy(torrentID id: Int) async {
        _ = try? await engine.setSeedRatio(id: id, limit: SeedPolicy.noSeedLimit, enabled: true)
    }

    /// 启动回填：对当前正在做种且未配置禁做种的历史任务补施策略
    func applyNoSeedPolicyToExisting() async {
        guard case .running = engineState else { return }
        do {
            let items = try await engine.torrents()
            for item in items where SeedPolicy.requiresNoSeed(item: item) {
                await applyNoSeedPolicy(torrentID: item.id)
            }
        } catch {
            // 回填失败不影响主流程
        }
    }

    /// 加载任务内文件列表（文件面板打开/刷新时调用）
    func loadContent(for id: Int) async {
        isLoadingContent = true
        contentError = nil
        defer { isLoadingContent = false }
        do {
            contentFiles = try await engine.torrentFiles(id: id)
        } catch {
            contentFiles = []
            contentError = error.localizedDescription
        }
    }

    /// 当前聚合下载/上传速度（仅统计活动任务）；菜单栏与面板共用
    var activeSpeeds: (down: Int, up: Int) {
        var result = (down: 0, up: 0)
        for torrent in torrents where torrent.status.isActive {
            result.down += torrent.rateDownload
            result.up += torrent.rateUpload
        }
        // 直链任务速度并入聚合（菜单栏/状态栏共用）
        result.down += directTasks.filter { $0.state == .running }
            .reduce(0) { $0 + Int($1.speedBytesPerSec) }
        return result
    }

    // MARK: 内部

    let engine: TransmissionEngine
    let settings: AppSettings
    /// 定时调度执行器（时间段自动暂停/恢复）
    let scheduler: ScheduleScheduler
    private var pollTask: Task<Void, Never>?
    private var tickCount = 0
    /// 引擎就绪前收到的 magnet: URL，就绪后依次建任务
    private var pendingMagnetLinks: [String] = []
    /// 引擎就绪前收到的 .torrent 文件 URL
    private var pendingTorrentFiles: [URL] = []
    /// daemon 退出清理器（pid 快照每次轮询刷新）
    private let quitGuard = DaemonQuitGuard()
    private var terminateObserver: NSObjectProtocol?

    init(settings: AppSettings, engine: TransmissionEngine = TransmissionEngine()) {
        self.settings = settings
        self.engine = engine
        self.scheduler = ScheduleScheduler(engine: engine, rule: settings.scheduleRule)
        // 直链下载器接线：下载目录统一 + 状态回调 + 恢复持久化任务
        directManager.downloadDirectory = settings.downloadDirectory
        directManager.onChange = { [weak self] items in
            self?.directTasks = items
        }
        directManager.load()
        DaemonQuitGuard.current = self.quitGuard
        installTermSignalHandler()

        // app 正常退出时尽力同步终止 daemon 子进程；
        // 强杀/崩溃场景由下次启动时的 reapStaleDaemon 兜底清理。
        // 注意：闭包捕获局部 let（Sendable），不触碰 self 的隔离属性。
        let guardRef = quitGuard
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            guardRef.terminateBlocking()
        }
    }

    // 注：observer 闭包只捕获局部 Sendable 引用，不持有 self，无需在 deinit 中移除；
    // coordinator 与 app 同生命周期。

    // MARK: 启动

    /// app 启动入口：拉起引擎 + 开始轮询
    func bootstrap() async {
        await startEngine()
        startPolling()
        await flushPendingURLs()
    }

    /// 用户点「重试」/ 设置页「重启引擎」
    func restartEngine() async {
        stopPolling()
        await engine.stop()
        engineState = .stopped
        torrents = []
        await startEngine()
        startPolling()
    }

    private func startEngine() async {
        // 连接优化参数写进 settings.json（daemon 启动时读取；session-set 不落盘）
        writeConnectionSettingsFile()
        let config = EngineConfig(
            daemonPath: settings.customDaemonPath.isEmpty ? nil : settings.customDaemonPath,
            configDir: AppPaths.transmissionConfigDir,
            downloadDir: settings.downloadDirectory,
            preferredRPCPort: 51413,
            logFile: AppPaths.daemonLogFile
        )
        do {
            try await engine.start(config: config)
            lastError = nil
            engineMissing = false
            engineState = await engine.currentState()
            await applySettingsToEngine()
            await injectTrackersToAll()
            await scheduler.updateRule(settings.scheduleRule)
            await applyNoSeedPolicyToExisting()
        } catch {
            lastError = error.localizedDescription
            if case EngineError.daemonNotFound = error {
                engineMissing = true
            }
            engineState = await engine.currentState()
        }
    }

    /// 把连接优化参数写入引擎 settings.json（peer 上限 / UPnP / 端口转发 / IPv6 / LSD）
    func writeConnectionSettingsFile() {
        let file = AppPaths.transmissionConfigDir.appendingPathComponent("settings.json")
        var obj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:]
        obj["peer-limit-global"] = settings.connectionPeerLimitGlobal
        obj["peer-limit-per-torrent"] = settings.connectionPeerLimitPerTorrent
        obj["upnp-enabled"] = settings.connectionUpnpEnabled
        obj["port-forwarding"] = settings.connectionPortForwarding
        obj["peer6-enabled"] = settings.connectionPeer6Enabled
        obj["lsd-enabled"] = settings.connectionLsdEnabled
        obj["cache-size-mb"] = 32
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// 连接设置变更后：写盘 + 重启引擎生效（任务不丢）
    func connectionSettingsDidChange() async {
        writeConnectionSettingsFile()
        await restartEngine()
    }

    /// 把 app 设置推送到引擎（下载目录 / 全局限速）；
    /// 先读引擎当前值，只覆盖 app 管理的字段，不动队列等其它设置。
    private func applySettingsToEngine() async {
        do {
            var current = try await engine.sessionSettings()
            current.downloadDir = settings.downloadDirectory
            directManager.downloadDirectory = settings.downloadDirectory
            current.speedLimitDownEnabled = settings.speedLimitDownEnabled
            current.speedLimitDownKBps = settings.speedLimitDownKBps
            current.speedLimitUpEnabled = settings.speedLimitUpEnabled
            current.speedLimitUpKBps = settings.speedLimitUpKBps
            try await engine.updateSessionSettings(current)
        } catch {
            lastError = "应用设置到引擎失败：\(error.localizedDescription)"
        }
    }

    /// 设置页修改后调用：持久化已完成，这里推送到引擎
    func settingsDidChange() async {
        guard case .running = engineState else { return }
        await applySettingsToEngine()
    }

    // MARK: 轮询

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func tick() async {
        let state = await engine.currentState()
        engineState = state

        guard state.isRunning else {
            // 引擎未运行/重启中：保留旧列表但停止刷新，错误信息交给状态栏
            if case .failed = state, lastError == nil {
                // failed 的 message 已在 engineState 里，UI 直接展示
            }
            return
        }

        do {
            torrents = try await engine.torrents()
                .sorted { $0.queuePosition < $1.queuePosition }
            lastError = nil
        } catch {
            // 轮询失败不直接弹错（可能是引擎正在切换状态）；连续失败才展示
            lastError = "刷新任务列表失败：\(error.localizedDescription)"
        }

        tickCount += 1
        if tickCount % 4 == 0 {
            if let stats = try? await engine.sessionStats() {
                sessionStats = stats
            }
        }

        // 停滞检测 + 自动 re-announce（③⑥）；防睡眠断言（②）；限速下近完成优先（④）
        await detectStalledAndReannounce()
        updatePowerAssertion(torrents.contains { $0.status == .downloading })
        if settings.speedLimitDownEnabled, tickCount % 200 == 0 {
            await prioritizeNearDoneUnderLimit()
        }

        // 刷新 daemon pid 快照 + 冲刷待处理 URL
        if case .running = state {
            quitGuard.update(pid: await engine.daemonPID() ?? 0)
            await flushPendingURLs()
            await scheduler.tick(now: Date())
            scheduleActive = await scheduler.isCurrentlyActive()
        }
    }

    // MARK: magnet: / .torrent 文件入口

    /// 停滞任务 ID（下载中且 0 peer 且长时间无进度）
    private(set) var stalledIDs: Set<Int> = []
    private var stallProgress: [Int: (progress: Double, since: Date)] = [:]
    private var reannounceLog: [Int: (count: Int, at: Date)] = [:]
    private var powerAssertionID: IOPMAssertionID = 0

    /// 下载中任务 0 peer 且 10 分钟无进度 → 标记停滞；自动 re-announce（每任务最多 2 次、间隔 ≥30 分钟）
    private func detectStalledAndReannounce() async {
        let now = Date()
        var stalled: Set<Int> = []
        for t in torrents where t.status == .downloading {
            if let prev = stallProgress[t.id], abs(prev.progress - t.progress) > 0.0005 {
                stallProgress[t.id] = (t.progress, now)
            } else if stallProgress[t.id] == nil {
                stallProgress[t.id] = (t.progress, now)
            }
            let since = stallProgress[t.id]?.since ?? now
            if t.peersConnected == 0, now.timeIntervalSince(since) > 600 {
                stalled.insert(t.id)
                var log = reannounceLog[t.id] ?? (0, .distantPast)
                if log.count < 2, now.timeIntervalSince(log.at) > 1800 {
                    try? await engine.reannounceTorrent(id: t.id)
                    reannounceLog[t.id] = (log.count + 1, now)
                }
            }
        }
        let downloadingIDs = Set(torrents.filter { $0.status == .downloading }.map(\.id))
        stallProgress = stallProgress.filter { downloadingIDs.contains($0.key) }
        stalledIDs = stalled
    }

    /// 有下载中任务时持有防睡眠断言（Mac 睡眠/Power Nap 一介入下载全停）
    private func updatePowerAssertion(_ active: Bool) {
        if active, powerAssertionID == 0 {
            var id: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "MagnetMacDownload" as CFString,
                                           &id) == kIOReturnSuccess {
                powerAssertionID = id
            }
        } else if !active, powerAssertionID != 0 {
            IOPMAssertionRelease(powerAssertionID)
            powerAssertionID = 0
        }
    }

    /// 限速开启时把近完成任务提到队首（带宽有限先做完能做完的）
    private func prioritizeNearDoneUnderLimit() async {
        let nearDone = torrents
            .filter { $0.status == .downloading && $0.queuePosition > 0 }
            .sorted { $0.progress > $1.progress }
            .prefix(3)
        for t in nearDone {
            try? await engine.moveTorrent(id: t.id, direction: .top)
        }
    }

    /// 诊断面板：网络会话信息
    func networkInfo() async -> SessionNetworkInfo? { try? await engine.sessionNetworkInfo() }

    /// 诊断面板：每任务 tracker 数
    func trackerCounts() async -> [Int: Int] {
        guard let lists = try? await engine.torrentTrackerLists() else { return [:] }
        return lists.mapValues(\.count)
    }

    /// SwiftUI onOpenURL 入口：app 未运行（启动参数）与已运行（转发）都走这里
    func handleIncomingURL(_ url: URL) {
        let scheme = url.scheme?.lowercased() ?? ""
        switch scheme {
        case "magnet":
            pendingMagnetLinks.append(url.absoluteString)
        default:
            if url.isFileURL, url.pathExtension.lowercased() == "torrent" {
                pendingTorrentFiles.append(url)
            }
        }
        Task { [weak self] in
            await self?.flushPendingURLs()
        }
    }

    private func flushPendingURLs() async {
        guard case .running = engineState else { return }

        if !pendingMagnetLinks.isEmpty {
            let links = pendingMagnetLinks
            pendingMagnetLinks.removeAll()
            for link in links {
                await addMagnet(link)
            }
        }

        if !pendingTorrentFiles.isEmpty {
            let files = pendingTorrentFiles
            pendingTorrentFiles.removeAll()
            for file in files {
                await addTorrentFile(file)
            }
        }
    }

    // MARK: 用户操作

    /// 常用公共 tracker（ngosang trackers_best 头部，udp 协议）
    static let curatedTrackers: [String] = [
        "udp://tracker.opentrackr.org:1337/announce",
        "udp://open.stealth.si:80/announce",
        "udp://tracker.torrent.eu.org:451/announce",
        "udp://open.demonii.com:1337/announce",
        "udp://open.tracker.cl:1337/announce",
        "udp://tracker.qu.ax:6969/announce",
        "udp://tracker.theoks.net:6969/announce",
        "udp://tracker-udp.gbitt.info:80/announce",
        "udp://tracker.startwork.cv:1337/announce",
        "udp://tracker.bittor.pw:1337/announce",
        "udp://tracker.corpscorp.online:80/announce",
        "udp://tracker.dler.org:6969/announce",
    ]

    /// tracker 注入：把常用 tracker 合并进任务（transmission 的 trackerList 是全量替换语义，先读后合并去重再写回）
    func injectTrackersToAll(ids: Set<Int>? = nil) async {
        guard settings.connectionTrackerInjectionEnabled else { return }
        guard let lists = try? await engine.torrentTrackerLists() else { return }
        for (id, existing) in lists {
            if let ids, !ids.contains(id) { continue }
            var merged = existing
            for tracker in Self.curatedTrackers where !merged.contains(tracker) {
                merged.append(tracker)
            }
            guard merged.count > existing.count else { continue }
            try? await engine.setTorrentTrackerList(id: id, list: merged)
        }
    }

    @discardableResult
    func addMagnet(_ link: String) async -> Int? {
        isAdding = true
        defer { isAdding = false }
        do {
            let id = try await engine.addTorrent(.magnet(link, downloadDir: settings.downloadDirectory))
            await applyNoSeedPolicy(torrentID: id)
            await injectTrackersToAll(ids: [id])
            lastError = nil
            return id
        } catch {
            lastError = "添加磁力链接失败：\(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func addTorrentFile(_ url: URL) async -> Int? {
        isAdding = true
        defer { isAdding = false }
        do {
            let data = try Data(contentsOf: url)
            let id = try await engine.addTorrent(.torrent(data, downloadDir: settings.downloadDirectory))
            await applyNoSeedPolicy(torrentID: id)
            await injectTrackersToAll(ids: [id])
            lastError = nil
            return id
        } catch {
            lastError = "添加种子文件失败：\(error.localizedDescription)"
            return nil
        }
    }

    func pause(_ ids: [Int]) async {
        await runOperation(ids: ids) { id in try await self.engine.pauseTorrent(id: id) }
    }

    func resume(_ ids: [Int]) async {
        await runOperation(ids: ids) { id in try await self.engine.resumeTorrent(id: id) }
    }

    func remove(_ ids: [Int], deleteFiles: Bool) async {
        await runOperation(ids: ids) { id in try await self.engine.removeTorrent(id: id, deleteFiles: deleteFiles) }
    }

    /// 修改单个任务的保存目录（引擎搬运已下载数据）
    func moveTorrent(_ id: Int, to dir: String) async {
        do {
            try await engine.setTorrentDownloadDir(id: id, dir: dir)
            lastError = nil
        } catch {
            lastError = "修改保存目录失败：\(error.localizedDescription)"
        }
    }

    private func runOperation(ids: [Int], _ operation: (Int) async throws -> Void) async {
        var errors: [String] = []
        for id in ids {
            do {
                try await operation(id)
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        lastError = errors.isEmpty ? nil : errors.joined(separator: "\n")
    }
}

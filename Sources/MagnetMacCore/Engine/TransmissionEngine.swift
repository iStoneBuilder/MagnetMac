import Foundation

/// 引擎适配协议：UI 层只依赖这个协议，不触碰具体 RPC 细节。
/// 未来更换引擎（如嵌入 libtransmission）只需新增实现。
public protocol TorrentEngine: Sendable {
    /// 当前引擎状态
    func currentState() async -> EngineState
    /// 启动引擎（幂等：已在运行则直接返回）
    func start(config: EngineConfig) async throws
    /// 停止引擎（用户主动；不触发自动重启）
    func stop() async
    /// 添加任务，返回引擎分配的任务 id
    func addTorrent(_ params: AddTorrentParams) async throws -> Int
    /// 删除任务；deleteFiles = true 时连同已下载数据删除
    func removeTorrent(id: Int, deleteFiles: Bool) async throws
    /// 暂停
    func pauseTorrent(id: Int) async throws
    /// 继续
    func resumeTorrent(id: Int) async throws
    /// 修改单个任务的保存目录（引擎会搬运已下载数据）
    func setTorrentDownloadDir(id: Int, dir: String) async throws
    /// 队列移动（下载/做种队列统一排序）
    func moveTorrent(id: Int, direction: QueueDirection) async throws
    /// 任务内文件列表（files + fileStats）
    func torrentFiles(id: Int) async throws -> [TorrentFileItem]
    /// 设置单任务做种率目标；enabled = false 时恢复跟随全局（mode 0）
    func setSeedRatio(id: Int, limit: Double, enabled: Bool) async throws
    /// 拉取全部任务快照
    func torrents() async throws -> [TorrentItem]

    /// 所有任务的 tracker 列表（id → tracker URL 数组）
    func torrentTrackerLists() async throws -> [Int: [String]]

    /// 全量替换某任务的 tracker 列表（transmission 语义：覆盖而非追加）
    func setTorrentTrackerList(id: Int, list: [String]) async throws

    /// 读取会话设置
    func sessionSettings() async throws -> SessionSettings
    /// 写入会话设置（默认下载目录 / 全局限速 / 队列）
    func updateSessionSettings(_ settings: SessionSettings) async throws
    /// 会话统计
    func sessionStats() async throws -> SessionStats
    /// 当前 daemon 子进程 pid（未运行时为 nil）
    func daemonPID() async -> Int32?

    /// 立即重新 announce（停滞任务自救）
    func reannounceTorrent(id: Int) async throws

    /// 会话网络信息（诊断面板用）
    func sessionNetworkInfo() async throws -> SessionNetworkInfo
}

/// 会话网络相关信息（诊断面板展示）
public struct SessionNetworkInfo: Sendable, Equatable {
    /// 端口转发配置开关（≠ 路由器真的映射成功）
    public var portForwardingEnabled: Bool
    /// 磁盘缓存 MB
    public var cacheSizeMB: Int

    public init(portForwardingEnabled: Bool = false, cacheSizeMB: Int = 0) {
        self.portForwardingEnabled = portForwardingEnabled
        self.cacheSizeMB = cacheSizeMB
    }
}

extension TorrentEngine {
    /// 默认实现：引擎不支持 tracker 读写（测试替身等走此分支）
    public func torrentTrackerLists() async throws -> [Int: [String]] {
        throw EngineError.engine("当前引擎不支持 tracker 读取")
    }

    public func setTorrentTrackerList(id: Int, list: [String]) async throws {
        throw EngineError.engine("当前引擎不支持 tracker 写入")
    }

    public func reannounceTorrent(id: Int) async throws {
        throw EngineError.engine("当前引擎不支持 reannounce")
    }

    public func sessionNetworkInfo() async throws -> SessionNetworkInfo {
        throw EngineError.engine("当前引擎不支持网络信息查询")
    }
}

/// transmission-daemon 引擎适配器（JSON-RPC + 受管子进程）
public actor TransmissionEngine: TorrentEngine {
    // MARK: - 对外状态

    public private(set) var state: EngineState = .stopped

    public func currentState() async -> EngineState { state }

    // MARK: - 内部

    private let processManager = EngineProcessManager()
    private var rpc: TransmissionRPCClient?
    private var config: EngineConfig?
    private var monitorTask: Task<Void, Never>?
    /// 用户主动停止标志：为 true 时监控不触发重启
    private var userInitiatedStop = false
    /// 连续意外退出重启次数（稳定运行一段时间后清零）
    private var restartAttempts = 0
    private static let maxRestartAttempts = 5

    public init() {}

    // MARK: - 生命周期

    public func start(config: EngineConfig) async throws {
        guard !state.isRunning else { return }
        // 启动/重启流程已在进行中：不重入
        switch state {
        case .starting, .restarting:
            return
        default:
            break
        }
        userInitiatedStop = false
        state = .starting
        do {
            try await doStart(config: config)
        } catch {
            state = .failed(message: error.localizedDescription)
            throw error
        }
    }

    public func stop() async {
        userInitiatedStop = true
        monitorTask?.cancel()
        monitorTask = nil
        state = .stopping
        await processManager.terminate()
        rpc = nil
        config = nil
        state = .stopped
    }

    private func doStart(config: EngineConfig) async throws {
        // 1. 定位 daemon
        let (daemonPath, searched) = EngineLocator.findDaemon(customPath: config.daemonPath)
        guard let daemonPath else {
            throw EngineError.daemonNotFound(searchedPaths: searched)
        }

        // 2. 目录准备
        let logFile = config.logFile ?? AppPaths.daemonLogFile
        _ = AppPaths.ensureDirectory(config.configDir)
        _ = AppPaths.ensureDirectory(logFile.deletingLastPathComponent())

        // 3. 清理上一代残留（app 被强杀后的孤儿子进程）
        await processManager.reapStaleDaemon(configDir: config.configDir)

        // 4. 选空闲端口（RPC + peer 两个都要空闲）
        // 首选端口可能仍被上一代 daemon 的退出过程占用：短暂等待其释放，
        // 避免常规重启落到随机端口（曾实测：kill 后立刻重启会换端口）
        if FreePortFinder.isFree(port: config.preferredRPCPort) == false {
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if FreePortFinder.isFree(port: config.preferredRPCPort) { break }
            }
        }
        var rpcPort: Int?
        var peerPort: Int?
        if let preferred = FreePortFinder.pick(preferred: config.preferredRPCPort),
           FreePortFinder.isFree(port: preferred + 1) {
            rpcPort = preferred
            peerPort = preferred + 1
        } else if let fallback = FreePortFinder.pick(preferred: nil),
                  FreePortFinder.isFree(port: fallback + 1) {
            rpcPort = fallback
            peerPort = fallback + 1
        }
        guard let rpcPort, let peerPort else {
            throw EngineError.daemonLaunchFailed("找不到可用的连续端口对（RPC + peer）")
        }

        // 5. 启动子进程
        try await processManager.launch(EngineProcessManager.LaunchConfig(
            daemonPath: daemonPath,
            configDir: config.configDir,
            rpcPort: rpcPort,
            peerPort: peerPort,
            downloadDir: config.downloadDir,
            logFile: logFile
        ))

        // 6. 就绪探测：轮询 session-get 直到成功
        let client = TransmissionRPCClient(port: rpcPort)
        try await waitUntilReady(client: client, timeoutSeconds: 15)

        self.config = config
        self.rpc = client
        self.state = .running(rpcPort: rpcPort)
        self.restartAttempts = 0

        // 7. 启动进程监控
        startMonitoring()
    }

    private func waitUntilReady(client: TransmissionRPCClient, timeoutSeconds: Int) async throws {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        while Date() < deadline {
            // 进程已死 → 直接报错并附日志
            let alive = await processManager.isRunning
            if !alive {
                let status = await processManager.lastExitStatus
                let tail = await processManager.logTail()
                throw EngineError.daemonUnexpectedExit(status: status, logTail: tail)
            }
            do {
                _ = try await client.ping()
                return
            } catch {
                // 端口还没绑定 / 握手未完成：继续等
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        let tail = await processManager.logTail()
        throw EngineError.daemonNotReady(timeoutSeconds: timeoutSeconds, logTail: tail)
    }

    // MARK: - 进程监控与自动重启

    private func startMonitoring() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard let self else { return }
                let alive = await self.processManager.isRunning
                let userStopped = await self.userInitiatedStop
                if !alive && !userStopped && !Task.isCancelled {
                    await self.handleUnexpectedExit()
                    return // handleUnexpectedExit 内部会重启或置 failed；退出本监控循环
                }
            }
        }
    }

    private func handleUnexpectedExit() async {
        monitorTask?.cancel()
        monitorTask = nil
        rpc = nil

        let status = await processManager.lastExitStatus
        let tail = await processManager.logTail()

        guard restartAttempts < Self.maxRestartAttempts else {
            state = .failed(message: EngineError
                .daemonRestartExhausted(attempts: restartAttempts, lastError: EngineError.daemonUnexpectedExit(status: status, logTail: tail).localizedDescription)
                .localizedDescription)
            return
        }

        restartAttempts += 1
        state = .restarting(attempt: restartAttempts)

        // 指数退避：1s, 2s, 4s, 8s, 16s
        let delay = pow(2.0, Double(restartAttempts - 1))
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))

        guard let config, !userInitiatedStop else { return }
        do {
            try await doStart(config: config)
        } catch {
            state = .failed(message: error.localizedDescription)
        }
    }

    // MARK: - 任务操作

    private func requireRPC() throws -> TransmissionRPCClient {
        guard state.isRunning, let rpc else {
            throw EngineError.engineNotRunning
        }
        return rpc
    }

    public func addTorrent(_ params: AddTorrentParams) async throws -> Int {
        let client = try requireRPC()

        var arguments: [String: Any] = [:]
        switch params.source {
        case .magnet(let link):
            // 校验磁力链接有效性（原文透传给引擎）
            switch MagnetLink.parse(link) {
            case .success: break
            case .failure(let err): throw EngineError.invalidMagnet(err.reason)
            }
            // 重要：磁力链接走 filename 字段（rpcimpl.cc 中非 URL、非存在路径的
            // filename 才按 magnet 解析；metainfo 字段只收 base64 的 .torrent）
            arguments["filename"] = link
        case .torrentData(let data):
            arguments["metainfo"] = data.base64EncodedString()
        case .torrentFile(let url):
            arguments["filename"] = url.path
        }

        if let dir = params.downloadDir, !dir.isEmpty {
            arguments["download-dir"] = dir
        }
        arguments["paused"] = params.paused

        let response = try await client.call(method: "torrent-add", arguments: arguments)

        // 新任务：torrent-added；重复任务：torrent-duplicate（都带已有任务 id）
        for key in ["torrent-added", "torrent-duplicate"] {
            if let info = response[key] as? [String: Any], let id = (info["id"] as? NSNumber)?.intValue {
                return id
            }
        }
        throw EngineError.engine("torrent-add 响应中未找到任务 id")
    }

    public func removeTorrent(id: Int, deleteFiles: Bool) async throws {
        let client = try requireRPC()
        _ = try await client.call(method: "torrent-remove", arguments: [
            "ids": [id],
            "delete-local-data": deleteFiles,
        ])
    }

    public func pauseTorrent(id: Int) async throws {
        let client = try requireRPC()
        _ = try await client.call(method: "torrent-stop", arguments: ["ids": [id]])
    }

    public func resumeTorrent(id: Int) async throws {
        let client = try requireRPC()
        _ = try await client.call(method: "torrent-start", arguments: ["ids": [id]])
    }

    public func setTorrentDownloadDir(id: Int, dir: String) async throws {
        let client = try requireRPC()
        _ = try await client.call(method: "torrent-set", arguments: [
            "ids": [id],
            "download-dir": dir,
        ])
    }

    public func moveTorrent(id: Int, direction: QueueDirection) async throws {
        let client = try requireRPC()
        _ = try await client.call(method: direction.rawValue, arguments: ["ids": [id]])
    }

    public func torrentFiles(id: Int) async throws -> [TorrentFileItem] {
        let client = try requireRPC()
        let response = try await client.call(method: "torrent-get", arguments: [
            "ids": [id],
            "fields": ["files", "fileStats"],
        ])
        guard let rawList = response["torrents"] as? [[String: Any]],
              let first = rawList.first else {
            throw EngineError.engine("任务不存在或无文件信息")
        }
        return TorrentFileItem.parse(torrentRaw: first)
    }

    public func setSeedRatio(id: Int, limit: Double, enabled: Bool) async throws {
        let client = try requireRPC()
        // seedRatioMode：1 = 使用本任务 seedRatioLimit；0 = 跟随全局（实测确认）
        _ = try await client.call(method: "torrent-set", arguments: [
            "ids": [id],
            "seedRatioMode": enabled ? 1 : 0,
            "seedRatioLimit": max(limit, 0),
        ])
    }

    public func torrents() async throws -> [TorrentItem] {
        let client = try requireRPC()
        let response = try await client.call(method: "torrent-get", arguments: [
            "fields": TorrentItem.rpcFields,
        ])
        guard let rawList = response["torrents"] as? [[String: Any]] else {
            return []
        }
        return rawList.compactMap { TorrentItem(raw: $0) }
    }

    public func torrentTrackerLists() async throws -> [Int: [String]] {
        let client = try requireRPC()
        let response = try await client.call(method: "torrent-get", arguments: [
            "fields": ["id", "trackerList"],
        ])
        guard let rawList = response["torrents"] as? [[String: Any]] else {
            return [:]
        }
        var result: [Int: [String]] = [:]
        for raw in rawList {
            guard let id = (raw["id"] as? NSNumber)?.intValue else { continue }
            let text = raw["trackerList"] as? String ?? ""
            result[id] = text
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        return result
    }

    public func setTorrentTrackerList(id: Int, list: [String]) async throws {
        let client = try requireRPC()
        _ = try await client.call(method: "torrent-set", arguments: [
            "ids": [id],
            "trackerList": list.joined(separator: "\n"),
        ])
    }

    public func reannounceTorrent(id: Int) async throws {
        let client = try requireRPC()
        _ = try await client.call(method: "torrent-reannounce", arguments: ["ids": [id]])
    }

    public func sessionNetworkInfo() async throws -> SessionNetworkInfo {
        let client = try requireRPC()
        let response = try await client.call(method: "session-get", arguments: [
            "fields": ["port-forwarding-enabled", "cache-size-mb"],
        ])
        return SessionNetworkInfo(
            portForwardingEnabled: (response["port-forwarding-enabled"] as? NSNumber)?.boolValue ?? false,
            cacheSizeMB: (response["cache-size-mb"] as? NSNumber)?.intValue ?? 0
        )
    }

    // MARK: - 会话设置与统计

    public func sessionSettings() async throws -> SessionSettings {
        let client = try requireRPC()
        let response = try await client.call(method: "session-get", arguments: [
            "fields": SessionSettings.rpcFields,
        ])
        guard let settings = SessionSettings(raw: response) else {
            throw EngineError.engine("session-get 响应缺少必要字段")
        }
        return settings
    }

    public func updateSessionSettings(_ settings: SessionSettings) async throws {
        let client = try requireRPC()
        _ = try await client.call(method: "session-set", arguments: settings.sessionSetArguments)
    }

    public func sessionStats() async throws -> SessionStats {
        let client = try requireRPC()
        let response = try await client.call(method: "session-stats")
        guard let stats = SessionStats(raw: response) else {
            throw EngineError.engine("session-stats 响应缺少必要字段")
        }
        return stats
    }

    public func daemonPID() async -> Int32? {
        await processManager.runningPID
    }
}

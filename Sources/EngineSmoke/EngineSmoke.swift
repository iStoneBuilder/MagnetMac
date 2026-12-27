import Foundation
import MagnetMacCore

/// 无头验收工具：驱动真实 transmission-daemon 跑完整磁力链接下载流程。
/// 不进 .app 包，仅用于开发验证（Scripts/build.sh 只打包 MagnetMac）。
///
/// 用法：
///   EngineSmoke diagnose
///   EngineSmoke e2e --magnet "magnet:?xt=..." [--download-dir DIR] [--config-dir DIR]
///                   [--timeout 秒] [--settle 秒] [--delete-data]
@main
struct EngineSmoke {
    /// 直链下载无头验收：direct <url> <dir> [--pause-after <sec>]
    /// 演练：添加 → 下载 → 到点暂停（保留 .part）→ 2 秒后 Range 续传 → 完成改名
    @MainActor
    static func runDirect(args: [String]) async {
        guard let url = args.first, let dir = args.dropFirst().first else {
            print("用法：EngineSmoke direct <url> <dir> [--pause-after <sec>]")
            return
        }
        var pauseAfter: Double?
        if let i = args.firstIndex(of: "--pause-after"), i + 1 < args.count {
            pauseAfter = Double(args[i + 1])
        }
        let manager = DirectDownloadManager()
        manager.downloadDirectory = dir
        guard let item = manager.add(urlString: url) else {
            print("URL 无效：\(url)")
            return
        }
        print("added: \(item.filename) → \(item.path)")
        let start = Date()
        var pausedOnce = false
        var lastPrint = Date.distantPast
        while Date().timeIntervalSince(start) < 90 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let cur = manager.items.first(where: { $0.id == item.id }) else { break }
            let now = Date()
            if now.timeIntervalSince(lastPrint) > 1 {
                lastPrint = now
                print(String(format: "[%.1fs] state=%@ %.1f%% speed=%.0f B/s %ld/%ld",
                             now.timeIntervalSince(start), cur.state.rawValue, cur.progress * 100,
                             cur.speedBytesPerSec, cur.downloadedBytes, cur.totalBytes))
            }
            if let pauseAfter, !pausedOnce, cur.state == .running,
               now.timeIntervalSince(start) > pauseAfter {
                print("--pause-after 到点：暂停（保留 .part）")
                manager.pause(item.id)
                pausedOnce = true
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                print("续传：从 .part 大小发 Range 请求")
                manager.resume(item.id)
            }
            if cur.state == .completed || cur.state == .failed { break }
        }
        guard let final = manager.items.first(where: { $0.id == item.id }) else {
            print("final: gone")
            return
        }
        let fm = FileManager.default
        print("final state: \(final.state.rawValue)")
        print("final exists: \(fm.fileExists(atPath: final.path)), part exists: \(fm.fileExists(atPath: final.partPath))")
        if final.state == .failed { print("error: \(final.errorString)") }
    }

    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else {
            printUsage()
            exit(2)
        }

        switch command {
        case "diagnose":
            exit(await runDiagnose(args: Array(args.dropFirst())))
        case "search":
            let query = args.dropFirst().joined(separator: " ")
            exit(await runSearch(query: query))
        case "direct":
            await runDirect(args: Array(args.dropFirst()))
            exit(0)
        case "e2e":
            let options = E2EOptions(args: Array(args.dropFirst()))
            guard options.magnet != nil else {
                FileHandle.standardError.write(Data("e2e 需要 --magnet 参数\n".utf8))
                printUsage()
                exit(2)
            }
            exit(await runE2E(options: options))
        case "-h", "--help", "help":
            printUsage()
            exit(0)
        default:
            FileHandle.standardError.write(Data("未知命令：\(command)\n".utf8))
            printUsage()
            exit(2)
        }
    }

    static func printUsage() {
        print("""
        MagnetMac EngineSmoke — 引擎验收工具

        命令：
          diagnose                          检查 daemon 可执行文件、端口、目录
          search <关键词>                    验证内置搜索源（The Pirate Bay）
          e2e --magnet <url> [选项]          完整磁力链接下载流程验收
  direct <url> <dir> [--pause-after <sec>]
                                      直链下载无头验收（暂停/Range 续传演练）

        e2e 选项：
          --download-dir <dir>   下载目录（默认 /tmp/magnetmac-e2e/downloads）
          --config-dir <dir>     引擎配置目录（默认 /tmp/magnetmac-e2e/config）
          --timeout <秒>         等待下载推进的超时（默认 300）
          --settle <秒>          恢复后观察下载是否持续的时长（默认 20）
          --delete-data          验收结束时连同已下载数据一起删除（默认保留）
        """)
    }
}

// MARK: - diagnose

struct DiagnoseOptions {
    var rpcPort: Int?
}

func runDiagnose(args: [String]) async -> Int32 {
    var options = DiagnoseOptions()
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--port":
            i += 1
            if i < args.count, let port = Int(args[i]) { options.rpcPort = port }
        default:
            break
        }
        i += 1
    }

    print("== MagnetMac 引擎诊断 ==")

    // 1. daemon 定位
    let (daemonPath, searched) = EngineLocator.findDaemon()
    if let daemonPath {
        print("[OK] transmission-daemon: \(daemonPath)")
    } else {
        print("[FAIL] 找不到 transmission-daemon，已搜索：")
        for path in searched { print("       - \(path)") }
        print("       请运行：brew install transmission-cli")
        return 1
    }

    // 2. 目录
    let configDir = AppPaths.transmissionConfigDir
    let logFile = AppPaths.daemonLogFile
    print("[OK] 配置目录: \(configDir.path)（存在：\(FileManager.default.fileExists(atPath: configDir.path))）")
    print("[OK] 日志文件: \(logFile.path)")

    // 3. 端口
    if let port = options.rpcPort {
        let free = FreePortFinder.isFree(port: port)
        print(free ? "[OK] 端口 \(port) 空闲" : "[INFO] 端口 \(port) 已被占用（可能有引擎在运行）")
    }
    if let picked = FreePortFinder.pick(preferred: 51413) {
        print("[OK] 自动选端口测试通过：\(picked)")
    } else {
        print("[FAIL] 找不到可用端口")
        return 1
    }

    // 4. 若指定端口有引擎在跑，做一次 RPC ping
    if let port = options.rpcPort {
        let client = TransmissionRPCClient(port: port)
        do {
            _ = try await client.ping()
            print("[OK] RPC ping 成功（端口 \(port)）")
        } catch {
            print("[FAIL] RPC ping 失败（端口 \(port)）：\(error.localizedDescription)")
            return 1
        }
    }

    print("== 诊断完成 ==")
    return 0
}

// MARK: - search

func runSearch(query: String) async -> Int32 {
    guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
        FileHandle.standardError.write(Data("search 需要关键词参数\n".utf8))
        return 2
    }
    let provider = PirateBaySearchProvider()
    do {
        let results = try await provider.search(query: query, category: 0)
        print("[OK] 搜索 «\(query)» 命中 \(results.count) 条：")
        for result in results.prefix(5) {
            print("  - \(result.name) | \(result.sizeBytes) B | seeds \(result.seeders) | hash \(result.infoHash.prefix(8))…")
        }
        return results.isEmpty ? 1 : 0
    } catch {
        print("[FAIL] 搜索失败：\(error.localizedDescription)")
        return 1
    }
}

// MARK: - e2e

struct E2EOptions {
    var magnet: String?
    var downloadDir: String
    var configDir: String
    var timeout: Int
    var settle: Int
    var deleteData: Bool

    init(args: [String]) {
        self.downloadDir = "/tmp/magnetmac-e2e/downloads"
        self.configDir = "/tmp/magnetmac-e2e/config"
        self.timeout = 300
        self.settle = 20
        self.deleteData = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--magnet":
                i += 1
                if i < args.count { self.magnet = args[i] }
            case "--download-dir":
                i += 1
                if i < args.count { self.downloadDir = args[i] }
            case "--config-dir":
                i += 1
                if i < args.count { self.configDir = args[i] }
            case "--timeout":
                i += 1
                if i < args.count, let v = Int(args[i]) { self.timeout = v }
            case "--settle":
                i += 1
                if i < args.count, let v = Int(args[i]) { self.settle = v }
            case "--delete-data":
                self.deleteData = true
            default:
                break
            }
            i += 1
        }
    }
}

struct SmokeStep {
    var name: String
    var ok: Bool
    var detail: String
}

func runE2E(options: E2EOptions) async -> Int32 {
    guard let magnet = options.magnet else { return 2 }

    var steps: [SmokeStep] = []
    func record(_ name: String, _ ok: Bool, _ detail: String = "") {
        steps.append(SmokeStep(name: name, ok: ok, detail: detail))
        let mark = ok ? "PASS" : "FAIL"
        print("[\(mark)] \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }

    // 准备目录
    let fm = FileManager.default
    _ = try? fm.createDirectory(atPath: options.downloadDir, withIntermediateDirectories: true)
    let configURL = URL(fileURLWithPath: options.configDir)
    let engine = TransmissionEngine()
    let config = EngineConfig(
        configDir: configURL,
        downloadDir: options.downloadDir,
        preferredRPCPort: 51413,
        logFile: configURL.appendingPathComponent("daemon.log")
    )

    // 1. 启动引擎
    do {
        try await engine.start(config: config)
        let state = await engine.currentState()
        if case .running(let port) = state {
            record("engine_start", true, "RPC 端口 \(port)")
        } else {
            record("engine_start", false, "状态异常：\(state)")
            return await finish(steps: steps, engine: engine)
        }
    } catch {
        record("engine_start", false, error.localizedDescription)
        return await finish(steps: steps, engine: engine)
    }

    // 2. 添加磁力链接
    var torrentID: Int?
    do {
        let id = try await engine.addTorrent(.magnet(magnet, downloadDir: options.downloadDir))
        torrentID = id
        record("add_magnet", true, "任务 id \(id)")
    } catch {
        record("add_magnet", false, error.localizedDescription)
        return await finish(steps: steps, engine: engine)
    }

    guard let id = torrentID else { return await finish(steps: steps, engine: engine) }

    // 3. 轮询直到：元数据就绪 + 下载有实质推进
    //    观察指标：peers、速率、进度；带时间戳轨迹便于诊断
    var maxPeers = 0
    var maxRate = 0
    var metadataOK = false
    var progressOK = false
    var metadataAt: TimeInterval?
    var firstDownloadedBytes: Int64?
    let runStart = Date()
    let deadline = Date().addingTimeInterval(TimeInterval(options.timeout))
    var detail = ""
    var pollCount = 0

    while Date() < deadline {
        pollCount += 1
        do {
            let torrents = try await engine.torrents()
            if let t = torrents.first(where: { $0.id == id }) {
                let elapsed = Date().timeIntervalSince(runStart)
                maxPeers = max(maxPeers, t.peersConnected)
                maxRate = max(maxRate, t.rateDownload)

                if t.hasMetadata && t.sizeTotal > 0 && !metadataOK {
                    metadataOK = true
                    metadataAt = elapsed
                    print("[trace] t=\(Int(elapsed))s 元数据就绪 size=\(t.sizeTotal)")
                }

                let downloadedBytes = Int64(t.sizeTotal) - Int64(t.sizeLeft)
                if t.progress >= 0.999 {
                    progressOK = true
                } else if metadataOK {
                    if firstDownloadedBytes == nil {
                        firstDownloadedBytes = downloadedBytes
                        print("[trace] t=\(Int(elapsed))s 开始计量下载量 base=\(downloadedBytes)")
                    } else if downloadedBytes > (firstDownloadedBytes ?? 0) + 512 * 1024 {
                        progressOK = true
                    }
                }

                if pollCount % 5 == 0 || metadataOK && !progressOK {
                    print("[trace] t=\(Int(elapsed))s progress=\(String(format: "%.4f", t.progress)) peers=\(t.peersConnected) rate=\(t.rateDownload)B/s dl=\(downloadedBytes) status=\(t.status.displayName)")
                }
                detail = "progress=\(String(format: "%.4f", t.progress)) peers=\(t.peersConnected) rate=\(t.rateDownload)B/s status=\(t.status.displayName)"

                if metadataOK && progressOK { break }
            }
        } catch {
            detail = "轮询失败：\(error.localizedDescription)"
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
    }

    let metadataDetail: String
    if let metadataAt {
        metadataDetail = String(format: "元数据获取耗时 %.0fs", metadataAt)
    } else {
        metadataDetail = "超时未获取到元数据"
    }
    record("metadata_fetch", metadataOK, metadataDetail)
    record("download_progress", progressOK, "maxPeers=\(maxPeers) maxRate=\(maxRate)B/s " + detail)

    if !metadataOK || !progressOK {
        // 进度不达标也继续走暂停/继续/删除，验证操作链路
        _ = await engine.currentState()
    }
    // 4. 暂停 → 状态应变为 stopped
    var pauseOK = false
    do {
        try await engine.pauseTorrent(id: id)
        let pauseDeadline = Date().addingTimeInterval(20)
        while Date() < pauseDeadline {
            if let t = try await engine.torrents().first(where: { $0.id == id }), t.status.isPaused {
                pauseOK = true
                break
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        record("pause", pauseOK, pauseOK ? "状态已变为已暂停" : "20 秒内未进入暂停状态")
    } catch {
        record("pause", false, error.localizedDescription)
    }

    // 5. 继续 → 状态应离开 stopped
    var resumeOK = false
    do {
        try await engine.resumeTorrent(id: id)
        let resumeDeadline = Date().addingTimeInterval(20)
        while Date() < resumeDeadline {
            if let t = try await engine.torrents().first(where: { $0.id == id }), !t.status.isPaused {
                resumeOK = true
                break
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        record("resume", resumeOK, resumeOK ? "已恢复运行" : "20 秒内未恢复")
    } catch {
        record("resume", false, error.localizedDescription)
    }

    // 6. 恢复后观察下载是否持续（settle 秒内字节数应增长）
    if resumeOK {
        let before = await currentDownloadedBytes(engine: engine, id: id)
        try? await Task.sleep(nanoseconds: UInt64(options.settle) * 1_000_000_000)
        let after = await currentDownloadedBytes(engine: engine, id: id)
        let grew = (after ?? 0) > (before ?? 0)
        record("sustained_download", grew, "settle \(options.settle)s 内下载量 \(before ?? -1) → \(after ?? -1) 字节")
    } else {
        record("sustained_download", false, "跳过（resume 未成功）")
    }

    // 7. 删除任务
    var removeOK = false
    do {
        try await engine.removeTorrent(id: id, deleteFiles: options.deleteData)
        let removeDeadline = Date().addingTimeInterval(10)
        while Date() < removeDeadline {
            let remaining = try await engine.torrents()
            if !remaining.contains(where: { $0.id == id }) {
                removeOK = true
                break
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        record("remove", removeOK, removeOK ? (options.deleteData ? "已删除任务及数据" : "已移除任务（保留数据）") : "任务未被移除")
    } catch {
        record("remove", false, error.localizedDescription)
    }

    return await finish(steps: steps, engine: engine)
}

func currentDownloadedBytes(engine: TransmissionEngine, id: Int) async -> Int64? {
    guard let t = try? await engine.torrents().first(where: { $0.id == id }) else { return nil }
    return Int64(t.sizeTotal) - Int64(t.sizeLeft)
}

func finish(steps: [SmokeStep], engine: TransmissionEngine) async -> Int32 {
    // 验收进程退出前同步停掉 daemon 子进程，避免孤儿进程
    await engine.stop()

    let allOK = steps.allSatisfy(\.ok)
    let report: [String: Any] = [
        "ok": allOK,
        "steps": steps.map { ["name": $0.name, "ok": $0.ok, "detail": $0.detail] },
    ]
    if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted]),
       let json = String(data: data, encoding: .utf8) {
        print("--- JSON 报告 ---")
        print(json)
    }
    print(allOK ? "== E2E 验收通过 ==" : "== E2E 验收存在失败项 ==")
    return allOK ? 0 : 1
}

import Foundation

#if canImport(Darwin)
import Darwin
#endif

/// transmission-daemon 子进程生命周期管理
///
/// 关键约束：**一律以 `--foreground` 启动**。
/// macOS 27 上，无 --foreground 时 daemon 会 fork() 自我守护化，fork 出的子进程
/// 在首次 Foundation 类初始化（添加磁力链接解析 dn 参数时）会被 CoreFoundation
/// 的 fork-safety 检测中止（SIGABRT，"multi-threaded process forked"）。
/// 详见 docs/ARCHITECTURE.md §2.3。
actor EngineProcessManager {
    struct LaunchConfig {
        var daemonPath: String
        var configDir: URL
        var rpcPort: Int
        var peerPort: Int
        var downloadDir: String
        var logFile: URL
    }

    private var process: Process?
    private var logHandle: FileHandle?
    private var currentConfig: LaunchConfig?
    /// 最近一次（非用户主动）退出的状态码
    private(set) var lastExitStatus: Int32 = 0

    var isRunning: Bool {
        process?.isRunning ?? false
    }

    var runningPID: Int32? {
        guard let process, process.isRunning else { return nil }
        return process.processIdentifier
    }

    /// 启动 daemon（--foreground 受管子进程）
    func launch(_ config: LaunchConfig) throws {
        guard !isRunning else {
            throw EngineError.daemonLaunchFailed("daemon 已在运行（pid \(runningPID ?? -1)）")
        }
        currentConfig = config

        // 准备配置目录与日志文件
        try FileManager.default.createDirectory(at: config.configDir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: config.logFile.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: config.logFile) else {
            throw EngineError.daemonLaunchFailed("无法创建日志文件：\(config.logFile.path)")
        }
        logHandle = handle

        let process = Process()
        process.executableURL = URL(fileURLWithPath: config.daemonPath)
        process.arguments = [
            // 必须 foreground：避免 fork 触发 macOS 27 的 CF fork-safety 崩溃（见文件头注释）
            "--foreground",
            "-g", config.configDir.path,          // 独立配置目录
            "-p", String(config.rpcPort),         // RPC 端口
            "-P", String(config.peerPort),         // peer 端口
            "-w", config.downloadDir,              // 默认下载目录
            "-o",                                  // DHT
            "--log-level", "info",                 // 日志写入 logFile，便于诊断
        ]
        process.standardOutput = handle
        process.standardError = handle
        // 环境保持继承（含 PATH，daemon 内部工具如 blocklist 更新偶有依赖）

        do {
            try process.run()
        } catch {
            self.logHandle = nil
            throw EngineError.daemonLaunchFailed(error.localizedDescription)
        }
        self.process = process
    }

    /// 优雅停止：SIGTERM → 等待 → 必要时 SIGKILL
    func terminate(graceSeconds: Int = 3) async {
        guard let process, process.isRunning else {
            cleanup()
            return
        }
        process.terminate() // SIGTERM
        let deadline = Date().addingTimeInterval(TimeInterval(graceSeconds))
        while process.isRunning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            // 等内核回收
            let killDeadline = Date().addingTimeInterval(2)
            while process.isRunning && Date() < killDeadline {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        lastExitStatus = process.terminationStatus
        cleanup()
    }

    /// 清理上一代残留进程：按「命令行包含本 app 专属配置目录路径」识别，
    /// 避免误杀用户自己跑的 transmission 实例。
    /// 场景：app 被强杀后 daemon 成为孤儿进程。
    func reapStaleDaemon(configDir: URL) async {
        let marker = "-g \(configDir.path)"
        let runResult = ShellRunner.run(args: ["/bin/ps", "-ax", "-o", "pid=,command="])
        guard let result = runResult, result.status == 0 else {
            Self.reapLog("ps failed or non-zero: status=\(runResult?.status.description ?? "nil")")
            return
        }

        var pidsToKill: [Int32] = []
        for line in result.output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains("transmission-daemon"), trimmed.contains(marker) else { continue }
            if let pidString = trimmed.split(separator: " ").first, let pid = Int32(pidString) {
                pidsToKill.append(pid)
            }
        }
        Self.reapLog("matched pids=\(pidsToKill) marker=\(marker)")

        for pid in pidsToKill {
            let termResult = kill(pid, SIGTERM)
            Self.reapLog("SIGTERM to \(pid): errno=\(termResult == 0 ? 0 : errno)")
        }
        guard !pidsToKill.isEmpty else { return }

        // 等待退出，超时则 SIGKILL
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let allDead = pidsToKill.allSatisfy { pid in kill(pid, 0) != 0 }
            if allDead { return }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        for pid in pidsToKill where kill(pid, 0) == 0 {
            let killResult = kill(pid, SIGKILL)
            Self.reapLog("SIGKILL to \(pid): errno=\(killResult == 0 ? 0 : errno)")
        }
        Self.reapLog("reap done")
    }

    /// 回收诊断日志（/tmp，仅排查用）
    private static func reapLog(_ message: String) {
        let line = "[\(Date())] \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/magnetmac-reap.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8) ?? Data())
            try? handle.close()
        } else {
            try? line.data(using: .utf8)?.write(to: url)
        }
    }

    /// 读取日志文件尾部（默认最后 4KB），用于错误上报
    func logTail(maxBytes: Int = 4096) -> String {
        guard let config = currentConfig,
              let handle = try? FileHandle(forReadingFrom: config.logFile) else {
            return ""
        }
        defer { try? handle.close() }
        let size = (try? FileManager.default.attributesOfItem(atPath: config.logFile.path)[.size] as? Int) ?? 0
        guard size > 0 else { return "" }
        let skip = max(size - maxBytes, 0)
        do {
            try handle.seek(toOffset: UInt64(skip))
            let data = try handle.readToEnd() ?? Data()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    // MARK: - 私有

    private func cleanup() {
        process = nil
        try? logHandle?.close()
        logHandle = nil
    }
}

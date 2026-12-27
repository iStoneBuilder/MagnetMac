import Foundation

/// 同步执行外部命令并捕获输出（临时文件方案）。
///
/// 为什么不用 Pipe + waitUntilExit：当子进程输出超过管道缓冲区（~64KB）时，
/// 子进程阻塞在 write、父进程阻塞在 waitUntilExit，造成经典死锁
/// （实测 `ps -ax` 在进程多的机器上就会触发）。临时文件没有容量上限问题。
enum ShellRunner {
    struct Result {
        var status: Int32
        var output: String
    }

    /// 执行命令；返回退出码与合并后的输出。命令不存在/无法执行时返回 nil。
    @discardableResult
    static func run(args: [String], timeoutSeconds: Int = 10) -> Result? {
        guard let first = args.first else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: first)
        process.arguments = Array(args.dropFirst())

        let tmpURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("magnetmac-shell-\(UUID().uuidString)")
        // 注意：createFile 成功返回 true，guard 条件不能取反（历史 bug：双负导致恒返回 nil）
        guard FileManager.default.createFile(atPath: tmpURL.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: tmpURL) else {
            return nil
        }
        process.standardOutput = handle
        process.standardError = handle // stderr 一并捕获，便于诊断

        do {
            try process.run()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: tmpURL)
            return nil
        }

        // 等待退出（带超时兜底，防止外部命令卡死拖垮调用方）
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
        while process.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if process.isRunning {
            process.terminate()
            usleep(200_000)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        try? handle.close()

        let data = (try? Data(contentsOf: tmpURL)) ?? Data()
        try? FileManager.default.removeItem(at: tmpURL)

        return Result(
            status: process.terminationStatus,
            output: String(data: data, encoding: .utf8) ?? ""
        )
    }
}

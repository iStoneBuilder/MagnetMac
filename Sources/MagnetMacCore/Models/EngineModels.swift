import Foundation

/// 引擎层错误
public enum EngineError: LocalizedError, Sendable, Equatable {
    /// 找不到 transmission-daemon 可执行文件
    case daemonNotFound(searchedPaths: [String])
    /// daemon 进程启动失败
    case daemonLaunchFailed(String)
    /// daemon 启动后 RPC 就绪探测超时
    case daemonNotReady(timeoutSeconds: Int, logTail: String)
    /// daemon 意外崩溃/退出
    case daemonUnexpectedExit(status: Int32, logTail: String)
    /// 多次重启失败后放弃
    case daemonRestartExhausted(attempts: Int, lastError: String)
    /// RPC 传输层错误（网络/解析）
    case rpc(String)
    /// RPC 返回非 success
    case engine(String)
    /// 引擎未在运行
    case engineNotRunning
    /// 磁力链接无效
    case invalidMagnet(String)

    public var errorDescription: String? {
        switch self {
        case .daemonNotFound(let paths):
            return "找不到 transmission-daemon。已搜索：\n" + paths.joined(separator: "\n")
                + "\n请先安装：brew install transmission-cli，或在设置中指定路径。"
        case .daemonLaunchFailed(let reason):
            return "下载引擎启动失败：\(reason)"
        case .daemonNotReady(let timeout, let logTail):
            var msg = "下载引擎在 \(timeout) 秒内未就绪。"
            if !logTail.isEmpty {
                msg += "\n--- 引擎日志尾部 ---\n\(logTail)"
            }
            return msg
        case .daemonUnexpectedExit(let status, let logTail):
            var msg = "下载引擎意外退出（状态码 \(status)）。"
            if !logTail.isEmpty {
                msg += "\n--- 引擎日志尾部 ---\n\(logTail)"
            }
            return msg
        case .daemonRestartExhausted(let attempts, let lastError):
            return "下载引擎连续 \(attempts) 次重启失败，已停止重试。最后错误：\(lastError)"
        case .rpc(let message):
            return "与下载引擎通信失败：\(message)"
        case .engine(let message):
            return "下载引擎返回错误：\(message)"
        case .engineNotRunning:
            return "下载引擎未在运行。"
        case .invalidMagnet(let reason):
            return "磁力链接无效：\(reason)"
        }
    }
}

/// 引擎运行状态（供 UI 观察）
public enum EngineState: Sendable, Equatable {
    /// 未启动
    case stopped
    /// 正在启动（含就绪探测）
    case starting
    /// 运行中；rpcPort 为本代 daemon 的 RPC 端口
    case running(rpcPort: Int)
    /// 正在停止
    case stopping
    /// 意外退出后自动重启中
    case restarting(attempt: Int)
    /// 失败（不可自行恢复，需用户操作）
    case failed(message: String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

/// 引擎启动配置
public struct EngineConfig: Sendable {
    /// transmission-daemon 可执行文件路径；nil = 自动探测
    public var daemonPath: String?
    /// daemon 配置目录（独立于用户已有 transmission 配置）
    public var configDir: URL
    /// 默认下载目录
    public var downloadDir: String
    /// RPC 首选端口（被占用时自动换）
    public var preferredRPCPort: Int
    /// 引擎日志文件（daemon 的 stdout/stderr 重定向到这里）
    public var logFile: URL?

    public init(
        daemonPath: String? = nil,
        configDir: URL,
        downloadDir: String,
        preferredRPCPort: Int = 51413,
        logFile: URL? = nil
    ) {
        self.daemonPath = daemonPath
        self.configDir = configDir
        self.downloadDir = downloadDir
        self.preferredRPCPort = preferredRPCPort
        self.logFile = logFile
    }
}

import Foundation

/// 会话设置（对应 RPC session-get / session-set 中 app 管理的字段）
/// 注意：transmission 的限速单位是 KB/s（与 torrent-get 的字节/秒不同）
public struct SessionSettings: Sendable, Equatable {
    /// 默认下载目录（绝对路径）
    public var downloadDir: String
    /// 全局限速（下载）是否启用
    public var speedLimitDownEnabled: Bool
    /// 全局限速（下载），KB/s
    public var speedLimitDownKBps: Int
    /// 全局限速（上传）是否启用
    public var speedLimitUpEnabled: Bool
    /// 全局限速（上传），KB/s
    public var speedLimitUpKBps: Int
    /// 下载队列是否启用
    public var downloadQueueEnabled: Bool
    /// 同时下载任务数上限
    public var downloadQueueSize: Int

    public init(
        downloadDir: String = "",
        speedLimitDownEnabled: Bool = false,
        speedLimitDownKBps: Int = 100,
        speedLimitUpEnabled: Bool = false,
        speedLimitUpKBps: Int = 100,
        downloadQueueEnabled: Bool = true,
        downloadQueueSize: Int = 5
    ) {
        self.downloadDir = downloadDir
        self.speedLimitDownEnabled = speedLimitDownEnabled
        self.speedLimitDownKBps = speedLimitDownKBps
        self.speedLimitUpEnabled = speedLimitUpEnabled
        self.speedLimitUpKBps = speedLimitUpKBps
        self.downloadQueueEnabled = downloadQueueEnabled
        self.downloadQueueSize = downloadQueueSize
    }
}

/// 会话累计统计（对应 RPC session-stats）
public struct SessionStats: Sendable, Equatable {
    /// 本次会话累计下载字节数
    public var downloadedBytes: Int
    /// 本次会话累计上传字节数
    public var uploadedBytes: Int
    /// 本次会话运行秒数
    public var secondsActive: Int
    /// 引擎启动次数
    public var sessionCount: Int

    public init(downloadedBytes: Int = 0, uploadedBytes: Int = 0, secondsActive: Int = 0, sessionCount: Int = 0) {
        self.downloadedBytes = downloadedBytes
        self.uploadedBytes = uploadedBytes
        self.secondsActive = secondsActive
        self.sessionCount = sessionCount
    }
}

extension SessionStats {
    /// 从 RPC session-stats 返回字典构造
    public init?(raw: [String: Any]) {
        func int(_ key: String) -> Int? { (raw[key] as? NSNumber)?.intValue }
        guard let downloaded = int("downloadedBytes") else { return nil }
        self.downloadedBytes = max(downloaded, 0)
        self.uploadedBytes = max(int("uploadedBytes") ?? 0, 0)
        self.secondsActive = max(int("secondsActive") ?? 0, 0)
        self.sessionCount = max(int("sessionCount") ?? 0, 0)
    }
}

extension SessionSettings {
    /// torrent-get/session-get 请求使用的字段白名单
    public static let rpcFields: [String] = [
        "download-dir",
        "speed-limit-down", "speed-limit-down-enabled",
        "speed-limit-up", "speed-limit-up-enabled",
        "download-queue-enabled", "download-queue-size",
    ]

    /// 从 RPC session-get 返回字典构造
    public init?(raw: [String: Any]) {
        func str(_ key: String) -> String? { raw[key] as? String }
        func int(_ key: String) -> Int? { (raw[key] as? NSNumber)?.intValue }
        func bool(_ key: String) -> Bool? { (raw[key] as? NSNumber)?.boolValue }

        guard let dir = str("download-dir") else { return nil }
        self.downloadDir = dir
        self.speedLimitDownEnabled = bool("speed-limit-down-enabled") ?? false
        self.speedLimitDownKBps = max(int("speed-limit-down") ?? 100, 1)
        self.speedLimitUpEnabled = bool("speed-limit-up-enabled") ?? false
        self.speedLimitUpKBps = max(int("speed-limit-up") ?? 100, 1)
        self.downloadQueueEnabled = bool("download-queue-enabled") ?? true
        self.downloadQueueSize = max(int("download-queue-size") ?? 5, 1)
    }

    /// 转换为 session-set 参数字典（只包含需要变更的字段由调用方决定；这里给全量）
    public var sessionSetArguments: [String: Any] {
        var args: [String: Any] = [:]
        if !downloadDir.isEmpty {
            args["download-dir"] = downloadDir
        }
        args["speed-limit-down-enabled"] = speedLimitDownEnabled
        args["speed-limit-down"] = speedLimitDownKBps
        args["speed-limit-up-enabled"] = speedLimitUpEnabled
        args["speed-limit-up"] = speedLimitUpKBps
        args["download-queue-enabled"] = downloadQueueEnabled
        args["download-queue-size"] = downloadQueueSize
        return args
    }
}

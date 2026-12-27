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
    /// 原生调度器：是否启用时间段限速
    public var altSpeedTimeEnabled: Bool
    /// 原生调度器开始时间（距午夜分钟数）
    public var altSpeedTimeBeginMinutes: Int
    /// 原生调度器结束时间（距午夜分钟数）
    public var altSpeedTimeEndMinutes: Int
    /// 原生调度器星期位掩码（127 = 每天）
    public var altSpeedTimeDay: Int
    /// 限速值（下载，KB/s）
    public var altSpeedDownKBps: Int
    /// 限速值（上传，KB/s）
    public var altSpeedUpKBps: Int

    public init(
        downloadDir: String = "",
        speedLimitDownEnabled: Bool = false,
        speedLimitDownKBps: Int = 100,
        speedLimitUpEnabled: Bool = false,
        speedLimitUpKBps: Int = 100,
        downloadQueueEnabled: Bool = true,
        downloadQueueSize: Int = 5,
        altSpeedTimeEnabled: Bool = false,
        altSpeedTimeBeginMinutes: Int = 540,
        altSpeedTimeEndMinutes: Int = 1020,
        altSpeedTimeDay: Int = 127,
        altSpeedDownKBps: Int = 50,
        altSpeedUpKBps: Int = 50
    ) {
        self.downloadDir = downloadDir
        self.speedLimitDownEnabled = speedLimitDownEnabled
        self.speedLimitDownKBps = speedLimitDownKBps
        self.speedLimitUpEnabled = speedLimitUpEnabled
        self.speedLimitUpKBps = speedLimitUpKBps
        self.downloadQueueEnabled = downloadQueueEnabled
        self.downloadQueueSize = downloadQueueSize
        self.altSpeedTimeEnabled = altSpeedTimeEnabled
        self.altSpeedTimeBeginMinutes = altSpeedTimeBeginMinutes
        self.altSpeedTimeEndMinutes = altSpeedTimeEndMinutes
        self.altSpeedTimeDay = altSpeedTimeDay
        self.altSpeedDownKBps = altSpeedDownKBps
        self.altSpeedUpKBps = altSpeedUpKBps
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
        "alt-speed-time-enabled", "alt-speed-time-begin", "alt-speed-time-end",
        "alt-speed-time-day", "alt-speed-down", "alt-speed-up",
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
        self.altSpeedTimeEnabled = bool("alt-speed-time-enabled") ?? false
        self.altSpeedTimeBeginMinutes = max(int("alt-speed-time-begin") ?? 540, 0)
        self.altSpeedTimeEndMinutes = max(int("alt-speed-time-end") ?? 1020, 0)
        self.altSpeedTimeDay = int("alt-speed-time-day") ?? 127
        self.altSpeedDownKBps = max(int("alt-speed-down") ?? 50, 1)
        self.altSpeedUpKBps = max(int("alt-speed-up") ?? 50, 1)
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
        args["alt-speed-time-enabled"] = altSpeedTimeEnabled
        args["alt-speed-time-begin"] = altSpeedTimeBeginMinutes
        args["alt-speed-time-end"] = altSpeedTimeEndMinutes
        args["alt-speed-time-day"] = altSpeedTimeDay
        args["alt-speed-down"] = altSpeedDownKBps
        args["alt-speed-up"] = altSpeedUpKBps
        return args
    }
}

import Foundation
import Observation
import MagnetMacCore

/// 应用设置（UserDefaults 持久化）
/// 这些值在引擎启动时作为初始配置传给 daemon，运行中修改后经 RPC 推送。
@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults = UserDefaults.standard

    // MARK: 键名
    private enum Key {
        static let downloadDirectory = "downloadDirectory"
        static let speedLimitDownEnabled = "speedLimitDownEnabled"
        static let speedLimitDownKBps = "speedLimitDownKBps"
        static let speedLimitUpEnabled = "speedLimitUpEnabled"
        static let speedLimitUpKBps = "speedLimitUpKBps"
        static let customDaemonPath = "customDaemonPath"
        static let scheduleRule = "scheduleRule"
    }

    /// 默认下载目录（新任务用）
    var downloadDirectory: String {
        didSet { defaults.set(downloadDirectory, forKey: Key.downloadDirectory) }
    }

    /// 全局限速（下载）启用
    var speedLimitDownEnabled: Bool {
        didSet { defaults.set(speedLimitDownEnabled, forKey: Key.speedLimitDownEnabled) }
    }

    /// 全局限速（下载），KB/s
    var speedLimitDownKBps: Int {
        didSet { defaults.set(speedLimitDownKBps, forKey: Key.speedLimitDownKBps) }
    }

    /// 全局限速（上传）启用
    var speedLimitUpEnabled: Bool {
        didSet { defaults.set(speedLimitUpEnabled, forKey: Key.speedLimitUpEnabled) }
    }

    /// 全局限速（上传），KB/s
    var speedLimitUpKBps: Int {
        didSet { defaults.set(speedLimitUpKBps, forKey: Key.speedLimitUpKBps) }
    }

    /// transmission-daemon 自定义路径；空字符串 = 自动探测
    var customDaemonPath: String {
        didSet { defaults.set(customDaemonPath, forKey: Key.customDaemonPath) }
    }

    /// 应用级定时调度规则（时间段自动暂停），JSON 持久化
    var scheduleRule: ScheduleRule {
        didSet {
            if let data = try? JSONEncoder().encode(scheduleRule) {
                defaults.set(data, forKey: Key.scheduleRule)
            }
        }
    }

    init() {
        let stored = UserDefaults.standard
        self.downloadDirectory = stored.string(forKey: Key.downloadDirectory) ?? AppPaths.defaultDownloadDir
        self.speedLimitDownEnabled = stored.object(forKey: Key.speedLimitDownEnabled) as? Bool ?? false
        self.speedLimitDownKBps = max(stored.object(forKey: Key.speedLimitDownKBps) as? Int ?? 1024, 1)
        self.speedLimitUpEnabled = stored.object(forKey: Key.speedLimitUpEnabled) as? Bool ?? false
        self.speedLimitUpKBps = max(stored.object(forKey: Key.speedLimitUpKBps) as? Int ?? 1024, 1)
        self.customDaemonPath = stored.string(forKey: Key.customDaemonPath) ?? ""

        if let data = stored.data(forKey: Key.scheduleRule),
           let rule = try? JSONDecoder().decode(ScheduleRule.self, from: data) {
            self.scheduleRule = rule
        } else {
            self.scheduleRule = .nightlyDefault
        }
    }
}

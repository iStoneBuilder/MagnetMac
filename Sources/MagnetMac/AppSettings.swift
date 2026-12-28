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
        static let connectionUpnpEnabled = "connectionUpnpEnabled"
        static let connectionPortForwarding = "connectionPortForwarding"
        static let connectionPeer6Enabled = "connectionPeer6Enabled"
        static let connectionLsdEnabled = "connectionLsdEnabled"
        static let connectionPeerLimitGlobal = "connectionPeerLimitGlobal"
        static let connectionPeerLimitPerTorrent = "connectionPeerLimitPerTorrent"
        static let connectionTrackerInjectionEnabled = "connectionTrackerInjectionEnabled"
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

    /// 端口映射（UPnP）：让外网 peer 主动连入
    var connectionUpnpEnabled: Bool {
        didSet { defaults.set(connectionUpnpEnabled, forKey: Key.connectionUpnpEnabled) }
    }
    /// 端口转发（NAT-PMP 等）
    var connectionPortForwarding: Bool {
        didSet { defaults.set(connectionPortForwarding, forKey: Key.connectionPortForwarding) }
    }
    /// IPv6 peer
    var connectionPeer6Enabled: Bool {
        didSet { defaults.set(connectionPeer6Enabled, forKey: Key.connectionPeer6Enabled) }
    }
    /// 局域网发现（LSD）
    var connectionLsdEnabled: Bool {
        didSet { defaults.set(connectionLsdEnabled, forKey: Key.connectionLsdEnabled) }
    }
    /// 全局连接数上限
    var connectionPeerLimitGlobal: Int {
        didSet { defaults.set(connectionPeerLimitGlobal, forKey: Key.connectionPeerLimitGlobal) }
    }
    /// 单任务连接数上限
    var connectionPeerLimitPerTorrent: Int {
        didSet { defaults.set(connectionPeerLimitPerTorrent, forKey: Key.connectionPeerLimitPerTorrent) }
    }
    /// tracker 注入（给任务合并常用公共 tracker）
    var connectionTrackerInjectionEnabled: Bool {
        didSet { defaults.set(connectionTrackerInjectionEnabled, forKey: Key.connectionTrackerInjectionEnabled) }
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
        self.connectionUpnpEnabled = stored.object(forKey: Key.connectionUpnpEnabled) as? Bool ?? true
        self.connectionPortForwarding = stored.object(forKey: Key.connectionPortForwarding) as? Bool ?? true
        self.connectionPeer6Enabled = stored.object(forKey: Key.connectionPeer6Enabled) as? Bool ?? true
        self.connectionLsdEnabled = stored.object(forKey: Key.connectionLsdEnabled) as? Bool ?? true
        self.connectionPeerLimitGlobal = max(stored.object(forKey: Key.connectionPeerLimitGlobal) as? Int ?? 800, 1)
        self.connectionPeerLimitPerTorrent = max(stored.object(forKey: Key.connectionPeerLimitPerTorrent) as? Int ?? 150, 1)
        self.connectionTrackerInjectionEnabled = stored.object(forKey: Key.connectionTrackerInjectionEnabled) as? Bool ?? true

        if let data = stored.data(forKey: Key.scheduleRule),
           let rule = try? JSONDecoder().decode(ScheduleRule.self, from: data) {
            self.scheduleRule = rule
        } else {
            self.scheduleRule = .nightlyDefault
        }
    }
}

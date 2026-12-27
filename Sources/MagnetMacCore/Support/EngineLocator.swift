import Foundation

/// transmission-daemon 可执行文件探测
public enum EngineLocator {
    /// 按优先级查找 daemon：
    /// 1. 用户自定义路径（设置页）
    /// 2. /opt/homebrew/bin（Apple Silicon Homebrew）
    /// 3. /usr/local/bin（Intel Homebrew / 源码安装）
    /// 4. `brew --prefix` 拼接（自定义 Homebrew 前缀）
    /// 5. PATH 环境变量查找
    ///
    /// 返回 (路径, 搜索过的路径列表)；找不到时路径为 nil、列表供错误提示用。
    public static func findDaemon(customPath: String? = nil) -> (path: String?, searched: [String]) {
        var searched: [String] = []

        if let customPath, !customPath.isEmpty {
            searched.append(customPath)
            if FileManager.default.isExecutableFile(atPath: customPath) {
                return (customPath, searched)
            }
        }

        let candidates = [
            "/opt/homebrew/bin/transmission-daemon",
            "/usr/local/bin/transmission-daemon",
        ]
        for candidate in candidates {
            searched.append(candidate)
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return (candidate, searched)
            }
        }

        // brew --prefix（可能慢，放最后；失败不报错）
        if let brewPrefix = brewPrefix() {
            let path = brewPrefix + "/bin/transmission-daemon"
            searched.append(path)
            if FileManager.default.isExecutableFile(atPath: path) {
                return (path, searched)
            }
        }

        // PATH 查找
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = String(dir) + "/transmission-daemon"
                searched.append(candidate)
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return (candidate, searched)
                }
            }
        }

        return (nil, searched)
    }

    /// `brew --prefix` 的输出（超时 3 秒，失败返回 nil）
    private static func brewPrefix() -> String? {
        guard let result = ShellRunner.run(args: ["/usr/bin/env", "brew", "--prefix"], timeoutSeconds: 3),
              result.status == 0 else {
            return nil
        }
        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return output.isEmpty ? nil : output
    }
}

/// app 相关目录
public enum AppPaths {
    /// ~/Library/Application Support/MagnetMac
    public static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MagnetMac", isDirectory: true)
    }

    /// 受管 daemon 的配置目录（与用户自己跑的 transmission 完全隔离）
    public static var transmissionConfigDir: URL {
        supportDirectory.appendingPathComponent("transmission", isDirectory: true)
    }

    /// daemon 日志文件
    public static var daemonLogFile: URL {
        supportDirectory.appendingPathComponent("transmission-daemon.log")
    }

    /// 系统默认下载目录（~/Downloads）
    public static var defaultDownloadDir: String {
        NSHomeDirectory() + "/Downloads"
    }

    /// 确保目录存在
    @discardableResult
    public static func ensureDirectory(_ url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }
}

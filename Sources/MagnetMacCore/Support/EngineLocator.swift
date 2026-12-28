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

        // 0. 包内内置引擎（MAS 沙盒要求子进程只能启动包内可执行文件；
        //    bundle 后普通安装也零依赖）
        let bundled = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Frameworks/transmission-daemon")
        searched.append(bundled.path)
        if FileManager.default.isExecutableFile(atPath: bundled.path) {
            return (bundled.path, searched)
        }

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

/// 引擎一键安装：`brew install transmission-cli`
/// GUI app 从 Finder 启动时 PATH 极小，需自行探测 brew 常见位置；
/// 安装输出经回调流式回传（后台线程），调用方自行切主线程更新 UI。
public enum EngineInstaller {
    /// 查找 brew 可执行文件；找不到返回 nil
    public static func findBrew() -> String? {
        for candidate in ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"] {
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = String(dir) + "/brew"
                if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
            }
        }
        return nil
    }

    /// 执行 `brew install transmission-cli`（阻塞调用，勿在主线程跑）。
    /// onOutput 按块回传增量输出（后台线程）；返回进程退出码，-1 表示 brew 缺失或启动失败。
    @discardableResult
    public static func install(onOutput: @escaping (String) -> Void) -> Int32 {
        guard let brew = findBrew() else {
            onOutput("未检测到 Homebrew。请先安装 Homebrew 后重试：\n/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\"")
            return -1
        }
        onOutput("$ \(brew) install transmission-cli\n")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: brew)
        process.arguments = ["install", "transmission-cli"]
        var env = ProcessInfo.processInfo.environment
        // Finder 启动的 GUI 进程 PATH 极小，补齐 brew 运行所需路径；非交互模式避免卡输入
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["NONINTERACTIVE"] = "1"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        process.environment = env
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        // 两个管道各起一个后台读者，读到 EOF 为止，保证输出不丢
        let group = DispatchGroup()
        for handle in [stdout.fileHandleForReading, stderr.fileHandleForReading] {
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                while true {
                    let data = handle.availableData
                    if data.isEmpty { break }
                    if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                        onOutput(text)
                    }
                }
                group.leave()
            }
        }

        do {
            try process.run()
        } catch {
            onOutput("brew 启动失败：\(error.localizedDescription)")
            return -1
        }
        process.waitUntilExit()
        group.wait()
        return process.terminationStatus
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

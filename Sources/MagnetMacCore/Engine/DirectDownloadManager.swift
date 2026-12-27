import Foundation

/// HTTP/HTTPS 直链下载器：内置 URLSession（不新增 daemon），Range 请求续传，
/// 部分文件以 `<name>.part` 落盘、完成后改名；任务持久化到支持目录 JSON。
///
/// 线程模型：URLSession delegate 回调在会话队列 → 经 Task{@MainActor} 回主线程改状态；
/// 状态变更经 onChange 回调通知 UI（coordinator 是 @Observable）。
@MainActor
public final class DirectDownloadManager: NSObject, URLSessionDataDelegate {
    /// 任务变更回调（UI 刷新）
    public var onChange: (([HTTPDownloadItem]) -> Void)?
    /// 下载目录（与 BT 任务统一：transmission 的 download-dir）
    public var downloadDirectory: String = NSTemporaryDirectory()

    private(set) public var items: [HTTPDownloadItem] = []

    private var session: URLSession?
    private var tasks: [String: URLSessionTask] = [:]          // item.id → task
    private var handles: [String: FileHandle] = [:]             // item.id → 写句柄
    private var expectedTotals: [String: Int64] = [:]           // item.id → 总大小
    private var appendOffsets: [String: Int64] = [:]            // item.id → 追加起点
    private var intentionalPause: Set<String> = []
    private var tickerTask: Task<Void, Never>?
    private var lastTickBytes: [String: Int64] = [:]
    private var lastTickTime: [String: Double] = [:]

    private let persistenceURL: URL

    public override init() {
        persistenceURL = AppPaths.supportDirectory.appendingPathComponent("direct-tasks.json")
        super.init()
    }

    // MARK: 持久化

    /// 加载持久化任务：running 恢复为 paused（不自动续传，避免启动惊群）
    public func load() {
        guard let data = try? Data(contentsOf: persistenceURL),
              var decoded = try? JSONDecoder().decode([HTTPDownloadItem].self, from: data)
        else { return }
        for i in decoded.indices {
            if decoded[i].state == .running { decoded[i].state = .paused }
        }
        items = decoded
        onChange?(items)
    }

    public func save() {
        let snapshot = items
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: persistenceURL, options: [.atomic])
        }
    }

    // MARK: 生命周期

    public func startTickerIfNeeded() {
        guard tickerTask == nil else { return }
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await self?.tick()
            }
        }
    }

    private func tick() {
        let now = Date().timeIntervalSince1970
        var changed = false
        for i in items.indices where items[i].state == .running {
            let id = items[i].id
            let bytes = items[i].downloadedBytes
            let last = lastTickBytes[id] ?? bytes
            let lastT = lastTickTime[id] ?? now
            lastTickBytes[id] = bytes
            lastTickTime[id] = now
            let inst = DirectProgressMath.instantaneous(deltaBytes: bytes - last, deltaSeconds: now - lastT)
            let smoothed = DirectProgressMath.smoothed(previous: items[i].speedBytesPerSec, instantaneous: inst)
            if abs(smoothed - items[i].speedBytesPerSec) > 1 {
                items[i].speedBytesPerSec = smoothed
                changed = true
            }
        }
        if changed { onChange?(items) }
    }

    // MARK: 任务操作

    /// 添加直链任务并立即开始
    @discardableResult
    public func add(urlString: String) -> HTTPDownloadItem? {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }

        var filename = DirectURLParsing.suggestFilename(from: urlString)
        // 避免覆盖已有文件：同名存在时加 (n) 后缀
        var finalPath = uniquePath(in: downloadDirectory, filename: filename)
        filename = (finalPath as NSString).lastPathComponent
        let partPath = finalPath + ".part"

        var existingBytes: Int64 = 0
        if let attrs = try? FileManager.default.attributesOfItem(atPath: partPath),
           let size = attrs[.size] as? Int64 {
            existingBytes = size
        }

        var item = HTTPDownloadItem(
            url: urlString,
            filename: filename,
            path: finalPath,
            partPath: partPath,
            totalBytes: 0,
            downloadedBytes: existingBytes,
            state: .queued
        )
        items.append(item)
        save()
        onChange?(items)
        start(itemID: item.id, existingBytes: existingBytes)
        startTickerIfNeeded()
        return item
    }

    private func uniquePath(in dir: String, filename: String) -> String {
        var candidate = URL(fileURLWithPath: dir).appendingPathComponent(filename).path
        let fm = FileManager.default
        var n = 1
        while fm.fileExists(atPath: candidate) || fm.fileExists(atPath: candidate + ".part") {
            let base = (filename as NSString).deletingPathExtension
            let ext = (filename as NSString).pathExtension
            let next = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            candidate = URL(fileURLWithPath: dir).appendingPathComponent(next).path
            n += 1
        }
        return candidate
    }

    private func startIndex(_ id: String, existingBytes: Int64) {
        guard let item = items.first(where: { $0.id == id }),
              let url = URL(string: item.url) else { return }
        var request = URLRequest(url: url)
        request.setValue("MagnetMac/1.0", forHTTPHeaderField: "User-Agent")
        if let range = RangeResumption.rangeHeader(existingBytes: existingBytes) {
            request.setValue(range, forHTTPHeaderField: "Range")
        }
        let session = session ?? {
            let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session = s
            return s
        }()
        let task = session.dataTask(with: request)
        task.taskDescription = id
        tasks[id] = task
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].state = .running
            items[idx].errorString = ""
        }
        task.resume()
    }

    public func start(itemID: String, existingBytes: Int64) {
        intentionalPause.remove(itemID)
        startIndex(itemID, existingBytes: existingBytes)
        save()
        onChange?(items)
    }

    /// 暂停：cancel task，保留 .part 供续传
    public func pause(_ id: String) {
        intentionalPause.insert(id)
        tasks[id]?.cancel()
        tasks[id] = nil
        closeHandle(id)
        mutate(id) { $0.state = .paused; $0.speedBytesPerSec = 0 }
    }

    /// 继续：从 .part 当前大小发 Range 请求
    public func resume(_ id: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        var existingBytes: Int64 = 0
        if let attrs = try? FileManager.default.attributesOfItem(atPath: item.partPath),
           let size = attrs[.size] as? Int64 {
            existingBytes = size
        }
        start(itemID: id, existingBytes: existingBytes)
    }

    /// 删除任务；deleteFiles 时连最终文件/部分文件一起删
    public func remove(_ ids: [String], deleteFiles: Bool) {
        for id in ids {
            tasks[id]?.cancel()
            closeHandle(id)
            tasks[id] = nil
            intentionalPause.remove(id)
            if let item = items.first(where: { $0.id == id }), deleteFiles {
                try? FileManager.default.removeItem(atPath: item.partPath)
                try? FileManager.default.removeItem(atPath: item.path)
            }
            items.removeAll { $0.id == id }
        }
        save()
        onChange?(items)
    }

    private func mutate(_ id: String, _ body: (inout HTTPDownloadItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        body(&items[idx])
        save()
        onChange?(items)
    }

    private func closeHandle(_ id: String) {
        handles[id]?.closeFile()
        handles[id] = nil
    }

    // MARK: URLSessionDataDelegate

    nonisolated public func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        // 只捕获 Sendable 值进 MainActor Task（delegate 队列不能读 MainActor 状态）
        let id = dataTask.taskDescription ?? ""
        let http = response as? HTTPURLResponse
        let statusCode = http?.statusCode ?? -1
        let contentRange = http?.value(forHTTPHeaderField: "Content-Range")
        let contentLength = http?.value(forHTTPHeaderField: "Content-Length")
        Task { @MainActor in
            let existing = self.partSize(id)
            let mode = RangeResumption.decideMode(statusCode: statusCode, existingBytes: existing)
            guard mode != .invalid else {
                self.fail(id, message: "服务器返回状态码 \(statusCode)")
                completionHandler(.cancel)
                return
            }
            // 总大小：206 用 Content-Range total；200 用 Content-Length
            var total: Int64 = existing
            if mode == .appending, let cr = contentRange {
                total = RangeResumption.totalFromContentRange(cr) ?? existing
            } else if let cl = contentLength, let n = Int64(cl) {
                total = existing + n
            }
            self.expectedTotals[id] = total
            self.appendOffsets[id] = mode == .appending ? existing : 0
            guard let item = self.items.first(where: { $0.id == id }) else {
                completionHandler(.allow)
                return
            }
            let target = item.partPath
            if mode == .fullRestart {
                try? FileManager.default.removeItem(atPath: target)
            }
            FileManager.default.createFile(atPath: target, contents: nil)
            if let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: target)) {
                handle.seekToEndOfFile()
                self.handles[id] = handle
            }
            if total > 0 {
                self.mutate(id) {
                    $0.totalBytes = total
                    $0.downloadedBytes = mode == .appending ? existing : 0
                }
            }
            completionHandler(.allow)
        }
    }

    /// .part 当前大小（无则 0）
    private func partSize(_ id: String) -> Int64 {
        guard let item = items.first(where: { $0.id == id }) else { return 0 }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: item.partPath),
           let size = attrs[.size] as? Int64 {
            return size
        }
        return 0
    }

    nonisolated public func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        let id = dataTask.taskDescription ?? ""
        Task { @MainActor in
            guard let handle = self.handles[id] else { return }
            handle.write(data)
            if let idx = self.items.firstIndex(where: { $0.id == id }) {
                self.items[idx].downloadedBytes += Int64(data.count)
            }
        }
    }

    nonisolated public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let id = task.taskDescription ?? ""
        Task { @MainActor in
            self.closeHandle(id)
            self.tasks[id] = nil
            guard let idx = self.items.firstIndex(where: { $0.id == id }) else { return }
            if let error {
                let cancelled = (error as NSError).code == NSURLErrorCancelled
                if cancelled && self.intentionalPause.contains(id) {
                    // pause 路径：状态已在 pause() 里置 paused，这里只清理
                    self.intentionalPause.remove(id)
                    return
                }
                if !cancelled {
                    self.fail(id, message: error.localizedDescription)
                }
                return
            }
            // 成功：核对大小后改名
            let item = self.items[idx]
            let expected = self.expectedTotals[id] ?? item.totalBytes
            let actual = (try? FileManager.default.attributesOfItem(atPath: item.partPath)[.size] as? Int64) ?? -1
            if expected > 0 && actual >= expected {
                try? FileManager.default.removeItem(atPath: item.path)
                try? FileManager.default.moveItem(at: URL(fileURLWithPath: item.partPath),
                                                  to: URL(fileURLWithPath: item.path))
                self.items[idx].state = .completed
                self.items[idx].speedBytesPerSec = 0
            } else if actual > 0 {
                // 大小不符：保留 .part 供续传，标记失败
                self.items[idx].state = .failed
                self.items[idx].errorString = "下载大小不符（\(actual)/\(expected)），可重试续传"
            } else {
                self.fail(id, message: "下载失败")
            }
            self.save()
            self.onChange?(self.items)
        }
    }

    private func fail(_ id: String, message: String) {
        mutate(id) {
            $0.state = .failed
            $0.errorString = message
            $0.speedBytesPerSec = 0
        }
    }
}

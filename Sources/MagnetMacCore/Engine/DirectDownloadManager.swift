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

    // MARK: 分段并行（服务器支持 Range 且文件够大时启用）
    /// 分段键（"id#k"）→ 分段文件路径
    private var segPaths: [String: String] = [:]
    /// 分段键 → 字节区间（含两端）
    private var segRanges: [String: (start: Int64, end: Int64)] = [:]
    /// 分段键 → 任务 id
    private var segBases: [String: String] = [:]
    private let segmentCount = 6
    private let segmentMinTotal: Int64 = 8 * 1024 * 1024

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
        if existingBytes == 0 {
            Task { [weak self] in await self?.beginOrProbe(itemID: itemID) }
        } else {
            startIndex(itemID, existingBytes: existingBytes)
        }
        save()
        onChange?(items)
    }

    /// 新任务：先探测 Range 支持；支持且够大走多连接分段并行，否则单连接
    private func beginOrProbe(itemID: String) async {
        guard let item = items.first(where: { $0.id == itemID }),
              let url = URL(string: item.url) else {
            startIndex(itemID, existingBytes: 0)
            return
        }
        var request = URLRequest(url: url)
        request.setValue("MagnetMac/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        if let (total, ok) = try? await probeTotal(request), ok, total > segmentMinTotal {
            segStart(itemID, total: total, existing: [:])
        } else {
            startIndex(itemID, existingBytes: 0)
        }
    }

    private func probeTotal(_ request: URLRequest) async throws -> (Int64, Bool) {
        let session = session ?? {
            let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session = s
            return s
        }()
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 206,
              let cr = http.value(forHTTPHeaderField: "Content-Range"),
              let total = RangeResumption.totalFromContentRange(cr) else {
            return (0, false)
        }
        return (total, true)
    }

    /// 启动分段下载：每段一个 Range 连接写独立分段文件；existing 为各段已有字节（续传）
    private func segStart(_ id: String, total: Int64, existing: [String: Int64]) {
        guard let item = items.first(where: { $0.id == id }),
              let url = URL(string: item.url) else { return }
        let session = session ?? {
            let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session = s
            return s
        }()
        var keys: [String] = []
        for (k, range) in DirectSegPlan.chunks(total: total, count: segmentCount).enumerated() {
            let key = "\(id)#\(k)"
            let have = existing[key] ?? 0
            guard have < range.end - range.start + 1 else { continue }
            segPaths[key] = item.partPath + ".seg\(k)"
            segRanges[key] = range
            segBases[key] = id
            keys.append(key)
            var request = URLRequest(url: url)
            request.setValue("MagnetMac/1.0", forHTTPHeaderField: "User-Agent")
            request.setValue("bytes=\(range.start + have)-\(range.end)", forHTTPHeaderField: "Range")
            let task = session.dataTask(with: request)
            task.taskDescription = key
            tasks[key] = task
        }
        guard !keys.isEmpty else {
            finishSegments(id)
            return
        }
        mutate(id) {
            $0.totalBytes = total
            $0.downloadedBytes = existing.values.reduce(0, +)
            $0.state = .running
            $0.errorString = ""
        }
        for key in keys { tasks[key]?.resume() }
    }

    /// 某分段任务结束：核对段大小；全部段齐 → 合并成 .part 再走完成改名
    private func segCompleted(_ key: String) {
        guard let baseId = segBases[key], let range = segRanges[key], let path = segPaths[key] else { return }
        let expected = range.end - range.start + 1
        if fileSize(path) < expected {
            mutate(baseId) {
                $0.state = .failed
                $0.errorString = "分段下载不完整（\(fileSize(path))/\(expected)），可重试续传"
            }
            return
        }
        for (k, r) in segRanges where segBases[k] == baseId {
            guard fileSize(segPaths[k] ?? "") >= r.end - r.start + 1 else { return }
        }
        finishSegments(baseId)
    }

    private func finishSegments(_ id: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let keys = segRanges.keys
            .filter { segBases[$0] == id }
            .sorted { segIndex($0) < segIndex($1) }
        try? FileManager.default.removeItem(atPath: item.partPath)
        try? FileManager.default.removeItem(atPath: item.path)
        FileManager.default.createFile(atPath: item.partPath, contents: nil)
        if let out = try? FileHandle(forWritingTo: URL(fileURLWithPath: item.partPath)) {
            for k in keys {
                if let data = try? Data(contentsOf: URL(fileURLWithPath: segPaths[k] ?? "")) {
                    out.write(data)
                }
            }
            out.closeFile()
        }
        for k in keys {
            try? FileManager.default.removeItem(atPath: segPaths[k] ?? "")
        }
        for k in keys {
            segPaths[k] = nil
            segRanges[k] = nil
            segBases[k] = nil
        }
        mutate(id) {
            $0.state = .completed
            $0.speedBytesPerSec = 0
            $0.downloadedBytes = $0.totalBytes
        }
        try? FileManager.default.moveItem(at: URL(fileURLWithPath: item.partPath),
                                          to: URL(fileURLWithPath: item.path))
        save()
        onChange?(items)
    }

    /// 服务器忽略 Range（200）：放弃分段、清理分段文件、回退单连接
    private func failoverToSingle(_ key: String) {
        guard let baseId = segBases[key] else { return }
        let mine = segRanges.keys.filter { segBases[$0] == baseId }
        for k in mine {
            tasks[k]?.cancel()
            closeHandle(k)
            tasks[k] = nil
            try? FileManager.default.removeItem(atPath: segPaths[k] ?? "")
            segPaths[k] = nil
            segRanges[k] = nil
            segBases[k] = nil
        }
        startIndex(baseId, existingBytes: 0)
    }

    private func segIndex(_ key: String) -> Int {
        Int(key.split(separator: "#").last ?? "0") ?? 0
    }

    /// 任务相关的全部 task 键（单连接键 + 分段键）
    private func taskKeys(for id: String) -> [String] {
        [id] + segBases.filter { $0.value == id }.keys
    }

    private func fileSize(_ path: String) -> Int64 {
        guard !path.isEmpty,
              let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64 else { return 0 }
        return size
    }

    /// 暂停：cancel 全部连接（含分段），保留分段文件供续传
    public func pause(_ id: String) {
        intentionalPause.insert(id)
        for key in taskKeys(for: id) {
            tasks[key]?.cancel()
            closeHandle(key)
            tasks[key] = nil
        }
        mutate(id) { $0.state = .paused; $0.speedBytesPerSec = 0 }
    }

    /// 继续：分段模式按各段已有字节续传；单连接从 .part 当前大小发 Range 请求
    public func resume(_ id: String) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let segKeys = segBases.filter { $0.value == id }.keys
        if !segKeys.isEmpty {
            intentionalPause.remove(id)
            var existing: [String: Int64] = [:]
            for k in segKeys { existing[k] = fileSize(segPaths[k] ?? "") }
            segStart(id, total: item.totalBytes, existing: existing)
            save()
            onChange?(items)
            return
        }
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
            for key in taskKeys(for: id) {
                tasks[key]?.cancel()
                closeHandle(key)
                tasks[key] = nil
            }
            intentionalPause.remove(id)
            if let item = items.first(where: { $0.id == id }) {
                if deleteFiles {
                    for k in segBases.filter({ $0.value == id }).keys {
                        try? FileManager.default.removeItem(atPath: segPaths[k] ?? "")
                    }
                    try? FileManager.default.removeItem(atPath: item.partPath)
                    try? FileManager.default.removeItem(atPath: item.path)
                }
            }
            for k in segBases.filter({ $0.value == id }).keys {
                segPaths[k] = nil
                segRanges[k] = nil
                segBases[k] = nil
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
            let baseId = self.segBases[id] ?? id
            // 分段模式：服务器忽略 Range（非 206）→ 放弃分段回退单连接
            if self.segPaths[id] != nil, statusCode != 206 {
                self.failoverToSingle(id)
                completionHandler(.cancel)
                return
            }
            let existing = self.segPaths[id] != nil
                ? self.fileSize(self.segPaths[id]!)
                : self.partSize(baseId)
            let mode = RangeResumption.decideMode(statusCode: statusCode, existingBytes: existing)
            guard mode != .invalid else {
                self.fail(baseId, message: "服务器返回状态码 \(statusCode)")
                completionHandler(.cancel)
                return
            }
            // 总大小：分段模式=段全长；206 用 Content-Range total；200 用 Content-Length
            var total: Int64 = existing
            if let r = self.segRanges[id] {
                total = r.end - r.start + 1
            } else if mode == .appending, let cr = contentRange {
                total = RangeResumption.totalFromContentRange(cr) ?? existing
            } else if let cl = contentLength, let n = Int64(cl) {
                total = existing + n
            }
            self.expectedTotals[id] = total
            self.appendOffsets[id] = mode == .appending ? existing : 0
            guard let item = self.items.first(where: { $0.id == baseId }) else {
                completionHandler(.allow)
                return
            }
            let target = self.segPaths[id] ?? item.partPath
            if mode == .fullRestart {
                try? FileManager.default.removeItem(atPath: target)
            }
            FileManager.default.createFile(atPath: target, contents: nil)
            if let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: target)) {
                handle.seekToEndOfFile()
                self.handles[id] = handle
            }
            if total > 0, self.segBases[id] == nil {
                self.mutate(baseId) {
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
            let baseId = self.segBases[id] ?? id
            if let idx = self.items.firstIndex(where: { $0.id == baseId }) {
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
            if self.segPaths[id] != nil {
                self.segCompleted(id)
                return
            }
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

/// 分段规划：把总大小均分成 count 段（含两端；不产生空段）
public enum DirectSegPlan {
    public static func chunks(total: Int64, count: Int) -> [(start: Int64, end: Int64)] {
        guard total > 0 else { return [] }
        guard count > 1 else { return [(0, total - 1)] }
        let chunk = (total + Int64(count - 1)) / Int64(count)
        var out: [(Int64, Int64)] = []
        var start: Int64 = 0
        while start < total {
            let end = min(total - 1, start + chunk - 1)
            out.append((start, end))
            start = end + 1
        }
        return out
    }
}

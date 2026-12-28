import Foundation
import AppKit
import Translation
import MagnetMacCore

/// 阶段二扩展：内置搜索的协调器入口（状态存于基类，方法在此）
extension EngineCoordinator {
    /// 清空搜索状态（打开搜索面板时调用）；同步执行，保证面板首帧不残留上一次结果
    func resetSearch() {
        searchResults = []
        searchError = nil
        hasSearched = false
        lastTranslatedQuery = nil
        resultNameTranslations = [:]
        isTranslatingResults = false
        translatedResultIds = []
    }

    /// 执行搜索；错误映射为中文文案存入 searchError
    func performSearch(_ query: String, category: Int = 0) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        searchError = nil
        defer { isSearching = false }
        do {
            // CJK 查询自动翻译为英文再搜索（TPB 英文索引）；翻译失败回退原查询
            var effective = trimmed
            lastTranslatedQuery = nil
            if SearchQueryHints.containsCJK(trimmed),
               let english = await TitleTranslator.toEnglish(trimmed) {
                effective = english
                lastTranslatedQuery = english
            }
            searchResults = try await searchProvider.search(query: effective, category: category)
            hasSearched = true
            // 中文查询：结果标题同步翻译为中文展示
            if SearchQueryHints.containsCJK(trimmed) {
                translateResultNames()
            }
        } catch {
            searchResults = []
            hasSearched = true
            resultNameTranslations = [:]
            isTranslatingResults = false
            translatedResultIds = []
            searchError = error.localizedDescription
        }
    }

    /// CJK 查询时把结果标题逐条翻译为中文（串行请求，避开免费端点并发限流）；
    /// 翻译期间列表只展示已译条目（译好一条出现一条），最终未译的保留原文；
    /// 已是中文的标题直接跳过；命中持久缓存的标题即时回填不耗额度；单条失败重试一次
    func translateResultNames() {
        translatedResultIds = []
        resultNameTranslations = [:]
        var pending: [(id: String, name: String)] = []
        for result in searchResults where !SearchQueryHints.containsCJK(result.name) {
            if let cached = titleTranslationCache[result.name] {
                resultNameTranslations[result.id] = cached
                translatedResultIds.insert(result.id)
            } else {
                pending.append((id: result.id, name: result.name))
            }
        }
        guard !pending.isEmpty else { return }
        isTranslatingResults = true
        Task {
            for item in pending {
                var chinese = await TitleTranslator.toChinese(item.name)
                // 失败重试一次（瞬时限流/超时）
                if chinese == nil {
                    chinese = await TitleTranslator.toChinese(item.name)
                }
                if let chinese {
                    resultNameTranslations[item.id] = chinese
                    titleTranslationCache[item.name] = chinese
                }
                translatedResultIds.insert(item.id)
            }
            UserDefaults.standard.set(titleTranslationCache, forKey: Self.translationCacheKey)
            isTranslatingResults = false
        }
    }

    /// 将搜索结果作为磁力链接加入下载
    /// 添加搜索结果为磁力任务；返回是否成功（供面板「添加成功」提示用）
    @discardableResult
    func addSearchResult(_ result: TorrentSearchResult) async -> Bool {
        // 搜索结果已译的标题直接带入持久缓存，下载列表即时显示中文
        if let chinese = resultNameTranslations[result.id] {
            titleTranslationCache[result.name] = chinese
            UserDefaults.standard.set(titleTranslationCache, forKey: EngineCoordinator.translationCacheKey)
        }
        return await addMagnet(result.magnetLink) != nil
    }
}

// MARK: 下载列表标题翻译（与搜索共用持久缓存）

extension EngineCoordinator {
    /// 下载列表英文标题逐条翻译为中文（串行、每轮上限 50）；
    /// 中文/已缓存标题跳过；后台静默执行，译完行内自动刷新
    func translateTorrentNamesIfNeeded() {
        guard !torrentNameTranslationInFlight else { return }
        let pending = unifiedTorrents
            .filter { item in
                guard !SearchQueryHints.containsCJK(item.name) else { return false }
                if titleTranslationCache[item.name] != nil { return false }
                if case .bt(let torrent) = item,
                   let hash = torrent.hashString,
                   titleTranslationCache[hash] != nil { return false }
                return true
            }
            .prefix(50)
        guard !pending.isEmpty else {
            LocalTranslator.log("no pending names")
            return
        }
        LocalTranslator.log("pending \(pending.count)")
        torrentNameTranslationInFlight = true
        Task {
            for item in pending {
                if let chinese = await TitleTranslator.toChinese(item.name) {
                    titleTranslationCache[item.name] = chinese
                    // 双键：info-hash 不随元数据重命名变化，行内持续命中
                    if case .bt(let torrent) = item, let hash = torrent.hashString {
                        titleTranslationCache[hash] = chinese
                    }
                    UserDefaults.standard.set(titleTranslationCache, forKey: EngineCoordinator.translationCacheKey)
                }
            }
            torrentNameTranslationInFlight = false
        }
    }
}

// MARK: 翻译后端链路（端上优先，MyMemory 回退）

/// 端上翻译（macOS 26+ Translation 框架）：免费、无额度、离线；
/// 需要系统已装对应语言包（系统「翻译」App 一次性下载）；
/// 未安装时 translate 抛 notInstalled——捕获后返回 nil 由调用方回退在线通道
@available(macOS 26.0, *)
actor OnDeviceTranslator {
    static let shared = OnDeviceTranslator()
    private var session: TranslationSession?

    private func ensureSession(source: Locale.Language, target: Locale.Language) throws -> TranslationSession {
        if let session, session.sourceLanguage == source, session.targetLanguage == target {
            return session
        }
        let session = TranslationSession(installedSource: source, target: target)
        self.session = session
        return session
    }

    func translate(_ text: String, source: String, target: String) async -> String? {
        do {
            let session = try ensureSession(source: Locale.Language(identifier: source),
                                            target: Locale.Language(identifier: target))
            let response = try await session.translate(text)
            let trimmed = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.lowercased() != text.lowercased() else { return nil }
            return trimmed
        } catch {
            // notInstalled / 模型瞬时故障：返回 nil 回退在线通道
            return nil
        }
    }
}

/// 翻译后端：Apple 端上 Translation 优先（macOS 26+），其次内置离线 llama-server 模型；
/// 按用户要求不调用任何在线翻译接口；两者都不可用时返回 nil 保留原文
enum TitleTranslator {
    static func toChinese(_ text: String) async -> String? {
        if #available(macOS 26.0, *) {
            if let result = await OnDeviceTranslator.shared.translate(text, source: "en", target: "zh-Hans") {
                return result
            }
        }
        return await LocalTranslator.translate(text, toChinese: true)
    }

    static func toEnglish(_ text: String) async -> String? {
        if #available(macOS 26.0, *) {
            if let result = await OnDeviceTranslator.shared.translate(text, source: "zh-Hans", target: "en") {
                return result
            }
        }
        return await LocalTranslator.translate(text, toChinese: false)
    }
}

// MARK: 内置离线翻译（llama-server 本地推理）

/// 包内离线翻译运行时：懒启动 localhost 的 llama-server 子进程（Metal 推理），
/// 首次翻译请求时拉起、app 退出自动终止；全程零网络请求
enum LocalTranslator {
    private static let port = 48123
    private static let promptEN2ZH = "你是翻译引擎。将用户给出的英文影视/资源标题翻译成简体中文。片名用通用译名，年份、分辨率、编码等标记保留原文，只输出译文，不要解释。"
    private static let promptZH2EN = "你是翻译引擎。把用户给出的简体中文影视/资源关键词翻译成英文检索词，只输出结果。"
    private static var process: Process?
    private static var ready = false
    private static var terminationObserved = false

    private static var serverURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    /// 调试日志走 stderr（无缓冲）；stdout 重定向到文件时是全缓冲的，看不见
    static func log(_ message: String) {
        FileHandle.standardError.write(Data("[LocalTranslator] \(message)\n".utf8))
    }

    private static func healthy() async -> Bool {
        var request = URLRequest(url: serverURL.appendingPathComponent("health"))
        request.timeoutInterval = 2
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    private static func ensureServer() async -> Bool {
        if ready, await healthy() { return true }
        guard let resource = Bundle.main.resourceURL else {
            log("no resourceURL")
            return false
        }
        let model = resource.appendingPathComponent("qwen.gguf")
        let binary = resource.appendingPathComponent("llama-server")
        guard FileManager.default.isExecutableFile(atPath: binary.path),
              FileManager.default.fileExists(atPath: model.path) else {
            log("missing binary or model in bundle")
            return false
        }
        if !terminationObserved {
            terminationObserved = true
            NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: .main
            ) { _ in LocalTranslator.stop() }
        }
        let proc = Process()
        proc.executableURL = binary
        proc.arguments = ["-m", model.path, "--host", "127.0.0.1", "--port", "\(port)",
                          "-ngl", "99", "-c", "512", "--no-webui"]
        proc.standardOutput = FileHandle.nullDevice
        // 子进程日志落盘到容器临时目录，便于事后查崩溃
        let childLog = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("llama-server-child.log")
        FileManager.default.createFile(atPath: childLog.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: childLog) {
            proc.standardError = handle
        }
        do {
            try proc.run()
            log("spawned")
        } catch {
            log("spawn failed: \(error)")
            return false
        }
        process = proc
        for _ in 0..<30 {
            if await healthy() {
                ready = true
                log("healthy")
                return true
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        log("health timeout")
        return false
    }

    /// 翻译单条（toChinese=true 英→中标题，false 中→英检索词）；失败返回 nil
    static func translate(_ text: String, toChinese: Bool) async -> String? {
        guard await ensureServer() else { return nil }
        var request = URLRequest(url: serverURL.appendingPathComponent("v1/chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        let body: [String: Any] = [
            "messages": [
                ["role": "system", "content": toChinese ? promptEN2ZH : promptZH2EN],
                ["role": "user", "content": text],
            ],
            "max_tokens": 96,
            "temperature": 0,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else { return nil }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 与原文相同（含空白/大小写差异）的译文不入库，避免行内显示「译了等于没译」
        let normalize: (String) -> String = { $0.replacingOccurrences(of: " ", with: "").lowercased() }
        guard normalize(trimmed) != normalize(text) else { return nil }
        return trimmed
    }

    /// app 退出时终止子进程
    static func stop() {
        process?.terminate()
        process = nil
        ready = false
    }
}

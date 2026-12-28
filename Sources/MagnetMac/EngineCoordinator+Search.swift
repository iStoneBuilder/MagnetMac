import Foundation
import Translation
import MagnetMacCore

/// 阶段二扩展：内置搜索的协调器入口（状态存于基类，方法在此）
extension EngineCoordinator {
    /// 清空搜索状态（打开搜索面板时调用）
    func resetSearch() async {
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
        let names = Array(Set(unifiedTorrents.map(\.name)))
            .filter { !SearchQueryHints.containsCJK($0) && titleTranslationCache[$0] == nil }
            .prefix(50)
        guard !names.isEmpty else { return }
        torrentNameTranslationInFlight = true
        Task {
            for name in names {
                if let chinese = await TitleTranslator.toChinese(name) {
                    titleTranslationCache[name] = chinese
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

/// 翻译后端链路：端上翻译优先（免费、无额度、离线）；
/// 语言包未装/旧系统/端上失败时回退 MyMemory 在线端点
enum TitleTranslator {
    static func toChinese(_ text: String) async -> String? {
        if #available(macOS 26.0, *) {
            if let result = await OnDeviceTranslator.shared.translate(text, source: "en", target: "zh-Hans") {
                return result
            }
        }
        return await QueryTranslator.toChinese(text)
    }

    static func toEnglish(_ text: String) async -> String? {
        if #available(macOS 26.0, *) {
            if let result = await OnDeviceTranslator.shared.translate(text, source: "zh-Hans", target: "en") {
                return result
            }
        }
        return await QueryTranslator.toEnglish(text)
    }
}

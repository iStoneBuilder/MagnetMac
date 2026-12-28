import Foundation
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
               let english = await QueryTranslator.toEnglish(trimmed) {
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
            searchError = error.localizedDescription
        }
    }

    /// CJK 查询时把结果标题限并发（每批 5 个）翻译为中文，译完一条回填一条；
    /// 失败/与原文相同的保留原文，不影响结果展示
    func translateResultNames() {
        let pending = searchResults
            .prefix(30)
            .filter { resultNameTranslations[$0.id] == nil }
            .map { (id: $0.id, name: $0.name) }
        guard !pending.isEmpty else { return }
        Task {
            var index = 0
            while index < pending.count {
                let batch = Array(pending[index..<min(index + 5, pending.count)])
                index += 5
                await withTaskGroup(of: (String, String?).self) { group in
                    for item in batch {
                        group.addTask {
                            (item.id, await QueryTranslator.toChinese(item.name))
                        }
                    }
                    for await (id, chinese) in group {
                        if let chinese {
                            resultNameTranslations[id] = chinese
                        }
                    }
                }
            }
        }
    }

    /// 将搜索结果作为磁力链接加入下载
    /// 添加搜索结果为磁力任务；返回是否成功（供面板「添加成功」提示用）
    @discardableResult
    func addSearchResult(_ result: TorrentSearchResult) async -> Bool {
        await addMagnet(result.magnetLink) != nil
    }
}

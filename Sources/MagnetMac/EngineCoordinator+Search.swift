import Foundation
import MagnetMacCore

/// 阶段二扩展：内置搜索的协调器入口（状态存于基类，方法在此）
extension EngineCoordinator {
    /// 清空搜索状态（打开搜索面板时调用）
    func resetSearch() async {
        searchResults = []
        searchError = nil
        hasSearched = false
    }

    /// 执行搜索；错误映射为中文文案存入 searchError
    func performSearch(_ query: String, category: Int = 0) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        searchError = nil
        defer { isSearching = false }
        do {
            searchResults = try await searchProvider.search(query: trimmed, category: category)
            hasSearched = true
        } catch {
            searchResults = []
            hasSearched = true
            searchError = error.localizedDescription
        }
    }

    /// 将搜索结果作为磁力链接加入下载
    /// 添加搜索结果为磁力任务；返回是否成功（供面板「添加成功」提示用）
    @discardableResult
    func addSearchResult(_ result: TorrentSearchResult) async -> Bool {
        await addMagnet(result.magnetLink) != nil
    }
}

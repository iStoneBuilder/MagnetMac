import SwiftUI
import AppKit
import MagnetMacCore

/// 启动钩子载体：--open-search 预填的查询（读取即清空）
enum SearchSheetRequest {
    static var pendingQuery: String?
    static func take() -> String? {
        defer { pendingQuery = nil }
        return pendingQuery
    }
}

/// 内置搜索面板（独立页签形态，取代旧的模态弹出框）：查询 → 结果列表 → 一键添加磁力任务 / 复制磁力链接
///
/// 状态归属：搜索词/分类用 @AppStorage 持久化、结果与翻译状态在 coordinator，
/// 因此切换页签不丢搜索上下文。
///
/// 责任说明：本面板为通用多源搜索能力，检索结果由第三方公开索引提供；
/// 资源的合法性与版权状态由使用者自行判断，本应用不针对、不推荐特定内容。
struct SearchPaneView: View {
    @Environment(EngineCoordinator.self) private var coordinator
    @AppStorage("searchQuery") private var query = ""
    @AppStorage("searchCategoryRaw") private var categoryRaw = SearchCategory.allCases.first?.rawValue ?? 0
    @AppStorage("searchSourceId") private var sourceId = SearchProviderRegistry.defaultId
    /// ⌘F 聚焦请求计数（每自增一次聚焦搜索框）
    let focusRequestTick: Int
    /// 添加成功后跳转回下载列表
    var onJumpToDownloads: () -> Void = {}
    /// 「添加成功」toast
    @State private var addedToast = false
    @FocusState private var queryFocused: Bool

    private var category: Binding<SearchCategory> {
        Binding(
            get: { SearchCategory(rawValue: categoryRaw) ?? .all },
            set: { categoryRaw = $0.rawValue }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索种子 / 磁力资源（建议英文关键词）", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($queryFocused)
                    .onSubmit(runSearch)
                Picker("分类", selection: category) {
                    ForEach(SearchCategory.allCases) { cat in
                        Text(cat.displayName).tag(cat)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 110)
                Picker("源", selection: $sourceId) {
                    ForEach(SearchProviderRegistry.all, id: \.id) { provider in
                        Text(provider.name).tag(provider.id)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 140)
                Button("搜索") { runSearch() }
                    .disabled(coordinator.isSearching
                              || query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()

            if SearchQueryHints.containsCJK(query) {
                if let translated = coordinator.lastTranslatedQuery {
                    Label("已自动翻译为英文检索：\(translated)（源站为英文索引，翻译提升命中率）",
                          systemImage: "arrow.left.arrow.right.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.blue)
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                } else if coordinator.hasSearched {
                    Label("系统端上翻译语言包未安装，本次按原中文关键词检索；在系统设置安装英⇄中语言包后启用端上翻译（免费、离线、无额度）",
                          systemImage: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                } else {
                    Label("中文关键词将自动翻译为英文后检索（源站为英文索引）",
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                }
            }
            if !coordinator.isTranslatingResults {
                let failedTitles = coordinator.searchResults.filter {
                    coordinator.translatedResultIds.contains($0.id)
                        && coordinator.resultNameTranslations[$0.id] == nil
                        && !SearchQueryHints.containsCJK($0.name)
                }.count
                if failedTitles > 0 {
                    Label("\(failedTitles) 条标题未翻译（系统端上翻译语言包未安装），保留原文",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                }
            }

            Divider()

            content

            Divider()

            HStack {
                Text("来源：The Pirate Bay 公共 API；添加结果即创建磁力下载任务；资源合法性请自行判断")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding()
        }
        .overlay(alignment: .top) {
            if addedToast {
                HStack(spacing: 10) {
                    Label("添加成功，任务已加入下载列表", systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.green)
                    Button("去看") {
                        addedToast = false
                        onJumpToDownloads()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.green.opacity(0.5)))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onAppear {
            if let q = SearchSheetRequest.take() {
                query = q
                coordinator.resetSearch()
            }
            queryFocused = true
        }
        .onChange(of: focusRequestTick) { _, _ in queryFocused = true }
        .onExitCommand { queryFocused = false }
    }

    @ViewBuilder
    private var content: some View {
        if coordinator.isSearching {
            VStack(spacing: 8) {
                Spacer()
                ProgressView()
                Text("搜索中…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        } else if let error = coordinator.searchError {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
        } else if !coordinator.hasSearched {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "text.magnifyingglass")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text("输入关键词开始搜索")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        } else if coordinator.searchResults.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                Text("无结果")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        } else {
            // 翻译期间只展示已译条目（译好一条出现一条），完成后展示全量；
            // ScrollView + 自绘整宽分割线：List 默认 inset 样式的行分割线左侧不完整
            let visible = coordinator.isTranslatingResults
                ? coordinator.searchResults.filter { coordinator.translatedResultIds.contains($0.id) }
                : coordinator.searchResults
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, result in
                            if index > 0 {
                                Divider()
                            }
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 4) {
                                        Text(coordinator.resultNameTranslations[result.id] ?? result.name)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        if coordinator.resultNameTranslations[result.id] != nil {
                                            Text("译")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(Color.accentColor.opacity(0.75)))
                                        }
                                    }
                                    .help(coordinator.resultNameTranslations[result.id] != nil
                                          ? "原文：\(result.name)"
                                          : result.name)
                                    HStack(spacing: 10) {
                                        Text(DisplayFormatter.size(bytes: result.sizeBytes))
                                        Label("\(result.seeders)", systemImage: "arrow.up")
                                        Label("\(result.leechers)", systemImage: "arrow.down")
                                        Text(result.sourceName)
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("复制磁力") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(result.magnetLink, forType: .string)
                                }
                                Button("添加") {
                                    Task {
                                        if await coordinator.addSearchResult(result) {
                                            withAnimation(.easeOut(duration: 0.2)) { addedToast = true }
                                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                                            addedToast = false
                                        }
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
        }
    }

    private func runSearch() {
        Task { await coordinator.performSearch(query, category: category.wrappedValue.rawValue) }
    }
}
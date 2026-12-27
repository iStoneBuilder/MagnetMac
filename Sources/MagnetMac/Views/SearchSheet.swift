import SwiftUI
import AppKit
import MagnetMacCore

/// 内置搜索面板：查询 → 结果列表 → 一键添加磁力任务 / 复制磁力链接
struct SearchSheet: View {
    @Environment(EngineCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: SearchCategory = .all

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索种子 / 磁力资源（建议英文关键词）", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(runSearch)
                Picker("分类", selection: $category) {
                    ForEach(SearchCategory.allCases) { cat in
                        Text(cat.displayName).tag(cat)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 110)
                Button("搜索") { runSearch() }
                    .disabled(coordinator.isSearching
                              || query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()

            if SearchQueryHints.containsCJK(query) {
                Label("搜索源为英文索引（The Pirate Bay）：中文关键词往往命中无关资源，建议改用英文关键词。",
                      systemImage: "info.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal)
                    .padding(.bottom, 6)
            }

            Divider()

            content

            Divider()

            HStack {
                Text("来源：The Pirate Bay 公共 API；添加结果即创建磁力下载任务")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("关闭") { dismiss() }
            }
            .padding()
        }
        .frame(width: 680, height: 440)
        .onAppear {
            Task { await coordinator.resetSearch() }
        }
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
            List(coordinator.searchResults) { result in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(result.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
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
                        Task { await coordinator.addSearchResult(result) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func runSearch() {
        Task { await coordinator.performSearch(query, category: category.rawValue) }
    }
}

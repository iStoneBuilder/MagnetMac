import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MagnetMacCore

struct ContentView: View {
    @Environment(EngineCoordinator.self) private var coordinator
    @State private var selection = Set<String>()   // 统一 id（bt-/direct- 前缀）
    @State private var showAddSheet = false
    @State private var showDeleteConfirm = false
    @State private var seedingTarget: TorrentItem?
    /// 搜索独立页签（取代旧的模态弹出框；用户确认方案）
    @AppStorage("isSearchTab") private var isSearchTab = false
    /// ⌘F 聚焦请求计数（透传给搜索面板）
    @State private var searchFocusTick = 0
    /// 列表筛选持久化（重启保持上次选择）
    @AppStorage("torrentListFilter") private var filterRaw: String = TorrentListFilter.active.rawValue

    private var listFilter: TorrentListFilter {
        TorrentListFilter(rawValue: filterRaw) ?? .active
    }

    private var listFilterBinding: Binding<TorrentListFilter> {
        Binding(
            get: { listFilter },
            set: { filterRaw = $0.rawValue }
        )
    }
    @State private var contentTorrent: TorrentItem?
    /// 工具栏禁用态按钮被点击时的提示文案
    @State private var toolbarNotice: String?

    // 工具栏按钮可用态（不可用时点击给出提示而非静默禁用）
    private var canResume: Bool { !selection.isEmpty && selectionHas(paused: true) }
    private var canPause: Bool { !selection.isEmpty && selectionHas(paused: false) }
    private var canDelete: Bool { !selection.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            EngineStatusBar()

            if isSearchTab {
                SearchPaneView(
                    focusRequestTick: searchFocusTick,
                    onJumpToDownloads: { isSearchTab = false }
                )
            } else {
                List(selection: $selection) {
                ForEach(filteredUnified) { unified in
                    TorrentRowView(unified: unified) {
                        selection = [unified.id]
                        showDeleteConfirm = true
                    }
                    .contextMenu {
                        rowContextMenu(for: unified)
                    }
                }
                }
                .listStyle(.inset)
                .overlay {
                    if listFilter == .completed && filteredUnified.isEmpty {
                    // 「已完成」页无数据态：不展示添加任务入口
                    CompletedEmptyView()
                } else if coordinator.torrents.isEmpty && coordinator.directTasks.isEmpty {
                    EmptyStateView(showAddSheet: $showAddSheet)
                } else if filteredUnified.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("当前筛选（\(listFilter.displayName)）下没有任务")
                            .font(.headline)
                        Text("添加磁力链接、http(s) 直链或 .torrent 文件开始下载；\n也可以直接在浏览器里点磁力链接唤起本应用。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("添加任务…") { showAddSheet = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(40)
                }
            }
            }
        }
        .toolbar { toolbarContent }
        .background {
            // ⌘F：搜索页签已开→聚焦搜索框；未开→切到搜索页
            Button("") {
                if isSearchTab {
                    searchFocusTick += 1
                } else {
                    isSearchTab = true
                }
            }
            .keyboardShortcut("f", modifiers: .command)
            .hidden()
        }
        .sheet(isPresented: $showAddSheet) {
            AddTorrentSheet()
        }
        .sheet(item: $seedingTarget) { torrent in
            SeedingSettingsSheet(torrent: torrent)
        }
        .onAppear {
            // --open-search 截图钩子：启动即切到搜索页签并预填查询（面板 onAppear 取查询）
            if SearchSheetRequest.pendingQuery != nil {
                isSearchTab = true
            }
            // 下载列表标题翻译：进入主界面即触发一轮
            coordinator.translateTorrentNamesIfNeeded()
            // 兜底：系统偶发恢复出超小窗口帧时，强制回默认尺寸并居中
            for attempt in 0..<6 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 * Double(attempt)) {
                    for w in NSApp.windows where w.styleMask.contains(.titled) && w.styleMask.contains(.closable) && w.frame.width < 400 {
                        w.setContentSize(NSSize(width: 880, height: 560))
                        w.center()
                    }
                }
            }
        }
        .onChange(of: coordinator.unifiedTorrents.count) { _, _ in
            coordinator.translateTorrentNamesIfNeeded()
        }
        .sheet(item: $contentTorrent) { torrent in
            TorrentContentSheet(torrent: torrent)
        }
        .sheet(isPresented: Binding(
            get: { coordinator.engineMissing },
            set: { if !$0 { coordinator.engineMissing = false } }
        )) {
            EngineInstallSheet()
        }
        .alert("删除任务", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("仅移除任务") {
                Task {
                    await coordinator.removeUnified(Array(selection), deleteFiles: false)
                    selection.removeAll()
                }
            }
            Button("移除并删除文件", role: .destructive) {
                Task {
                    await coordinator.removeUnified(Array(selection), deleteFiles: true)
                    selection.removeAll()
                }
            }
        } message: {
            Text("确定要删除选中的 \(selection.count) 个任务吗？")
        }
        .alert("提示", isPresented: Binding(get: { toolbarNotice != nil }, set: { if !$0 { toolbarNotice = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(toolbarNotice ?? "")
        }
        .frame(minWidth: 720, minHeight: 460)
    }

    // MARK: 工具栏

    /// 自绘分段控件：下载中 / 已完成 / 搜索 三段 + 选中指示器滑动切换
    private var filterSegmentControl: some View {
        let titles = [TorrentListFilter.active.displayName, TorrentListFilter.completed.displayName, "搜索"]
        let segmentWidth: CGFloat = 76
        let spacing: CGFloat = 2
        let selectedIndex = isSearchTab ? 2 : (listFilter == .completed ? 1 : 0)

        return ZStack(alignment: .leading) {
            // 滑动指示器：单一强调色块垫在文字下层，切换时平滑划过分段之间
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.accentColor)
                .frame(width: segmentWidth)
                .offset(x: CGFloat(selectedIndex) * (segmentWidth + spacing))

            HStack(spacing: spacing) {
                ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                    let selected = selectedIndex == index
                    Button {
                        switch index {
                        case 0:
                            filterRaw = TorrentListFilter.active.rawValue
                            isSearchTab = false
                        case 1:
                            filterRaw = TorrentListFilter.completed.rawValue
                            isSearchTab = false
                        default:
                            isSearchTab = true
                        }
                    } label: {
                        Text(title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(selected ? Color.white : Color.secondary)
                            .frame(width: segmentWidth)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(selected ? "当前查看：\(title)" : "切换到\(title)")
                    .accessibilityLabel(title == "搜索" ? "切换到搜索" : "按\(title)筛选")
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.08))
        )
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: selectedIndex)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            // 全部控件收进同一 HStack：按钮间距统一 2pt，图标紧凑排列
            HStack(spacing: 2) {
                filterSegmentControl

                Button {
                    let dir = coordinator.settings.downloadDirectory
                    if !dir.isEmpty { NSWorkspace.shared.open(URL(fileURLWithPath: dir)) }
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(ToolbarPressStyle())
                .accessibilityLabel("查看文件")
                .help("打开默认下载文件夹")

                Button {
                    isSearchTab = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(ToolbarPressStyle())
                .accessibilityLabel("搜索")
                .help("搜索种子 / 磁力资源（独立页签）")

                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(ToolbarPressStyle())
                .accessibilityLabel("添加任务")
                .help("添加磁力链接、http(s) 直链或 .torrent 文件")
                .keyboardShortcut("n", modifiers: .command)

                Button {
                    guard canResume else { toolbarNotice = "请先选中处于「已暂停」的任务"; return }
                    Task { await coordinator.resumeUnified(Array(selection)) }
                } label: {
                    Image(systemName: "play")
                }
                .buttonStyle(ToolbarPressStyle())
                .accessibilityLabel("继续")
                .opacity(canResume ? 1 : 0.4)
                .help("继续选中的任务")

                Button {
                    guard canPause else { toolbarNotice = "请先选中下载中/做种的任务"; return }
                    Task { await coordinator.pauseUnified(Array(selection)) }
                } label: {
                    Image(systemName: "pause")
                }
                .buttonStyle(ToolbarPressStyle())
                .accessibilityLabel("暂停")
                .opacity(canPause ? 1 : 0.4)
                .help("暂停选中的任务")

                Button(role: .destructive) {
                    guard canDelete else { toolbarNotice = "请先选择要删除的任务"; return }
                    showDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(ToolbarPressStyle())
                .accessibilityLabel("删除")
                .opacity(canDelete ? 1 : 0.4)
                .help("删除选中的任务")

                // 设置按钮：与其余工具栏按钮统一为同尺寸图标方块
                SettingsLink {
                    Image(systemName: "gearshape.fill")
                }
                .buttonStyle(ToolbarPressStyle())
                .accessibilityLabel("设置")
                .help("设置（⌘,）")
            }
        }
    }

    private var maxQueuePosition: Int {
        coordinator.torrents.map(\.queuePosition).max() ?? 0
    }

    /// 按筛选条件过滤后的统一列表（BT + 直链）
    private var filteredUnified: [UnifiedDownload] {
        coordinator.unifiedTorrents.filter { listFilter.matches($0) }
    }

    private var selectedUnified: [UnifiedDownload] {
        coordinator.unifiedTorrents.filter { selection.contains($0.id) }
    }

    private func selectionHas(paused: Bool) -> Bool {
        selectedUnified.contains { unified in
            paused ? unified.displayStatus == .paused
                   : unified.displayStatus == .downloading || unified.displayStatus == .checking
        }
    }

    // MARK: 行右键菜单

    @ViewBuilder
    private func rowContextMenu(for unified: UnifiedDownload) -> some View {
        switch unified {
        case .bt(let torrent):
            rowContextMenu(for: torrent)
        case .direct(let item):
            if item.state == .paused || item.state == .failed {
                Button("继续") {
                    Task { await coordinator.resumeUnified([unified.id]) }
                }
            } else if item.state == .running {
                Button("暂停") {
                    Task { await coordinator.pauseUnified([unified.id]) }
                }
            }
            Button("打开保存目录") {
                let dir = (item.path as NSString).deletingLastPathComponent
                NSWorkspace.shared.open(URL(fileURLWithPath: dir))
            }
            Divider()
            Button("删除…", role: .destructive) {
                selection = [unified.id]
                showDeleteConfirm = true
            }
        }
    }

    @ViewBuilder
    private func rowContextMenu(for torrent: TorrentItem) -> some View {
        if torrent.status.isPaused {
            Button("继续") {
                Task { await coordinator.resume([torrent.id]) }
            }
        } else {
            Button("暂停") {
                Task { await coordinator.pause([torrent.id]) }
            }
        }

        Menu("队列") {
            Button("移到顶部") {
                Task { await coordinator.moveTorrents([torrent.id], direction: .top) }
            }
            .disabled(torrent.queuePosition <= 0)
            Button("上移") {
                Task { await coordinator.moveTorrents([torrent.id], direction: .up) }
            }
            .disabled(torrent.queuePosition <= 0)
            Button("下移") {
                Task { await coordinator.moveTorrents([torrent.id], direction: .down) }
            }
            .disabled(torrent.queuePosition >= maxQueuePosition)
            Button("移到底部") {
                Task { await coordinator.moveTorrents([torrent.id], direction: .bottom) }
            }
            .disabled(torrent.queuePosition >= maxQueuePosition)
        }

        Button("查看文件…") {
            contentTorrent = torrent
        }
        .disabled(!torrent.hasMetadata)

        Divider()

        Button("做种设置…") {
            seedingTarget = torrent
        }
        .disabled(torrent.status != .seeding && torrent.seedRatioMode != 1)

        Button("设置保存目录…") {
            if let dir = FolderPicker.choose(prompt: "选择") {
                Task { await coordinator.moveTorrent(torrent.id, to: dir) }
            }
        }

        Button("打开保存目录") {
            revealDownloadDir(torrent)
        }
        .disabled(torrent.downloadDir.isEmpty)

        Divider()

        Button("删除…", role: .destructive) {
            selection = ["bt-\(torrent.id)"]
            showDeleteConfirm = true
        }
    }

    private func revealDownloadDir(_ torrent: TorrentItem) {
        guard !torrent.downloadDir.isEmpty else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: torrent.downloadDir))
    }
}

// MARK: - 工具栏按钮按压反馈

/// 让工具栏图标按钮既「看起来可点」又「点下去反馈明显」：
/// 常显圆角底+细描边（读作按钮），按下时强调色填充+描边+缩放
struct ToolbarPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // 统一工具栏按钮尺寸：所有按钮（含设置齿轮）占同样大小的方块；
            // 24pt 窄方块 + 无内边距，图标间可见间距压到 ~10px
            .frame(width: 24, height: 26)
            .padding(.horizontal, 0)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(configuration.isPressed ? Color.accentColor.opacity(0.35) : Color.clear)
            )
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 空状态

struct EmptyStateView: View {
    @Binding var showAddSheet: Bool

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("暂无下载任务")
                .font(.headline)
            Text("添加磁力链接、http(s) 直链或 .torrent 文件开始下载；\n也可以直接在浏览器里点磁力链接唤起本应用。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("添加任务…") { showAddSheet = true }
                .buttonStyle(.borderedProminent)
        }
        .padding(40)
    }
}

/// 「已完成」筛选无数据态：无数据图标 + 提示，不含添加任务入口
struct CompletedEmptyView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "archivebox")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("暂无已完成任务")
                .font(.headline)
            Text("任务下载完成后会自动归集到这里")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
    }
}

// MARK: - 文件夹选择

enum FolderPicker {
    static func choose(prompt: String = "选择") -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

// MARK: - 引擎一键安装面板

/// 引擎缺失时的安装面板：一键 brew 安装、输出实时可见、失败可重试
private struct EngineInstallSheet: View {
    @Environment(EngineCoordinator.self) private var coordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("未检测到 transmission 引擎")
                .font(.headline)
            Text("MagnetMac 依赖开源引擎 transmission-daemon。点「立即安装」可由应用通过 Homebrew 自动安装（需联网，约数分钟）。")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            switch coordinator.engineInstallPhase {
            case .idle:
                HStack {
                    Button("立即安装") { coordinator.installEngine() }
                        .buttonStyle(.borderedProminent)
                    Button("暂不") {
                        coordinator.engineMissing = false
                    }
                }
            case .installing:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在安装引擎…（brew install transmission-cli）")
                        .font(.subheadline)
                }
                logView
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.subheadline)
                logView
                HStack {
                    Button("重试") { coordinator.installEngine() }
                        .buttonStyle(.borderedProminent)
                    Button("知道了") {
                        coordinator.engineMissing = false
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
    }

    @ViewBuilder
    private var logView: some View {
        ScrollView {
            Text(coordinator.engineInstallLog.joined())
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .background(.quaternary.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

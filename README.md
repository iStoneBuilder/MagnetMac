# MagnetMac

macOS 原生 BitTorrent / 磁力链接下载客户端，对标 qBittorrent 的核心体验：
下载管理库、实时进度、限速、队列基础能力。

**当前版本**：0.3.0 · macOS 14+ · SwiftUI + transmission · [在线主页](https://iStoneBuilder.github.io/MagnetMac/)

**架构**：纯 SwiftUI 界面 + [transmission](https://transmissionbt.com/) 引擎
（Homebrew `transmission-cli`）。App 以受管子进程方式运行
`transmission-daemon --foreground`，通过 JSON-RPC 通信——协议工作全部交给
成熟引擎，App 只做界面与编排。选型理由与 macOS 27 上的关键坑见
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 功能（MVP）

- **引擎管理**：自动发现并启动 transmission-daemon（独立配置目录、动态端口、
  崩溃自动重启、app 退出同步清理、孤儿进程回收）
- **magnet: 协议**：注册 `magnet` URL scheme；浏览器/终端点磁力链接唤起 App
  并自动建任务（App 未运行与已运行均支持）；`.torrent` 文件亦可打开
- **任务列表**：名称、进度 %、下载/上传速度、peer 数、大小、状态、剩余时间，
  1.5s 轮询实时刷新；磁力链接元数据获取阶段显示专属进度
- **任务操作**：暂停 / 继续 / 删除（可选连同文件）/ 修改保存目录 / 打开保存目录，
  支持多选批量操作与行内快捷删除
- **设置**：默认下载目录、全局下载/上传限速（KB/s）、引擎路径与重启、引擎日志
- **队列管理**（阶段二）：队列排序（上移/下移/置顶/置底）、列表按队列位置排列
- **做种管理**（阶段二）：做种率/做种时长实时展示；单任务做种率目标，达标自动停止做种
- **定时调度**（阶段二）：引擎原生时间段限速（重启后仍生效）+ 应用级时间段自动暂停/恢复
- **内置搜索**（阶段二）：The Pirate Bay 公共 API，结果一键添加磁力任务
- **内置离线翻译**（v0.2.0）：包内捆绑 llama.cpp 运行时与 Qwen2.5 GGUF 模型（Metal 推理、零在线请求）；翻译链路：Apple 端上 Translation 优先 → 本地离线模型；中文搜索关键词与结果标题自动翻译，结果逐条回填
- **搜索独立页签**（v0.3.0）：工具栏三段切换（下载中/已完成/搜索），搜索视图全宽展示；
  搜索词/分类/结果切页签不丢；⌘F 聚焦、回车搜索；添加成功一键跳回下载列表
- **连接与下载优化**（v0.3.0）：设置页「连接」「诊断」分类——UPnP/NAT-PMP 端口映射、
  IPv6 peer、局域网发现、连接上限、tracker 注入（ngosang top12）；磁盘缓存 32MB；
  停滞检测自动 reannounce + 行内徽章；直链 >8MB 自动 6 段并行下载；下载期间持有防睡眠断言
- **菜单栏快捷面板**（阶段二）：全局速度、进行中任务、快速添加磁力、打开主窗口
- **内容查看**：任务右键「查看文件…」打开文件面板（文件清单、大小、完成度、
  Finder 定位、打开保存目录）；工具栏「查看文件」始终可点，直接打开默认下载文件夹；
  列表工具栏提供 下载中/已完成 状态筛选（本机策略禁止做种，无「做种中」视图）
- **工具栏交互**：图标按钮带按压缩放 + 高亮反馈；无合适选中时点击
  继续 / 暂停 / 删除 会弹窗提示原因，而非静默禁用
- **本机禁做种策略**：新任务添加时即写入 seedRatioMode=1 + seedRatioLimit=0，
  引擎会在任务完成进入做种时立即自动停止（实测确认）；启动时对历史做种任务回填。
  如需单任务例外，用任务右键「做种设置」设定目标做种率（会话内生效）

## 应用图标

- 主视觉：玻璃蓝 link + 下载箭头 + 放射光线，由 `Scripts/make-icon.swift`
  矢量生成 iconset / icns 并配进 .app
- **亮 / 暗双变体**：`AppIcon.icns`（亮色）与 `AppIconDark.icns`（暗色，
  深 navy 底 + 高对比母题，暗桌面不下沉、小尺寸仍可辨）
- 运行时跟随系统明暗自动切换 Dock 图标（启动 / 系统明暗切换 / 回前台
  三个时机检测）；菜单栏 glyph 使用 SF Symbol，自动适配明暗

## 环境要求

- macOS 14+（开发验证于 macOS 27.3.1 / Apple Silicon）
- Xcode 或 Command Line Tools（Swift 5.9+；**SwiftUI 宏需要完整 Xcode**，
  构建脚本会自动探测常见 Xcode 路径并用 `DEVELOPER_DIR` 指过去）
- 引擎：**内置于安装包**（transmission-daemon 随 .app 打包在
  `Contents/Frameworks/`，含 libevent/libpsl/libminiupnpc，@loader_path 相对加载），
  最终用户零依赖；构建机本地打包源为 Homebrew `transmission-cli`

## 构建与运行

```bash
# 1. 安装引擎（若未装）
brew install transmission-cli

# 2. 构建（产出 build/MagnetMac.app，ad-hoc 签名并注册 LaunchServices）
./Scripts/build.sh            # Debug
./Scripts/build.sh --release  # Release

# 3. 运行
open build/MagnetMac.app
```

首次运行说明：

- App 会自动拉起自己的 transmission-daemon 实例（配置目录
  `~/Library/Application Support/MagnetMac/transmission`，与系统里其它
  transmission 实例互不干扰）。
- 默认下载目录为 `~/Downloads`。首次写入时 macOS 会弹出一次
  「MagnetMac 想要访问下载文件夹」授权（TCC），属正常现象。
- 若提示找不到引擎：引擎已内置，正常情况不会缺失；如确实缺失（旧包/异常）
  会弹出安装面板一键 brew 安装，也可手动 `brew install transmission-cli`，
  或在设置 → 引擎 中手动指定路径。
- **App Sandbox**：应用已启用沙盒（MAS 要求）；配置目录映射到容器内，
  下载目录经 `files.downloads` entitlement 写入 ~/Downloads。
- 各设置页界面截图见 `docs/screenshots/`。

## 阶段二功能速览

- **队列**：任务右键 → 队列 → 上移/下移/置顶/置底；列表顺序即下载队列顺序
- **做种**：做种中的任务行显示做种率与已做种时长；右键 → 做种设置 可设定
  做种率目标（如 1.0），达到后引擎自动停止做种。注意本机默认禁止做种：
  新任务完成时引擎会自动停止做种（seedRatioLimit=0），例外仅对单任务生效
- **调度**：设置 → 调度。两种机制：
  - 「定时限速」写入引擎原生调度器（时间段内切换为指定限速值，App 重启仍生效）
  - 「时间段自动暂停」为应用级调度：窗口内自动暂停全部运行中任务，
    窗口结束后仅恢复由该规则暂停的任务
- **搜索**：工具栏 搜索（⌘F）或菜单栏面板外的主窗口入口；来源为 The Pirate Bay
  公共 API，结果可一键添加或复制磁力链接
- **菜单栏**：屏幕右上菜单栏常驻图标；下载时 label 显示实时速度；
  点开面板可见全局速度、进行中任务 Top6、快速添加磁力链接

## magnet: 协议与默认处理程序

App 已在 Info.plist 声明 `magnet` scheme 并注册到 LaunchServices。
若机器上已有其它 BT 客户端（如迅雷）注册了同一 scheme，系统可能仍把
磁力链接默认交给它。两种处理方式：

- 单次：右键磁力链接 → 打开方式 → MagnetMac；
- 永久：在浏览器/访达中把 MagnetMac 设为 magnet 链接的默认打开方式。

验证注册是否生效：

```bash
open -a MagnetMac "magnet:?xt=urn:btih:<40位hash>"
```

## 项目结构

```
MagnetMac/
├── Package.swift                 # SwiftPM：Core 库 + App + 验收工具 + 测试
├── Resources/Info.plist          # .app 打包用（magnet scheme、文档类型等）
├── Resources/AppIcon*.icns       # 应用图标亮 / 暗双变体
├── Scripts/build.sh              # 构建 + 组包 + 签名 + LaunchServices 注册
├── Scripts/make-icon.swift       # 应用图标矢量生成（iconset / icns）
├── Sources/
│   ├── MagnetMacCore/            # 引擎无关核心层
│   │   ├── Models/               #   任务/会话/参数/错误/状态模型
│   │   ├── Engine/               #   RPC 客户端、daemon 进程管理、引擎适配器
│   │   └── Support/              #   磁力链接解析、端口探测、daemon 定位、shell 工具
│   ├── MagnetMac/                # SwiftUI 层
│   │   ├── MagnetMacApp.swift    #   App 入口（onOpenURL 路由 magnet/torrent）
│   │   ├── EngineCoordinator.swift # 轮询、URL 队列、用户操作、退出清理
│   │   ├── AppSettings.swift     #   UserDefaults 持久化设置
│   │   ├── Support/              #   格式化
│   │   └── Views/                #   列表/行/状态栏/添加面板/设置
│   └── EngineSmoke/              # 无头验收工具（不进 .app）
├── Tests/MagnetMacCoreTests/     # 单元测试（解析/映射/端口）
└── docs/ARCHITECTURE.md          # 架构与选型（含 macOS 27 fork 崩溃根因）
```

## 测试

```bash
# 单元测试（64 用例：磁力链接解析 / 任务映射 / 端口探测 /
#           直链下载 / 调度规则 / 搜索源 / shell 工具）
swift test

# 端到端验收（需要真实网络与已安装的引擎）：
# 启动 daemon → 加磁力链接 → 等元数据与下载推进 → 暂停 → 继续 → 持续下载 → 删除
./build/EngineSmoke e2e --magnet "magnet:?xt=urn:btih:<hash>&dn=name&tr=<tracker>" \
    --timeout 300 --settle 15

# 引擎环境诊断
./build/EngineSmoke diagnose

# 搜索源连通性验证
./build/EngineSmoke search ubuntu
```

## 直链下载（http/https）

与 BT/磁力并列的第二种下载类型，**内置 URLSession 下载器**实现（不新增 daemon）：

- **同一入口添加**：添加窗粘贴框自动识别 磁力（magnet:?）/ http(s) 直链 / .torrent 路径
- **统一列表**：直链与 BT 任务混排同一列表，行内以「直链 / BT」徽章与图标区分；
  进度/速度/剩余时间/暂停/继续/删除/筛选 全部通用
- **断点续传**：部分文件以 `<name>.part` 落盘；暂停/崩溃后继续时从 `.part` 当前大小
  发 `Range: bytes=N-` 请求（206 追加写、200 重写、其它状态码报错）；完成后改名落盘
- **下载目录统一**：与 BT 任务共用设置里的下载目录
- **持久化**：任务清单存支持目录 `direct-tasks.json`；重启后未完成任务恢复为「已暂停」
  （不自动续传，避免启动惊群），手动继续即从 .part 续传
- **文件名**：取 URL 末段并 percent-decode；无有效末段回退 `download-<epoch>`；
  同名冲突自动加 `(n)` 后缀
- 无头验收：`EngineSmoke direct <url> <dir> [--pause-after <sec>]`（含暂停→续传演练）

## 已知限制与路线图

已知限制：

- 轮询式状态刷新（transmission RPC 无事件推送），非事件驱动
- 未做 App Sandbox / 公证分发（本地构建直接可用）
- 引擎随包分发未做（需 GPL 合规处理，见 ARCHITECTURE.md §7）
- 单任务带宽优先级（peer 分配权重）在引擎 4.1.5 中仅添加时可设、不可事后修改
  （源码确认），故未暴露该开关；队列位置 + 单任务限速作为替代控制手段
- 内置搜索源为英文索引（The Pirate Bay）：中文关键词往往命中无关资源，
  应用内会提示改英文关键词；可用分类选择（视频/音频/应用/游戏）缩小范围
- 引擎原生调度只做「限速切换」；「暂停/恢复」类调度由应用级调度器实现

### 中文搜索支持现状（2026-12-27 实测）

**层一（现有源上的中文关键词）**：UTF-8 百分号编码、请求参数、响应解析均实测
正常（HTTP 200 + 合法 JSON）；限制在源侧索引语义——apibay 对 CJK 关键词不做
语义匹配、返回热门资源。**2026-12-28 起：CJK 查询自动翻译为英文后再检索**
（MyMemory 免费翻译端点，大陆网络实测可达；Google 翻译端点不可用），
实测「流浪地球」→ The Wandering Earth 命中相关资源；翻译不可达时回退原
查询并提示改英文关键词；面板会展示实际使用的英文关键词。

**层二（中文搜索源）**：未找到干净、稳定且可达的公开中文种子/磁力搜索源。
调研矩阵（本机网络实测）：

| 候选 | 状态 |
|---|---|
| apibay / tpb.wtf（现有 TPB 源） | 可达；中文请求技术链路正常，索引语义忽略 CJK |
| nyaa.si / sukebei.nyaa.si | 连接层不可达 |
| bitsearch.to / magnetdl / p2psou / bttwo / 66bt / magnetdio / p2pdemo / btdigg(.org/.to) | 连接层不可达 |
| btsow(.icu/.me/so2.top) | 落地页可达但搜索后端不可达，且域名轮换 |
| 1337x | 403（Cloudflare） |
| dytt8 | 无站内搜索端点 |
| dy2018 | 有站内搜索端点但索引全死（任意关键词零结果） |
| cilisou | 域名为停放状态（lander） |

结论：不硬凑脆弱爬取源充当「中文源」。接入路径已预留：实现 `SearchProvider`
协议并注册即可，面板届时可升级为多源切换/多选；上表作为后续选源依据。

**责任说明**：内置搜索为通用多源搜索能力，检索结果由第三方公开索引提供；
资源的合法性与版权状态由使用者自行判断，本应用不针对、不推荐、不预筛任何
特定内容。

后续规划：做种队列独立管理增强、搜索多源、传输协议级优化（µTP 参数）、
自动更新与 Sparkle、Developer ID 签名公证。

## 许可

App 代码为本项目原创。transmission 引擎为 GPL 许可的独立进程
（未链接进 App 二进制）；若未来选择随包分发引擎，需按 GPL 要求
提供源码获取方式并声明组件许可。

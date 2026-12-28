# MagnetMac 架构文档

> 版本：MVP（阶段一）
> 更新日期：2026-12-27
> 平台：macOS（Apple Silicon 验证通过），Swift 6 / SwiftUI

## 1. 产品定位

MagnetMac 是一款 macOS 原生 BitTorrent / 磁力链接下载客户端，对标 qBittorrent：
下载管理库、限速、队列、定时调度。本体是轻量 SwiftUI 界面，
**不自行实现 BitTorrent 协议**，而是驱动成熟的开源引擎完成全部协议工作。

## 2. 引擎选型

### 2.1 候选对比

| 方案 | 集成方式 | macOS 集成成本 | 可验证性 | 结论 |
|---|---|---|---|---|
| **transmission-daemon + JSON-RPC** | 子进程 + HTTP RPC | **低**：brew 一条命令安装；协议栈、DHT、PEX、UPnP、做种管理全部由 daemon 承担；SwiftUI 侧只需 HTTP JSON 客户端 | **高**：`transmission-remote` CLI 可对同一 RPC 接口做交叉验证；RPC 返回结构化 JSON，便于断言 | ✅ **选定** |
| libtransmission（静态/动态库） | 嵌入 app 进程 | 高：需自行处理 C++ 互操作、崩溃域与 app 相同、升级需重新编译链接 | 中：无独立进程可交叉验证 | 备选（未来想减少进程数时） |
| libtorrent-rasterbar | 嵌入 app 进程 | 很高：C++ 抽象层工作量大，会话/持久化/做种策略都要自己写 | 低 | 排除（工作量接近从零实现） |
| aria2 | 子进程 + RPC/CLI | 中：安装简单，但 BT 功能是其副业——magnet 元数据获取、DHT 持久化、做种管理较弱，`aria2cmd` 交互面向脚本而非产品化 | 中 | 排除（BT 专项能力不足） |

### 2.2 选定理由（transmission-daemon + JSON-RPC）

1. **职责分离干净**：daemon 进程承担全部协议工作（tracker/DHT/PEX/µTP/加密/做种），
   app 进程只做 UI 与 RPC 调用。协议层崩溃不会拖垮 UI，UI 卡死也不影响下载。
2. **引擎成熟且持续维护**：transmission 4.1.5（2026-12 发布）是最新稳定版，
   20 年以上历史，被大量发行版与商业产品采用。
3. **可验证性强**：daemon 自带 `transmission-remote` CLI，与 app 走完全相同的
   JSON-RPC 接口，开发期可以逐条对照验证 app 行为；MVP 验收脚本直接复用。
4. **安装成本最低**：`brew install transmission-cli` 即得 daemon + remote，
   无需编译、无需捆绑第三方二进制（MVP 阶段；后续发行版可考虑随包分发，见 §7）。
5. **RPC 面覆盖全部 MVP 需求**：任务增删改查、暂停/继续、保存目录、全局限速、
   队列、调度（`session-set`/`torrent-set` 家族）一次到位，阶段二无需换引擎。

### 2.3 关键发现：macOS 27 上必须 `--foreground` 启动 daemon（重要！）

**现象**：transmission-daemon 4.1.5（Homebrew 构建）在 macOS 27.3.1 上，
不加 `--foreground` 启动时，**每次通过 RPC 添加磁力链接必然崩溃**（100% 复现，
与启动方式无关：bash 子进程、`env -i`、launchd 血统均复现）。

**崩溃签名**（`~/Library/Logs/DiagnosticReports/`）：

```
exception: EXC_CRASH / SIGABRT
asi: CoreFoundation: "*** multi-threaded process forked ***"
     libsystem_c: "crashed on child side of fork pre-exec"
faultingThread 回溯：
  tr_ctor::set_metainfo_from_magnet_link
  tr_magnet_metainfo::parseMagnet
  tr_magnet_metainfo::set_name
  tr_strv_convert_utf8            <- libtransmission/utils.mm，Obj-C++ 实现
  objc_msgSend -> initializeNonMetaClass -> _objc_fatal
```

**根因分析**：

1. `transmission-daemon` 默认（无 `--foreground`）在 `tr_daemon::spawn()`
   （`daemon/daemon-posix.cc`）里执行 `fork() + setsid()` 自我守护化
   ——macOS 上 `__APPLE__` 分支走手动 fork，子进程**不 exec 直接继续运行**。
2. fork 出的子进程继承了内核/CoreFoundation 的 fork 痕迹标记。
3. macOS 27 的 CoreFoundation/Obj-C 运行时对「fork 子进程在 exec 前使用
   Foundation」执行安全中止（fork-safety 强化）。
4. daemon 启动阶段不触碰 Foundation；**第一次 Foundation 类初始化发生在添加
   磁力链接时**（解析 `dn` 参数 → `tr_strv_convert_utf8` → `NSString`），
   于是崩溃精确地出现在「加 magnet」这一刻，且每次都一样。
5. 对照实验：加 `--foreground` 启动（启动期不 fork）后，添加同一磁力链接
   成功、daemon 稳定、无新崩溃报告 —— 根因确认。

**工程对策（已落实）**：

- app 一律以 `transmission-daemon --foreground` 作为**受管子进程**启动
  （这本来就是托管引擎的正确姿势：可监控、可重启、可随 app 退出而清理）。
- `EngineProcessManager` 负责：启动、就绪探测（RPC 轮询）、异常退出自动重启
  （指数退避、次数上限）、app 退出时优雅终止。
- 若未来改用非 foreground 模式或嵌入 libtransmission，必须重新评估此问题。

## 3. 总体架构

```
┌─────────────────────────── MagnetMac.app（SwiftUI）───────────────────────────┐
│                                                                                │
│  Views（SwiftUI）                ViewModels（@Observable, MainActor）          │
│  ├ TorrentListView               ├ TorrentListViewModel                       │
│  ├ TorrentRowView                │   ├ 轮询引擎、聚合任务快照                    │
│  ├ ToolbarActions                │   └ 暂停/继续/删除/移动/打开目录              │
│  ├ SettingsView                  └ SettingsViewModel                          │
│  └ MagnetURLRouter                   ├ 默认下载目录 / 全局限速                  │
│      （onOpenURL：magnet: → 建任务）  └ 会话信息展示                             │
│                    │                                                            │
│                    ▼                                                            │
│  MagnetMacCore（Swift Package 库）                                              │
│  ├ Models/         TorrentItem、SessionInfo、AddTorrentParams、EngineError…     │
│  ├ Engine/         TorrentEngine（协议）                                        │
│  │                 ├ TransmissionEngine —— JSON-RPC 客户端                     │
│  │                 │   （X-Transmission-Session-Id 握手、自动重试）              │
│  │                 └ EngineProcessManager —— daemon 子进程生命周期              │
│  │                     （--foreground 启动、就绪探测、崩溃重启、优雅退出）          │
│  └ Support/        MagnetLink 解析、端口探测、路径工具                           │
└────────────────────────────────────────────────────────────────────────────────┘
                    │ HTTP JSON-RPC（127.0.0.1，localhost-only）
                    ▼
┌───────────────────────────────────────────────────────────────────────────────┐
│ transmission-daemon --foreground（Homebrew，app 的受管子进程）                  │
│  全部协议工作：tracker / DHT / PEX / µTP / 做种 / 限速 / 队列                     │
│  配置目录：~/Library/Application Support/MagnetMac/transmission/               │
└───────────────────────────────────────────────────────────────────────────────┘
```

## 4. 模块划分与数据流

### 4.1 分层（对应任务要求）

| 层 | 位置 | 职责 | 依赖方向 |
|---|---|---|---|
| Engine 适配 | `Sources/MagnetMacCore/Engine/` | daemon 进程管理 + JSON-RPC 协议 | → Models |
| Models | `Sources/MagnetMacCore/Models/` | 纯数据：任务快照、会话信息、参数、错误 | 无 |
| ViewModels | `Sources/MagnetMac/ViewModels/` | 状态聚合、用户意图 → 引擎调用、轮询调度 | → Core |
| Views | `Sources/MagnetMac/Views/` | 纯展示与事件上报 | → ViewModels |

ViewModels 不 import SwiftUI 之外的引擎细节；Views 不直接触碰 RPC。
`TorrentEngine` 是协议，未来换引擎（如嵌入 libtransmission）只需新增实现。

### 4.2 数据流（以「用户点暂停」为例）

```
用户点击 ⏸ → TorrentRowView 调 TorrentListViewModel.pause(id:)
  → TransmissionEngine.setSession/torrentSet(id, pause=true)   [RPC]
  → daemon 执行 → 下一轮轮询 torrent-get 返回新状态
  → TorrentItem 快照更新 → @Observable 驱动 SwiftUI 行刷新
```

轮询策略：列表可见时每 2s 拉一次 `torrent-get`（fields 白名单，只取 UI 用到的
字段）+ 每 5s 拉一次 `session-get`/`session-stats`；不可见时暂停轮询。
MVP 不做推送（transmission 无事件流），轮询足够且最稳。

### 4.3 magnet: 协议注册

- `Info.plist` 声明 `CFBundleURLTypes` → scheme `magnet`。
- 浏览器点磁力链 → LaunchServices 唤起/前置 app → SwiftUI `onOpenURL`
  收到 URL → `MagnetLink.parse`（提取 `xt`/`dn`/`tr`）→ 校验 `btih` →
  `TorrentEngine.add(magnetURI:)` → 任务出现在列表。
- app 未运行时点击：URL 经 launch 参数进入，启动流程完成后同样路由到建任务。
  （SwiftUI 统一走 `onOpenURL`，两种场景同一入口。）

### 4.4 daemon 进程管理（EngineProcessManager）

1. **发现 daemon**：设置中的自定义路径 > `/opt/homebrew/bin` > `/usr/local/bin`
   > `brew --prefix` 拼接；找不到时 UI 给出 `brew install transmission-cli` 指引。
2. **启动**：`transmission-daemon --foreground` + 参数：
   - `-g <配置目录>`（app 专有，`~/Library/Application Support/MagnetMac/transmission`）
   - `-p <RPC端口>`（每次启动探测空闲端口，避免与用户已有实例冲突）
   - `-P <peer端口>`（RPC 端口 + 1）
   - `-w <默认下载目录>`、`-o`（DHT）
   - **绝不使用无 `--foreground` 的启动方式**（见 §2.3）。
3. **就绪探测**：轮询 `session-get` 直到成功（超时 15s → 报错并展示 daemon 日志尾部）。
4. **守护**：进程异常退出 → 指数退避重启（1s/2s/4s/8s/16s，上限 5 次后停止并提示）；
   用户主动停止不重启。
5. **退出**：app 终止（`applicationWillTerminate`/信号）→ `SIGTERM` daemon，
   3s 未退出则 `SIGKILL`；daemon 崩溃不影响已下载数据（resume 文件在配置目录）。

### 4.5 RPC 客户端要点（TransmissionEngine）

- 端点：`http://127.0.0.1:<port>/transmission/rpc/`（daemon 默认白名单
  `127.0.0.1,::1`，无鉴权——仅本机回环，风险可控；MVP 不做 RPC 鉴权）。
- **Session-Id 握手**：首次请求返回 409 + `X-Transmission-Session-Id` 头，
  客户端缓存该头后重放请求；此后随请求携带。客户端封装对上层透明。
- 编解码：`Codable` + 严格 fields 白名单；daemon 版本升级新增字段不会破坏解码。
- 错误映射：RPC 错误 result 字符串 → `EngineError`（含中文提示文案）。
- 并发：所有 RPC 经单一 `URLSession`（`.ephemeral` 不需要；默认即可），
  请求串行化到 actor，避免握手竞态。

## 5. 关键设计决策记录（ADR 摘要）

| # | 决策 | 理由 |
|---|---|---|
| 1 | daemon 子进程 + RPC，而非嵌入库 | 崩溃隔离、安装/验证成本最低（§2.2） |
| 2 | `--foreground` 受管启动 | macOS 27 fork-safety 崩溃（§2.3），且便于进程监控 |
| 3 | 每次启动动态探测空闲端口 | 不与用户可能已在跑的 transmission 实例冲突；配置目录隔离 |
| 4 | 轮询而非事件流 | transmission RPC 无推送通道；2s 轮询对下载客户端体验足够 |
| 5 | SwiftPM 构建 + 脚本组装 .app | 无需维护 .xcodeproj，CI/本地一条命令复现；`swift build` 满足任务要求 |
| 6 | 不做 App Sandbox / 不签名分发（MVP） | 需启动子进程、写任意目录；本地构建无 quarantine，直接可用。发行化见 §7 |
| 7 | ViewModels 用 `@Observable`（Observation） | macOS 14+ 原生，无 Combine 样板代码，粒度刷新 |

## 6. MVP 验收路径（对应完成标准）

1. `Scripts/build.sh` → 产出 `build/MagnetMac.app`（ad-hoc 签名）。
2. 启动 app → 自动拉起 daemon（就绪指示）。
3. 浏览器/终端点 `magnet:?xt=...` → app 唤起并自动建任务。
4. 列表实时显示：名称、进度%、下载/上传速度、peer 数、大小、状态。
5. 行内操作：暂停/继续/删除；右键「在 Finder 中显示」「设置保存目录」。
6. 设置：默认下载目录、全局限速（上下行 KB/s）。
7. 真实磁力链（Ubuntu ISO）完整流程：添加 → 下载推进 → 暂停 → 继续 → 删除。

## 7. 阶段二实现记录与后续展望

### 7.1 阶段二已实现（2026-12-27）

| 功能 | 实现要点 | 引擎 RPC 事实（实测） |
|---|---|---|
| 队列管理 | `queue-move-top/up/down/bottom`；列表按 `queuePosition` 排序；右键菜单含边界禁用 | queue-move-* 实测生效（位置交换确认） |
| 做种管理 | 任务行展示 `uploadRatio`/`secondsSeeding`；做种设置面板写 `seedRatioMode=1 + seedRatioLimit` | `uploadRatio` 以 -1 表示未知；`metadataComplete` 不存在（见 §4.5 注）；session 级 ratio 字段名不可靠，故只做单任务粒度 |
| 定时调度 | 双机制：引擎原生 `alt-speed-time-*`（限速切换，持久于 daemon）+ 应用级 `ScheduleRule`/`ScheduleScheduler`（暂停/恢复，边沿触发、只恢复自己暂停的任务、跨午夜与星期掩码有测试） | `alt-speed-time-begin/end` 为距午夜分钟数、`time-day` 位掩码 127=每天 |
| 内置搜索 | `TorrentSearchProvider` 协议 + PirateBaySearchProvider（apibay.org `q.php`）；解析过滤占位记录；磁力链接严格转义并附默认 tracker | API 返回 JSON 数组；无结果时为 info_hash 全 0 占位记录 |
| 菜单栏快捷 | `MenuBarExtra`（window 样式）+ 实时速度 label；`openWindow(id:)` 打开主窗口 | — |

引擎限制记录：**单任务带宽优先级（bandwidthPriority）在 4.1.5 的 torrent-set 中
不生效**（rpcimpl.cc 中 `set_bandwidth_priority` 仅出现在 torrent-add 路径），
因此未暴露「事后改优先级」；以队列位置 + 后续的单任务限速能力作为替代。

### 7.2 后续展望（发行化等）
- **发行化**：随包捆绑 transmission-daemon（GPLv2/3 合规：提供源码获取方式、
  保持 GPL 组件声明）、Developer ID 签名 + 公证、Sparkle 自动更新、
  可选嵌入 libtransmission 去掉子进程（需重评 §2.3 问题在库形态下的表现）。

## 8. 直链下载（HTTP/HTTPS）

- `DirectDownloadManager`（Core，@MainActor）：URLSession dataTask + delegate 流式写盘；
  delegate 回调在会话队列，经 `Task { @MainActor in }` 回主线程改状态，`onChange` 通知 UI
- 续传：`.part` 临时文件 + `Range: bytes=N-`；`RangeResumption.decideMode` 按状态码决定
  追加/重写/失败（纯函数，单测覆盖）；总大小取 Content-Range total（206）或
  Content-Length + 已有偏移（200）
- 速度：1s ticker 计算瞬时速度并 0.5/0.5 平滑；ETA = 剩余/速度
- 持久化：`direct-tasks.json`；重启恢复为 paused（不自动续传）
- 统一列表：`UnifiedDownload`（bt/direct 两 case）提供跨类型 id（`bt-`/`direct-` 前缀）、
  展示状态、类型徽章；`TorrentListFilter.matches(UnifiedDownload)` 与单类型语义一致
- 验收：`EngineSmoke direct`（暂停→Range 续传→完成改名 全链路真机验证）

## 9. 已知风险与对策

| 风险 | 影响 | 对策 |
|---|---|---|
| macOS 27 fork-safety 行为随小版本变化 | daemon 启动方式失效 | 已固化 `--foreground` + 崩溃自动重启 + 文档记录根因；E2E 脚本纳入回归 |
| Homebrew 路径因机器而异 | 找不到 daemon | 多路径探测 + 设置页自定义 + 明确报错指引 |
| 用户已运行自己的 transmission 实例 | 端口/配置冲突 | 独立配置目录 + 动态端口；不做「 Attach 已有实例」（MVP） |
| RPC 无鉴权 | 本机其他进程可控制 daemon | 仅绑定回环 + 默认白名单；文档说明；后续可加 token 鉴权 |
| 大种子预分配/磁盘空间 | 下载失败 | daemon 默认 preallocation；错误经 RPC result 透出到 UI |

## 离线翻译运行时（v0.2.0）

搜索标题/关键词翻译默认走**包内离线模型**，零在线请求：

- **运行时**：llama.cpp 源码静态构建（`BUILD_SHARED_LIBS=OFF`、`LLAMA_CURL=OFF`、`GGML_METAL=ON`），
  build.sh 缓存于 `Scripts/.llama-build` 并拷入 `.app/Contents/Resources/llama-server`
- **模型**：Qwen2.5-0.5B-Instruct Q4_K_M GGUF（~469MB，hf-mirror 下载），缓存于 `build/translate/`，
  重复构建不重下；`build/translate/` 与 llama.cpp 源码树均不入仓库
- **沙盒要点**：llama-server 动态链接 brew openssl@4，App Sandbox 读不了包外路径→构建时把
  `libssl/libcrypto.4.dylib` 一并拷入 Resources 并 `install_name_tool` 改写为 `@loader_path`、ad-hoc 签名；
  子进程由 app 懒启动（localhost:48123 + Metal），app 退出自动 terminate
- **翻译链路**（`TitleTranslator`）：Apple 端上 Translation 框架（macOS 26+，弱链保证旧系统可启动）
  优先 → 本地离线模型 → 保留原文；译文持久缓存于 UserDefaults（`titleTranslationCache`），跨搜索复用
- **展示策略**：搜索结果逐条翻译、译好一条入列一条（不先显英文再跳变）；下载列表后台批量翻译，
  悬停看原文；MyMemory 等在线接口已按用户要求全部移除

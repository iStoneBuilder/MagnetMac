import Foundation

/// UI 使用的下载任务快照（由 RPC torrent-get 原始字典映射而来）
public struct TorrentItem: Identifiable, Sendable, Equatable {
    public let id: Int
    public var name: String
    public var status: TorrentStatus
    /// 完成比例 0...1（来自 percentComplete，RPC 为 0...1 浮点）
    public var progress: Double
    /// 下载速度，字节/秒
    public var rateDownload: Int
    /// 上传速度，字节/秒
    public var rateUpload: Int
    /// 已连接 peer 数
    public var peersConnected: Int
    /// 从我们下载的 peer 数
    public var peersSendingToUs: Int
    /// 上传给 peer 的 peer 数
    public var peersGettingFromUs: Int
    /// 任务总大小（字节；元数据未就绪时为 0）
    public var sizeTotal: Int
    /// 剩余大小（字节）
    public var sizeLeft: Int
    /// 预计剩余秒数；nil 表示未知
    public var etaSeconds: Int?
    /// 当前保存目录
    public var downloadDir: String
    /// 元数据是否已获取完成（磁力链任务需要先 exchange 元数据）
    public var hasMetadata: Bool
    /// 元数据获取进度 0...1（无元数据进度时为 nil）
    public var metadataProgress: Double?
    /// 引擎错误码（0 = 无错误）
    public var errorCode: Int
    /// 引擎错误描述
    public var errorString: String
    /// 队列位置
    public var queuePosition: Int
    /// 做种时长（秒）
    public var seedingSeconds: Int
    /// 做种率（上传/下载）；nil 表示尚无可计算数据（RPC 以 -1 表示未知）
    public var uploadRatio: Double?
    /// 做种率目标（seedRatioLimit）
    public var seedRatioLimit: Double?
    /// 做种率模式：0 = 跟随全局，1 = 使用本任务 seedRatioLimit（实测确认）
    public var seedRatioMode: Int
    /// 添加时间（Unix 秒）
    public var addedDate: Int?
    /// 最近活动时间（Unix 秒）
    public var activityDate: Int?
    /// info-hash（小写 hex）
    public var hashString: String?

    public init(
        id: Int,
        name: String,
        status: TorrentStatus,
        progress: Double = 0,
        rateDownload: Int = 0,
        rateUpload: Int = 0,
        peersConnected: Int = 0,
        peersSendingToUs: Int = 0,
        peersGettingFromUs: Int = 0,
        sizeTotal: Int = 0,
        sizeLeft: Int = 0,
        etaSeconds: Int? = nil,
        downloadDir: String = "",
        hasMetadata: Bool = true,
        metadataProgress: Double? = nil,
        errorCode: Int = 0,
        errorString: String = "",
        queuePosition: Int = 0,
        seedingSeconds: Int = 0,
        uploadRatio: Double? = nil,
        seedRatioLimit: Double? = nil,
        seedRatioMode: Int = 0,
        addedDate: Int? = nil,
        activityDate: Int? = nil,
        hashString: String? = nil
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.progress = progress
        self.rateDownload = rateDownload
        self.rateUpload = rateUpload
        self.peersConnected = peersConnected
        self.peersSendingToUs = peersSendingToUs
        self.peersGettingFromUs = peersGettingFromUs
        self.sizeTotal = sizeTotal
        self.sizeLeft = sizeLeft
        self.etaSeconds = etaSeconds
        self.downloadDir = downloadDir
        self.hasMetadata = hasMetadata
        self.metadataProgress = metadataProgress
        self.errorCode = errorCode
        self.errorString = errorString
        self.queuePosition = queuePosition
        self.seedingSeconds = seedingSeconds
        self.uploadRatio = uploadRatio
        self.seedRatioLimit = seedRatioLimit
        self.seedRatioMode = seedRatioMode
        self.addedDate = addedDate
        self.activityDate = activityDate
        self.hashString = hashString
    }
}

// MARK: - RPC 原始字典映射

extension TorrentItem {
    /// torrent-get 请求使用的字段白名单（只取 UI 需要的字段，减小负载）。
    /// 注意：`metadataComplete` 不是有效字段（4.1.5 实测会被静默忽略），
    /// 元数据状态用 `metadataPercentComplete`（==1.0 即就绪）与 totalSize 判断。
    public static let rpcFields: [String] = [
        "id", "name", "status", "percentComplete", "metadataPercentComplete",
        "rateDownload", "rateUpload",
        "peersConnected", "peersSendingToUs", "peersGettingFromUs",
        "sizeWhenDone", "totalSize", "leftUntilDone", "eta",
        "downloadDir",
        "error", "errorString", "queuePosition",
        "secondsSeeding", "uploadRatio", "seedRatioLimit", "seedRatioMode",
        "addedDate", "activityDate", "hashString",
    ]

    /// 从 RPC torrent-get 返回的单个任务字典构造快照；缺字段时用安全默认值
    public init?(raw: [String: Any]) {
        guard let idNumber = raw["id"] as? NSNumber else { return nil }
        self.id = idNumber.intValue

        self.name = (raw["name"] as? String) ?? ""
        self.status = TorrentStatus(rawValue: (raw["status"] as? NSNumber)?.intValue ?? 0) ?? .stopped

        func double(_ key: String) -> Double? { (raw[key] as? NSNumber)?.doubleValue }
        func int(_ key: String) -> Int? { (raw[key] as? NSNumber)?.intValue }

        // percentComplete 为 0...1 浮点（实测确认）；越界时夹取
        self.progress = min(max(double("percentComplete") ?? 0, 0), 1)

        // 元数据状态：metadataPercentComplete == 1.0 表示就绪；
        // 磁力链在元数据交换阶段该值为 0...1，未就绪时 totalSize/sizeWhenDone 为 0
        let metaPct = double("metadataPercentComplete")
        self.metadataProgress = metaPct.map { min(max($0, 0), 1) }
        let totalSize = int("totalSize") ?? 0
        let sizeWhenDone = int("sizeWhenDone") ?? 0
        self.hasMetadata = (metaPct ?? 0) >= 1.0 || totalSize > 0 || sizeWhenDone > 0

        self.rateDownload = max(int("rateDownload") ?? 0, 0)
        self.rateUpload = max(int("rateUpload") ?? 0, 0)
        self.peersConnected = max(int("peersConnected") ?? 0, 0)
        self.peersSendingToUs = max(int("peersSendingToUs") ?? 0, 0)
        self.peersGettingFromUs = max(int("peersGettingFromUs") ?? 0, 0)
        // totalSize 为完整大小；sizeWhenDone 为「wanted 文件完成时大小」，缺 totalSize 时退化用它
        self.sizeTotal = max(totalSize > 0 ? totalSize : sizeWhenDone, 0)
        self.sizeLeft = max(int("leftUntilDone") ?? 0, 0)

        // eta：负值表示未知/暂停
        if let eta = int("eta"), eta >= 0 {
            self.etaSeconds = eta
        } else {
            self.etaSeconds = nil
        }

        self.downloadDir = (raw["downloadDir"] as? String) ?? ""
        self.errorCode = int("error") ?? 0
        self.errorString = (raw["errorString"] as? String) ?? ""
        self.queuePosition = int("queuePosition") ?? 0
        self.seedingSeconds = max(int("secondsSeeding") ?? 0, 0)
        // uploadRatio：RPC 以 -1 表示未知
        if let ratio = double("uploadRatio"), ratio >= 0 {
            self.uploadRatio = ratio
        } else {
            self.uploadRatio = nil
        }
        self.seedRatioLimit = double("seedRatioLimit")
        self.seedRatioMode = int("seedRatioMode") ?? 0
        self.addedDate = int("addedDate")
        self.activityDate = int("activityDate")
        self.hashString = raw["hashString"] as? String
    }
}

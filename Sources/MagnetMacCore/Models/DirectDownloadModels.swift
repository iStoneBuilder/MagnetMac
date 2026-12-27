import Foundation

// MARK: - 添加来源类型识别（添加窗同一入口自动识别）

/// 添加窗输入文本的来源类型
public enum AddSourceKind: String, Sendable, Equatable {
    /// magnet:?xt=... 磁力链接（走 transmission）
    case magnet
    /// .torrent 文件（走 transmission）
    case torrentFile
    /// http(s) 直链（走内置 URLSession 下载器）
    case directURL
}

public enum AddSourceDetector {
    /// 识别输入文本类型；无法识别返回 nil
    public static func detect(_ text: String) -> AddSourceKind? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("magnet:?") {
            return .magnet
        }
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return .directURL
        }
        // .torrent 路径/文件 URL
        if lower.hasSuffix(".torrent") {
            return .torrentFile
        }
        return nil
    }
}

// MARK: - 直链下载任务模型

public enum DirectDownloadState: String, Codable, Sendable {
    case queued
    case running
    case paused
    case completed
    case failed
}

/// HTTP/HTTPS 直链下载任务（内置 URLSession + Range 续传）
public struct HTTPDownloadItem: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var url: String
    public var filename: String
    /// 最终落盘路径（downloadDir/filename）
    public var path: String
    /// 续传临时路径（path + ".part"）
    public var partPath: String
    public var totalBytes: Int64
    public var downloadedBytes: Int64
    public var state: DirectDownloadState
    /// 平滑后的下载速度（字节/秒）
    public var speedBytesPerSec: Double
    public var errorString: String
    public var createdAt: Double

    public init(
        id: String = UUID().uuidString,
        url: String,
        filename: String,
        path: String,
        partPath: String,
        totalBytes: Int64 = 0,
        downloadedBytes: Int64 = 0,
        state: DirectDownloadState = .queued,
        speedBytesPerSec: Double = 0,
        errorString: String = "",
        createdAt: Double = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.url = url
        self.filename = filename
        self.path = path
        self.partPath = partPath
        self.totalBytes = totalBytes
        self.downloadedBytes = downloadedBytes
        self.state = state
        self.speedBytesPerSec = speedBytesPerSec
        self.errorString = errorString
        self.createdAt = createdAt
    }

    public var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, Double(downloadedBytes) / Double(totalBytes))
    }

    /// 剩余时间（秒）；速度未知或已完成返回 nil
    public var remainingSeconds: Double? {
        guard speedBytesPerSec > 1, totalBytes > downloadedBytes else { return nil }
        return Double(totalBytes - downloadedBytes) / speedBytesPerSec
    }
}

// MARK: - URL 解析纯逻辑

public enum DirectURLParsing {
    /// 从 URL 推断文件名：末段路径 percent-decode；无有效末段则回退 download-<epoch>
    public static func suggestFilename(from urlString: String, now: Double = Date().timeIntervalSince1970) -> String {
        guard let url = URL(string: urlString) else {
            return "download-\(Int(now))"
        }
        let last = url.lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "")
        // 空末段、含空白的非法末段 → 回退
        guard !last.isEmpty, last != ".", !last.contains(where: { $0.isWhitespace }) else {
            return "download-\(Int(now))"
        }
        // percent-decode（失败则原样）
        let decoded = last.removingPercentEncoding ?? last
        return decoded.isEmpty ? "download-\(Int(now))" : decoded
    }
}

// MARK: - Range 续传纯逻辑

public enum RangeResumption {
    /// 续传请求头：已有 N 字节则请求 "bytes=N-"；无已有字节返回 nil（全量）
    public static func rangeHeader(existingBytes: Int64) -> String? {
        guard existingBytes > 0 else { return nil }
        return "bytes=\(existingBytes)-"
    }

    public enum ResponseMode: String, Sendable, Equatable {
        /// 206：服务端接受 Range → 追加写
        case appending
        /// 200：服务端忽略 Range → 从头重写
        case fullRestart
        /// 其它状态码 → 失败
        case invalid
    }

    /// 根据 HTTP 状态码决定写入模式
    public static func decideMode(statusCode: Int, existingBytes: Int64) -> ResponseMode {
        switch statusCode {
        case 206: return existingBytes > 0 ? .appending : .fullRestart
        case 200: return .fullRestart
        default: return .invalid
        }
    }

    /// 解析 Content-Range 总大小："bytes 0-99/1234" → 1234；解析失败返回 nil
    public static func totalFromContentRange(_ header: String) -> Int64? {
        guard let slash = header.lastIndex(of: "/") else { return nil }
        let totalPart = header[header.index(after: slash)...].trimmingCharacters(in: .whitespaces)
        if totalPart == "*" { return nil }
        return Int64(totalPart)
    }
}

// MARK: - 进度/速度纯逻辑

public enum DirectProgressMath {
    /// 速度平滑：新速度 = 旧速度 * 0.5 + 瞬时 * 0.5
    public static func smoothed(previous: Double, instantaneous: Double) -> Double {
        previous * 0.5 + instantaneous * 0.5
    }

    /// 瞬时速度 = 区间字节差 / 区间秒数
    public static func instantaneous(deltaBytes: Int64, deltaSeconds: Double) -> Double {
        guard deltaSeconds > 0 else { return 0 }
        return max(0, Double(deltaBytes) / deltaSeconds)
    }
}

// MARK: - 统一列表模型（BT + 直链混排）

/// 任务列表统一条目：BT（transmission）与直链（内置下载器）混排
public enum UnifiedDownload: Identifiable, Sendable {
    case bt(TorrentItem)
    case direct(HTTPDownloadItem)

    /// 跨类型唯一 id（List selection 用）
    public var id: String {
        switch self {
        case .bt(let item): return "bt-\(item.id)"
        case .direct(let item): return "direct-\(item.id)"
        }
    }

    public var name: String {
        switch self {
        case .bt(let item): return item.name
        case .direct(let item): return item.filename
        }
    }

    public var progress: Double {
        switch self {
        case .bt(let item): return item.progress
        case .direct(let item): return item.progress
        }
    }

    /// 下载速度（字节/秒）
    public var speedDown: Int64 {
        switch self {
        case .bt(let item): return Int64(item.rateDownload)
        case .direct(let item): return Int64(item.speedBytesPerSec)
        }
    }

    public var speedUp: Int64 {
        switch self {
        case .bt(let item): return Int64(item.rateUpload)
        case .direct: return 0
        }
    }

    /// 展示状态（与 TorrentDisplayStatus 同口径）
    public var displayStatus: TorrentDisplayStatus {
        switch self {
        case .bt(let item): return TorrentDisplayStatus.resolve(item)
        case .direct(let item):
            switch item.state {
            case .queued: return .waiting
            case .running: return .downloading
            case .paused: return .paused
            case .completed: return .completed
            case .failed: return .error
            }
        }
    }

    /// 类型徽章文案
    public var kindLabel: String {
        switch self {
        case .bt: return "BT"
        case .direct: return "直链"
        }
    }

    /// 剩余时间（直链用速度推算；BT 用引擎 eta）
    public var remainingSeconds: Double? {
        switch self {
        case .bt(let item): return item.etaSeconds.map(Double.init)
        case .direct(let item): return item.remainingSeconds
        }
    }

    public var totalSize: Int64 {
        switch self {
        case .bt(let item): return Int64(item.sizeTotal)
        case .direct(let item): return item.totalBytes
        }
    }
}

extension TorrentListFilter {
    /// 统一列表筛选语义（与 BT 单类型语义一致）
    public func matches(_ item: UnifiedDownload) -> Bool {
        switch self {
        case .active:
            guard item.progress < 0.999 else { return false }
            switch item.displayStatus {
            case .seeding: return false
            default: return true
            }
        case .completed:
            return item.progress >= 0.999
        }
    }
}

import Foundation

/// 磁力链接解析失败原因
public struct MagnetLinkError: Error, Equatable, Sendable {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
}

extension MagnetLinkError: LocalizedError {
    public var errorDescription: String? { reason }
}

/// 磁力链接解析（magnet:?xt=urn:btih:...）
/// 用于校验用户输入 / URL scheme 收到的链接，并把原文透传给引擎。
public struct MagnetLink: Sendable, Equatable {
    /// info-hash（v1 为 40 位 hex；v2 为 btpk，此处仅校验存在性）
    public let infoHash: String
    /// dn 参数（任务名，可能为 nil）
    public let displayName: String?
    /// tr 参数（tracker 列表，可能多个）
    public let trackers: [String]
    /// ws 参数（web seed，可能多个）
    public let webSeeds: [String]
    /// 原始链接（原样透传给引擎，不做改写）
    public let raw: String

    private init(infoHash: String, displayName: String?, trackers: [String], webSeeds: [String], raw: String) {
        self.infoHash = infoHash
        self.displayName = displayName
        self.trackers = trackers
        self.webSeeds = webSeeds
        self.raw = raw
    }

    /// 解析磁力链接；无效返回 .failure(MagnetLinkError)
    public static func parse(_ string: String) -> Result<MagnetLink, MagnetLinkError> {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(MagnetLinkError("链接为空"))
        }
        guard let queryStart = trimmed.firstIndex(of: "?") else {
            return .failure(MagnetLinkError("缺少查询部分（应为 magnet:?xt=...）"))
        }
        // scheme 取 '?' 之前的部分并去掉末尾冒号（magnet:?xt=... → magnet）
        let scheme = String(trimmed[trimmed.startIndex..<queryStart])
            .trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            .lowercased()
        guard scheme == "magnet" else {
            return .failure(MagnetLinkError("scheme 应为 magnet，实际为 «\(scheme)»"))
        }

        let query = String(trimmed[trimmed.index(after: queryStart)...])
        var infoHash: String?
        var displayName: String?
        var trackers: [String] = []
        var webSeeds: [String] = []

        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = String(pair[pair.startIndex..<eq]).lowercased()
            let rawValue = String(pair[pair.index(after: eq)...])
            let value = rawValue.removingPercentEncoding ?? rawValue

            switch key {
            case "xt":
                // urn:btih:<hash>（v1 hex 或 v2 base32）；也接受 urn:btmh（v2 manifest）
                if value.lowercased().hasPrefix("urn:btih:") {
                    let hash = String(value.dropFirst("urn:btih:".count))
                    if isValidInfoHash(hash) {
                        infoHash = hash.lowercased()
                    }
                } else if value.lowercased().hasPrefix("urn:btmh:") {
                    infoHash = String(value.dropFirst("urn:btmh:".count)).lowercased()
                }
            case "dn":
                if !value.isEmpty { displayName = value }
            case "tr":
                if !value.isEmpty { trackers.append(value) }
            case "ws":
                if !value.isEmpty { webSeeds.append(value) }
            default:
                break
            }
        }

        guard let hash = infoHash, !hash.isEmpty else {
            return .failure(MagnetLinkError("缺少有效的 xt=urn:btih:<info-hash> 参数"))
        }

        return .success(MagnetLink(
            infoHash: hash,
            displayName: displayName,
            trackers: trackers,
            webSeeds: webSeeds,
            raw: trimmed
        ))
    }

    /// v1：40 位 hex；base32（magnet 规范允许）：32 位 [A-Z2-7]；v2 btpk 为 52 位 base32（宽松接受）
    static func isValidInfoHash(_ hash: String) -> Bool {
        if hash.count == 40 {
            return hash.allSatisfy { $0.isHexDigit }
        }
        if hash.count == 32 || hash.count == 52 {
            let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
            return hash.uppercased().allSatisfy { allowed.contains($0) }
        }
        return false
    }
}

import Foundation

// 责任说明：本搜索能力为通用多源检索，结果由第三方公开索引提供；
// 资源合法性与版权状态由使用者自行判断，本层不针对、不推荐特定内容。
//
// 中文支持现状（2026-12-27 实测）：apibay 对 UTF-8 中文查询的编码/参数/解析
// 均正常，但其索引语义忽略 CJK；干净稳定且可达的公开中文源调研结论为「无」
// （详见 README「中文搜索支持现状」调研矩阵）。新增源 = 实现本协议 + 注册。

/// 内置搜索结果条目
public struct TorrentSearchResult: Identifiable, Sendable, Equatable {
    /// 来源侧唯一 id
    public let id: String
    public let name: String
    /// info-hash（小写 hex）
    public let infoHash: String
    public let sizeBytes: Int
    public let seeders: Int
    public let leechers: Int
    /// 已拼好的磁力链接（含默认 tracker）
    public let magnetLink: String
    /// 来源名称（展示用）
    public let sourceName: String

    public init(
        id: String,
        name: String,
        infoHash: String,
        sizeBytes: Int,
        seeders: Int,
        leechers: Int,
        magnetLink: String,
        sourceName: String
    ) {
        self.id = id
        self.name = name
        self.infoHash = infoHash
        self.sizeBytes = sizeBytes
        self.seeders = seeders
        self.leechers = leechers
        self.magnetLink = magnetLink
        self.sourceName = sourceName
    }
}

/// 搜索分类（The Pirate Bay 顶级类目 id；apibay q.php 的 cat 参数）
public enum SearchCategory: Int, Sendable, CaseIterable, Identifiable {
    case all = 0
    case audio = 100
    case video = 200
    case applications = 300
    case games = 400

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部"
        case .audio: return "音频"
        case .video: return "视频"
        case .applications: return "应用"
        case .games: return "游戏"
        }
    }
}

/// 搜索关键词检查：源站为英文索引，CJK 关键词无法准确命中
public enum SearchQueryHints {
    /// 是否包含中日韩文字（命中时 UI 应提示换英文关键词）
    public static func containsCJK(_ string: String) -> Bool {
        for scalar in string.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v)        // CJK 统一表意文字
                || (0x3400...0x4DBF).contains(v)    // CJK 扩展 A
                || (0x3040...0x309F).contains(v)    // 平假名
                || (0x30A0...0x30FF).contains(v)    // 片假名
                || (0xAC00...0xD7AF).contains(v)    // 谚文音节
                || (0x1100...0x11FF).contains(v)    // 谚文 Jamo
            {
                return true
            }
        }
        return false
    }
}

/// 查询翻译：TPB 为英文索引，CJK 查询先翻译为英文再搜索可大幅提升命中率。
/// 用 MyMemory 免费翻译端点（大陆网络实测可达；Google 翻译端点不可用）。
public enum QueryTranslator {
    /// 把查询翻译为英文；失败/空结果返回 nil（调用方回退原查询）
    public static func toEnglish(_ query: String, urlSession: URLSession = .shared) async -> String? {
        await translate(query, langpair: "zh-CN|en", urlSession: urlSession)
    }

    /// 把英文标题翻译为中文；失败/与原文相同返回 nil（调用方保留原文）
    public static func toChinese(_ text: String, urlSession: URLSession = .shared) async -> String? {
        await translate(text, langpair: "en|zh-CN", urlSession: urlSession)
    }

    /// MyMemory 通用翻译请求；失败/空结果/与原文相同返回 nil；
    /// 每日额度耗尽时自动进入 24h 冷却期（冷却期内不再发请求）
    private static func translate(_ text: String, langpair: String, urlSession: URLSession) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !quotaExhausted else { return nil }
        guard var components = URLComponents(string: "https://api.mymemory.translated.net/get") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "langpair", value: langpair),
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("MagnetMac/0.2", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await urlSession.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        if Self.isQuotaExhaustedResponse(data) {
            markQuotaExhausted()
            return nil
        }
        return Self.parseTranslatedText(data, original: trimmed)
    }

    private static let quotaExpiryKey = "MagnetMac.MyMemoryQuotaExhaustedUntil"

    /// 免费每日额度是否耗尽（UserDefaults 冷却时间戳；UI 可据此如实提示）
    public static var quotaExhausted: Bool {
        UserDefaults.standard.double(forKey: quotaExpiryKey) > Date().timeIntervalSince1970
    }

    /// MyMemory 额度耗尽时返回 200 + 警告文本，按特征串识别
    private static func isQuotaExhaustedResponse(_ data: Data) -> Bool {
        guard let body = String(data: data, encoding: .utf8) else { return false }
        return body.contains("USED ALL AVAILABLE FREE TRANSLATIONS")
    }

    private static func markQuotaExhausted() {
        UserDefaults.standard.set(Date().addingTimeInterval(24 * 3600).timeIntervalSince1970,
                                  forKey: quotaExpiryKey)
    }

    /// 解析 MyMemory JSON（纯函数，便于测试）；空结果/与原查询相同视为失败
    public static func parseTranslatedText(_ data: Data, original: String) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let responseData = obj["responseData"] as? [String: Any],
              let translated = responseData["translatedText"] as? String else { return nil }
        let trimmed = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != original.lowercased() else { return nil }
        return trimmed
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
    }
}

/// 搜索引擎协议：UI 只依赖协议，provider 可替换/扩展
public protocol TorrentSearchProvider: Sendable {
    /// 源唯一 id（切换器与持久化用）
    var id: String { get }
    var name: String { get }
    func search(query: String, category: Int) async throws -> [TorrentSearchResult]
}

/// 搜索错误
public enum SearchError: LocalizedError, Sendable, Equatable {
    case invalidQuery
    case badResponse
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .invalidQuery:
            return "请输入搜索关键词"
        case .badResponse:
            return "搜索源返回了无法解析的内容"
        case .network(let message):
            return "搜索源连接失败：\(message)"
        }
    }
}

/// The Pirate Bay 公共 JSON API（apibay.org）适配器
///
/// 接口：GET https://apibay.org/q.php?q=<query>&cat=0
/// 返回 JSON 数组；无结果时返回单条 info_hash 为全 0 的占位记录（需过滤）。
public struct PirateBaySearchProvider: TorrentSearchProvider {
    public let id: String
    public let name: String

    /// 默认附加 tracker：搜索结果只生成磁力链（无种子文件内置 tracker），
    /// 附加公共 tracker 提升连通性；DHT/PEX 仍作为兜底
    public static let defaultTrackers: [String] = [
        "udp://tracker.opentrackr.org:1337/announce",
    ]

    /// RFC 3986 严格 query 值转义字符集（字母数字 + -._~）
    private static var queryValueAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    private let endpoint: URL
    private let urlSession: URLSession

    public init(
        id: String = "apibay",
        name: String = "The Pirate Bay",
        endpoint: URL = URL(string: "https://apibay.org/q.php")!,
        urlSession: URLSession = .shared
    ) {
        self.id = id
        self.name = name
        self.endpoint = endpoint
        self.urlSession = urlSession
    }

    public func search(query: String, category: Int) async throws -> [TorrentSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SearchError.invalidQuery }

        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw SearchError.badResponse
        }
        components.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "cat", value: String(category)),
        ]
        guard let url = components.url else { throw SearchError.badResponse }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("MagnetMac/0.2", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw SearchError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SearchError.badResponse
        }
        return try Self.parseResults(data, sourceName: name)
    }

    /// 解析 apibay JSON（纯函数，便于测试）
    public static func parseResults(_ data: Data, sourceName: String) throws -> [TorrentSearchResult] {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw SearchError.badResponse
        }

        let placeholderHash = String(repeating: "0", count: 40)
        var results: [TorrentSearchResult] = []

        for entry in array {
            guard let rawHash = entry["info_hash"] as? String else { continue }
            let hash = rawHash.lowercased()
            // 无结果占位记录 / 无效 hash 跳过
            guard hash != placeholderHash, hash.count == 40, hash.allSatisfy({ $0.isHexDigit }) else {
                continue
            }
            let name = (entry["name"] as? String) ?? "(未命名)"
            let id = (entry["id"] as? String) ?? hash
            let size = Int((entry["size"] as? String) ?? "0") ?? 0
            let seeders = Int((entry["seeders"] as? String) ?? "0") ?? 0
            let leechers = Int((entry["leechers"] as? String) ?? "0") ?? 0

            results.append(TorrentSearchResult(
                id: id,
                name: name,
                infoHash: hash,
                sizeBytes: size,
                seeders: seeders,
                leechers: leechers,
                magnetLink: makeMagnetLink(infoHash: hash, name: name),
                sourceName: sourceName
            ))
        }
        return results
    }

    /// 由 info-hash 与名称拼磁力链接（严格 percent-encode dn，附加默认 tracker）
    public static func makeMagnetLink(infoHash: String, name: String) -> String {
        let encodedName = name.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? ""
        var link = "magnet:?xt=urn:btih:\(infoHash)&dn=\(encodedName)"
        for tracker in defaultTrackers {
            let encodedTracker = tracker.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? tracker
            link += "&tr=\(encodedTracker)"
        }
        return link
    }
}

/// Nyaa（nyaa.si）公共 RSS 适配器：动漫/ACG 等内容的独立源。
/// 接口：GET https://nyaa.si/?page=rss&q=<query>；返回 RSS XML，
/// 每条 item 带 magnet（enclosure url）与 nyaa:seeders/leechers/infoHash/fileSize。
public struct NyaaSearchProvider: TorrentSearchProvider {
    public let id = "nyaa"
    public let name = "Nyaa"

    private let endpoint: URL
    private let urlSession: URLSession

    public init(endpoint: URL = URL(string: "https://nyaa.si/?page=rss")!, urlSession: URLSession = .shared) {
        self.endpoint = endpoint
        self.urlSession = urlSession
    }

    public func search(query: String, category: Int) async throws -> [TorrentSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SearchError.invalidQuery }
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw SearchError.badResponse
        }
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = components.url else { throw SearchError.badResponse }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("MagnetMac/0.3", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw SearchError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SearchError.badResponse
        }
        return try Self.parseResults(data, sourceName: name)
    }

    /// 解析 Nyaa RSS（纯函数，便于测试）；按 local-name 防御性取字段
    public static func parseResults(_ data: Data, sourceName: String) throws -> [TorrentSearchResult] {
        let parser = NyaaRSSParser()
        guard parser.parse(data) else { throw SearchError.badResponse }
        var results: [TorrentSearchResult] = []
        for item in parser.items {
            let hash = NyaaRSSParser.infoHash(fromMagnet: item.magnet) ?? item.infoHash?.lowercased()
            guard let hash, hash.count == 40, hash.allSatisfy({ $0.isHexDigit }) else { continue }
            let magnet = item.magnet.isEmpty
                ? PirateBaySearchProvider.makeMagnetLink(infoHash: hash, name: item.title)
                : item.magnet
            results.append(TorrentSearchResult(
                id: item.guid.isEmpty ? hash : item.guid,
                name: item.title.isEmpty ? "(未命名)" : item.title,
                infoHash: hash,
                sizeBytes: item.size,
                seeders: item.seeders,
                leechers: item.leechers,
                magnetLink: magnet,
                sourceName: sourceName
            ))
        }
        return results
    }
}

/// Nyaa RSS 解析 delegate：收集每个 <item> 的字段（按 local-name，忽略命名空间前缀）
final class NyaaRSSParser: NSObject, XMLParserDelegate {
    struct Item {
        var title = ""
        var guid = ""
        var magnet = ""
        var infoHash: String?
        var seeders = 0
        var leechers = 0
        var size = 0
    }

    private(set) var items: [Item] = []
    private var current: Item?
    private var currentElement = ""
    private var inItem = false

    func parse(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        parser.delegate = self
        return parser.parse()
    }

    private static func localName(_ elementName: String, _ qName: String?) -> String {
        (qName ?? elementName).split(separator: ":").last.map(String.init) ?? elementName
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let local = Self.localName(elementName, qName)
        currentElement = local
        if local == "item" { inItem = true; current = Item() }
        if inItem, local == "enclosure", let url = attributes["url"] { current?.magnet = url }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem, current != nil else { return }
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        switch currentElement {
        case "title": current?.title += text
        case "guid": current?.guid += text
        case "infoHash": current?.infoHash = text
        case "seeders": current?.seeders = Int(text) ?? 0
        case "leechers": current?.leechers = Int(text) ?? 0
        case "fileSize", "size": current?.size = Int(text) ?? 0
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if Self.localName(elementName, qName) == "item", let cur = current {
            items.append(cur)
            current = nil
            inItem = false
        }
        currentElement = ""
    }

    /// 从磁力链接提取 40 位 info-hash（小写）；取不到返回 nil
    static func infoHash(fromMagnet magnet: String) -> String? {
        guard let range = magnet.range(of: "btih:") else { return nil }
        let hex = magnet[range.upperBound...].prefix(while: { $0.isHexDigit })
        return hex.count == 40 ? String(hex).lowercased() : nil
    }
}

/// 搜索源注册表：切换器与协调器共用；新增源 = 加一个实例
public enum SearchProviderRegistry {
    public static let all: [TorrentSearchProvider] = [
        PirateBaySearchProvider(),
        PirateBaySearchProvider(
            id: "apibay-mirror",
            name: "TPB 镜像",
            endpoint: URL(string: "https://apibay.xyz/q.php")!
        ),
        NyaaSearchProvider(),
    ]

    public static let defaultId = "apibay"

    public static func provider(id: String) -> TorrentSearchProvider? {
        all.first { $0.id == id }
    }
}

import Foundation

/// transmission JSON-RPC 客户端
///
/// 要点（均经真机验证）：
/// - 端点：http://127.0.0.1:<port>/transmission/rpc/
/// - Session-Id 握手：首次请求返回 HTTP 409 + `X-Transmission-Session-Id` 响应头，
///   缓存该头并重放请求；后续请求随带该头。
/// - 响应：`{"result": "success", "arguments": {...}}`；result 为其他字符串时是错误。
/// - 磁力链接通过 torrent-add 的 `filename` 字段传入（非 metainfo；metainfo 只收
///   base64 的 .torrent 文件）——见 rpcimpl.cc torrentAdd 的分支逻辑。
public actor TransmissionRPCClient {
    private let port: Int
    private var sessionID: String?
    private var tagCounter: Int = 0
    private let urlSession: URLSession

    public init(port: Int) {
        self.port = port
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        self.urlSession = URLSession(configuration: config)
    }

    public var rpcPort: Int { port }

    /// 发起一次 RPC 调用；返回 arguments 字典。失败抛 EngineError。
    public func call(method: String, arguments: [String: Any] = [:]) async throws -> [String: Any] {
        let payload = try Self.encodeRequest(method: method, arguments: arguments, tag: nextTag())
        var (data, response) = try await send(payload)

        // 409 + Session-Id 握手
        if let http = response as? HTTPURLResponse, http.statusCode == 409 {
            if let headerID = Self.header(named: "X-Transmission-Session-Id", in: http) {
                sessionID = headerID
                (data, response) = try await send(payload)
            } else {
                throw EngineError.rpc("服务器返回 409 但缺少 X-Transmission-Session-Id 头")
            }
        }

        guard let http = response as? HTTPURLResponse else {
            throw EngineError.rpc("无法解析 HTTP 响应")
        }
        guard http.statusCode == 200 else {
            throw EngineError.rpc("HTTP \(http.statusCode)")
        }

        let object = try Self.decodeObject(data)
        guard let result = object["result"] as? String else {
            throw EngineError.rpc("响应缺少 result 字段")
        }
        guard result == "success" else {
            throw EngineError.engine(result)
        }
        return (object["arguments"] as? [String: Any]) ?? [:]
    }

    /// 轻量探活：session-get 能通即视为引擎就绪
    public func ping() async throws -> Bool {
        _ = try await call(method: "session-get", arguments: ["fields": ["rpc-enabled"]])
        return true
    }

    // MARK: - 私有

    private func nextTag() -> Int {
        tagCounter += 1
        return tagCounter
    }

    private func send(_ payload: Data) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/transmission/rpc/")!)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let sessionID {
            request.setValue(sessionID, forHTTPHeaderField: "X-Transmission-Session-Id")
        }
        do {
            return try await urlSession.data(for: request)
        } catch {
            throw EngineError.rpc(error.localizedDescription)
        }
    }

    private static func encodeRequest(method: String, arguments: [String: Any], tag: Int) throws -> Data {
        var request: [String: Any] = ["tag": tag, "method": method]
        if !arguments.isEmpty {
            request["arguments"] = arguments
        }
        do {
            return try JSONSerialization.data(withJSONObject: request, options: [])
        } catch {
            throw EngineError.rpc("请求编码失败：\(error.localizedDescription)")
        }
    }

    private static func decodeObject(_ data: Data) throws -> [String: Any] {
        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw EngineError.rpc("响应不是 JSON 对象")
            }
            return object
        } catch let error as EngineError {
            throw error
        } catch {
            throw EngineError.rpc("响应解码失败：\(error.localizedDescription)")
        }
    }

    private static func header(named name: String, in response: HTTPURLResponse) -> String? {
        // allHeaderFields 的 key 大小写不稳定，做大小写不敏感查找
        for (key, value) in response.allHeaderFields {
            if let keyString = key as? String, keyString.caseInsensitiveCompare(name) == .orderedSame {
                return value as? String
            }
        }
        return nil
    }
}

import Foundation

#if canImport(Darwin)
import Darwin
#endif

/// 空闲端口探测：用于给受管 daemon 选 RPC/peer 端口，避免与用户已有实例冲突
public enum FreePortFinder {
    /// 在首选端口与随机端口中挑一个当前可绑定的端口。
    /// 返回 nil 表示彻底找不到可用端口（几乎不可能）。
    ///
    /// 注意：返回端口到 daemon 实际绑定之间存在理论竞态；
    /// EngineProcessManager 对启动失败会重试并换端口兜底。
    public static func pick(preferred: Int? = nil) -> Int? {
        if let preferred, isFree(port: preferred) {
            return preferred
        }
        // 随机探测 ephemeral 范围
        for _ in 0..<32 {
            let candidate = Int.random(in: 49152...65534)
            if isFree(port: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// 用临时 TCP socket 测试端口是否可绑定（bind 成功 = 空闲）
    public static func isFree(port: Int) -> Bool {
        guard port > 0, port < 65536 else { return false }
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inetaddr("127.0.0.1")

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bindResult == 0
    }

    private static func inetaddr(_ string: String) -> in_addr_t {
        var addr = in_addr()
        inet_pton(AF_INET, string, &addr)
        return addr.s_addr
    }
}

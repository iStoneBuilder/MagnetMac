import Foundation

/// 字节/速度/时间格式化（UI 用）
enum DisplayFormatter {
    /// 速度：字节/秒 → "1.2 MB/s"
    static func speed(bytesPerSecond: Int) -> String {
        guard bytesPerSecond > 0 else { return "0 KB/s" }
        return byteString(Int64(bytesPerSecond)) + "/s"
    }

    /// 大小：字节 → "3.5 GB"
    static func size(bytes: Int) -> String {
        guard bytes > 0 else { return "—" }
        return byteString(Int64(bytes))
    }

    /// 剩余时间：秒 → "8 分 12 秒" / "2 小时 5 分" / "—"
    static func eta(seconds: Int?) -> String {
        guard let seconds, seconds >= 0 else { return "—" }
        if seconds < 60 { return "\(seconds) 秒" }
        let minutes = seconds / 60
        if minutes < 60 {
            let rest = seconds % 60
            return rest > 0 ? "\(minutes) 分 \(rest) 秒" : "\(minutes) 分"
        }
        let hours = minutes / 60
        let restMin = minutes % 60
        return restMin > 0 ? "\(hours) 小时 \(restMin) 分" : "\(hours) 小时"
    }

    /// 进度：0...1 → "12.3%"
    static func percent(_ fraction: Double) -> String {
        String(format: "%.1f%%", fraction * 100)
    }

    private static func byteString(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.includesCount = true
        return formatter.string(fromByteCount: bytes)
    }
}

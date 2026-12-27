import Foundation

/// 应用级定时调度规则：时间段内自动暂停全部运行中任务，时间段外恢复。
///
/// 与 transmission 原生的 alt-speed 调度器（只切换限速值）互补：
/// 本规则负责「暂停/恢复」这类引擎原生调度做不到的动作。
/// 纯数据 + 纯时间判断，便于单元测试；执行由 ScheduleScheduler 完成。
public struct ScheduleRule: Codable, Sendable, Equatable {
    /// 是否启用
    public var enabled: Bool
    /// 开始时间：距午夜分钟数 [0, 1439]
    public var beginMinutes: Int
    /// 结束时间：距午夜分钟数 [0, 1439]；小于 begin 表示跨午夜
    public var endMinutes: Int
    /// 星期位掩码：1=周日 2=周一 … 64=周六；127 = 每天（与 transmission 约定一致）
    public var daysOfWeek: Int

    public init(
        enabled: Bool = false,
        beginMinutes: Int = 23 * 60,
        endMinutes: Int = 7 * 60,
        daysOfWeek: Int = 127
    ) {
        self.enabled = enabled
        self.beginMinutes = Self.clampMinutes(beginMinutes)
        self.endMinutes = Self.clampMinutes(endMinutes)
        self.daysOfWeek = Self.clampDayMask(daysOfWeek)
    }

    /// 默认规则实例：每晚 23:00 - 次日 07:00（未启用）
    public static let nightlyDefault = ScheduleRule(
        enabled: false,
        beginMinutes: 23 * 60,
        endMinutes: 7 * 60,
        daysOfWeek: 127
    )

    static func clampMinutes(_ value: Int) -> Int {
        min(max(value, 0), 1439)
    }

    static func clampDayMask(_ mask: Int) -> Int {
        min(max(mask, 0), 127)
    }

    /// 判断某一时刻是否落在调度窗口内（纯函数，便于测试）
    ///
    /// - 不跨午夜（begin <= end）：所选星期且 begin <= 当前分钟 < end
    /// - 跨午夜（begin > end）：所选星期的当前分钟 >= begin，
    ///   或「前一天是所选星期」且当前分钟 < end
    public func isWithinWindow(at date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let components = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = components.weekday, weekday >= 1, weekday <= 7 else {
            return false
        }
        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let todayBit = 1 << (weekday - 1)
        let yesterdayBit = 1 << ((weekday + 5) % 7) // weekday-1-1 归一化到 [0,6]

        if beginMinutes <= endMinutes {
            return (daysOfWeek & todayBit) != 0
                && minutes >= beginMinutes
                && minutes < endMinutes
        }
        return ((daysOfWeek & todayBit) != 0 && minutes >= beginMinutes)
            || ((daysOfWeek & yesterdayBit) != 0 && minutes < endMinutes)
    }

    /// 人类可读描述，如「23:00 - 07:00 · 每天」
    public var description: String {
        let begin = Self.formatMinutes(beginMinutes)
        let end = Self.formatMinutes(endMinutes)
        return "\(begin) - \(end) · \(dayDescription)"
    }

    public var dayDescription: String {
        if daysOfWeek == 127 { return "每天" }
        if daysOfWeek == 0 { return "未选择" }
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        var picked: [String] = []
        for index in 0..<7 where (daysOfWeek & (1 << index)) != 0 {
            picked.append(names[index])
        }
        return "周" + picked.joined(separator: "、周")
    }

    public static func formatMinutes(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// 解析 "HH:MM"；失败返回 nil
    public static func parseMinutes(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let hour = Int(parts[0]), hour >= 0, hour <= 23,
              let minute = Int(parts[1]), minute >= 0, minute <= 59 else {
            return nil
        }
        return hour * 60 + minute
    }
}

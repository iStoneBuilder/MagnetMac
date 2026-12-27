import XCTest
@testable import MagnetMacCore

final class ScheduleRuleTests: XCTestCase {
    // 2026-12-27 是周日（与真机截图核对过）：12-27 日 / 12-28 一 / 12-29 二

    private func date(weekdayDay: Int, hour: Int, minute: Int) -> Date {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = weekdayDay
        comps.hour = hour
        comps.minute = minute
        return Calendar.current.date(from: comps)!
    }

    func testSameDayWindow() {
        let rule = ScheduleRule(enabled: true, beginMinutes: 13 * 60, endMinutes: 14 * 60, daysOfWeek: 127)
        XCTAssertTrue(rule.isWithinWindow(at: date(weekdayDay: 27, hour: 13, minute: 30)))
        XCTAssertFalse(rule.isWithinWindow(at: date(weekdayDay: 27, hour: 12, minute: 59)))
        XCTAssertFalse(rule.isWithinWindow(at: date(weekdayDay: 27, hour: 14, minute: 0))) // 结束边界不含
        XCTAssertTrue(rule.isWithinWindow(at: date(weekdayDay: 28, hour: 13, minute: 0)))  // 含开始边界
    }

    func testOvernightWindow() {
        // 23:00 - 07:00 跨午夜
        let rule = ScheduleRule(enabled: true, beginMinutes: 23 * 60, endMinutes: 7 * 60, daysOfWeek: 127)
        XCTAssertTrue(rule.isWithinWindow(at: date(weekdayDay: 27, hour: 23, minute: 30)))
        XCTAssertTrue(rule.isWithinWindow(at: date(weekdayDay: 28, hour: 6, minute: 59)))
        XCTAssertFalse(rule.isWithinWindow(at: date(weekdayDay: 28, hour: 7, minute: 0)))
        XCTAssertFalse(rule.isWithinWindow(at: date(weekdayDay: 27, hour: 12, minute: 0)))
    }

    func testWeekdayMask() {
        // 仅周一（bit 1 = 2）
        let rule = ScheduleRule(enabled: true, beginMinutes: 23 * 60, endMinutes: 7 * 60, daysOfWeek: 2)
        // 周一晚进入窗口
        XCTAssertTrue(rule.isWithinWindow(at: date(weekdayDay: 28, hour: 23, minute: 30)))
        // 周二凌晨仍属于「周一起」的窗口
        XCTAssertTrue(rule.isWithinWindow(at: date(weekdayDay: 29, hour: 0, minute: 30)))
        // 周二晚不进入
        XCTAssertFalse(rule.isWithinWindow(at: date(weekdayDay: 29, hour: 23, minute: 30)))
        // 周日晚不进入
        XCTAssertFalse(rule.isWithinWindow(at: date(weekdayDay: 27, hour: 23, minute: 30)))
    }

    func testDisabledNeverInWindow() {
        let rule = ScheduleRule(enabled: false, beginMinutes: 0, endMinutes: 1439, daysOfWeek: 127)
        XCTAssertFalse(rule.isWithinWindow(at: date(weekdayDay: 27, hour: 12, minute: 0)))
    }

    func testParseAndFormatMinutes() {
        XCTAssertEqual(ScheduleRule.parseMinutes("23:00"), 23 * 60)
        XCTAssertEqual(ScheduleRule.parseMinutes("00:00"), 0)
        XCTAssertEqual(ScheduleRule.parseMinutes("7:05"), 7 * 60 + 5)
        XCTAssertNil(ScheduleRule.parseMinutes("24:00"))
        XCTAssertNil(ScheduleRule.parseMinutes("12:60"))
        XCTAssertNil(ScheduleRule.parseMinutes("abc"))
        XCTAssertNil(ScheduleRule.parseMinutes(""))
        XCTAssertEqual(ScheduleRule.formatMinutes(0), "00:00")
        XCTAssertEqual(ScheduleRule.formatMinutes(23 * 60 + 5), "23:05")
    }

    func testDescription() {
        let rule = ScheduleRule(enabled: true, beginMinutes: 23 * 60, endMinutes: 7 * 60, daysOfWeek: 127)
        XCTAssertEqual(rule.description, "23:00 - 07:00 · 每天")
        let weekdayRule = ScheduleRule(enabled: true, beginMinutes: 9 * 60, endMinutes: 18 * 60, daysOfWeek: (1 << 2) | (1 << 4))
        XCTAssertEqual(weekdayRule.dayDescription, "周二、周四")
    }

    func testCodableRoundTrip() throws {
        let rule = ScheduleRule(enabled: true, beginMinutes: 615, endMinutes: 420, daysOfWeek: 65)
        let data = try JSONEncoder().encode(rule)
        let decoded = try JSONDecoder().decode(ScheduleRule.self, from: data)
        XCTAssertEqual(decoded, rule)
    }
}

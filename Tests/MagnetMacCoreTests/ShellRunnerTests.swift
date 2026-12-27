import XCTest
@testable import MagnetMacCore

final class ShellRunnerTests: XCTestCase {
    /// 回归测试：历史 bug 中 guard 双负导致 run() 恒返回 nil（reap 静默失效的根因）
    func testRunEchoReturnsOutput() {
        let result = ShellRunner.run(args: ["/bin/echo", "hello magnetmac"])
        XCTAssertNotNil(result, "ShellRunner.run 不应返回 nil")
        XCTAssertEqual(result?.status, 0)
        XCTAssertEqual(result?.output.trimmingCharacters(in: .whitespacesAndNewlines), "hello magnetmac")
    }

    func testRunMissingBinaryReturnsNil() {
        let result = ShellRunner.run(args: ["/nonexistent/binary/xyz-12345"])
        XCTAssertNil(result)
    }

    /// 大输出不死锁（管道缓冲区历史问题）：ps 级别输出量应完整返回
    func testRunLargeOutputCompletes() {
        let result = ShellRunner.run(args: ["/usr/bin/seq", "1", "20000"])
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.status, 0)
        XCTAssertTrue((result?.output.count ?? 0) > 50_000)
    }
}

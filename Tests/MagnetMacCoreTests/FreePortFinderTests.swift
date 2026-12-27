import XCTest
@testable import MagnetMacCore

#if canImport(Darwin)
import Darwin
#endif

final class FreePortFinderTests: XCTestCase {

    func testPickReturnsFreePort() {
        guard let port = FreePortFinder.pick(preferred: 51413) else {
            return XCTFail("应能选出端口")
        }
        XCTAssertGreaterThan(port, 0)
        XCTAssertLessThan(port, 65536)
    }

    func testIsFreeRejectsInvalidPorts() {
        XCTAssertFalse(FreePortFinder.isFree(port: 0))
        XCTAssertFalse(FreePortFinder.isFree(port: -1))
        XCTAssertFalse(FreePortFinder.isFree(port: 65536))
    }

    func testIsFreeDetectsBoundPort() throws {
        // 绑定一个端口后，该端口应判定为占用
        #if canImport(Darwin)
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { Darwin.close(fd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0 // 内核分配
        addr.sin_addr.s_addr = 0 // INADDR_ANY

        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bound, 0)

        // 取出内核分配的端口号
        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let gotName = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        XCTAssertEqual(gotName, 0)
        let port = Int(boundAddr.sin_port.bigEndian)
        XCTAssertGreaterThan(port, 0)

        XCTAssertFalse(FreePortFinder.isFree(port: port), "已绑定端口应判定为占用")
        #endif
    }
}

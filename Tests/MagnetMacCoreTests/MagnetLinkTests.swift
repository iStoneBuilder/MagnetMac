import XCTest
@testable import MagnetMacCore

final class MagnetLinkTests: XCTestCase {

    func testParseFullMagnet() throws {
        let raw = "magnet:?xt=urn:btih:a3b4136a174e30b121a6bb6ab75b577ea7eda5f3&dn=ubuntu-24.04.5-live-server-amd64.iso&tr=https%3A%2F%2Ftorrent.ubuntu.com%2Fannounce&tr=https%3A%2F%2Fipv6.torrent.ubuntu.com%2Fannounce&ws=http%3A%2F%2Fexample.com%2Ffile"
        guard case .success(let link) = MagnetLink.parse(raw) else {
            return XCTFail("完整磁力链接应解析成功")
        }
        XCTAssertEqual(link.infoHash, "a3b4136a174e30b121a6bb6ab75b577ea7eda5f3")
        XCTAssertEqual(link.displayName, "ubuntu-24.04.5-live-server-amd64.iso")
        XCTAssertEqual(link.trackers, [
            "https://torrent.ubuntu.com/announce",
            "https://ipv6.torrent.ubuntu.com/announce",
        ])
        XCTAssertEqual(link.webSeeds, ["http://example.com/file"])
        XCTAssertEqual(link.raw, raw) // 原文透传
    }

    func testParseBareMagnet() throws {
        let raw = "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567"
        guard case .success(let link) = MagnetLink.parse(raw) else {
            return XCTFail("仅含 xt 的磁力链接应解析成功")
        }
        XCTAssertEqual(link.infoHash, "0123456789abcdef0123456789abcdef01234567")
        XCTAssertNil(link.displayName)
        XCTAssertTrue(link.trackers.isEmpty)
    }

    func testUppercaseHashNormalized() throws {
        let raw = "magnet:?xt=urn:btih:A3B4136A174E30B121A6BB6AB75B577EA7EDA5F3"
        guard case .success(let link) = MagnetLink.parse(raw) else {
            return XCTFail("大写 hash 应解析成功")
        }
        XCTAssertEqual(link.infoHash, "a3b4136a174e30b121a6bb6ab75b577ea7eda5f3")
    }

    func testParsePercentEncodedDisplayName() throws {
        let raw = "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=%E6%B5%8B%E8%AF%95%20%E4%BB%BB%E5%8A%A1"
        guard case .success(let link) = MagnetLink.parse(raw) else {
            return XCTFail("percent 编码的 dn 应解析成功")
        }
        XCTAssertEqual(link.displayName, "测试 任务")
    }

    func testInvalidInputs() {
        let invalid = [
            "",                                        // 空
            "not a magnet",                            // 无 scheme/查询
            "http://example.com/?xt=urn:btih:abc",     // 错误 scheme
            "magnet:",                                 // 无查询
            "magnet:?dn=only-name",                    // 无 xt
            "magnet:?xt=urn:hash:short",               // 错误 urn
            "magnet:?xt=urn:btih:tooshort",            // hash 长度不对
        ]
        for input in invalid {
            guard case .failure = MagnetLink.parse(input) else {
                return XCTFail("应解析失败：\(input)")
            }
        }
    }

    func testHashValidation() {
        XCTAssertTrue(MagnetLink.isValidInfoHash(String(repeating: "a", count: 40)))
        XCTAssertFalse(MagnetLink.isValidInfoHash(String(repeating: "z", count: 40))) // 非 hex
        XCTAssertFalse(MagnetLink.isValidInfoHash("abc"))
        XCTAssertTrue(MagnetLink.isValidInfoHash(String(repeating: "A", count: 32)))  // base32 v1 变体
    }
}

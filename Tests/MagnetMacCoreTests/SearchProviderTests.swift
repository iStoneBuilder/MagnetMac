import XCTest
@testable import MagnetMacCore

final class SearchProviderTests: XCTestCase {

    /// 真实 apibay.org 响应形状（含无结果占位记录）
    func testParseResultsFromRealShapeFixture() throws {
        let fixture = """
        [{"id":"59191690","name":"Ubuntu 22.04 LTS","info_hash":"2C6B6858D61DA9543D4231A71DB4B1C9264B0685","leechers":"11","seeders":"34","size":"3654957056","num_files":"1","username":"rjaa","added":"1652877231","status":"","category":"303","imdb":""},\
        {"id":"0","name":"","info_hash":"0000000000000000000000000000000000000000","leechers":"0","seeders":"0","size":"0","num_files":"0","username":"","added":"0","status":"","category":"0","imdb":""}]
        """.data(using: .utf8)!

        let results = try PirateBaySearchProvider.parseResults(fixture, sourceName: "测试源")
        XCTAssertEqual(results.count, 1) // 占位记录被过滤
        let r = results[0]
        XCTAssertEqual(r.infoHash, "2c6b6858d61da9543d4231a71db4b1c9264b0685")
        XCTAssertEqual(r.sizeBytes, 3654957056)
        XCTAssertEqual(r.seeders, 34)
        XCTAssertEqual(r.leechers, 11)
        XCTAssertEqual(r.sourceName, "测试源")

        // 生成的磁力链接应能被 MagnetLink 反向解析（闭环）
        guard case .success(let link) = MagnetLink.parse(r.magnetLink) else {
            return XCTFail("磁力链接应可解析：\(r.magnetLink)")
        }
        XCTAssertEqual(link.infoHash, r.infoHash)
        XCTAssertEqual(link.displayName, "Ubuntu 22.04 LTS")
        XCTAssertFalse(link.trackers.isEmpty)
    }

    func testParseResultsSkipsInvalidHashes() throws {
        let fixture = """
        [{"id":"1","name":"x","info_hash":"zzzz","leechers":"0","seeders":"0","size":"0"},\
        {"id":"2","name":"y","info_hash":"0123456789abcdef0123456789abcdef01234567","leechers":"1","seeders":"2","size":"1024"}]
        """.data(using: .utf8)!
        let results = try PirateBaySearchProvider.parseResults(fixture, sourceName: "T")
        XCTAssertEqual(results.map(\.id), ["2"])
    }

    func testParseResultsBadJsonThrows() {
        XCTAssertThrowsError(
            try PirateBaySearchProvider.parseResults(Data("not json".utf8), sourceName: "T")
        )
    }

    func testMakeMagnetLinkEscapesSpecialChars() {
        let name = "A & B + C/D?e=f 空格"
        let link = PirateBaySearchProvider.makeMagnetLink(
            infoHash: String(repeating: "a", count: 40),
            name: name
        )
        XCTAssertTrue(link.contains("%26"), "& 应被转义：\(link)")
        XCTAssertTrue(link.contains("%2B"), "+ 应被转义：\(link)")
        guard case .success(let parsed) = MagnetLink.parse(link) else {
            return XCTFail("转义后的磁力链接应可解析")
        }
        XCTAssertEqual(parsed.displayName, name)
    }
}

final class SearchQueryHintsTests: XCTestCase {
    func testContainsCJK() {
        XCTAssertTrue(SearchQueryHints.containsCJK("电影"))
        XCTAssertTrue(SearchQueryHints.containsCJK("ubuntu 镜像"))
        XCTAssertTrue(SearchQueryHints.containsCJK("アニメ"))
        XCTAssertTrue(SearchQueryHints.containsCJK("영화"))
        XCTAssertFalse(SearchQueryHints.containsCJK("ubuntu iso"))
        XCTAssertFalse(SearchQueryHints.containsCJK(""))
    }
}

final class SearchCategoryTests: XCTestCase {
    func testRawValues() {
        XCTAssertEqual(SearchCategory.all.rawValue, 0)
        XCTAssertEqual(SearchCategory.video.rawValue, 200)
        XCTAssertEqual(SearchCategory.applications.displayName, "应用")
        XCTAssertEqual(SearchCategory.allCases.count, 5)
    }
}

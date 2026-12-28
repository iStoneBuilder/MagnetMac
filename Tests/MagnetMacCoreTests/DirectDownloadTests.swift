import XCTest
@testable import MagnetMacCore

/// 直链下载（http/https + Range 续传）纯逻辑测试
final class DirectDownloadTests: XCTestCase {
    // MARK: 来源类型识别

    func testDetectKinds() {
        XCTAssertEqual(AddSourceDetector.detect("magnet:?xt=urn:btih:abc"), .magnet)
        XCTAssertEqual(AddSourceDetector.detect("MAGNET:?xt=urn:btih:abc"), .magnet)
        XCTAssertEqual(AddSourceDetector.detect("http://example.com/a.zip"), .directURL)
        XCTAssertEqual(AddSourceDetector.detect("https://example.com/a.zip"), .directURL)
        XCTAssertEqual(AddSourceDetector.detect("/Users/x/movie.torrent"), .torrentFile)
        // http(s) 链接一律走直链下载器（含 .torrent 结尾：下载该文件本身）；
        // .torrent 类型仅识别本地路径
        XCTAssertEqual(AddSourceDetector.detect("https://x.com/F.TORRENT"), .directURL)
        XCTAssertNil(AddSourceDetector.detect(""))
        XCTAssertNil(AddSourceDetector.detect("ftp://example.com/a"))
        XCTAssertNil(AddSourceDetector.detect("随便一句话"))
    }

    // MARK: 文件名推断

    func testSuggestFilename() {
        XCTAssertEqual(DirectURLParsing.suggestFilename(from: "https://x.com/a/b/ubuntu.iso"), "ubuntu.iso")
        XCTAssertEqual(DirectURLParsing.suggestFilename(from: "https://x.com/%E7%95%AA%E8%8C%84.mkv"), "番茄.mkv")
        // 无有效末段 → 回退
        XCTAssertTrue(DirectURLParsing.suggestFilename(from: "https://x.com/").hasPrefix("download-"))
        XCTAssertTrue(DirectURLParsing.suggestFilename(from: "not a url").hasPrefix("download-"))
    }

    // MARK: Range 续传

    func testRangeHeader() {
        XCTAssertNil(RangeResumption.rangeHeader(existingBytes: 0))
        XCTAssertEqual(RangeResumption.rangeHeader(existingBytes: 1024), "bytes=1024-")
    }

    func testDecideMode() {
        XCTAssertEqual(RangeResumption.decideMode(statusCode: 206, existingBytes: 100), .appending)
        XCTAssertEqual(RangeResumption.decideMode(statusCode: 206, existingBytes: 0), .fullRestart)
        XCTAssertEqual(RangeResumption.decideMode(statusCode: 200, existingBytes: 100), .fullRestart)
        XCTAssertEqual(RangeResumption.decideMode(statusCode: 404, existingBytes: 0), .invalid)
        XCTAssertEqual(RangeResumption.decideMode(statusCode: 403, existingBytes: 50), .invalid)
    }

    func testTotalFromContentRange() {
        XCTAssertEqual(RangeResumption.totalFromContentRange("bytes 0-99/1234"), 1234)
        XCTAssertNil(RangeResumption.totalFromContentRange("bytes */*"))
        XCTAssertNil(RangeResumption.totalFromContentRange("garbage"))
    }

    // MARK: 速度数学

    func testProgressMath() {
        XCTAssertEqual(DirectProgressMath.instantaneous(deltaBytes: 500, deltaSeconds: 2), 250)
        XCTAssertEqual(DirectProgressMath.instantaneous(deltaBytes: 100, deltaSeconds: 0), 0)
        XCTAssertEqual(DirectProgressMath.smoothed(previous: 100, instantaneous: 300), 200)
    }

    // MARK: 模型

    func testItemProgressAndRemaining() {
        var item = HTTPDownloadItem(url: "https://x.com/a", filename: "a", path: "/a", partPath: "/a.part",
                                    totalBytes: 1000, downloadedBytes: 500)
        XCTAssertEqual(item.progress, 0.5)
        item.speedBytesPerSec = 100
        XCTAssertEqual(item.remainingSeconds ?? -1, 5, accuracy: 0.001)
        item.speedBytesPerSec = 0
        XCTAssertNil(item.remainingSeconds)
        item.totalBytes = 0
        XCTAssertEqual(item.progress, 0)
    }

    func testItemCodableRoundTrip() throws {
        let item = HTTPDownloadItem(url: "https://x.com/a", filename: "a", path: "/a", partPath: "/a.part",
                                    totalBytes: 10, downloadedBytes: 5, state: .paused, speedBytesPerSec: 3)
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(HTTPDownloadItem.self, from: data)
        XCTAssertEqual(decoded, item)
    }

    // MARK: 统一列表

    private func bt(id: Int = 1, progress: Double = 0.5, status: TorrentStatus = .downloading) -> UnifiedDownload {
        .bt(TorrentItem(id: id, name: "bt-\(id)", status: status, progress: progress))
    }

    private func direct(progress: Double = 0.5, state: DirectDownloadState = .running) -> UnifiedDownload {
        .direct(HTTPDownloadItem(url: "https://x.com/a", filename: "a", path: "/a", partPath: "/a.part",
                                 totalBytes: 100, downloadedBytes: Int64(progress * 100), state: state))
    }

    func testUnifiedIdsAndBadges() {
        XCTAssertEqual(bt().id, "bt-1")
        XCTAssertEqual(direct().id.hasPrefix("direct-"), true)
        XCTAssertEqual(bt().kindLabel, "BT")
        XCTAssertEqual(direct().kindLabel, "直链")
        XCTAssertEqual(bt(status: .seeding).displayStatus, .seeding)
        XCTAssertEqual(direct(state: .paused).displayStatus, .paused)
        XCTAssertEqual(direct(state: .failed).displayStatus, .error)
        XCTAssertEqual(direct(progress: 1, state: .completed).displayStatus, .completed)
    }

    func testUnifiedFilterMatches() {
        XCTAssertTrue(TorrentListFilter.active.matches(direct(state: .running)))
        XCTAssertTrue(TorrentListFilter.active.matches(direct(state: .paused)))   // 暂停归工作视图
        XCTAssertFalse(TorrentListFilter.active.matches(direct(progress: 1, state: .completed)))
        XCTAssertTrue(TorrentListFilter.completed.matches(direct(progress: 1, state: .completed)))
        XCTAssertFalse(TorrentListFilter.completed.matches(direct(state: .running)))
        XCTAssertFalse(TorrentListFilter.active.matches(bt(status: .seeding)))
    }

    func testUnifiedSpeeds() {
        var d = HTTPDownloadItem(url: "https://x.com/a", filename: "a", path: "/a", partPath: "/a.part",
                                 speedBytesPerSec: 2048)
        XCTAssertEqual(UnifiedDownload.direct(d).speedDown, 2048)
        XCTAssertEqual(UnifiedDownload.direct(d).speedUp, 0)
        d.speedBytesPerSec = 0
    }

    func testSegPlanChunks() {
        let chunks = DirectSegPlan.chunks(total: 10, count: 3)
        XCTAssertEqual(chunks.map(\.start), [0, 4, 8])
        XCTAssertEqual(chunks.map(\.end), [3, 7, 9])
        XCTAssertEqual(DirectSegPlan.chunks(total: 0, count: 6).count, 0)
        XCTAssertEqual(DirectSegPlan.chunks(total: 5, count: 1).first?.start, 0)
        XCTAssertEqual(DirectSegPlan.chunks(total: 5, count: 1).first?.end, 4)
        // 无缝无叠：覆盖字节数恰为总大小
        var covered: Int64 = 0
        for c in DirectSegPlan.chunks(total: 1_000_003, count: 6) {
            covered += c.end - c.start + 1
        }
        XCTAssertEqual(covered, 1_000_003)
    }
}

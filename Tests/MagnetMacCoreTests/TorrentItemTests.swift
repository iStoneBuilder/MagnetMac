import XCTest
@testable import MagnetMacCore

final class TorrentItemTests: XCTestCase {

    /// 真实 RPC torrent-get 响应样本（2026-12-27 从 transmission 4.1.5 抓取；
    /// 注意 metadataComplete 不是有效字段，元数据状态看 metadataPercentComplete）
    func testMapFromRealRPCResponse() throws {
        let raw: [String: Any] = [
            "activityDate": 1798338719,
            "addedDate": 1798338530,
            "downloadDir": "/tmp/mm-engine-smoke/downloads",
            "error": 0,
            "errorString": "",
            "eta": 594,
            "hashString": "a3b4136a174e30b121a6bb6ab75b577ea7eda5f3",
            "id": 1,
            "leftUntilDone": 3669622784,
            "metadataPercentComplete": 1.0,
            "name": "ubuntu-24.04.5-live-server-amd64.iso",
            "peersConnected": 49,
            "peersGettingFromUs": 0,
            "peersSendingToUs": 44,
            "percentComplete": 0.10068986564874649,
            "queuePosition": 0,
            "rateDownload": 6176768,
            "rateUpload": 0,
            "sizeWhenDone": 4080486400,
            "status": 4,
            "totalSize": 4080486400,
        ]
        guard let item = TorrentItem(raw: raw) else {
            return XCTFail("应映射成功")
        }
        XCTAssertEqual(item.id, 1)
        XCTAssertEqual(item.name, "ubuntu-24.04.5-live-server-amd64.iso")
        XCTAssertEqual(item.status, .downloading)
        XCTAssertEqual(item.progress, 0.10068986564874649, accuracy: 1e-9)
        XCTAssertEqual(item.rateDownload, 6176768)
        XCTAssertEqual(item.peersConnected, 49)
        XCTAssertEqual(item.peersSendingToUs, 44)
        XCTAssertEqual(item.sizeTotal, 4080486400)
        XCTAssertEqual(item.sizeLeft, 3669622784)
        XCTAssertEqual(item.etaSeconds, 594)
        XCTAssertTrue(item.hasMetadata)
        XCTAssertEqual(item.downloadDir, "/tmp/mm-engine-smoke/downloads")
        XCTAssertEqual(item.hashString, "a3b4136a174e30b121a6bb6ab75b577ea7eda5f3")
    }

    func testMissingOptionalFieldsUseDefaults() throws {
        let raw: [String: Any] = ["id": 7, "name": "bare"]
        guard let item = TorrentItem(raw: raw) else {
            return XCTFail("最小字段集应映射成功")
        }
        XCTAssertEqual(item.id, 7)
        XCTAssertEqual(item.status, .stopped) // status 缺省 → stopped
        XCTAssertEqual(item.progress, 0)
        XCTAssertNil(item.etaSeconds)
        XCTAssertFalse(item.hasMetadata) // 无 totalSize/sizeWhenDone → 元数据未就绪
        XCTAssertEqual(item.errorCode, 0)
    }

    func testMagnetWithoutMetadata() throws {
        // 磁力链元数据交换中：metadataPercentComplete 0...1，无 totalSize
        let raw: [String: Any] = [
            "id": 3, "name": "pending", "status": 4,
            "metadataPercentComplete": 0.42,
        ]
        guard let item = TorrentItem(raw: raw) else { return XCTFail() }
        XCTAssertFalse(item.hasMetadata)
        XCTAssertEqual(item.metadataProgress ?? -1, 0.42, accuracy: 1e-9)
        XCTAssertEqual(item.sizeTotal, 0)
    }

    func testNoIdFieldFails() {
        let raw: [String: Any] = ["name": "no id"]
        XCTAssertNil(TorrentItem(raw: raw))
    }

    func testNegativeEtaBecomesNil() throws {
        let raw: [String: Any] = ["id": 1, "eta": -1, "status": 0]
        guard let item = TorrentItem(raw: raw) else { return XCTFail() }
        XCTAssertNil(item.etaSeconds)
    }

    func testProgressClamped() throws {
        let raw: [String: Any] = ["id": 1, "percentComplete": 1.5]
        guard let item = TorrentItem(raw: raw) else { return XCTFail() }
        XCTAssertEqual(item.progress, 1.0)
    }

    func testSeedingFieldsMapping() throws {
        let raw: [String: Any] = [
            "id": 9,
            "status": 6,
            "secondsSeeding": 3720,
            "uploadRatio": -1.0,          // 未知 → nil
            "seedRatioMode": 0,
        ]
        guard let item = TorrentItem(raw: raw) else { return XCTFail() }
        XCTAssertEqual(item.seedingSeconds, 3720)
        XCTAssertNil(item.uploadRatio)
        XCTAssertEqual(item.seedRatioMode, 0)

        let raw2: [String: Any] = [
            "id": 10,
            "status": 6,
            "uploadRatio": 0.42,
            "seedRatioMode": 1,
            "seedRatioLimit": 1.5,
        ]
        guard let item2 = TorrentItem(raw: raw2) else { return XCTFail() }
        XCTAssertEqual(item2.uploadRatio ?? -1, 0.42, accuracy: 1e-9)
        XCTAssertEqual(item2.seedRatioMode, 1)
        XCTAssertEqual(item2.seedRatioLimit ?? -1, 1.5, accuracy: 1e-9)
    }

    func testStatusDisplayNames() {
        XCTAssertEqual(TorrentStatus.downloading.displayName, "下载中")
        XCTAssertEqual(TorrentStatus.seeding.displayName, "做种中")
        XCTAssertEqual(TorrentStatus.stopped.displayName, "已暂停")
        XCTAssertTrue(TorrentStatus.downloading.isActive)
        XCTAssertTrue(TorrentStatus.stopped.isPaused)
        XCTAssertFalse(TorrentStatus.downloading.isPaused)
    }
}

final class SessionModelsTests: XCTestCase {

    /// 真实 RPC session-get 响应样本（字段子集）
    func testInitFromRealRPCResponse() throws {
        let raw: [String: Any] = [
            "download-dir": "/Users/test/Downloads",
            "speed-limit-down": 100,
            "speed-limit-down-enabled": false,
            "speed-limit-up": 100,
            "speed-limit-up-enabled": false,
            "download-queue-enabled": true,
            "download-queue-size": 5,
        ]
        guard let settings = SessionSettings(raw: raw) else {
            return XCTFail("应映射成功")
        }
        XCTAssertEqual(settings.downloadDir, "/Users/test/Downloads")
        XCTAssertEqual(settings.speedLimitDownKBps, 100)
        XCTAssertFalse(settings.speedLimitDownEnabled)
        XCTAssertTrue(settings.downloadQueueEnabled)
        XCTAssertEqual(settings.downloadQueueSize, 5)
    }

    func testSessionSetArgumentsContainManagedFields() {
        var settings = SessionSettings()
        settings.downloadDir = "/tmp/x"
        settings.speedLimitDownEnabled = true
        settings.speedLimitDownKBps = 512
        let args = settings.sessionSetArguments
        XCTAssertEqual(args["download-dir"] as? String, "/tmp/x")
        XCTAssertEqual(args["speed-limit-down"] as? Int, 512)
        XCTAssertEqual(args["speed-limit-down-enabled"] as? Bool, true)
        XCTAssertNotNil(args["speed-limit-up"])
    }

    func testSessionStatsFromRealRPCResponse() throws {
        let raw: [String: Any] = [
            "downloadedBytes": 123456789,
            "uploadedBytes": 42,
            "sessionCount": 3,
            "secondsActive": 600,
        ]
        guard let stats = SessionStats(raw: raw) else {
            return XCTFail("应映射成功")
        }
        XCTAssertEqual(stats.downloadedBytes, 123456789)
        XCTAssertEqual(stats.uploadedBytes, 42)
        XCTAssertEqual(stats.sessionCount, 3)
        XCTAssertEqual(stats.secondsActive, 600)
    }
}

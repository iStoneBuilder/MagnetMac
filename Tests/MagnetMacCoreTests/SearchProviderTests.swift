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

final class TorrentFileItemTests: XCTestCase {
    /// 真实 RPC 响应形状（2026-12-27 实测：files 自带 bytesCompleted，fileStats 提供 wanted）
    func testParseFromRealResponseShape() throws {
        let raw: [String: Any] = [
            "id": 1,
            "files": [
                [
                    "name": "You.Can.See.Everything.2026.1080p.WEBRip.mkv",
                    "length": 2320887181,
                    "bytesCompleted": 2320887181,
                ],
            ],
            "fileStats": [
                ["bytesCompleted": 2320887181, "priority": 0, "wanted": true],
            ],
        ]
        let files = TorrentFileItem.parse(torrentRaw: raw)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files[0].index, 0)
        XCTAssertEqual(files[0].size, 2320887181)
        XCTAssertEqual(files[0].completedBytes, 2320887181)
        XCTAssertTrue(files[0].wanted)
        XCTAssertTrue(files[0].isComplete)
        XCTAssertEqual(files[0].displayName, "You.Can.See.Everything.2026.1080p.WEBRip.mkv")
        XCTAssertEqual(files[0].absolutePath(in: "/Users/x/Downloads"),
                       "/Users/x/Downloads/You.Can.See.Everything.2026.1080p.WEBRip.mkv")
    }

    func testParseNestedPathsAndUnwanted() throws {
        let raw: [String: Any] = [
            "files": [
                ["name": "Sub/Dir", "length": 0, "bytesCompleted": 0],
                ["name": "Sub/Dir/a.txt", "length": 100, "bytesCompleted": 40],
            ],
            "fileStats": [
                ["wanted": true],
                ["wanted": false],
            ],
        ]
        let files = TorrentFileItem.parse(torrentRaw: raw)
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(files[1].depth, 2)  // Sub/Dir/a.txt 含 2 层目录
        XCTAssertEqual(files[1].displayName, "a.txt")
        XCTAssertFalse(files[1].wanted)
        XCTAssertEqual(files[1].progress, 0.4, accuracy: 1e-9)
    }

    func testParseMissingFieldsReturnsEmpty() {
        XCTAssertEqual(TorrentFileItem.parse(torrentRaw: ["id": 1]), [])
    }
}

final class TorrentListFilterTests: XCTestCase {
    private func item(status: TorrentStatus, progress: Double) -> TorrentItem {
        TorrentItem(id: 1, name: "t", status: status, progress: progress)
    }

    func testMatches() {
        let downloading = item(status: .downloading, progress: 0.5)
        let seeding = item(status: .seeding, progress: 1.0)
        let stopped = item(status: .stopped, progress: 0.2)
        let checking = item(status: .checking, progress: 0.0)

        let stoppedCompleted = item(status: .stopped, progress: 1.0)

        XCTAssertTrue(TorrentListFilter.active.matches(downloading))
        XCTAssertTrue(TorrentListFilter.active.matches(checking))
        XCTAssertFalse(TorrentListFilter.active.matches(seeding))
        // 已暂停的未完成任务归入「下载中」工作视图（便于恢复）
        XCTAssertTrue(TorrentListFilter.active.matches(stopped))
        // 已完成（含被引擎停止做种的）归入「已完成」视图
        XCTAssertTrue(TorrentListFilter.completed.matches(seeding))
        XCTAssertTrue(TorrentListFilter.completed.matches(stoppedCompleted))
        XCTAssertFalse(TorrentListFilter.completed.matches(downloading))
        XCTAssertFalse(TorrentListFilter.completed.matches(stopped))
        XCTAssertFalse(TorrentListFilter.active.matches(stoppedCompleted))
    }

    func testDisplayNames() {
        // 本机禁做种策略：只保留 下载中 / 已完成 两档
        XCTAssertEqual(TorrentListFilter.allCases.map(\.displayName), ["下载中", "已完成"])
    }
}

final class TorrentDisplayStatusTests: XCTestCase {
    /// 用户反馈核心场景：已完成+被引擎停止 → 显示「已完成」而非「已暂停」
    func testCompletedStoppedShowsCompletedNotPaused() {
        let item = TorrentItem(id: 1, name: "t", status: .stopped, progress: 1.0)
        XCTAssertEqual(TorrentDisplayStatus.resolve(item), .completed)
        XCTAssertEqual(TorrentDisplayStatus.resolve(item).displayName, "已完成")
    }

    func testCompletedSeedingShowsSeeding() {
        let item = TorrentItem(id: 1, name: "t", status: .seeding, progress: 1.0)
        XCTAssertEqual(TorrentDisplayStatus.resolve(item), .seeding)
    }

    func testPausedInProgressShowsPaused() {
        let item = TorrentItem(id: 1, name: "t", status: .stopped, progress: 0.3)
        XCTAssertEqual(TorrentDisplayStatus.resolve(item), .paused)
    }

    func testErrorTakesPriority() {
        var item = TorrentItem(id: 1, name: "t", status: .stopped, progress: 1.0)
        item.errorCode = 3
        item.errorString = "tracker error"
        XCTAssertEqual(TorrentDisplayStatus.resolve(item), .error)
    }

    func testDownloadingAndChecking() {
        XCTAssertEqual(
            TorrentDisplayStatus.resolve(TorrentItem(id: 1, name: "a", status: .downloading, progress: 0.1)),
            .downloading
        )
        XCTAssertEqual(
            TorrentDisplayStatus.resolve(TorrentItem(id: 1, name: "b", status: .checking, progress: 0)),
            .checking
        )
    }
}

final class QueryTranslatorTests: XCTestCase {

    /// MyMemory 真实响应形状：翻译成功
    func testParseTranslatedTextSuccess() throws {
        let fixture = """
        {"responseData":{"translatedText":"The Wandering Earth","numTranslation":"1"}}
        """.data(using: .utf8)!
        XCTAssertEqual(QueryTranslator.parseTranslatedText(fixture, original: "流浪地球"), "The Wandering Earth")
    }

    /// HTML 实体应被还原
    func testParseTranslatedTextUnescapesEntities() throws {
        let fixture = #"{"responseData":{"translatedText":"Rock &amp; Roll &#39;Live&#39;"}}"#
            .data(using: .utf8)!
        XCTAssertEqual(QueryTranslator.parseTranslatedText(fixture, original: "摇滚"), "Rock & Roll 'Live'")
    }

    /// 空结果/与原查询相同/坏 JSON 均视为失败（调用方回退原查询）
    func testParseTranslatedTextRejectsEmptyAndSame() throws {
        XCTAssertNil(QueryTranslator.parseTranslatedText(
            #"{"responseData":{"translatedText":"  "}}"#.data(using: .utf8)!, original: "abc"))
        XCTAssertNil(QueryTranslator.parseTranslatedText(
            #"{"responseData":{"translatedText":"abc"}}"#.data(using: .utf8)!, original: "abc"))
        XCTAssertNil(QueryTranslator.parseTranslatedText("not json".data(using: .utf8)!, original: "abc"))
    }
}

final class SeedPolicyTests: XCTestCase {
    private func item(mode: Int, limit: Double, status: TorrentStatus) -> TorrentItem {
        TorrentItem(id: 1, name: "t", status: status, progress: 1.0, seedRatioLimit: limit, seedRatioMode: mode)
    }

    func testRequiresNoSeed() {
        // 正在做种且未配置禁做种 → 需要施加策略
        XCTAssertTrue(SeedPolicy.requiresNoSeed(item: item(mode: 0, limit: 2.0, status: .seeding)))
        // 已配置 mode1+limit0 → 不需重复施加
        XCTAssertFalse(SeedPolicy.requiresNoSeed(item: item(mode: 1, limit: 0, status: .seeding)))
        // 用户例外（mode1+limit1.0）→ 启动回填会回正
        XCTAssertTrue(SeedPolicy.requiresNoSeed(item: item(mode: 1, limit: 1.0, status: .seeding)))
        // 非做种状态 → 不施加
        XCTAssertFalse(SeedPolicy.requiresNoSeed(item: item(mode: 0, limit: 2.0, status: .downloading)))
        XCTAssertFalse(SeedPolicy.requiresNoSeed(item: item(mode: 0, limit: 2.0, status: .stopped)))
    }

    func testNoSeedLimitValue() {
        XCTAssertEqual(SeedPolicy.noSeedLimit, 0)
    }
}

final class NyaaSearchProviderTests: XCTestCase {
    /// 真实 nyaa RSS 形状（enclosure 带 magnet、nyaa: 命名空间字段）
    func testParseResultsFromRealShapeFixture() throws {
        let fixture = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:nyaa="https://nyaa.si/xmlns/nyaa">
        <channel>
        <item>
        <title>[Nyaa] Ubuntu 22.04 ISO</title>
        <guid isPermaLink="false">[Nyaa] 12345</guid>
        <enclosure url="magnet:?xt=urn:btih:2c6b6858d61da9543d4231a71db4b1c9264b0685&amp;dn=Ubuntu" length="1" type="application/x-bittorrent"/>
        <nyaa:seeders>34</nyaa:seeders>
        <nyaa:leechers>11</nyaa:leechers>
        <nyaa:infoHash>2C6B6858D61DA9543D4231A71DB4B1C9264B0685</nyaa:infoHash>
        <nyaa:fileSize>3654957056</nyaa:fileSize>
        </item>
        </channel>
        </rss>
        """.data(using: .utf8)!

        let results = try NyaaSearchProvider.parseResults(fixture, sourceName: "Nyaa")
        XCTAssertEqual(results.count, 1)
        let r = results[0]
        XCTAssertEqual(r.infoHash, "2c6b6858d61da9543d4231a71db4b1c9264b0685")
        XCTAssertEqual(r.seeders, 34)
        XCTAssertEqual(r.leechers, 11)
        XCTAssertEqual(r.sizeBytes, 3654957056)
        XCTAssertEqual(r.sourceName, "Nyaa")
        XCTAssertTrue(r.magnetLink.contains("2c6b6858d61da9543d4231a71db4b1c9264b0685"))
    }

    func testInfoHashFromMagnet() {
        XCTAssertEqual(
            NyaaRSSParser.infoHash(fromMagnet: "magnet:?xt=urn:btih:2C6B6858D61DA9543D4231A71DB4B1C9264B0685&dn=x"),
            "2c6b6858d61da9543d4231a71db4b1c9264b0685"
        )
        XCTAssertNil(NyaaRSSParser.infoHash(fromMagnet: "magnet:?xt=urn:btih:short"))
    }

    func testParseBadXmlThrows() {
        XCTAssertThrowsError(
            try NyaaSearchProvider.parseResults(Data("not xml <<<".utf8), sourceName: "T")
        )
    }
}

final class SearchProviderRegistryTests: XCTestCase {
    func testRegistryContainsConfirmedSources() {
        let ids = SearchProviderRegistry.all.map(\.id)
        XCTAssertEqual(ids, ["apibay", "apibay-mirror", "nyaa"])
        XCTAssertEqual(SearchProviderRegistry.provider(id: "apibay")?.name, "The Pirate Bay")
        XCTAssertEqual(SearchProviderRegistry.provider(id: "apibay-mirror")?.name, "TPB 镜像")
        XCTAssertNil(SearchProviderRegistry.provider(id: "nope"))
        XCTAssertNotNil(SearchProviderRegistry.provider(id: SearchProviderRegistry.defaultId))
    }
}

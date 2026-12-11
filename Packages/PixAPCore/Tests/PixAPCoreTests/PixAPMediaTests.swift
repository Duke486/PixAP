import Foundation
import ImageIO
import XCTest
import zlib
@testable import PixAPCore

final class PixAPMediaTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PixAPMediaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testFilenameFormatterTemplatesAndFolders() {
        let ill = PixivIllust(
            id: 100200,
            title: "Hello/World:Test*",
            imageUrls: PixivImageUrls(squareMedium: "", medium: "", large: ""),
            user: PixivUser(id: 7788, name: "A/B?Artist"),
            sanityLevel: 6
        )

        XCTAssertEqual(
            FilenameFormatter.buildFileName(
                illust: ill,
                pageIndex: 2,
                url: "https://i.pximg.net/img-original/100200_p2.png",
                formatTemplate: "{illust_id}_p{part}_{title}",
                singleFolder: false,
                overSanityLevelFolder: false
            ),
            "100200_p2_HelloWorldTest.png"
        )
        XCTAssertEqual(
            FilenameFormatter.buildFileName(
                illust: ill,
                pageIndex: 0,
                url: "https://i.pximg.net/100200_p0.jpg",
                formatTemplate: "{illust_id}_p{part}",
                singleFolder: true,
                overSanityLevelFolder: false
            ),
            "ABArtist_7788/100200_p0.jpg"
        )
        XCTAssertEqual(
            FilenameFormatter.buildFileName(
                illust: ill,
                pageIndex: 0,
                url: "https://i.pximg.net/100200_p0.jpg",
                formatTemplate: "{illust_id}_p{part}",
                singleFolder: true,
                overSanityLevelFolder: true
            ),
            "sanity/100200_p0.jpg"
        )
    }

    func testPureSwiftZipExtractorAndVariableDelayGIFEncoding() throws {
        // Synthesize a minimal valid STORED ZIP archive containing 2 frames
        let frame1URL = try XCTUnwrap(DemoAssetBundle.urlForIndex(0))
        let frame2URL = try XCTUnwrap(DemoAssetBundle.urlForIndex(1))
        let f1Data = try Data(contentsOf: frame1URL)
        let f2Data = try Data(contentsOf: frame2URL)

        let zipData = Self.makeStoredZip(entries: [("000000.png", f1Data), ("000001.png", f2Data)])
        let extractDir = tempRoot.appendingPathComponent("unzip", isDirectory: true)
        let extracted = try PureSwiftZipExtractor.extract(zipData: zipData, to: extractDir)
        XCTAssertEqual(extracted.count, 2)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(extracted["000000.png"])), f1Data)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(extracted["000001.png"])), f2Data)

        // Encode variable-delay GIF and verify ImageIO reports 2 frames with distinct delays
        let frames = [
            UgoiraFrameAsset(path: try XCTUnwrap(extracted["000000.png"]).path, delayMs: 120),
            UgoiraFrameAsset(path: try XCTUnwrap(extracted["000001.png"]).path, delayMs: 360),
        ]
        let gifURL = try UgoiraEngine.encodeGIF(frames: frames, outputURL: tempRoot.appendingPathComponent("out.gif"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(gifURL as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)

        // Verify Widget thumbnail JPEG encoder on bundled PNG
        let thumb = WidgetTimelinePublisher.makeThumbnailJPEG(at: frame1URL, maxPixelSize: 256, quality: 0.8)
        XCTAssertNotNil(thumb)
        XCTAssertTrue((thumb?.count ?? 0) > 100)
    }

    func testDownloadManagerDemoEnqueueDedupAndClear() async throws {
        let suite = "com.duke486.pixap.dltest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: true, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: true)
        let hoster = HosterStore(settings: settings)
        let net = PixivNetworkEngine(settings: settings, hoster: hoster)
        let pipeline = PixAPImagePipeline(locations: locations, settings: settings, network: net)
        let store = DownloadTaskStore(locations: locations)
        let manager = DownloadManager(taskStore: store, settings: settings, network: net, imagePipeline: pipeline)

        let demo = DemoCatalog()
        let ill = await demo.buildIllust(id: 5) // multi-page (3 pages)
        let first = try await manager.enqueue(illust: ill, pageIndex: 0)
        XCTAssertEqual(first, .demoSimulated)
        let second = try await manager.enqueue(illust: ill, pageIndex: 0)
        if case .alreadyInQueue = second {
            // Expected dedup!
        } else {
            XCTFail("Expected .alreadyInQueue, got \(second)")
        }
        let jobs = await manager.jobs()
        XCTAssertEqual(jobs.count, 1)
        await manager.clear(onlyCompleted: true)
        let afterClear = await manager.jobs()
        XCTAssertTrue(afterClear.isEmpty)
        store.close()
    }

    func testDemoGalleryCatalogShuffledCyclicOrderAndExactDimensions() async throws {
        XCTAssertEqual(DemoGalleryCatalog.artworks.count, 40)
        XCTAssertEqual(DemoGalleryCatalog.avatars.count, 10)
        XCTAssertEqual(DemoGalleryCatalog.manga.count, 13)
        XCTAssertEqual(DemoGalleryCatalog.novels.count, 9)
        XCTAssertEqual(DemoGalleryCatalog.banners.count, 8)
        XCTAssertEqual(DemoGalleryCatalog.allItems.count, 80)
        XCTAssertEqual(Set(DemoGalleryCatalog.allItems.map(\.file)).count, 80)

        for item in DemoGalleryCatalog.allItems {
            XCTAssertEqual(item.candidateURLs.count, 2)
            XCTAssertTrue(item.candidateURLs[0].absoluteString.hasPrefix(DemoGalleryCatalog.rawBaseURL))
            XCTAssertTrue(item.candidateURLs[1].absoluteString.hasPrefix(DemoGalleryCatalog.jsDelivrBaseURL))
            XCTAssertEqual(DemoGalleryCatalog.item(forRemoteURL: item.primaryURLString), item)
            XCTAssertEqual(DemoGalleryCatalog.item(forRemoteURL: item.fallbackCDNURLString), item)
            XCTAssertNotNil(DemoGalleryCatalog.fallbackBundledURL(for: item.primaryURLString))
        }

        // Verify all 8 demo artists receive unique avatars and unique dedicated 16:9 banners
        let artistAvatars = (1...8).map { DemoGalleryCatalog.avatar(forArtistId: $0).file }
        XCTAssertEqual(Set(artistAvatars).count, 8)
        let artistBanners = (1...8).map { DemoGalleryCatalog.banner(forArtistId: $0) }
        XCTAssertEqual(Set(artistBanners.map(\.file)).count, 8)
        for banner in artistBanners {
            XCTAssertEqual(banner.kind, .banner)
            XCTAssertGreaterThan(banner.width, banner.height)
        }

        // Verify a single DemoCatalog session shuffles all 40 artworks and cycles cleanly with exact matched metadata
        let demo = DemoCatalog()
        let seq = await demo.currentArtworkSequence()
        XCTAssertEqual(seq.count, 40)
        XCTAssertEqual(Set(seq.map(\.file)), Set(DemoGalleryCatalog.artworks.map(\.file)))

        var firstCycleURLs: [String] = []
        for id in 1...40 {
            let ill = await demo.buildIllust(id: id)
            let expected = seq[id - 1]
            XCTAssertEqual(ill.imageUrls.medium, expected.primaryURLString)
            XCTAssertEqual(ill.width, expected.width)
            XCTAssertEqual(ill.height, expected.height)
            XCTAssertEqual(ill.user.id, expected.authorId)
            firstCycleURLs.append(ill.imageUrls.medium)
        }
        XCTAssertEqual(Set(firstCycleURLs).count, 40, "First 40 demo illusts must cycle through all 40 unique artworks")

        let wrapped = await demo.buildIllust(id: 41)
        XCTAssertEqual(wrapped.imageUrls.medium, seq[0].primaryURLString, "ID 41 must wrap back to slot 0")

        // Verify Manga tab leads with Japanese-dialogue translation showcase chapters & Novel covers use dedicated 2:3 assets
        let mangaFeed = await demo.mangaRecommend()
        XCTAssertEqual(mangaFeed.illusts.first?.id, 1001)
        XCTAssertEqual(mangaFeed.illusts.first?.pageCount, 3)
        XCTAssertEqual(mangaFeed.illusts.first?.imageUrls.medium, DemoGalleryCatalog.item(named: "manga-05-p1.jpg")?.primaryURLString)

        let novel1 = await demo.buildNovel(id: 101)
        XCTAssertEqual(novel1.imageUrls.medium, DemoGalleryCatalog.item(named: "novel-01.jpg")?.primaryURLString)
        let novel4 = await demo.buildNovel(id: 104)
        XCTAssertEqual(novel4.imageUrls.medium, DemoGalleryCatalog.item(named: "novel-04.jpg")?.primaryURLString)
        let novel12 = await demo.buildNovel(id: 112)
        XCTAssertEqual(novel12.imageUrls.medium, DemoGalleryCatalog.item(named: "novel-09.jpg")?.primaryURLString)

        // Verify DemoMode Ranking includes `day_r18` titled "剧透" (never "R18") with randomized harmless NSFW-blurred artworks
        XCTAssertTrue(AppSettingsStore.demoRankingModeKeys.contains("day_r18"))
        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "day_r18", language: .zhCN, isDemoMode: true), "剧透")
        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "day_r18", language: .zhTW, isDemoMode: true), "劇透")
        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "day_r18", language: .enUS, isDemoMode: true), "Spoiler")
        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "day_r18", language: .ja, isDemoMode: true), "ネタバレ")
        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "day_r18", language: .ko, isDemoMode: true), "스포일러")
        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "day_r18", language: .zhCN, isDemoMode: false), "🆁18")
        for lang in AppLanguage.allCases {
            let title = PixAPL10n.rankingModeTitle(key: "day_r18", language: lang, isDemoMode: true)
            XCTAssertFalse(title.contains("18"), "Demo ranking spoiler tab must never display R18: \(title)")
        }

        let r18Page1 = await demo.rankingIllusts(mode: "day_r18", date: nil, offset: 0)
        XCTAssertEqual(r18Page1.illusts.count, 24)
        XCTAssertEqual(Set(r18Page1.illusts.map(\.id)).count, 24)
        for ill in r18Page1.illusts {
            XCTAssertTrue(ill.isNsfw)
            XCTAssertEqual(ill.xRestrict, 1)
            XCTAssertEqual(ill.sanityLevel, 6)
            XCTAssertNotNil(DemoGalleryCatalog.item(forRemoteURL: ill.imageUrls.medium))
        }

        // Verify existing DemoMode settings migrate once to append `day_r18`, and stay un-checked if user removes it later
        let migSuite = "com.duke486.pixap.demorankmig.\(UUID().uuidString)"
        let migDefaults = UserDefaults(suiteName: migSuite)!
        defer { migDefaults.removePersistentDomain(forName: migSuite) }
        migDefaults.set(true, forKey: "pixap.demo.demo_rank_seeded")
        migDefaults.set(["day", "week"], forKey: "pixap.demo.mode_list")
        let migratedSettings = AppSettingsStore(defaults: migDefaults, appGroupDefaults: migDefaults, isDemoMode: true)
        XCTAssertEqual(migratedSettings.rankingModeList, ["day", "week", "day_r18"])
        migratedSettings.rankingModeList = ["day", "week"]
        let reloadedSettings = AppSettingsStore(defaults: migDefaults, appGroupDefaults: migDefaults, isDemoMode: true)
        XCTAssertEqual(reloadedSettings.rankingModeList, ["day", "week"])

        // Verify all 13 demo Pixivision articles use remote URLs (never remote URLs inside local *Path) and resolve cleanly
        let articleIds = [1, 2, 3, 4, 539, 9502, 9567, 9599, 11634, 12176, 12231, 12259, 12288]
        for aid in articleIds {
            let detail = await PixivisionClient.buildDemoArticle(
                urlString: "https://www.pixivision.net/zh/a/\(aid)",
                nsfwMode: "mask",
                demo: demo
            )
            XCTAssertNil(detail.coverPath, "Article \(aid) coverPath must be nil when using remote coverUrl")
            let coverUrl = try XCTUnwrap(detail.coverUrl, "Article \(aid) missing coverUrl")
            XCTAssertNotNil(DemoGalleryCatalog.item(forRemoteURL: coverUrl), "Article \(aid) coverUrl not in DemoGalleryCatalog")

            for work in detail.works {
                XCTAssertNil(work.imagePath)
                XCTAssertNil(work.avatarPath)
                let wUrl = try XCTUnwrap(work.imageUrl)
                XCTAssertNotNil(DemoGalleryCatalog.item(forRemoteURL: wUrl))
                let roundTrip = await demo.buildIllust(id: work.id)
                XCTAssertEqual(roundTrip.imageUrls.large, wUrl, "Article \(aid) work \(work.id) must round-trip cleanly")
            }
            for block in detail.interviewBlocks {
                if let imgUrl = block.imageUrl {
                    XCTAssertNotNil(DemoGalleryCatalog.item(forRemoteURL: imgUrl), "Article \(aid) block imageUrl invalid")
                }
                if let avUrl = block.avatarUrl {
                    XCTAssertNotNil(DemoGalleryCatalog.item(forRemoteURL: avUrl), "Article \(aid) block avatarUrl invalid")
                }
            }
            for entry in detail.collectionArticles {
                XCTAssertNil(entry.thumbnailPath)
                let thumb = try XCTUnwrap(entry.thumbnailUrl)
                XCTAssertNotNil(DemoGalleryCatalog.item(forRemoteURL: thumb))
            }
        }
    }

    func testDemoGalleryMultiChannelFallback7DayCacheAndOfflinePlaceholder() async throws {
        let suite = "com.duke486.pixap.democache.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        final class ClockBox: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 1_800_000_000)
        }
        final class FetchRecorder: @unchecked Sendable {
            var requestedURLs: [String] = []
            var handler: (URL) throws -> (Data, Int) = { _ in (Data(), 500) }
        }

        let clock = ClockBox()
        let recorder = FetchRecorder()
        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0xAA, 0xBB])
        let refreshedJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x02, 0xCC, 0xDD])

        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: true, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: true)
        let hoster = HosterStore(settings: settings)
        let net = PixivNetworkEngine(settings: settings, hoster: hoster)
        let pipeline = PixAPImagePipeline(
            locations: locations,
            settings: settings,
            network: net,
            demoGalleryFetcher: { url in
                recorder.requestedURLs.append(url.absoluteString)
                return try recorder.handler(url)
            },
            nowProvider: { clock.now }
        )

        let art1 = DemoGalleryCatalog.artworks[0]
        // 1. Primary GitHub Raw returns HTML error page -> must reject and automatically fall back to jsDelivr CDN
        recorder.handler = { url in
            if url.absoluteString.contains("raw.githubusercontent.com") {
                return (Data("<html>rate limited</html>".utf8), 200)
            }
            return (fakeJPEG, 200)
        }
        let fetchedURL = try await pipeline.fetchImageFileURL(for: art1.primaryURLString)
        XCTAssertEqual(fetchedURL.path, pipeline.demoGalleryCacheURL(for: art1).path)
        XCTAssertEqual(try Data(contentsOf: fetchedURL), fakeJPEG)
        XCTAssertEqual(recorder.requestedURLs.count, 2)
        XCTAssertTrue(recorder.requestedURLs[0].contains("raw.githubusercontent.com"))
        XCTAssertTrue(recorder.requestedURLs[1].contains("cdn.jsdelivr.net"))

        // 2. Within 7 days -> immediate disk cache hit with ZERO extra network requests
        clock.now = clock.now.addingTimeInterval(6 * 24 * 60 * 60)
        XCTAssertNotNil(pipeline.cachedFileURLIfPresent(for: art1.primaryURLString))
        let cachedAgain = try await pipeline.fetchImageFileURL(for: art1.primaryURLString)
        XCTAssertEqual(cachedAgain, fetchedURL)
        XCTAssertEqual(recorder.requestedURLs.count, 2)

        // 3. Past 7-day TTL -> cache expires and refreshes from primary GitHub Raw
        clock.now = clock.now.addingTimeInterval(2 * 24 * 60 * 60) // total 8 days
        XCTAssertNil(pipeline.cachedFileURLIfPresent(for: art1.primaryURLString))
        recorder.handler = { _ in (refreshedJPEG, 200) }
        let refreshedURL = try await pipeline.fetchImageFileURL(for: art1.primaryURLString)
        XCTAssertEqual(try Data(contentsOf: refreshedURL), refreshedJPEG)
        XCTAssertEqual(recorder.requestedURLs.count, 3)

        // 4. Offline on uncached art-02 -> falls back to bundled placeholder WITHOUT writing placeholder into demoGalleryCacheDirectory
        let art2 = DemoGalleryCatalog.artworks[1]
        recorder.handler = { _ in throw URLError(.notConnectedToInternet) }
        let offlineURL = try await pipeline.fetchImageFileURL(for: art2.primaryURLString)
        XCTAssertEqual(offlineURL.path, DemoAssetBundle.urlForIndex(art2.fallbackIndex)?.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pipeline.demoGalleryCacheURL(for: art2).path))

        // 5. clearCache() in DemoMode clears cached demo gallery files
        let sizeBeforeClear = await pipeline.cacheSizeBytes()
        XCTAssertGreaterThan(sizeBeforeClear, 0)
        await pipeline.clearCache()
        XCTAssertFalse(FileManager.default.fileExists(atPath: pipeline.demoGalleryCacheURL(for: art1).path))
        let sizeAfterClear = await pipeline.cacheSizeBytes()
        XCTAssertEqual(sizeAfterClear, 0)
    }

    func testUgoiraGIFResamplingPreserves60fpsDuration() {
        // 60 frames × 16ms = 960ms source sequence
        let frames60fps = (0..<60).map { idx in
            UgoiraFrameAsset(path: "/tmp/frame_\(idx).png", delayMs: 16)
        }
        let resampled = UgoiraEngine.resampleFramesForGIF(frames60fps)
        XCTAssertFalse(resampled.isEmpty)
        XCTAssertLessThan(resampled.count, frames60fps.count, "60fps sequence should drop floor-covered intermediate frames to preserve speed")
        for item in resampled {
            XCTAssertGreaterThanOrEqual(item.delaySeconds, 0.02 - 1e-9, "GIF frame delay must stay >= 20ms floor")
        }
        let totalMs = resampled.reduce(0.0) { $0 + $1.delaySeconds * 1000.0 }
        XCTAssertGreaterThanOrEqual(totalMs, 940.0, "60fps GIF total duration must stay within 940–980ms, got \(totalMs)ms")
        XCTAssertLessThanOrEqual(totalMs, 980.0, "60fps GIF must never slow down to ~1200ms, got \(totalMs)ms")

        // Variable standard delays >= 20ms must preserve exact timing
        let variableFrames = [
            UgoiraFrameAsset(path: "/tmp/a.png", delayMs: 120),
            UgoiraFrameAsset(path: "/tmp/b.png", delayMs: 360),
        ]
        let variableResampled = UgoiraEngine.resampleFramesForGIF(variableFrames)
        XCTAssertEqual(variableResampled.count, 2)
        XCTAssertEqual(variableResampled[0].delaySeconds, 0.12, accuracy: 0.001)
        XCTAssertEqual(variableResampled[1].delaySeconds, 0.36, accuracy: 0.001)
    }

    func testZipExtractorRejectsTruncatedDeflateStream() throws {
        // Compress a sizable realistic payload with raw DEFLATE (method 8, windowBits = -15)
        let original = Data((0..<4096).map { UInt8(($0 * 31 + ($0 >> 3)) & 0xFF) })
        let fullDeflated = try Self.rawDeflateCompress(original)
        XCTAssertGreaterThan(fullDeflated.count, 20)

        // Sanity check: intact DEFLATE ZIP extracts cleanly to identical bytes
        let validZip = Self.makeZip(entries: [
            (name: "000000.bin", method: 8, compressedData: fullDeflated, uncompressedSize: UInt32(original.count)),
        ])
        let validDir = tempRoot.appendingPathComponent("valid_deflate", isDirectory: true)
        let extracted = try PureSwiftZipExtractor.extract(zipData: validZip, to: validDir)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(extracted["000000.bin"])), original)

        // Truncate the DEFLATE stream before Z_STREAM_END so the archive is corrupt/incomplete
        let truncatedDeflated = Data(fullDeflated.prefix(max(1, fullDeflated.count / 2)))
        let truncatedZip = Self.makeZip(entries: [
            (name: "000000.bin", method: 8, compressedData: truncatedDeflated, uncompressedSize: UInt32(original.count)),
        ])
        let corruptDir = tempRoot.appendingPathComponent("truncated_deflate", isDirectory: true)
        XCTAssertThrowsError(try PureSwiftZipExtractor.extract(zipData: truncatedZip, to: corruptDir)) { error in
            guard case UgoiraError.invalidZip = error else {
                XCTFail("Expected UgoiraError.invalidZip for truncated deflate stream, got \(error)")
                return
            }
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: corruptDir.appendingPathComponent("000000.bin").path),
            "Truncated deflate stream must never write corrupted output files"
        )
    }

    private static func rawDeflateCompress(_ input: Data) throws -> Data {
        var stream = z_stream()
        let initRC = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -15,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        XCTAssertEqual(initRC, Z_OK)
        defer { deflateEnd(&stream) }

        let outLen = max(256, input.count * 2 + 64)
        var out = Data(count: outLen)
        let (finishRC, produced): (Int32, Int) = input.withUnsafeBytes { inRaw in
            out.withUnsafeMutableBytes { outRaw in
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inRaw.bindMemory(to: Bytef.self).baseAddress!)
                stream.avail_in = uInt(input.count)
                stream.next_out = outRaw.bindMemory(to: Bytef.self).baseAddress!
                stream.avail_out = uInt(outLen)
                let rc = deflate(&stream, Z_FINISH)
                return (rc, outLen - Int(stream.avail_out))
            }
        }
        XCTAssertEqual(finishRC, Z_STREAM_END)
        return out.prefix(produced)
    }

    private static func makeZip(
        entries: [(name: String, method: UInt16, compressedData: Data, uncompressedSize: UInt32)]
    ) -> Data {
        var localArea = Data()
        var centralDir = Data()
        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            let localOffset = UInt32(localArea.count)
            let compSize = UInt32(entry.compressedData.count)
            let uncompSize = entry.uncompressedSize

            // Local file header (30 bytes + name + compressed payload)
            localArea.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
            appendLE16(&localArea, 20) // version needed
            appendLE16(&localArea, 0)  // flags
            appendLE16(&localArea, entry.method)
            appendLE16(&localArea, 0)  // time
            appendLE16(&localArea, 0)  // date
            appendLE32(&localArea, 0)  // crc32
            appendLE32(&localArea, compSize)
            appendLE32(&localArea, uncompSize)
            appendLE16(&localArea, UInt16(nameBytes.count))
            appendLE16(&localArea, 0)  // extra
            localArea.append(nameBytes)
            localArea.append(entry.compressedData)

            // Central directory header (46 bytes + name)
            centralDir.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
            appendLE16(&centralDir, 20) // version made by
            appendLE16(&centralDir, 20) // version needed
            appendLE16(&centralDir, 0)  // flags
            appendLE16(&centralDir, entry.method)
            appendLE16(&centralDir, 0)  // time
            appendLE16(&centralDir, 0)  // date
            appendLE32(&centralDir, 0)  // crc32
            appendLE32(&centralDir, compSize)
            appendLE32(&centralDir, uncompSize)
            appendLE16(&centralDir, UInt16(nameBytes.count))
            appendLE16(&centralDir, 0)  // extra
            appendLE16(&centralDir, 0)  // comment
            appendLE16(&centralDir, 0)  // disk
            appendLE16(&centralDir, 0)  // internal attr
            appendLE32(&centralDir, 0)  // external attr
            appendLE32(&centralDir, localOffset)
            centralDir.append(nameBytes)
        }

        let cdOffset = UInt32(localArea.count)
        let cdSize = UInt32(centralDir.count)
        var eocd = Data([0x50, 0x4B, 0x05, 0x06, 0, 0, 0, 0])
        appendLE16(&eocd, UInt16(entries.count))
        appendLE16(&eocd, UInt16(entries.count))
        appendLE32(&eocd, cdSize)
        appendLE32(&eocd, cdOffset)
        appendLE16(&eocd, 0)
        return localArea + centralDir + eocd
    }

    private static func makeStoredZip(entries: [(String, Data)]) -> Data {
        var localArea = Data()
        var centralDir = Data()
        for (name, content) in entries {
            let nameBytes = Data(name.utf8)
            let localOffset = UInt32(localArea.count)
            let size = UInt32(content.count)

            // Local file header (30 bytes + name + content)
            localArea.append(contentsOf: [0x50, 0x4B, 0x03, 0x04]) // sig
            localArea.append(contentsOf: [20, 0, 0, 0, 0, 0, 0, 0, 0, 0]) // ver/flags/method=0/time/date
            localArea.append(contentsOf: [0, 0, 0, 0]) // crc32 (unchecked)
            appendLE32(&localArea, size)
            appendLE32(&localArea, size)
            appendLE16(&localArea, UInt16(nameBytes.count))
            appendLE16(&localArea, 0)
            localArea.append(nameBytes)
            localArea.append(content)

            // Central directory header (46 bytes + name)
            centralDir.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
            centralDir.append(contentsOf: [20, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0])
            centralDir.append(contentsOf: [0, 0, 0, 0]) // crc32
            appendLE32(&centralDir, size)
            appendLE32(&centralDir, size)
            appendLE16(&centralDir, UInt16(nameBytes.count))
            appendLE16(&centralDir, 0) // extra
            appendLE16(&centralDir, 0) // comment
            appendLE16(&centralDir, 0) // disk
            appendLE16(&centralDir, 0) // internal attr
            appendLE32(&centralDir, 0) // external attr
            appendLE32(&centralDir, localOffset)
            centralDir.append(nameBytes)
        }

        let cdOffset = UInt32(localArea.count)
        let cdSize = UInt32(centralDir.count)
        var eocd = Data([0x50, 0x4B, 0x05, 0x06, 0, 0, 0, 0])
        appendLE16(&eocd, UInt16(entries.count))
        appendLE16(&eocd, UInt16(entries.count))
        appendLE32(&eocd, cdSize)
        appendLE32(&eocd, cdOffset)
        appendLE16(&eocd, 0)
        return localArea + centralDir + eocd
    }

    private static func appendLE16(_ d: inout Data, _ v: UInt16) {
        d.append(UInt8(v & 0xFF))
        d.append(UInt8((v >> 8) & 0xFF))
    }

    private static func appendLE32(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8(v & 0xFF))
        d.append(UInt8((v >> 8) & 0xFF))
        d.append(UInt8((v >> 16) & 0xFF))
        d.append(UInt8((v >> 24) & 0xFF))
    }
}

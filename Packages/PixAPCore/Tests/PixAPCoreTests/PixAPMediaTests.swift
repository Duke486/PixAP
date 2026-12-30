import Foundation
import ImageIO
import UniformTypeIdentifiers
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

    func testUgoiraValidatedCachedFramesRejectsMissingMiddleFrameAndInvalidateRemovesDir() async throws {
        let suite = "com.duke486.pixap.ugoiratest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let hoster = HosterStore(settings: settings)
        let net = PixivNetworkEngine(settings: settings, hoster: hoster)
        let auth = AuthSessionManager(
            accountStore: AccountStore(locations: locations, credentialVault: InMemoryAccountCredentialVault()),
            settings: settings,
            network: net
        )
        let api = PixivAPIClient(network: net, auth: auth, settings: settings, demo: DemoCatalog())
        let engine = UgoiraEngine(locations: locations, settings: settings, api: api, network: net)

        let illustId = 778899
        let workDir = locations.ugoiraCacheDirectory.appendingPathComponent(String(illustId), isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        var frames: [UgoiraFrameAsset] = []
        for idx in 0..<20 {
            let url = workDir.appendingPathComponent(String(format: "%06d.jpg", idx))
            try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: url)
            frames.append(UgoiraFrameAsset(path: url.path, delayMs: 33))
        }
        let manifestURL = workDir.appendingPathComponent("frames.json")
        try JSONEncoder().encode(frames).write(to: manifestURL)

        // All 20 frames intact -> cache validates cleanly.
        let valid = UgoiraEngine.validatedCachedFrames(manifestURL: manifestURL)
        XCTAssertEqual(valid?.count, 20)

        // Remove ONLY a middle frame (#10) while first (#0) and last (#19) remain intact.
        try FileManager.default.removeItem(atPath: frames[10].path)
        XCTAssertNil(
            UgoiraEngine.validatedCachedFrames(manifestURL: manifestURL),
            "Cache validation must reject a missing middle frame even when first and last frames exist"
        )

        // Verify explicit cache invalidation removes the corrupted directory cleanly.
        await engine.invalidateCache(illustId: illustId)
        XCTAssertFalse(FileManager.default.fileExists(atPath: workDir.path))

        // Generation guard: a stale generation (0) cannot commit frames after invalidateCache bumped generation to 1.
        let staleStaging = locations.ugoiraCacheDirectory.appendingPathComponent(".\(illustId).staging.stale", isDirectory: true)
        try FileManager.default.createDirectory(at: staleStaging, withIntermediateDirectories: true)
        try Data("stale".utf8).write(to: staleStaging.appendingPathComponent("frames.json"))
        do {
            try await engine.commitExtractedFrames(
                illustId: illustId,
                expectedGeneration: 0,
                stagingDir: staleStaging,
                workDir: workDir
            )
            XCTFail("Stale generation commit must be rejected with CancellationError")
        } catch is CancellationError {
            // Expected
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: workDir.path), "Rejected stale commit must not recreate workDir")
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleStaging.path), "Rejected stale staging dir must be cleaned up")

        // Current generation (1) commits atomically into workDir.
        let freshStaging = locations.ugoiraCacheDirectory.appendingPathComponent(".\(illustId).staging.fresh", isDirectory: true)
        try FileManager.default.createDirectory(at: freshStaging, withIntermediateDirectories: true)
        try Data("fresh".utf8).write(to: freshStaging.appendingPathComponent("frames.json"))
        try await engine.commitExtractedFrames(
            illustId: illustId,
            expectedGlobalGeneration: 0,
            expectedGeneration: 1,
            stagingDir: freshStaging,
            workDir: workDir
        )
        XCTAssertEqual(try Data(contentsOf: workDir.appendingPathComponent("frames.json")), Data("fresh".utf8))

        // Global clearAllCache() removes the cached directory and rejects any pre-clear global generation (0).
        await engine.clearAllCache()
        XCTAssertFalse(FileManager.default.fileExists(atPath: workDir.path))
        let preClearStaging = locations.ugoiraCacheDirectory.appendingPathComponent(".\(illustId).staging.preclear", isDirectory: true)
        try FileManager.default.createDirectory(at: preClearStaging, withIntermediateDirectories: true)
        try Data("preclear".utf8).write(to: preClearStaging.appendingPathComponent("frames.json"))
        do {
            try await engine.commitExtractedFrames(
                illustId: illustId,
                expectedGlobalGeneration: 0,
                expectedGeneration: 1,
                stagingDir: preClearStaging,
                workDir: workDir
            )
            XCTFail("Pre-global-clear commit must be rejected with CancellationError")
        } catch is CancellationError {
            // Expected
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: workDir.path))

        // Post-global-clear generation (1) commits cleanly.
        let postClearStaging = locations.ugoiraCacheDirectory.appendingPathComponent(".\(illustId).staging.postclear", isDirectory: true)
        try FileManager.default.createDirectory(at: postClearStaging, withIntermediateDirectories: true)
        try Data("postclear".utf8).write(to: postClearStaging.appendingPathComponent("frames.json"))
        try await engine.commitExtractedFrames(
            illustId: illustId,
            expectedGlobalGeneration: 1,
            expectedGeneration: 1,
            stagingDir: postClearStaging,
            workDir: workDir
        )
        XCTAssertEqual(try Data(contentsOf: workDir.appendingPathComponent("frames.json")), Data("postclear".utf8))
    }

    func testImagePipelineClearCacheCancelsInFlightAndPreventsStaleWriteback() async throws {
        let suite = "com.duke486.pixap.clearrace.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        actor FetchGate {
            private var startedContinuation: CheckedContinuation<Void, Never>?
            private var releaseContinuation: CheckedContinuation<Void, Never>?
            private var hasStarted = false
            private var isReleased = false

            func markStartedAndWait() async {
                hasStarted = true
                startedContinuation?.resume()
                startedContinuation = nil
                if isReleased { return }
                await withCheckedContinuation { cont in
                    releaseContinuation = cont
                }
            }

            func waitUntilStarted() async {
                if hasStarted { return }
                await withCheckedContinuation { cont in
                    startedContinuation = cont
                }
            }

            func release() {
                isReleased = true
                releaseContinuation?.resume()
                releaseContinuation = nil
            }
        }

        let gate = FetchGate()
        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0xAA, 0xBB])
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: true, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: true)
        let hoster = HosterStore(settings: settings)
        let net = PixivNetworkEngine(settings: settings, hoster: hoster)

        let pipeline = PixAPImagePipeline(
            locations: locations,
            settings: settings,
            network: net,
            demoGalleryFetcher: { _ in
                await gate.markStartedAndWait()
                return (fakeJPEG, 200)
            }
        )

        let art = DemoGalleryCatalog.artworks[0]
        let inFlightFetch = Task {
            try await pipeline.fetchImageFileURL(for: art.primaryURLString)
        }

        // Wait until the fetch is actively in flight, then clearCache() concurrently.
        await gate.waitUntilStarted()
        await pipeline.clearCache()
        await gate.release()

        do {
            _ = try await inFlightFetch.value
            XCTFail("In-flight fetch running across clearCache() must be cancelled")
        } catch is CancellationError {
            // Expected
        }

        // Verify the old fetch did NOT write back a stale file into the newly rotated directory.
        XCTAssertNil(pipeline.cachedFileURLIfPresent(for: art.primaryURLString))
        let bytesAfterClear = await pipeline.cacheSizeBytes()
        XCTAssertEqual(bytesAfterClear, 0)

        // Verify a fresh fetch after clearCache() succeeds cleanly.
        let freshURL = try await pipeline.fetchImageFileURL(for: art.primaryURLString)
        XCTAssertEqual(try Data(contentsOf: freshURL), fakeJPEG)
    }

    func testDemoModeClearCacheNeverDeletesLiveUgoiraCacheAndForceRefreshPreservesOnFailure() async throws {
        let suite = "com.duke486.pixap.ugoiraisolation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let liveLocations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let demoLocations = StorageLocations(documentsDirectory: tempRoot, demoMode: true, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        XCTAssertNotEqual(liveLocations.ugoiraCacheDirectory.path, demoLocations.ugoiraCacheDirectory.path)
        XCTAssertEqual(liveLocations.ugoiraCacheDirectory.lastPathComponent, "PixAPUgoira")
        XCTAssertEqual(demoLocations.ugoiraCacheDirectory.lastPathComponent, "PixAPUgoira_demo")

        let liveSettings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let demoSettings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: true)
        let liveNet = PixivNetworkEngine(settings: liveSettings, hoster: HosterStore(settings: liveSettings))
        let demoNet = PixivNetworkEngine(settings: demoSettings, hoster: HosterStore(settings: demoSettings))
        let liveAuth = AuthSessionManager(
            accountStore: AccountStore(locations: liveLocations, credentialVault: InMemoryAccountCredentialVault()),
            settings: liveSettings,
            network: liveNet
        )
        let demoAuth = AuthSessionManager(
            accountStore: AccountStore(locations: demoLocations, credentialVault: InMemoryAccountCredentialVault()),
            settings: demoSettings,
            network: demoNet
        )
        let liveAPI = PixivAPIClient(network: liveNet, auth: liveAuth, settings: liveSettings, demo: DemoCatalog())
        let demoAPI = PixivAPIClient(network: demoNet, auth: demoAuth, settings: demoSettings, demo: DemoCatalog())

        let livePipeline = PixAPImagePipeline(locations: liveLocations, settings: liveSettings, network: liveNet)
        let demoPipeline = PixAPImagePipeline(locations: demoLocations, settings: demoSettings, network: demoNet)
        let liveUgoira = UgoiraEngine(locations: liveLocations, settings: liveSettings, api: liveAPI, network: liveNet, imagePipeline: livePipeline)
        let demoUgoira = UgoiraEngine(locations: demoLocations, settings: demoSettings, api: demoAPI, network: demoNet, imagePipeline: demoPipeline)

        // Seed a valid live Ugoira cache entry.
        let illustId = 665544
        let liveWorkDir = liveLocations.ugoiraCacheDirectory.appendingPathComponent(String(illustId), isDirectory: true)
        try FileManager.default.createDirectory(at: liveWorkDir, withIntermediateDirectories: true)
        let frameURL = liveWorkDir.appendingPathComponent("000000.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: frameURL)
        let manifestURL = liveWorkDir.appendingPathComponent("frames.json")
        try JSONEncoder().encode([UgoiraFrameAsset(path: frameURL.path, delayMs: 40)]).write(to: manifestURL)

        // 1) DemoMode clearCache (both UgoiraEngine and ImagePipeline) must NEVER touch live PixAPUgoira.
        await demoUgoira.clearAllCache()
        await demoPipeline.clearCache()
        XCTAssertTrue(FileManager.default.fileExists(atPath: frameURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestURL.path))

        // 2) Single-owner guarantee: live ImagePipeline.clearCache() must NOT delete PixAPUgoira.
        await livePipeline.clearCache()
        XCTAssertTrue(FileManager.default.fileExists(atPath: frameURL.path))

        // 3) Non-destructive repair: forceRefresh failing (logged-out / offline) must keep existing frames intact.
        do {
            _ = try await liveUgoira.loadFrames(illustId: illustId, forceRefresh: true)
            XCTFail("Unauthenticated forceRefresh must fail")
        } catch {
            // Expected failure
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: frameURL.path), "Failed forceRefresh must preserve existing valid frames")
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifestURL.path))

        // 4) Live UgoiraEngine.clearAllCache() cleanly removes live PixAPUgoira.
        await liveUgoira.clearAllCache()
        XCTAssertFalse(FileManager.default.fileExists(atPath: liveWorkDir.path))
    }

    func testDiskCachePruneProtectsActiveUgoiraStagingAndFreshBundlesUnderTightLimit() throws {
        let imgDir = tempRoot.appendingPathComponent("PruneImages", isDirectory: true)
        let ugoiraDir = tempRoot.appendingPathComponent("PruneUgoira", isDirectory: true)
        try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ugoiraDir, withIntermediateDirectories: true)

        let now = Date()
        let fm = FileManager.default

        // 1) Active Ugoira staging directory (`.tmp.<id>.<uuid>`), created right now (500 bytes).
        let activeStaging = ugoiraDir.appendingPathComponent(".tmp.1001.\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: activeStaging, withIntermediateDirectories: true)
        try Data(repeating: 0xAA, count: 500).write(to: activeStaging.appendingPathComponent("000000.jpg"))

        // 2) Abandoned staging directory older than 2 hours -> should be reaped.
        let abandonedStaging = ugoiraDir.appendingPathComponent(".tmp.1002.old", isDirectory: true)
        try fm.createDirectory(at: abandonedStaging, withIntermediateDirectories: true)
        let oldStagingFile = abandonedStaging.appendingPathComponent("000000.jpg")
        try Data(repeating: 0xBB, count: 500).write(to: oldStagingFile)
        let twoHoursAgo = now.addingTimeInterval(-7200)
        try fm.setAttributes([.modificationDate: twoHoursAgo], ofItemAtPath: oldStagingFile.path)
        try fm.setAttributes([.modificationDate: twoHoursAgo], ofItemAtPath: abandonedStaging.path)

        // 3) Freshly committed Ugoira bundle (5s ago) -> protected from immediate LRU eviction.
        let freshBundle = ugoiraDir.appendingPathComponent("2001", isDirectory: true)
        try fm.createDirectory(at: freshBundle, withIntermediateDirectories: true)
        let freshFile = freshBundle.appendingPathComponent("000000.jpg")
        try Data(repeating: 0xCC, count: 600).write(to: freshFile)

        // 4) Older completed Ugoira bundle (10 minutes ago) -> eligible for LRU eviction under tiny budget.
        let oldBundle = ugoiraDir.appendingPathComponent("2002", isDirectory: true)
        try fm.createDirectory(at: oldBundle, withIntermediateDirectories: true)
        let oldFile = oldBundle.appendingPathComponent("000000.jpg")
        try Data(repeating: 0xDD, count: 600).write(to: oldFile)
        let tenMinutesAgo = now.addingTimeInterval(-600)
        try fm.setAttributes([.modificationDate: tenMinutesAgo], ofItemAtPath: oldFile.path)
        try fm.setAttributes([.modificationDate: tenMinutesAgo], ofItemAtPath: oldBundle.path)

        // Run prune with a tiny maxBytes budget (200 bytes).
        PixAPImagePipeline.performDiskCachePrune(
            imageCacheDir: imgDir,
            ugoiraCacheDir: ugoiraDir,
            maxBytes: 200,
            maxAge: 24 * 3600,
            now: now
        )

        XCTAssertTrue(fm.fileExists(atPath: activeStaging.path), "Active Ugoira staging dir must NEVER be pruned")
        XCTAssertFalse(fm.fileExists(atPath: abandonedStaging.path), "Abandoned >1h staging dir should be reaped")
        XCTAssertTrue(fm.fileExists(atPath: freshBundle.path), "Freshly committed Ugoira bundle must be protected")
        XCTAssertFalse(fm.fileExists(atPath: oldBundle.path), "Older completed Ugoira bundle should be LRU-evicted over budget")
    }

    func testComicSpotlightSelectsLargestEligibleAndRejectsTinyOrOffscreen() {
        let viewerBounds = CGRect(x: 0, y: 0, width: 390, height: 844)

        func makeCandidate(
            index: Int,
            rect: CGRect,
            normalizedArea: CGFloat = 0.02,
            hasText: Bool = true,
            peeking: Bool = false
        ) -> ComicSpotlightCandidate {
            ComicSpotlightCandidate(
                index: index,
                center: CGPoint(x: rect.midX, y: rect.midY),
                size: rect.size,
                rotationRadians: 0,
                cornerRadius: 12,
                boundingRect: rect,
                normalizedArea: normalizedArea,
                hasTranslatedText: hasText,
                isPeekingOriginal: peeking
            )
        }

        // 1. Tiny bubbles, empty text, already peeking, tiny normalized speck (even if zoomed large), and offscreen -> all rejected.
        let rejected = [
            makeCandidate(index: 0, rect: CGRect(x: 80, y: 200, width: 32, height: 34), normalizedArea: 0.01), // 1088 pt² < 1600
            makeCandidate(index: 1, rect: CGRect(x: 120, y: 220, width: 100, height: 100), normalizedArea: 0.001), // tiny normalized speck
            makeCandidate(index: 2, rect: CGRect(x: 120, y: 220, width: 100, height: 100), normalizedArea: 0.04, hasText: false),
            makeCandidate(index: 3, rect: CGRect(x: 120, y: 220, width: 100, height: 100), normalizedArea: 0.04, peeking: true),
            makeCandidate(index: 4, rect: CGRect(x: -70, y: 220, width: 100, height: 100), normalizedArea: 0.04), // > 65% clipped offscreen
        ]
        XCTAssertNil(ComicSpotlightGeometryEvaluator.selectLargestEligible(from: rejected, in: viewerBounds))

        // 2. Narrow vertical CJK bubble (28x90 = 2520 pt²) qualifies cleanly.
        let verticalBubble = makeCandidate(index: 10, rect: CGRect(x: 260, y: 180, width: 28, height: 90), normalizedArea: 0.012)
        let selectedVertical = ComicSpotlightGeometryEvaluator.selectLargestEligible(from: [verticalBubble], in: viewerBounds)
        XCTAssertEqual(selectedVertical?.candidate.index, 10)

        // 3. Multiple qualifying bubbles -> always selects the single largest on-screen area.
        let medium = makeCandidate(index: 1, rect: CGRect(x: 40, y: 140, width: 64, height: 90), normalizedArea: 0.025)
        let largest = makeCandidate(index: 2, rect: CGRect(x: 160, y: 260, width: 110, height: 150), normalizedArea: 0.065)
        let small = makeCandidate(index: 3, rect: CGRect(x: 30, y: 500, width: 52, height: 52), normalizedArea: 0.01)
        let selected = ComicSpotlightGeometryEvaluator.selectLargestEligible(from: [medium, largest, small], in: viewerBounds)
        XCTAssertEqual(selected?.candidate.index, 2)
    }

    func testComicSpotlightCardPlacementAvoidsCollisionAcrossQuadrants() {
        let safeRect = CGRect(x: 16, y: 72, width: 358, height: 714)
        let measure: (CGFloat) -> CGSize = { maxW in
            CGSize(width: min(maxW, 286), height: 136)
        }

        // Top-half bubble -> places card below with upward pointer, zero overlap.
        let topBubble = CGRect(x: 180, y: 120, width: 110, height: 140)
        let topPlacement = ComicSpotlightGeometryEvaluator.computeCardPlacement(
            spotlightBoundingRect: topBubble,
            spotlightCenter: CGPoint(x: topBubble.midX, y: topBubble.midY),
            safeRect: safeRect,
            measureCardSize: measure
        )
        XCTAssertEqual(topPlacement.pointerDirection, .up)
        XCTAssertFalse(topPlacement.cardFrame.intersects(topBubble))
        XCTAssertTrue(safeRect.contains(topPlacement.cardFrame))

        // Bottom-half bubble -> places card above with downward pointer, zero overlap.
        let bottomBubble = CGRect(x: 90, y: 560, width: 140, height: 150)
        let bottomPlacement = ComicSpotlightGeometryEvaluator.computeCardPlacement(
            spotlightBoundingRect: bottomBubble,
            spotlightCenter: CGPoint(x: bottomBubble.midX, y: bottomBubble.midY),
            safeRect: safeRect,
            measureCardSize: measure
        )
        XCTAssertEqual(bottomPlacement.pointerDirection, .down)
        XCTAssertFalse(bottomPlacement.cardFrame.intersects(bottomBubble))
        XCTAssertTrue(safeRect.contains(bottomPlacement.cardFrame))

        // Tall right-side bubble spanning nearly full height -> places card on the left with rightward pointer.
        let tallRightBubble = CGRect(x: 270, y: 120, width: 96, height: 610)
        let sidePlacement = ComicSpotlightGeometryEvaluator.computeCardPlacement(
            spotlightBoundingRect: tallRightBubble,
            spotlightCenter: CGPoint(x: tallRightBubble.midX, y: tallRightBubble.midY),
            safeRect: safeRect,
            measureCardSize: measure
        )
        XCTAssertEqual(sidePlacement.pointerDirection, .right)
        XCTAssertFalse(sidePlacement.cardFrame.intersects(tallRightBubble))
        XCTAssertTrue(safeRect.contains(sidePlacement.cardFrame))

        // Giant fallback bubble covering almost entire screen -> card stays 100% inside safeRect.
        let giantBubble = CGRect(x: 20, y: 90, width: 350, height: 680)
        let fallbackPlacement = ComicSpotlightGeometryEvaluator.computeCardPlacement(
            spotlightBoundingRect: giantBubble,
            spotlightCenter: CGPoint(x: giantBubble.midX, y: giantBubble.midY),
            safeRect: safeRect,
            measureCardSize: measure
        )
        XCTAssertEqual(fallbackPlacement.pointerDirection, .none)
        XCTAssertTrue(safeRect.contains(fallbackPlacement.cardFrame))
    }

    func testImagePipelineRejectsSandboxDatabasesAndNonHTTPFetchSchemes() async throws {
        let suite = "com.duke486.pixap.pathguard.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let docsDir = tempRoot.appendingPathComponent("Documents", isDirectory: true)
        let cachesDir = tempRoot.appendingPathComponent("Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cachesDir, withIntermediateDirectories: true)

        let fakeAccountDB = docsDir.appendingPathComponent("account.db")
        try Data("secret".utf8).write(to: fakeAccountDB)
        let fakeDocImage = docsDir.appendingPathComponent("injected.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: fakeDocImage)
        let validCacheImage = cachesDir.appendingPathComponent("valid.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: validCacheImage)

        let locations = StorageLocations(documentsDirectory: docsDir, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: cachesDir)
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let net = PixivNetworkEngine(settings: settings, hoster: HosterStore(settings: settings))
        let pipeline = PixAPImagePipeline(locations: locations, settings: settings, network: net)

        XCTAssertNil(pipeline.cachedFileURLIfPresent(for: fakeAccountDB.path))
        XCTAssertNil(pipeline.cachedFileURLIfPresent(for: fakeDocImage.path))
        XCTAssertEqual(pipeline.cachedFileURLIfPresent(for: validCacheImage.path)?.path, validCacheImage.path)

        do {
            _ = try await pipeline.fetchImageFileURL(for: "file://\(fakeAccountDB.path)")
            XCTFail("file:// scheme must be rejected by fetchImageFileURL")
        } catch {
            // Expected invalidURL error
        }
    }

    func testUgoiraFailedLoadCleansInFlightAllowingImmediateRetryAndWidgetAccountPurge() async throws {
        let suite = "com.duke486.pixap.ugoiraretry.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let net = PixivNetworkEngine(settings: settings, hoster: HosterStore(settings: settings))
        let accountStore = AccountStore(locations: locations, credentialVault: InMemoryAccountCredentialVault())
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: net)
        let api = PixivAPIClient(network: net, auth: auth, settings: settings, demo: DemoCatalog())
        let pipeline = PixAPImagePipeline(locations: locations, settings: settings, network: net)
        let engine = UgoiraEngine(locations: locations, settings: settings, api: api, network: net, imagePipeline: pipeline)

        // 1) First `loadFrames` fails (no account logged in -> unauthenticated error).
        let illustId = 889900
        do {
            _ = try await engine.loadFrames(illustId: illustId)
            XCTFail("Expected unauthenticated Ugoira load to fail")
        } catch {
            // Expected failure
        }

        // 2) Populate valid disk cache (simulating recovered fetch / cached frames) and retry immediately:
        //    if the failed task had remained wedged in `inFlight`, this retry would re-throw the stale failure!
        let workDir = locations.ugoiraCacheDirectory.appendingPathComponent(String(illustId), isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        let frameURL = workDir.appendingPathComponent("000000.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: frameURL)
        try JSONEncoder().encode([UgoiraFrameAsset(path: frameURL.path, delayMs: 50)]).write(to: workDir.appendingPathComponent("frames.json"))

        let recovered = try await engine.loadFrames(illustId: illustId)
        XCTAssertEqual(recovered.count, 1)
        XCTAssertEqual(recovered.first?.delayMs, 50)

        // 3) Verify WidgetTimelinePublisher preserves personalized feeds on same-account token refresh,
        //    purges them on real account switch/logout, AND rejects delayed publishes bound to an old account scope!
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tok_a", refreshToken: "ref_a", userId: "1001", userImage: "",
            name: "UserA", account: "ua", mailAddress: "", isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tok_b", refreshToken: "ref_b", userId: "2002", userImage: "",
            name: "UserB", account: "ub", mailAddress: "", isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let seededAuth = AuthSessionManager(accountStore: accountStore, settings: settings, network: net)
        let scopeA = seededAuth.activeScopeSnapshot
        XCTAssertEqual(scopeA.userId, "1001")

        let glance = GlanceIllustStore(locations: locations)
        let mute = MuteStore(locations: locations)
        defer { accountStore.close(); glance.close(); mute.close() }
        try glance.replaceSource(type: "recom", entries: [
            GlanceIllustRecord(illustId: 1, userId: 10, pictureUrl: "https://i.pximg.net/1.jpg", type: "recom", title: "PrivateRecom", userName: "A", time: 1)
        ], ownerScope: "u:1001")
        try glance.replaceSource(type: "follow_illust", entries: [
            GlanceIllustRecord(illustId: 2, userId: 11, pictureUrl: "https://i.pximg.net/2.jpg", type: "follow_illust", title: "PrivateFollow", userName: "B", time: 2)
        ], ownerScope: "u:1001")
        try glance.replaceSource(type: "rank", entries: [
            GlanceIllustRecord(illustId: 3, userId: 12, pictureUrl: "https://i.pximg.net/3.jpg", type: "rank", title: "PublicRank", userName: "C", time: 3)
        ])

        let publisher = WidgetTimelinePublisher(glanceStore: glance, settings: settings, muteStore: mute, imagePipeline: pipeline, auth: seededAuth)

        // 3a) Same-account notification (routine token refresh / profile sync -> unchanged userId & epoch) MUST keep feeds intact!
        let preserved = await publisher.handleAccountDidChange(newScope: scopeA)
        XCTAssertTrue(preserved)
        XCTAssertEqual(try glance.fetch(type: "recom").count, 1)
        XCTAssertEqual(try glance.fetch(type: "follow_illust").count, 1)

        // 3b) Real switch to UserB where a public `rank` publish arrives BEFORE `handleAccountDidChange`:
        //     `publish("rank")` MUST NOT mask the pending account transition; UserA's `recom` & `follow_illust`
        //     must still be purged automatically!
        await seededAuth.selectAccount(at: 1)
        let scopeB = seededAuth.activeScopeSnapshot
        XCTAssertEqual(scopeB.userId, "2002")
        let bundledAsset = try XCTUnwrap(DemoAssetBundle.urlForIndex(0)).path
        let publicRankIllust = PixivIllust(
            id: 501,
            title: "PublicRankWork",
            imageUrls: PixivImageUrls(squareMedium: bundledAsset, medium: bundledAsset, large: bundledAsset),
            user: PixivUser(id: 88, name: "RankArtist")
        )
        await publisher.publish(sourceType: "rank", illusts: [publicRankIllust])
        XCTAssertTrue(try glance.fetch(type: "recom").isEmpty, "Early rank publish after switch must still purge previous account recom")
        XCTAssertTrue(try glance.fetch(type: "follow_illust").isEmpty, "Early rank publish after switch must still purge previous account follow_illust")
        XCTAssertEqual(try glance.fetch(type: "rank").first?.illustId, 501)
        let purged = await publisher.handleAccountDidChange(newScope: scopeB)
        XCTAssertTrue(purged)

        // 3c) Delayed network response initiated under Account A (`expectedScope: scopeA`) arriving AFTER switch to Account B
        //     must be rejected BEFORE writing anything into `glanceStore`!
        let staleIllustFromA = PixivIllust(
            id: 777,
            title: "StaleAccountARecom",
            imageUrls: PixivImageUrls(squareMedium: "https://i.pximg.net/777_s.jpg", medium: "https://i.pximg.net/777_m.jpg", large: ""),
            user: PixivUser(id: 55, name: "Artist55")
        )
        await publisher.publish(sourceType: "recom", illusts: [staleIllustFromA], expectedScope: scopeA)
        XCTAssertTrue(try glance.fetch(type: "recom").isEmpty, "Delayed Account A publish must never write into Account B widget DB")
    }

    func testDownloadManagerAutomaticallyResumesWhenImagePipelineCacheClearsMidDownload() async throws {
        let suite = "com.duke486.pixap.dlclearresume.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        actor FetchLatch {
            private var fetchCount = 0
            private var firstStarted: CheckedContinuation<Void, Never>?
            private var hasStartedFirst = false

            func nextFetchAttempt() async -> Int {
                fetchCount += 1
                if fetchCount == 1 {
                    hasStartedFirst = true
                    firstStarted?.resume()
                    firstStarted = nil
                }
                return fetchCount
            }

            func waitForFirstStart() async {
                if hasStartedFirst { return }
                await withCheckedContinuation { cont in
                    firstStarted = cont
                }
            }
        }

        let latch = FetchLatch()
        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0xAA, 0xBB])
        let locations = StorageLocations(documentsDirectory: tempRoot.appendingPathComponent("dldocs"), demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot.appendingPathComponent("dlcaches"))
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let net = PixivNetworkEngine(settings: settings, hoster: HosterStore(settings: settings))
        let pipeline = PixAPImagePipeline(
            locations: locations,
            settings: settings,
            network: net,
            demoGalleryFetcher: { _ in
                let attempt = await latch.nextFetchAttempt()
                if attempt == 1 {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                }
                return (fakeJPEG, 200)
            }
        )
        let taskStore = DownloadTaskStore(locations: locations)
        defer { taskStore.close() }
        let manager = DownloadManager(taskStore: taskStore, settings: settings, network: net, imagePipeline: pipeline)

        final class SavedPayloadBox: @unchecked Sendable {
            private let lock = NSLock()
            private var _items: [Data] = []
            func append(_ d: Data) { lock.withLock { _items.append(d) } }
            var count: Int { lock.withLock { _items.count } }
        }
        let savedBox = SavedPayloadBox()
        await manager.setCustomSaveHandler { data, _, _ in
            savedBox.append(data)
        }

        let art = DemoGalleryCatalog.artworks[0]
        let illust = PixivIllust(
            id: 919191,
            title: "ResumeAfterClear",
            imageUrls: PixivImageUrls(squareMedium: art.primaryURLString, medium: art.primaryURLString, large: art.primaryURLString),
            user: PixivUser(id: 44, name: "Artist44"),
            metaSinglePage: PixivMetaSinglePage(originalImageUrl: art.primaryURLString)
        )
        _ = try await manager.enqueue(illust: illust, pageIndex: 0)
        await latch.waitForFirstStart()

        // Clear image cache while download #1 is actively blocked inside `fetchImageFileURL`:
        // `clearCache()` cancels attempt #1, and `DownloadManager` must re-enqueue & complete attempt #2 automatically!
        await pipeline.clearCache()

        var completed = false
        for _ in 0..<80 {
            let jobs = await manager.jobs()
            if jobs.first?.status == DownloadTaskStatus.completed.rawValue {
                completed = true
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(completed, "Download interrupted by imagePipeline.clearCache() must automatically re-queue and complete")
        XCTAssertEqual(savedBox.count, 1)
    }

    func testWidgetPurgeFailureBlocksPublishAcrossRestartAndBackupPolicyTighteningPurges() async throws {
        let suite = "com.duke486.pixap.widgetfailrestart.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let locations = StorageLocations(
            documentsDirectory: tempRoot.appendingPathComponent("wf_docs"),
            demoMode: false,
            appGroupDirectory: tempRoot.appendingPathComponent("wf_group"),
            cachesDirectory: tempRoot.appendingPathComponent("wf_caches")
        )
        try FileManager.default.createDirectory(at: locations.appGroupDirectory!.appendingPathComponent("DB"), withIntermediateDirectories: true)

        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        settings.widgetNsfwPolicy = .allowR18
        let net = PixivNetworkEngine(settings: settings, hoster: HosterStore(settings: settings))
        let pipeline = PixAPImagePipeline(locations: locations, settings: settings, network: net)
        let vault = InMemoryAccountCredentialVault()
        let accountStore = AccountStore(locations: locations, credentialVault: vault)
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tok_a", refreshToken: "ref_a", userId: "1001", userImage: "",
            name: "UserA", account: "ua", mailAddress: "", isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tok_b", refreshToken: "ref_b", userId: "2002", userImage: "",
            name: "UserB", account: "ub", mailAddress: "", isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: net)
        let glance = GlanceIllustStore(locations: locations, appGroupDefaults: defaults)
        let mute = MuteStore(locations: locations)
        let dbPath = glance.path
        defer {
            _ = chmod(dbPath, 0o644)
            accountStore.close()
            glance.close()
            mute.close()
        }

        let bundledAsset = try XCTUnwrap(DemoAssetBundle.urlForIndex(0)).path
        let pub1 = WidgetTimelinePublisher(glanceStore: glance, settings: settings, muteStore: mute, imagePipeline: pipeline, auth: auth)

        // 1) Account A publishes personalized `recom` & `follow_illust` plus an initial public `rank`
        let userARecom = PixivIllust(
            id: 101,
            title: "UserAPrivateRecom",
            imageUrls: PixivImageUrls(squareMedium: bundledAsset, medium: bundledAsset, large: bundledAsset),
            user: PixivUser(id: 10, name: "ArtistA")
        )
        let userAFollow = PixivIllust(
            id: 102,
            title: "UserAPrivateFollow",
            imageUrls: PixivImageUrls(squareMedium: bundledAsset, medium: bundledAsset, large: bundledAsset),
            user: PixivUser(id: 11, name: "ArtistB")
        )
        let initialRank = PixivIllust(
            id: 200,
            title: "InitialPublicRank",
            imageUrls: PixivImageUrls(squareMedium: bundledAsset, medium: bundledAsset, large: bundledAsset),
            user: PixivUser(id: 9, name: "PublicArtist")
        )
        await pub1.publish(sourceType: "recom", illusts: [userARecom], expectedScope: auth.activeScopeSnapshot)
        await pub1.publish(sourceType: "follow_illust", illusts: [userAFollow], expectedScope: auth.activeScopeSnapshot)
        await pub1.publish(sourceType: "rank", illusts: [initialRank])
        let recomRowIdA = try XCTUnwrap(try glance.fetch(type: "recom").first?.id)
        let aSessionRead: (Int, Bool) = glance.withWidgetReadSession(type: "recom") { candidates, reader in
            let thumb = candidates.first.flatMap { reader.thumbnail(rowId: $0.id, illustId: $0.illustId, type: $0.type) }
            return (candidates.count, thumb != nil)
        }
        XCTAssertEqual(aSessionRead.0, 1)
        XCTAssertTrue(aSessionRead.1)

        // 2) Lock SQLite read-only BEFORE switching to Account B so cleanup fails:
        //    - Write-side `publish("rank")` MUST abort while cleanup fails.
        //    - Read-side widget entrypoints MUST immediately hide Account A's personalized `recom` / `follow_illust`
        //      (including direct thumbnail lookups), while keeping public `rank` readable!
        glance.close()
        XCTAssertEqual(chmod(dbPath, 0o444), 0)
        await auth.selectAccount(at: 1)
        XCTAssertEqual(auth.activeScopeSnapshot.userId, "2002")

        let rankIllust = PixivIllust(
            id: 303,
            title: "RankDuringFailure",
            imageUrls: PixivImageUrls(squareMedium: bundledAsset, medium: bundledAsset, large: bundledAsset),
            user: PixivUser(id: 12, name: "ArtistRank")
        )
        let purgeDuringLock = await pub1.handleAccountDidChange()
        XCTAssertFalse(purgeDuringLock, "Purge must report false when SQLite is read-only")
        XCTAssertEqual(try glance.fetch(type: "recom", readOnly: true).count, 1, "Account A's physical row still sits unpurged in read-only SQLite")
        await pub1.publish(sourceType: "rank", illusts: [rankIllust])
        XCTAssertEqual(try glance.fetch(type: "rank", readOnly: true).first?.illustId, 200, "Publish must abort when prior account purge failed")

        // Widget read entrypoints while DB is unpurged & NO publish succeeded:
        let bLockedRecomRead: (Int, Data?) = glance.withWidgetReadSession(type: "recom") { candidates, reader in
            (candidates.count, reader.thumbnail(rowId: recomRowIdA, illustId: 101, type: "recom"))
        }
        XCTAssertEqual(bLockedRecomRead.0, 0, "Widget read session must hide Account A recom immediately on switch even when DB purge failed")
        XCTAssertNil(bLockedRecomRead.1, "Widget thumbnail reader must block Account A recom thumbnail on same read snapshot")
        XCTAssertTrue(try glance.fetchWidgetMetadata(type: "follow_illust", readOnly: true).isEmpty)
        XCTAssertTrue(try glance.fetchRandomSample(type: "recom", readOnly: true).isEmpty)
        XCTAssertNil(try glance.fetchThumbnail(rowId: recomRowIdA, illustId: 101, type: "recom", readOnly: true))
        let bLockedPublicRank: (Int, Bool) = glance.withWidgetReadSession(type: "rank") { candidates, reader in
            let thumb = candidates.first.flatMap { reader.thumbnail(rowId: $0.id, illustId: $0.illustId, type: "rank") }
            return (candidates.count, thumb != nil)
        }
        XCTAssertEqual(bLockedPublicRank.0, 1, "Public rank widget reads must continue working normally")
        XCTAssertTrue(bLockedPublicRank.1)

        // 3) Simulate app termination & relaunch under Account B while SQLite is STILL read-only (unpurged)
        //    and WITHOUT triggering ANY `publish()`:
        //    WidgetKit independent read entrypoints must STILL return empty/nil for Account A's personalized feeds!
        let accountStoreAfterKill = AccountStore(locations: locations, credentialVault: vault)
        defer { accountStoreAfterKill.close() }
        let authAfterKill = AuthSessionManager(accountStore: accountStoreAfterKill, settings: settings, network: net)
        XCTAssertEqual(authAfterKill.activeScopeSnapshot.userId, "2002")
        let widgetReaderOnlyStore = GlanceIllustStore(locations: locations, appGroupDefaults: defaults)
        defer { widgetReaderOnlyStore.close() }

        let postRestartRecomRead: (Int, Data?) = widgetReaderOnlyStore.withWidgetReadSession(type: "recom") { candidates, reader in
            (candidates.count, reader.thumbnail(rowId: recomRowIdA, illustId: 101, type: "recom"))
        }
        XCTAssertEqual(postRestartRecomRead.0, 0, "After restart without publish, widget read session must still block unpurged Account A recom")
        XCTAssertNil(postRestartRecomRead.1, "After restart without publish, widget thumbnail reader must still block Account A recom thumbnail")
        let postRestartFollowRead = widgetReaderOnlyStore.withWidgetReadSession(type: "follow_illust") { candidates, _ in candidates.count }
        XCTAssertEqual(postRestartFollowRead, 0)
        XCTAssertTrue(try widgetReaderOnlyStore.fetchWidgetMetadata(type: "recom", readOnly: true).isEmpty)
        XCTAssertNil(try widgetReaderOnlyStore.fetchThumbnail(rowId: recomRowIdA, illustId: 101, type: "recom", readOnly: true))
        let postRestartRankRead = widgetReaderOnlyStore.withWidgetReadSession(type: "rank") { candidates, _ in candidates.first?.illustId }
        XCTAssertEqual(postRestartRankRead, 200, "Public rank must remain readable after restart even while DB is unpurged")

        // 4) Once SQLite recovers write access, a fresh `WidgetTimelinePublisher` purges Account A's physical rows on publish.
        XCTAssertEqual(chmod(dbPath, 0o644), 0)
        let glanceAfterRestart = GlanceIllustStore(locations: locations, appGroupDefaults: defaults)
        defer { glanceAfterRestart.close() }
        let pubAfterRestart = WidgetTimelinePublisher(
            glanceStore: glanceAfterRestart,
            settings: settings,
            muteStore: mute,
            imagePipeline: pipeline,
            auth: authAfterKill
        )
        await pubAfterRestart.publish(sourceType: "rank", illusts: [rankIllust])
        XCTAssertTrue(try glanceAfterRestart.fetch(type: "recom").isEmpty, "Restarted publisher must purge uncleaned previous account recom")
        XCTAssertTrue(try glanceAfterRestart.fetch(type: "follow_illust").isEmpty, "Restarted publisher must purge uncleaned previous account follow_illust")
        XCTAssertEqual(try glanceAfterRestart.fetch(type: "rank").first?.illustId, 303)

        // 4) Importing a full settings backup that tightens `widgetNsfwPolicy` (.allowR18 -> .never)
        //    must purge cached widget records centrally without needing manual UI callbacks.
        let tightenSuite = "com.duke486.pixap.widgetbackup.\(UUID().uuidString)"
        let tightenDefaults = UserDefaults(suiteName: tightenSuite)!
        defer { tightenDefaults.removePersistentDomain(forName: tightenSuite) }
        let exportedSettings = AppSettingsStore(defaults: tightenDefaults, appGroupDefaults: tightenDefaults, isDemoMode: false)
        exportedSettings.widgetNsfwPolicy = .never
        let backupJSON = try exportedSettings.exportFullBackupJSON()

        _ = try settings.importFullBackupJSON(backupJSON)
        _ = await pubAfterRestart.reconcileWithCurrentSettings()
        XCTAssertEqual(settings.widgetNsfwPolicy, .never)
        XCTAssertTrue(try glanceAfterRestart.fetch(type: "rank").isEmpty, "Backup tightening widgetNsfwPolicy must purge cached widget items")
    }

    func testDownloadForceRetryOnQueuedItemDoesNotDuplicateSave() async throws {
        let suite = "com.duke486.pixap.dlforceretry.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        actor FirstSlotGate {
            private var firstEntered = false
            private var enteredCont: CheckedContinuation<Void, Never>?
            private var releaseCont: CheckedContinuation<Void, Never>?
            private var released = false

            func blockFirstDownload() async {
                firstEntered = true
                enteredCont?.resume()
                enteredCont = nil
                if released { return }
                await withCheckedContinuation { cont in
                    releaseCont = cont
                }
            }

            func waitUntilFirstEntered() async {
                if firstEntered { return }
                await withCheckedContinuation { cont in
                    enteredCont = cont
                }
            }

            func releaseFirst() {
                released = true
                releaseCont?.resume()
                releaseCont = nil
            }
        }

        let gate = FirstSlotGate()
        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0xCC, 0xDD])
        let art1 = DemoGalleryCatalog.artworks[0]
        let art2 = DemoGalleryCatalog.artworks[1]

        let locations = StorageLocations(
            documentsDirectory: tempRoot.appendingPathComponent("fr_docs"),
            demoMode: false,
            appGroupDirectory: tempRoot,
            cachesDirectory: tempRoot.appendingPathComponent("fr_caches")
        )
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        settings.maxRunningTask = 1
        let net = PixivNetworkEngine(settings: settings, hoster: HosterStore(settings: settings))
        let pipeline = PixAPImagePipeline(
            locations: locations,
            settings: settings,
            network: net,
            demoGalleryFetcher: { url in
                if url.absoluteString == art1.primaryURLString {
                    await gate.blockFirstDownload()
                }
                return (fakeJPEG, 200)
            }
        )
        let taskStore = DownloadTaskStore(locations: locations)
        defer { taskStore.close() }
        let manager = DownloadManager(taskStore: taskStore, settings: settings, network: net, imagePipeline: pipeline)

        final class SavedNamesBox: @unchecked Sendable {
            private let lock = NSLock()
            private var names: [String] = []
            func record(_ name: String) { lock.withLock { names.append(name) } }
            func snapshot() -> [String] { lock.withLock { names } }
        }
        let savedNames = SavedNamesBox()
        await manager.setCustomSaveHandler { _, fileName, _ in
            savedNames.record(fileName)
        }

        let illust1 = PixivIllust(
            id: 8001,
            title: "SlotHolder",
            imageUrls: PixivImageUrls(squareMedium: art1.primaryURLString, medium: art1.primaryURLString, large: art1.primaryURLString),
            user: PixivUser(id: 1, name: "U1"),
            metaSinglePage: PixivMetaSinglePage(originalImageUrl: art1.primaryURLString)
        )
        let illust2 = PixivIllust(
            id: 8002,
            title: "QueuedTarget",
            imageUrls: PixivImageUrls(squareMedium: art2.primaryURLString, medium: art2.primaryURLString, large: art2.primaryURLString),
            user: PixivUser(id: 2, name: "U2"),
            metaSinglePage: PixivMetaSinglePage(originalImageUrl: art2.primaryURLString)
        )

        _ = try await manager.enqueue(illust: illust1, pageIndex: 0)
        await gate.waitUntilFirstEntered()

        // Enqueue illust2 into pendingQueue, then trigger `forceRetry: true` while it is still waiting in pendingQueue!
        _ = try await manager.enqueue(illust: illust2, pageIndex: 0, forceRetry: false)
        _ = try await manager.enqueue(illust: illust2, pageIndex: 0, forceRetry: true)

        await gate.releaseFirst()

        var allDone = false
        for _ in 0..<80 {
            let jobs = await manager.jobs()
            if jobs.count == 2 && jobs.allSatisfy({ $0.status == DownloadTaskStatus.completed.rawValue }) {
                allDone = true
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(allDone)
        let saved = savedNames.snapshot()
        XCTAssertEqual(saved.count, 2, "Force-retrying a queued item must save it once, never twice: \(saved)")
    }

    func testWidgetTimelineCommitBlocksStaleDownloadAfterAccountSwitchAndMissingMarkerFile() async throws {
        let suite = "com.duke486.pixap.widgetcommit.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        actor AsyncDownloadGate {
            private var paused = false
            private var pausedCont: CheckedContinuation<Void, Never>?
            private var resumeCont: CheckedContinuation<Void, Never>?
            private var resumed = false

            func pauseMidDownload() async {
                paused = true
                pausedCont?.resume()
                pausedCont = nil
                if resumed { return }
                await withCheckedContinuation { cont in
                    resumeCont = cont
                }
            }

            func waitUntilPaused() async {
                if paused { return }
                await withCheckedContinuation { cont in
                    pausedCont = cont
                }
            }

            func resumeDownload() {
                resumed = true
                resumeCont?.resume()
                resumeCont = nil
            }
        }

        let locations = StorageLocations(
            documentsDirectory: tempRoot.appendingPathComponent("wc_docs"),
            demoMode: false,
            appGroupDirectory: tempRoot.appendingPathComponent("wc_group"),
            cachesDirectory: tempRoot.appendingPathComponent("wc_caches")
        )
        try FileManager.default.createDirectory(at: locations.appGroupDirectory!.appendingPathComponent("DB"), withIntermediateDirectories: true)

        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let net = PixivNetworkEngine(settings: settings, hoster: HosterStore(settings: settings))
        let vault = InMemoryAccountCredentialVault()
        let accountStore = AccountStore(locations: locations, credentialVault: vault)
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tok_a", refreshToken: "ref_a", userId: "1001", userImage: "",
            name: "UserA", account: "ua", mailAddress: "", isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tok_b", refreshToken: "ref_b", userId: "2002", userImage: "",
            name: "UserB", account: "ub", mailAddress: "", isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: net)
        let glance = GlanceIllustStore(locations: locations, appGroupDefaults: defaults)
        let dbPath = glance.path
        defer {
            _ = chmod(dbPath, 0o644)
            accountStore.close()
            glance.close()
        }

        // Seed Account A's personalized `recom` (without thumbnail, forcing async download) and public `rank`
        try glance.replaceSource(type: "recom", entries: [
            GlanceIllustRecord(illustId: 101, userId: 10, pictureUrl: "https://i.pximg.net/101.jpg", type: "recom", title: "PrivateA", userName: "ArtistA", time: 1, thumbnail: nil)
        ], ownerScope: "u:1001")
        try glance.replaceSource(type: "rank", entries: [
            GlanceIllustRecord(illustId: 202, userId: 20, pictureUrl: "https://i.pximg.net/202.jpg", type: "rank", title: "PublicRank", userName: "ArtistR", time: 2, thumbnail: nil)
        ])

        // 1) Missing atomic marker file MUST reject personalized reads even if stale UserDefaults still holds `u:1001`!
        let markerURL = GlanceIllustStore.activeOwnerMarkerURL(forDatabasePath: dbPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerURL.path))
        XCTAssertEqual(defaults.string(forKey: GlanceIllustStore.activeOwnerDefaultsKey), "u:1001")
        try FileManager.default.removeItem(at: markerURL)
        XCTAssertNil(
            GlanceIllustStore.readAuthorizedActiveOwner(forDatabasePath: dbPath, appGroupDefaults: defaults),
            "Missing atomic marker file must fail closed and never fall back to UserDefaults alone"
        )
        let deniedWithoutMarker = glance.withWidgetReadSession(type: "recom") { candidates, _ in candidates.count }
        XCTAssertEqual(deniedWithoutMarker, 0, "Personalized widget read must return empty when atomic marker file is missing")
        let rankWithoutMarker = glance.withWidgetReadSession(type: "rank") { candidates, _ in candidates.first?.illustId }
        XCTAssertEqual(rankWithoutMarker, 202, "Public rank must remain unaffected when atomic marker file is missing")

        // Restore Account A's marker for the paused-download race test
        GlanceIllustStore.syncSharedActiveOwner(userId: "1001", glanceDatabasePath: dbPath, appGroupDefaults: defaults)

        // 2) Pause download -> switch to Account B (even while DB is read-only & unpurged) -> resume old task:
        //    Pre-commit verification MUST reject Account A's personalized candidate (emitting placeholder),
        //    while public `rank` remains committable!
        let recomGate = AsyncDownloadGate()
        let rankGate = AsyncDownloadGate()

        let recomTimelineTask = Task<Int?, Never> {
            let (candidates, commitToken): ([GlanceIllustRecord], GlanceIllustStore.WidgetReadCommitToken) =
                glance.withWidgetReadSessionValidatingCommit(type: "recom") { recs, _, token in
                    (recs, token)
                }
            guard let picked = candidates.first else { return nil }
            await recomGate.pauseMidDownload()
            // Simulated async download succeeded for `picked`; re-verify ownership right before WidgetKit commit:
            guard glance.isTimelineCommitAuthorized(commitToken) else { return nil }
            return picked.illustId
        }

        let rankTimelineTask = Task<Int?, Never> {
            let (candidates, commitToken): ([GlanceIllustRecord], GlanceIllustStore.WidgetReadCommitToken) =
                glance.withWidgetReadSessionValidatingCommit(type: "rank") { recs, _, token in
                    (recs, token)
                }
            guard let picked = candidates.first else { return nil }
            await rankGate.pauseMidDownload()
            guard glance.isTimelineCommitAuthorized(commitToken) else { return nil }
            return picked.illustId
        }

        await recomGate.waitUntilPaused()
        await rankGate.waitUntilPaused()

        // Lock SQLite read-only and switch from Account A to Account B while both downloads are paused
        glance.close()
        XCTAssertEqual(chmod(dbPath, 0o444), 0)
        await auth.selectAccount(at: 1)
        XCTAssertEqual(auth.activeScopeSnapshot.userId, "2002")

        // Resume both old tasks
        await recomGate.resumeDownload()
        await rankGate.resumeDownload()

        let committedRecomId = await recomTimelineTask.value
        let committedRankId = await rankTimelineTask.value
        XCTAssertNil(committedRecomId, "Stale Account A candidate fetched before account switch must be dropped before WidgetKit commit")
        XCTAssertEqual(committedRankId, 202, "Public rank candidate must remain committable across account switches")
    }

    func testImageMetadataEmbedderLosslessJPEGAndPNGAndFallback() throws {
        #if canImport(ImageIO) && canImport(CoreGraphics) && canImport(UniformTypeIdentifiers)
        func makeSolidImageData(uti: CFString) throws -> Data {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let ctx = try XCTUnwrap(CGContext(
                data: nil,
                width: 8,
                height: 8,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1.0)
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            let cgImg = try XCTUnwrap(ctx.makeImage())
            let out = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, uti, 1, nil))
            CGImageDestinationAddImage(dest, cgImg, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            return out as Data
        }

        let context = ImageMetadataContext(
            title: "星降る夜の約束",
            translatedTitle: "星降之夜的约定",
            illustId: 123456789,
            userId: 987654,
            part: ImageMetadataEmbedder.extractPartIndex(
                fromURL: "https://i.pximg.net/img-original/img/2026/01/01/00/00/00/123456789_p2.png",
                fileName: "123456789_p2.png"
            )
        )
        XCTAssertEqual(context.part, 2)

        let rendered = try XCTUnwrap(ImageMetadataEmbedder.renderDescription(
            orderedEnabledFields: [.title, .translatedTitle, .illustId, .part, .userId, .artworkUrl],
            context: context
        ))
        XCTAssertEqual(
            rendered,
            "星降る夜の約束\n星降之夜的约定\nPID: 123456789\nPart: 2\nUID: 987654\nhttps://www.pixiv.net/artworks/123456789"
        )

        // When translated title equals original title or is nil, it should be omitted cleanly.
        let sameTranslated = try XCTUnwrap(ImageMetadataEmbedder.renderDescription(
            orderedEnabledFields: ImageMetadataField.defaultEnabled,
            context: ImageMetadataContext(title: "SameTitle", translatedTitle: "sametitle", illustId: 42, userId: 7, part: 0)
        ))
        XCTAssertEqual(sameTranslated, "SameTitle\nPID: 42\nPart: 0")

        // JPEG lossless embed & read-back verification (IPTC Caption/Abstract + XMP dc:description)
        let rawJPEG = try makeSolidImageData(uti: UTType.jpeg.identifier as CFString)
        let embeddedJPEG = ImageMetadataEmbedder.embedDescription(rendered, into: rawJPEG)
        let jpegSource = try XCTUnwrap(CGImageSourceCreateWithData(embeddedJPEG as CFData, nil))
        let jpegProps = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(jpegSource, 0, nil) as NSDictionary?)
        let jpegIPTC = jpegProps[kCGImagePropertyIPTCDictionary] as? NSDictionary
        XCTAssertEqual(jpegIPTC?[kCGImagePropertyIPTCCaptionAbstract] as? String, rendered)
        let jpegXMP = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(jpegSource, 0, nil))
        XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(jpegXMP, nil, "dc:description" as CFString) as String?, rendered)

        // PNG lossless embed & read-back verification (IPTC Caption/Abstract + PNG Description + XMP dc:description)
        let rawPNG = try makeSolidImageData(uti: UTType.png.identifier as CFString)
        let embeddedPNG = ImageMetadataEmbedder.embedDescription(rendered, into: rawPNG)
        let pngSource = try XCTUnwrap(CGImageSourceCreateWithData(embeddedPNG as CFData, nil))
        let pngProps = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(pngSource, 0, nil) as NSDictionary?)
        let pngIPTC = pngProps[kCGImagePropertyIPTCDictionary] as? NSDictionary
        let pngDict = pngProps[kCGImagePropertyPNGDictionary] as? NSDictionary
        XCTAssertEqual(pngIPTC?[kCGImagePropertyIPTCCaptionAbstract] as? String, rendered)
        XCTAssertEqual(pngDict?[kCGImagePropertyPNGDescription] as? String, rendered)
        let pngXMP = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(pngSource, 0, nil))
        XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(pngXMP, nil, "dc:description" as CFString) as String?, rendered)

        // Corrupt bytes must safely fall back without crashing or losing bytes
        let corrupt = Data([0x01, 0x02, 0x03, 0x04])
        XCTAssertEqual(ImageMetadataEmbedder.embedDescription(rendered, into: corrupt), corrupt)

        // Animated GIF metadata via native CGImageDestinationAddImageAndMetadata preserving frames, delays, and loop count
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pixap-gif-meta-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let frame1URL = tmpDir.appendingPathComponent("f1.png")
        let frame2URL = tmpDir.appendingPathComponent("f2.png")
        try rawPNG.write(to: frame1URL)
        try rawPNG.write(to: frame2URL)
        let gifDesc = "星降る夜の約束 / 별밤 ✨ & <tag>\nPID: 123456789\nPart: 0"
        let gifOutURL = tmpDir.appendingPathComponent("out.gif")
        _ = try UgoiraEngine.encodeGIF(
            frames: [
                UgoiraFrameAsset(path: frame1URL.path, delayMs: 120),
                UgoiraFrameAsset(path: frame2URL.path, delayMs: 240),
            ],
            outputURL: gifOutURL,
            description: gifDesc
        )
        let gifData = try Data(contentsOf: gifOutURL)
        let gifSource = try XCTUnwrap(CGImageSourceCreateWithData(gifData as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(gifSource), 2, "GIF frame count must remain intact")
        let gifTopProps = try XCTUnwrap(CGImageSourceCopyProperties(gifSource, nil) as NSDictionary?)
        let gifLoopDict = gifTopProps[kCGImagePropertyGIFDictionary] as? NSDictionary
        XCTAssertEqual(gifLoopDict?[kCGImagePropertyGIFLoopCount] as? Int, 0, "GIF loop count must remain intact")
        let frame0Props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(gifSource, 0, nil) as NSDictionary?)
        let frame0Gif = frame0Props[kCGImagePropertyGIFDictionary] as? NSDictionary
        XCTAssertEqual((frame0Gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? 0, 0.12, accuracy: 0.01)
        let frame0IPTC = frame0Props[kCGImagePropertyIPTCDictionary] as? NSDictionary
        XCTAssertEqual(frame0IPTC?[kCGImagePropertyIPTCCaptionAbstract] as? String, gifDesc)
        let gifXMP = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(gifSource, 0, nil))
        let readGIFDesc = CGImageMetadataCopyStringValueWithPath(gifXMP, nil, "dc:description" as CFString) as String?
        XCTAssertEqual(readGIFDesc, gifDesc, "ImageIO must read back UTF-8 CJK/Emoji/XML-escaped description from GIF XMP extension")
        #endif
    }

    func testWidgetSeedingConcurrencyAccountSwitchPurgeFilterAndRetirement() async throws {
        let suite = "com.duke486.pixap.widgetseed.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        actor SeedFetchController {
            struct SuspendedCall {
                let id: Int
                let source: String
                let nextURL: String?
                let continuation: CheckedContinuation<PixivIllustsResponse, Error>
            }

            private var nextCallId = 1
            private var holdSource: String?
            private var suspended: [SuspendedCall] = []
            private var waitEnteredCont: CheckedContinuation<Void, Never>?
            private var cannedResponses: [String: [PixivIllustsResponse]] = [:]
            private(set) var callLog: [String] = []

            func setHold(source: String?) {
                holdSource = source
            }

            func setPages(for source: String, pages: [PixivIllustsResponse]) {
                cannedResponses[source] = pages
            }

            func waitUntilSuspended(timeoutSeconds: Double = 5.0) async throws {
                let deadline = Date().addingTimeInterval(timeoutSeconds)
                while suspended.isEmpty {
                    if Date() >= deadline {
                        throw NSError(domain: "SeedFetchController", code: 1, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for suspended seed call"])
                    }
                    try await Task.sleep(nanoseconds: 10_000_000)
                }
            }

            func releaseAllSuspended(returning responseForSource: (String) -> PixivIllustsResponse) {
                let pending = suspended
                suspended.removeAll()
                for item in pending {
                    item.continuation.resume(returning: responseForSource(item.source))
                }
            }

            func fetch(source: String, nextURL: String?) async throws -> PixivIllustsResponse {
                callLog.append("\(source):\(nextURL ?? "p1")")
                if holdSource == source || holdSource == "*" {
                    let id = nextCallId
                    nextCallId += 1
                    return try await withCheckedThrowingContinuation { cont in
                        suspended.append(SuspendedCall(id: id, source: source, nextURL: nextURL, continuation: cont))
                        waitEnteredCont?.resume()
                        waitEnteredCont = nil
                    }
                }
                let pages = cannedResponses[source] ?? []
                if nextURL == nil {
                    return pages.first ?? PixivIllustsResponse(illusts: [], nextUrl: nil)
                }
                return pages.count > 1 ? pages[1] : PixivIllustsResponse(illusts: [], nextUrl: nil)
            }
        }

        let locations = StorageLocations(
            documentsDirectory: tempRoot.appendingPathComponent("ws_docs"),
            demoMode: false,
            appGroupDirectory: tempRoot.appendingPathComponent("ws_group"),
            cachesDirectory: tempRoot.appendingPathComponent("ws_caches")
        )
        try FileManager.default.createDirectory(
            at: locations.appGroupDirectory!.appendingPathComponent("DB"),
            withIntermediateDirectories: true
        )

        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let net = PixivNetworkEngine(settings: settings, hoster: HosterStore(settings: settings))
        let pipeline = PixAPImagePipeline(locations: locations, settings: settings, network: net)
        let vault = InMemoryAccountCredentialVault()
        let accountStore = AccountStore(locations: locations, credentialVault: vault)
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tok_a", refreshToken: "ref_a", userId: "1001", userImage: "",
            name: "UserA", account: "ua", mailAddress: "", isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tok_b", refreshToken: "ref_b", userId: "2002", userImage: "",
            name: "UserB", account: "ub", mailAddress: "", isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: net)
        let glance = GlanceIllustStore(locations: locations, appGroupDefaults: defaults)
        let mute = MuteStore(locations: locations)
        defer {
            accountStore.close()
            glance.close()
            mute.close()
        }

        actor ImageFetchGate {
            private var heldURL: String?
            private var suspended: [CheckedContinuation<URL, Error>] = []

            func setHold(url: String?) {
                heldURL = url
            }

            func waitUntilSuspended(timeoutSeconds: Double = 5.0) async throws {
                let deadline = Date().addingTimeInterval(timeoutSeconds)
                while suspended.isEmpty {
                    if Date() >= deadline {
                        throw NSError(domain: "ImageFetchGate", code: 1, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for foreground thumbnail fetch"])
                    }
                    try await Task.sleep(nanoseconds: 10_000_000)
                }
            }

            func releaseAll(url: URL) {
                let pending = suspended
                suspended.removeAll()
                for cont in pending {
                    cont.resume(returning: url)
                }
            }

            func fetch(_ reference: String, defaultURL: URL) async throws -> URL {
                if heldURL == reference {
                    return try await withCheckedThrowingContinuation { cont in
                        suspended.append(cont)
                    }
                }
                return defaultURL
            }
        }

        let bundledAssetURL = try XCTUnwrap(DemoAssetBundle.urlForIndex(0))
        let bundledAsset = bundledAssetURL.path
        func makeIllust(id: Int, title: String, xRestrict: Int = 0, imageRef: String? = nil) -> PixivIllust {
            let ref = imageRef ?? bundledAsset
            return PixivIllust(
                id: id,
                title: title,
                imageUrls: PixivImageUrls(squareMedium: ref, medium: ref, large: ref),
                user: PixivUser(id: 99, name: "Artist"),
                xRestrict: xRestrict,
                metaSinglePage: PixivMetaSinglePage(originalImageUrl: ref)
            )
        }

        let controller = SeedFetchController()
        let imageGate = ImageFetchGate()
        let publisher = WidgetTimelinePublisher(
            glanceStore: glance,
            settings: settings,
            muteStore: mute,
            imagePipeline: pipeline,
            auth: auth,
            seedPageFetcher: { source, nextURL in
                try await controller.fetch(source: source, nextURL: nextURL)
            },
            imageFileFetcher: { ref in
                try await imageGate.fetch(ref, defaultURL: bundledAssetURL)
            },
            isSharedAppGroupAvailable: { true }
        )

        // 0) Reverse race: Foreground `publish("rank")` starts first & suspends during thumbnail download while DB is empty;
        //    background seed runs & finishes first -> background seed MUST yield and NEVER preempt the in-flight foreground publish!
        await controller.setPages(for: "rank", pages: [PixivIllustsResponse(illusts: [makeIllust(id: 88, title: "BackgroundSeedRank")], nextUrl: nil)])
        await controller.setPages(for: "recom", pages: [PixivIllustsResponse(illusts: [makeIllust(id: 11, title: "SeedRecom")], nextUrl: nil)])
        await controller.setPages(for: "follow_illust", pages: [PixivIllustsResponse(illusts: [makeIllust(id: 12, title: "SeedFollow")], nextUrl: nil)])
        await imageGate.setHold(url: "https://held.foreground.rank/img.jpg")
        let fgTask = Task {
            await publisher.publish(
                sourceType: "rank",
                illusts: [makeIllust(id: 900, title: "InFlightForegroundRank", imageRef: "https://held.foreground.rank/img.jpg")]
            )
        }
        try await imageGate.waitUntilSuspended()

        // Background seed runs to completion while foreground is downloading its thumbnail
        await publisher.seedMissingSourcesIfNeeded(prioritizing: "rank")
        XCTAssertEqual(glance.bucketThumbnailState(type: "rank"), .empty, "Background seed must yield while foreground publish is in flight")

        await imageGate.setHold(url: nil)
        await imageGate.releaseAll(url: bundledAssetURL)
        await fgTask.value
        let rankAfterReverseRace = glance.withWidgetReadSession(type: "rank") { recs, _ in recs.map(\.illustId) }
        XCTAssertEqual(rankAfterReverseRace, [900], "In-flight foreground publish must complete and never be preempted by background seed")
        _ = await publisher.purgeAll()

        // 1) Seeding suspended while foreground `publish()` writes fresh `rank` -> stale seed MUST NOT overwrite foreground data!
        await controller.setHold(source: "rank")

        let seedTask1 = Task {
            await publisher.seedMissingSourcesIfNeeded(prioritizing: "rank")
        }
        try await controller.waitUntilSuspended()

        // Foreground publishes fresh `rank` (id 999) while background seed is still waiting on network
        await publisher.publish(sourceType: "rank", illusts: [makeIllust(id: 999, title: "LiveForegroundRank")])
        await controller.setHold(source: nil)
        await controller.releaseAllSuspended { _ in
            PixivIllustsResponse(illusts: [makeIllust(id: 111, title: "StaleSeedRank")], nextUrl: nil)
        }
        await seedTask1.value

        let rankIdsAfterLiveWin = glance.withWidgetReadSession(type: "rank") { recs, _ in recs.map(\.illustId) }
        XCTAssertEqual(rankIdsAfterLiveWin, [999], "Background seeding must never overwrite a newer foreground publish")

        // 2) Seeding suspended while `purgeAll()` clears everything -> stale seed MUST NOT repopulate purged DB!
        _ = await publisher.purgeAll()
        XCTAssertEqual(glance.bucketThumbnailState(type: "rank"), .empty)
        await controller.setHold(source: "rank")
        let seedTask2 = Task {
            await publisher.seedMissingSourcesIfNeeded(prioritizing: "rank")
        }
        try await controller.waitUntilSuspended()
        _ = await publisher.purgeAll()
        await controller.setHold(source: nil)
        await controller.releaseAllSuspended { _ in
            PixivIllustsResponse(illusts: [makeIllust(id: 222, title: "PostPurgeStale")], nextUrl: nil)
        }
        await seedTask2.value
        XCTAssertEqual(glance.bucketThumbnailState(type: "rank"), .empty, "In-flight seed started before purgeAll() must abort")
        XCTAssertEqual(glance.bucketThumbnailState(type: "recom"), .empty, "purgeAll() must also stop the in-flight seed loop from populating subsequent buckets")

        // 3) Account A seed suspended -> switch to Account B & request Account B seed -> Account A dropped, Account B automatically seeded!
        await controller.setHold(source: "recom")
        let seedTaskAccountSwitch = Task {
            await publisher.seedMissingSourcesIfNeeded(prioritizing: "recom")
        }
        try await controller.waitUntilSuspended()

        await auth.selectAccount(at: 1)
        XCTAssertEqual(auth.activeScopeSnapshot.userId, "2002")
        let bScope = auth.activeScopeSnapshot
        _ = await publisher.handleAccountDidChange(newScope: bScope)
        await controller.setPages(for: "recom", pages: [PixivIllustsResponse(illusts: [makeIllust(id: 301, title: "AccountBRecom")], nextUrl: nil)])
        await controller.setPages(for: "rank", pages: [PixivIllustsResponse(illusts: [makeIllust(id: 302, title: "AccountBRank")], nextUrl: nil)])
        await controller.setPages(for: "follow_illust", pages: [PixivIllustsResponse(illusts: [makeIllust(id: 303, title: "AccountBFollow")], nextUrl: nil)])

        // Request seeding for Account B while Account A's task is still winding down (coalesced pass!)
        await publisher.seedMissingSourcesIfNeeded(prioritizing: "recom")
        await controller.setHold(source: nil)
        await controller.releaseAllSuspended { _ in
            PixivIllustsResponse(illusts: [makeIllust(id: 199, title: "StaleAccountARecom")], nextUrl: nil)
        }
        await seedTaskAccountSwitch.value

        let bRecomIds = glance.withWidgetReadSession(type: "recom") { recs, _ in recs.map(\.illustId) }
        let bFollowIds = glance.withWidgetReadSession(type: "follow_illust") { recs, _ in recs.map(\.illustId) }
        XCTAssertEqual(bRecomIds, [301], "Coalesced seed pass must populate Account B's recom without leaking Account A's response")
        XCTAssertEqual(bFollowIds, [303])

        // 4) Foreground `publish()` where page 1 is 100% filtered out (xRestrict=1 under .never) automatically probes page 2 via seeding!
        settings.widgetNsfwPolicy = .never
        await controller.setPages(
            for: "follow_illust",
            pages: [
                PixivIllustsResponse(illusts: [makeIllust(id: 401, title: "RestrictedP1", xRestrict: 1)], nextUrl: "https://app-api.pixiv.net/p2"),
                PixivIllustsResponse(illusts: [makeIllust(id: 402, title: "SafePage2", xRestrict: 0)], nextUrl: nil),
            ]
        )
        await publisher.publish(
            sourceType: "follow_illust",
            illusts: [makeIllust(id: 401, title: "RestrictedP1", xRestrict: 1)],
            expectedScope: bScope
        )
        var page2Healed = false
        for _ in 0..<60 {
            let ids = glance.withWidgetReadSession(type: "follow_illust") { recs, _ in recs.map(\.illustId) }
            if ids == [402] {
                page2Healed = true
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(page2Healed, "When page 1 is completely filtered out, automatic background seeding must probe page 2 and populate safe artworks")

        // 4.5) Exceeding the 4-pass coalescing cap during rapid successive account switches hands off the trailing request cleanly!
        for round in 0..<5 {
            let targetIdx = round % 2
            let expectedUid = targetIdx == 0 ? "1001" : "2002"
            let expectedId = 500 + round
            await controller.setPages(for: "recom", pages: [PixivIllustsResponse(illusts: [makeIllust(id: expectedId, title: "Round\(round)")], nextUrl: nil)])
            await controller.setPages(for: "rank", pages: [PixivIllustsResponse(illusts: [makeIllust(id: 600 + round, title: "Rank\(round)")], nextUrl: nil)])
            await controller.setPages(for: "follow_illust", pages: [PixivIllustsResponse(illusts: [makeIllust(id: 700 + round, title: "Follow\(round)")], nextUrl: nil)])
            await auth.selectAccount(at: targetIdx)
            XCTAssertEqual(auth.activeScopeSnapshot.userId, expectedUid)
            _ = await publisher.handleAccountDidChange(newScope: auth.activeScopeSnapshot)
            await publisher.seedMissingSourcesIfNeeded(prioritizing: "recom")
        }
        var finalHandoffApplied = false
        for _ in 0..<60 {
            let ids = glance.withWidgetReadSession(type: "recom") { recs, _ in recs.map(\.illustId) }
            if ids == [504] {
                finalHandoffApplied = true
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(finalHandoffApplied, "Trailing seed pass after rapid multi-account switches must not be dropped")

        // 5) Retiring publisher + GlanceIllustStore mid-seed permanently blocks writes from the old runtime!
        _ = await publisher.purgeAll()
        await controller.setHold(source: "rank")
        let retiredSeedTask = Task {
            await publisher.seedMissingSourcesIfNeeded(prioritizing: "rank")
        }
        try await controller.waitUntilSuspended()
        publisher.retire()
        glance.retire()
        await controller.setHold(source: nil)
        await controller.releaseAllSuspended { _ in
            PixivIllustsResponse(illusts: [makeIllust(id: 777, title: "PostRetireWrite")], nextUrl: nil)
        }
        await retiredSeedTask.value

        let freshInspectionGlance = GlanceIllustStore(databasePath: glance.path, appGroupDefaults: defaults)
        defer { freshInspectionGlance.close() }
        XCTAssertEqual(freshInspectionGlance.bucketThumbnailState(type: "rank"), .empty, "Retired publisher must never write to SQLite after runtime teardown")
    }

    func testWidgetBackgroundSeedEntersCooldownWhenAllThumbnailDownloadsFail() async throws {
        let suite = "com.duke486.pixap.widgetseedcooldown.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let locations = StorageLocations(
            documentsDirectory: tempRoot.appendingPathComponent("ws_cool_docs"),
            demoMode: false,
            appGroupDirectory: tempRoot.appendingPathComponent("ws_cool_group"),
            cachesDirectory: tempRoot.appendingPathComponent("ws_cool_caches")
        )
        try FileManager.default.createDirectory(
            at: locations.appGroupDirectory!.appendingPathComponent("DB"),
            withIntermediateDirectories: true
        )
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        settings.widgetNsfwPolicy = .never
        let mute = MuteStore(locations: locations)
        let net = PixivNetworkEngine(settings: settings, hoster: HosterStore(settings: settings))
        let pipeline = PixAPImagePipeline(locations: locations, settings: settings, network: net)
        let vault = InMemoryAccountCredentialVault()
        let accountStore = AccountStore(locations: locations, credentialVault: vault)
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tok_cool", refreshToken: "ref_cool", userId: "3003", userImage: "",
            name: "UserCool", account: "uc", mailAddress: "", isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: net)
        let glance = GlanceIllustStore(locations: locations, appGroupDefaults: defaults)
        defer {
            accountStore.close()
            mute.close()
            glance.close()
        }

        actor FetchCounter {
            var countBySource: [String: Int] = [:]
            func record(_ source: String) { countBySource[source, default: 0] += 1 }
            func count(for source: String) -> Int { countBySource[source, default: 0] }
        }
        let counter = FetchCounter()

        let sampleIllust = PixivIllust(
            id: 888,
            title: "UnreachableThumb",
            imageUrls: PixivImageUrls(
                squareMedium: "https://i.pximg.net/888_sq.jpg",
                medium: "https://i.pximg.net/888_m.jpg",
                large: "https://i.pximg.net/888_l.jpg"
            ),
            user: PixivUser(id: 88, name: "Author88"),
            xRestrict: 0,
            metaSinglePage: PixivMetaSinglePage(originalImageUrl: "https://i.pximg.net/888_o.jpg")
        )

        let publisher = WidgetTimelinePublisher(
            glanceStore: glance,
            settings: settings,
            muteStore: mute,
            imagePipeline: pipeline,
            auth: auth,
            seedPageFetcher: { source, _ in
                await counter.record(source)
                return PixivIllustsResponse(illusts: [sampleIllust], nextUrl: nil)
            },
            imageFileFetcher: { _ in
                throw URLError(.cannotConnectToHost)
            },
            isSharedAppGroupAvailable: { true }
        )

        await publisher.seedMissingSourcesIfNeeded(prioritizing: "rank")
        let firstCount = await counter.count(for: "rank")
        XCTAssertEqual(firstCount, 1)
        XCTAssertEqual(glance.bucketThumbnailState(type: "rank"), .empty, "Failed thumbnail downloads must not leave thumbnail-less rows marked populated")
        XCTAssertTrue(try glance.fetch(type: "rank").isEmpty, "Background seed must skip writing empty-thumbnail rows when all downloads fail")

        // Immediate second seed must respect the 180s failure cooldown instead of hammering the image host.
        await publisher.seedMissingSourcesIfNeeded(prioritizing: "rank")
        let secondCount = await counter.count(for: "rank")
        XCTAssertEqual(secondCount, 1, "Source must stay in cooldown after all thumbnail downloads fail")
    }
}

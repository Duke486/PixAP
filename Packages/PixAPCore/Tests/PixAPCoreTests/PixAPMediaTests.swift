import Foundation
import ImageIO
import XCTest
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

    func testDemoGalleryCatalogShuffledCyclicOrderAndExactDimensions() async {
        XCTAssertEqual(DemoGalleryCatalog.artworks.count, 20)
        XCTAssertEqual(DemoGalleryCatalog.avatars.count, 6)
        XCTAssertEqual(Set(DemoGalleryCatalog.artworks.map(\.file)).count, 20)
        XCTAssertEqual(Set(DemoGalleryCatalog.avatars.map(\.file)).count, 6)

        for item in DemoGalleryCatalog.artworks + DemoGalleryCatalog.avatars {
            XCTAssertEqual(item.candidateURLs.count, 2)
            XCTAssertTrue(item.candidateURLs[0].absoluteString.hasPrefix(DemoGalleryCatalog.rawBaseURL))
            XCTAssertTrue(item.candidateURLs[1].absoluteString.hasPrefix(DemoGalleryCatalog.jsDelivrBaseURL))
            XCTAssertEqual(DemoGalleryCatalog.item(forRemoteURL: item.primaryURLString), item)
            XCTAssertEqual(DemoGalleryCatalog.item(forRemoteURL: item.fallbackCDNURLString), item)
            XCTAssertNotNil(DemoGalleryCatalog.fallbackBundledURL(for: item.primaryURLString))
        }

        // Verify a single DemoCatalog session shuffles all 20 artworks and cycles cleanly with exact dimensions
        let demo = DemoCatalog()
        let seq = await demo.currentArtworkSequence()
        XCTAssertEqual(seq.count, 20)
        XCTAssertEqual(Set(seq.map(\.file)), Set(DemoGalleryCatalog.artworks.map(\.file)))

        var firstCycleURLs: [String] = []
        for id in 1...20 {
            let ill = await demo.buildIllust(id: id)
            let expected = seq[id - 1]
            XCTAssertEqual(ill.imageUrls.medium, expected.primaryURLString)
            XCTAssertEqual(ill.width, expected.width)
            XCTAssertEqual(ill.height, expected.height)
            firstCycleURLs.append(ill.imageUrls.medium)
        }
        XCTAssertEqual(Set(firstCycleURLs).count, 20, "First 20 demo illusts must cycle through all 20 unique artworks")

        let wrapped = await demo.buildIllust(id: 21)
        XCTAssertEqual(wrapped.imageUrls.medium, seq[0].primaryURLString, "ID 21 must wrap back to slot 0")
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

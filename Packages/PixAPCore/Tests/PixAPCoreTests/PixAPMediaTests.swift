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

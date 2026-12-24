import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import PixAPCore

final class HolidayAndComicDetectorTests: XCTestCase {
    func testHolidayCalendarDetectsChristmasAndNewYear() {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = tz
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
            greg.date(from: DateComponents(timeZone: tz, year: y, month: m, day: d, hour: 12))!
        }

        // Strict 3-day window (±1 day) for Christmas (Dec 24/25/26 only)
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2026, 12, 23), timeZone: tz))
        for d in [24, 25, 26] {
            let w = HolidayCalendar.activeWindow(on: day(2026, 12, d), timeZone: tz)
            XCTAssertEqual(w?.festival, .christmas)
            XCTAssertEqual(w?.cycleKey, "2026-christmas")
        }
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2026, 12, 27), timeZone: tz))

        // Strict 3-day window across year boundary for New Year (Dec 31 / Jan 1 / Jan 2 share next year's cycleKey)
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2026, 12, 30), timeZone: tz))
        for (y, m, d) in [(2026, 12, 31), (2027, 1, 1), (2027, 1, 2)] {
            let w = HolidayCalendar.activeWindow(on: day(y, m, d), timeZone: tz)
            XCTAssertEqual(w?.festival, .newYear)
            XCTAssertEqual(w?.cycleKey, "2027-new_year")
        }
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2027, 1, 3), timeZone: tz))

        // Perpetual Chinese Lunar: 2025 had a 29-day 腊月小月 (除夕=Jan 28, 初一=Jan 29, 初二=Jan 30)
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2025, 1, 27), timeZone: tz))
        for d in [28, 29, 30] {
            let w = HolidayCalendar.activeWindow(on: day(2025, 1, d), timeZone: tz)
            XCTAssertEqual(w?.festival, .springFestival)
            XCTAssertEqual(w?.cycleKey, "2025-spring_festival")
        }
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2025, 1, 31), timeZone: tz))

        // 2026 Valentine's (Feb 13/14/15) directly adjacent to Spring Festival (Feb 16/17/18)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 2, 13), timeZone: tz)?.festival, .valentines)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 2, 14), timeZone: tz)?.festival, .valentines)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 2, 15), timeZone: tz)?.festival, .valentines)
        for d in [16, 17, 18] {
            let w = HolidayCalendar.activeWindow(on: day(2026, 2, d), timeZone: tz)
            XCTAssertEqual(w?.festival, .springFestival)
            XCTAssertEqual(w?.cycleKey, "2026-spring_festival")
        }
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2026, 2, 19), timeZone: tz))

        // Strict 3-day windows for April Fools, Children's Day, Halloween, Qixi, Mid-Autumn
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 3, 31), timeZone: tz)?.festival, .aprilFools)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 4, 2), timeZone: tz)?.festival, .aprilFools)
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2026, 4, 3), timeZone: tz))
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 5, 31), timeZone: tz)?.festival, .childrensDay)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 6, 2), timeZone: tz)?.festival, .childrensDay)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 10, 30), timeZone: tz)?.festival, .halloween)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 11, 1), timeZone: tz)?.festival, .halloween)
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2026, 11, 2), timeZone: tz))
        // 2026 Qixi = Aug 19 (Aug 18/19/20); 2026 Mid-Autumn = Sep 25 (Sep 24/25/26)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 8, 18), timeZone: tz)?.festival, .qixi)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 8, 20), timeZone: tz)?.festival, .qixi)
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2026, 8, 21), timeZone: tz))
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 9, 24), timeZone: tz)?.festival, .midAutumn)
        XCTAssertEqual(HolidayCalendar.activeWindow(on: day(2026, 9, 26), timeZone: tz)?.festival, .midAutumn)
        XCTAssertNil(HolidayCalendar.activeWindow(on: day(2026, 9, 27), timeZone: tz))
    }

    func testShortPromptTitlesAlwaysContainQuestionMark() {
        for festival in HolidayFestival.allCases {
            for lang in AppLanguage.allCases {
                let prompt = festival.shortPromptTitle(language: lang)
                XCTAssertTrue(
                    prompt.contains("?") || prompt.contains("？"),
                    "Missing question mark for \(festival) in \(lang): \(prompt)"
                )
            }
        }
    }

    func testSanitizedSevenClassNamesAndCompactCacheRoundTrip() {
        XCTAssertEqual(HolidayPartKind.allCases.map(\.wireName), [
            "head", "face", "eye", "hand", "upper_part", "fat_part", "cute_part"
        ])

        let original = HolidayCardAnchors(
            detections: [
                HolidayAnchorBox(kind: .head, confidence: 0.91, rect: CGRect(x: 0.25, y: 0.08, width: 0.40, height: 0.32)),
                HolidayAnchorBox(kind: .face, confidence: 0.88, rect: CGRect(x: 0.32, y: 0.16, width: 0.24, height: 0.20)),
                HolidayAnchorBox(kind: .eye, confidence: 0.82, rect: CGRect(x: 0.36, y: 0.21, width: 0.05, height: 0.04)),
                HolidayAnchorBox(kind: .eye, confidence: 0.84, rect: CGRect(x: 0.48, y: 0.23, width: 0.05, height: 0.04)),
                HolidayAnchorBox(kind: .cutePart, confidence: 0.77, rect: CGRect(x: 0.40, y: 0.70, width: 0.14, height: 0.12)),
            ]
        )
        let data = original.encodeCompactJSON()
        XCTAssertNotNil(data)
        let decoded = data.flatMap(HolidayCardAnchors.decodeCompactJSON)
        XCTAssertEqual(decoded?.detections.count, 5)

        // Head roll derivation from tilted eyes
        let clusters = HolidayDetectorPostProcessor.buildHeadClusters(from: original.detections)
        XCTAssertEqual(clusters.count, 1)
        XCTAssertGreaterThan(clusters[0].rollRadians, 0.05)
        XCTAssertNotNil(clusters[0].derivedMouthPoint)

        // DemoMode strictly suppresses fat_part / cute_part stickers
        let demoPlan = HolidayStickerPlanner.plan(
            festival: .springFestival,
            anchors: original,
            illustId: 42,
            isR18Artwork: true,
            isDemoMode: true
        )
        XCTAssertFalse(demoPlan.contains { $0.style == .asset(.fuDiamond) })

        let livePlan = HolidayStickerPlanner.plan(
            festival: .springFestival,
            anchors: original,
            illustId: 42,
            isR18Artwork: true,
            isDemoMode: false
        )
        XCTAssertTrue(livePlan.contains { $0.style == .asset(.fuDiamond) })

        // Verify all 23 bundled transparent PNG stickers load cleanly
        for asset in HolidayStickerAsset.allCases {
            XCTAssertNotNil(asset.loadCGImage(), "Missing bundled sticker PNG: \(asset.rawValue)")
        }

        // Verify all 9 festivals render crisp outlined monochrome & vivid colored bookmark icons
        for festival in HolidayFestival.allCases {
            for bookmarked in [false, true] {
                for dark in [false, true] {
                    let cg = HolidayBookmarkIconFactory.makeCGImage(
                        festival: festival,
                        bookmarked: bookmarked,
                        darkMode: dark,
                        scale: 2.0
                    )
                    XCTAssertNotNil(cg, "Failed bookmark icon for \(festival)")
                }
            }
        }
    }

    func testHolidayDecodeUnletterboxAndNMS() {
        let lb = HolidayDetectorPostProcessor.LetterboxTransform(sourceWidth: 800, sourceHeight: 400, inputSide: 416)
        XCTAssertEqual(lb.padX, 0, accuracy: 0.01)
        XCTAssertEqual(lb.padY, 104, accuracy: 0.01)

        var boxes = [Float](repeating: 0, count: 2 * 4)
        var scores = [Float](repeating: 0, count: 2 * 7)
        // Anchor 0: head at center (x: 104..312, y: 104..312 -> norm x: 0.25..0.75, y: 0..1)
        boxes[0] = 104; boxes[1] = 104; boxes[2] = 312; boxes[3] = 312
        scores[0] = 0.90
        // Anchor 1: overlapping duplicate head with lower score
        boxes[4] = 108; boxes[5] = 106; boxes[6] = 310; boxes[7] = 310
        scores[7] = 0.75

        let dets = HolidayDetectorPostProcessor.decode(boxesXYXY: boxes, scores: scores, anchorCount: 2, letterbox: lb)
        XCTAssertEqual(dets.count, 1)
        XCTAssertEqual(dets[0].kind, .head)
        XCTAssertEqual(dets[0].rect.minX, 0.25, accuracy: 0.01)
        XCTAssertEqual(dets[0].rect.maxX, 0.75, accuracy: 0.01)
    }

    func testAntiFPGuardrailsAndBundledCoreMLDetector() async throws {
        // Guardrail 1: standalone head without overlapping face & conf < 0.60 is rejected; >= 0.60 is kept
        let lowConfHeadOnly = [
            HolidayAnchorBox(kind: .head, confidence: 0.55, rect: CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.3)),
        ]
        XCTAssertTrue(HolidayDetectorPostProcessor.buildHeadClusters(from: lowConfHeadOnly).isEmpty)

        let highConfHeadOnly = [
            HolidayAnchorBox(kind: .head, confidence: 0.68, rect: CGRect(x: 0.2, y: 0.1, width: 0.3, height: 0.3)),
        ]
        XCTAssertEqual(HolidayDetectorPostProcessor.buildHeadClusters(from: highConfHeadOnly).count, 1)

        // Guardrail 2: roll clamp ±35° (±0.61 rad) & eyes outside +12% face box ignored
        let extremeTilt = [
            HolidayAnchorBox(kind: .head, confidence: 0.90, rect: CGRect(x: 0.20, y: 0.10, width: 0.40, height: 0.40)),
            HolidayAnchorBox(kind: .face, confidence: 0.88, rect: CGRect(x: 0.28, y: 0.18, width: 0.24, height: 0.24)),
            HolidayAnchorBox(kind: .eye, confidence: 0.90, rect: CGRect(x: 0.32, y: 0.20, width: 0.04, height: 0.04)),
            HolidayAnchorBox(kind: .eye, confidence: 0.90, rect: CGRect(x: 0.44, y: 0.36, width: 0.04, height: 0.04)),
        ]
        let tiltClusters = HolidayDetectorPostProcessor.buildHeadClusters(from: extremeTilt)
        XCTAssertEqual(tiltClusters.count, 1)
        XCTAssertLessThanOrEqual(abs(tiltClusters[0].rollRadians), 0.6101)

        // Guardrail 3: overlapping cute_part & fat_part keep strictly cute_part
        let overlappingSpecials = HolidayCardAnchors(detections: [
            HolidayAnchorBox(kind: .fatPart, confidence: 0.95, rect: CGRect(x: 0.35, y: 0.55, width: 0.24, height: 0.22)),
            HolidayAnchorBox(kind: .cutePart, confidence: 0.72, rect: CGRect(x: 0.36, y: 0.56, width: 0.22, height: 0.20)),
        ])
        let specialPlan = HolidayStickerPlanner.plan(
            festival: .springFestival,
            anchors: overlappingSpecials,
            illustId: 7,
            isR18Artwork: true,
            isDemoMode: false
        )
        XCTAssertEqual(specialPlan.filter { $0.style == .asset(.fuDiamond) }.count, 1)

        // Bundled CoreML YOLOX-Tiny end-to-end verification
        let available = await HolidayCoreMLDetector.shared.isModelAvailable
        XCTAssertTrue(available, "Bundled PixAPFestiveDetector.mlpackage / .mlmodelc must load cleanly")

        // Verify optional Golden Test folder if present locally on dev machine
        let goldenDir = ProcessInfo.processInfo.environment["PIXAP_FESTIVE_GOLDEN_DIR"]
        if let goldenDir, FileManager.default.fileExists(atPath: goldenDir) {
            struct GoldenDet: Decodable {
                let class_id: Int
                let score: Double
                let box_norm_xyxy: [Double]
            }
            struct GoldenCase: Decodable {
                let image: String
                let detections: [GoldenDet]
            }
            let jsonURL = URL(fileURLWithPath: goldenDir).appendingPathComponent("expected_outputs.json")
            let cases = try JSONDecoder().decode([GoldenCase].self, from: Data(contentsOf: jsonURL))
            for item in cases {
                let imgURL = URL(fileURLWithPath: goldenDir).appendingPathComponent(item.image)
                let src = try XCTUnwrap(CGImageSourceCreateWithURL(imgURL as CFURL, nil))
                let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
                let rawDets = await HolidayCoreMLDetector.shared.detect(in: cg)
                let dets = try XCTUnwrap(rawDets)
                if item.detections.isEmpty {
                    XCTAssertTrue(dets.isEmpty, "Expected 0 FP on negative image \(item.image), got \(dets.count)")
                } else {
                    let expectedHeads = item.detections.filter { $0.class_id == 0 }
                    let actualHeads = dets.filter { $0.kind == .head }
                    XCTAssertFalse(actualHeads.isEmpty, "Expected head detection on \(item.image)")
                    for eh in expectedHeads {
                        let eRect = CGRect(
                            x: eh.box_norm_xyxy[0],
                            y: eh.box_norm_xyxy[1],
                            width: eh.box_norm_xyxy[2] - eh.box_norm_xyxy[0],
                            height: eh.box_norm_xyxy[3] - eh.box_norm_xyxy[1]
                        )
                        let bestOverlap = actualHeads.map { HolidayDetectorPostProcessor.iou(eRect, $0.rect) }.max() ?? 0
                        XCTAssertGreaterThan(bestOverlap, 0.78, "Orientation/letterbox mismatch on \(item.image): bestIoU=\(bestOverlap), expected=\(eRect), actual=\(actualHeads.map(\.rect))")
                    }
                }
            }
        }
    }

    func testSettingsEffectiveSeedColorDoesNotMutatePersistedColor() {
        let suiteName = "pixap.test.holiday.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppSettingsStore(defaults: defaults, appGroupDefaults: nil)
        store.seedColorARGB = 0xFF123456
        XCTAssertEqual(store.effectiveSeedColorARGB, 0xFF123456)

        store.holidayAtmospherePreference = .forced(.christmas)
        XCTAssertEqual(store.activeHoliday(), .christmas)
        XCTAssertEqual(store.effectiveSeedColorARGB, HolidayFestival.christmas.themeSeedColorARGB)
        XCTAssertEqual(store.seedColorARGB, 0xFF123456)

        store.setHolidayAtmosphereChecked(false)
        XCTAssertNil(store.activeHoliday())
        XCTAssertEqual(store.effectiveSeedColorARGB, 0xFF123456)
    }
}

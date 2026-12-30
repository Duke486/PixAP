//
//  Tinker.swift
//  Tinker
//
//  Created by Perol Notsf on 2024/7/8.
//  Modified by Duke486 (PixAP), 2026. Licensed under GNU GPL v3.0.
//

import AppIntents
import ImageIO
import PixAPCore
import SwiftUI
import WidgetKit

enum TinkerSourceOption: String, AppEnum {
    case followApp = "follow_app"
    case recommend = "recom"
    case ranking = "rank"
    case following = "follow_illust"

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Content Source")
    }

    static var caseDisplayRepresentations: [TinkerSourceOption: DisplayRepresentation] {
        [
            .followApp: DisplayRepresentation(title: "Follow App Setting"),
            .recommend: DisplayRepresentation(title: "Recommended"),
            .ranking: DisplayRepresentation(title: "Rankings"),
            .following: DisplayRepresentation(title: "Following"),
        ]
    }

    var overrideSourceType: String? {
        switch self {
        case .followApp: return nil
        case .recommend, .ranking, .following: return rawValue
        }
    }
}

struct TinkerConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Content Source"
    static var description = IntentDescription("Choose which artwork feed to display.")

    @Parameter(title: "Content Source", default: .followApp)
    var source: TinkerSourceOption

    init() {
        self.source = .followApp
    }

    init(source: TinkerSourceOption) {
        self.source = source
    }
}

struct Provider: AppIntentTimelineProvider {
    var placeHolderEntry: SimpleEntry {
        SimpleEntry(
            date: .now,
            uiImage: nil,
            id: 1,
            illustId: 1,
            userId: 1,
            pictureUrl: "https://pixiv.net//",
            title: nil,
            userName: nil,
            time: 0,
            type: "empty",
            hideText: false
        )
    }

    func placeholder(in context: Context) -> SimpleEntry {
        placeHolderEntry
    }

    func snapshot(for configuration: TinkerConfigurationIntent, in context: Context) async -> SimpleEntry {
        let displaySize = context.displaySize
        let family = context.family
        let overrideType = configuration.source.overrideSourceType
        return await Task.detached(priority: .utility) {
            for _ in 0..<2 {
                let (commitToken, _, entries) = resolveCachedEntries(
                    overrideType: overrideType,
                    displaySize: displaySize,
                    family: family,
                    maxEntries: 1
                )
                if AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) {
                    return entries.first ?? placeHolderEntry
                }
                if !commitToken.isAuthorizedAtRead {
                    break
                }
            }
            return placeHolderEntry
        }.value
    }

    func timeline(for configuration: TinkerConfigurationIntent, in context: Context) async -> Timeline<SimpleEntry> {
        let displaySize = context.displaySize
        let family = context.family
        let overrideType = configuration.source.overrideSourceType
        return await Task.detached(priority: .utility) {
            for _ in 0..<2 {
                let baseDate = Date.now
                let (commitToken, illusts, cachedEntries) = resolveCachedEntries(
                    overrideType: overrideType,
                    displaySize: displaySize,
                    family: family,
                    baseDate: baseDate,
                    maxEntries: 8
                )
                if !cachedEntries.isEmpty {
                    if AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) {
                        // Align reload to the exact boundary after the last 30-minute slot completes.
                        let currentSlot = Int64(floor(baseDate.timeIntervalSince1970 / (30 * 60)))
                        let nextReload = Date(timeIntervalSince1970: Double(currentSlot + Int64(cachedEntries.count)) * 30 * 60)
                        return Timeline(entries: cachedEntries, policy: .after(max(nextReload, baseDate.addingTimeInterval(60))))
                    }
                    // Settings (`hideText` or global source) or content revision mutated during ImageIO decode: retry once on latest state.
                    continue
                }
                guard commitToken.isAuthorizedAtRead else {
                    break
                }
                if AppWidgetDBManager.isTimelineCommitAuthorized(commitToken),
                   let entry = await downloadedEntry(
                       from: illusts,
                       displaySize: displaySize,
                       family: family,
                       commitToken: commitToken
                   ),
                   AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) {
                    return Timeline(entries: [entry], policy: .after(Date.now.addingTimeInterval(30 * 60)))
                }
                if AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) {
                    break
                }
            }
            return Timeline(entries: [placeHolderEntry], policy: .after(Date.now.addingTimeInterval(15 * 60)))
        }.value
    }

    private static let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary

    private static let ephemeralSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 4
        return URLSession(configuration: cfg)
    }()

    private static let supportedFamilyCount = 5

    private static func familySlotIndex(for family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: return 0
        case .systemMedium: return 1
        case .systemLarge: return 2
        case .systemExtraLarge: return 3
        default: return 4
        }
    }

    private static func rotatedCandidates<T>(
        _ items: [T],
        idExtractor: (T) -> Int,
        family: WidgetFamily,
        referenceDate: Date = .now,
        manualRefreshNonce: Int = AppWidgetDBManager.currentManualRefreshNonce()
    ) -> [T] {
        let slot30Min = Int64(floor(referenceDate.timeIntervalSince1970 / (30 * 60)))
        return GlanceIllustStore.rotateWidgetCandidates(
            items,
            idExtractor: idExtractor,
            familySlot: familySlotIndex(for: family),
            familyCount: supportedFamilyCount,
            slot30Min: slot30Min,
            manualRefreshNonce: manualRefreshNonce
        )
    }

    private static func timelineEntryDate(baseDate: Date, slotIndex: Int) -> Date {
        guard slotIndex > 0 else { return baseDate }
        let baseSlot = Int64(floor(baseDate.timeIntervalSince1970 / (30 * 60)))
        return Date(timeIntervalSince1970: Double(baseSlot + Int64(slotIndex)) * 30 * 60)
    }

    private func resolveCachedEntries(
        overrideType: String?,
        displaySize: CGSize,
        family: WidgetFamily,
        baseDate: Date = .now,
        maxEntries: Int = 8
    ) -> (GlanceIllustStore.WidgetReadCommitToken, [AppWidgetIllust], [SimpleEntry]) {
        let clampedMax = max(1, min(maxEntries, 8))
        let refreshNonce = AppWidgetDBManager.currentManualRefreshNonce()
        // Copy raw JPEG BLOBs inside the read transaction and close the SQLite SHARED lock immediately
        // BEFORE running ImageIO Lanczos decoding so Main App `.rollbackFull` writes never hit SQLITE_BUSY.
        let (commitToken, illusts, rawCandidates): (GlanceIllustStore.WidgetReadCommitToken, [AppWidgetIllust], [(AppWidgetIllust, Data)]) = AppWidgetDBManager.withReadSession(overrideType: overrideType) { illusts, readThumbnail, token in
            var pairs: [(AppWidgetIllust, Data)] = []
            pairs.reserveCapacity(10)
            for illust in illusts {
                guard let data = readThumbnail(illust) else {
                    // Metadata query orders `(thumbnail IS NOT NULL) DESC`, so the first nil ends BLOB rows.
                    break
                }
                if !data.isEmpty {
                    pairs.append((illust, data))
                    if pairs.count >= 10 { break }
                }
            }
            return (token, illusts, pairs)
        }
        guard commitToken.isAuthorizedAtRead else {
            return (commitToken, [], [])
        }
        let hideText = commitToken.hideText
        // Rotate each future 30-min entry using its OWN `entryDate` slot/dayBucket so timelines spanning
        // a UTC midnight boundary stay aligned with independently refreshed widget families and manual refreshes.
        var entries: [SimpleEntry] = []
        entries.reserveCapacity(clampedMax)
        if !rawCandidates.isEmpty {
            var decodedImages: [Int: UIImage] = [:]
            var corruptIds = Set<Int>()
            let slotCount = min(clampedMax, rawCandidates.count)
            for slotIndex in 0..<slotCount {
                let entryDate = Self.timelineEntryDate(baseDate: baseDate, slotIndex: slotIndex)
                let ordered = Self.rotatedCandidates(
                    rawCandidates,
                    idExtractor: { $0.0.illustId },
                    family: family,
                    referenceDate: entryDate,
                    manualRefreshNonce: refreshNonce
                )
                var picked: SimpleEntry?
                for (illust, data) in ordered {
                    guard !corruptIds.contains(illust.illustId) else { continue }
                    if let cached = decodedImages[illust.illustId] {
                        picked = illust.toSimple(uiImage: cached, date: entryDate, hideText: hideText)
                        break
                    }
                    let decoded: UIImage? = autoreleasepool {
                        guard let source = CGImageSourceCreateWithData(data as CFData, Self.sourceOptions) else {
                            return nil
                        }
                        return thumbnail(from: source, displaySize: displaySize)
                    }
                    if let decoded {
                        decodedImages[illust.illustId] = decoded
                        picked = illust.toSimple(uiImage: decoded, date: entryDate, hideText: hideText)
                        break
                    } else {
                        corruptIds.insert(illust.illustId)
                    }
                }
                guard let picked else { break }
                entries.append(picked)
                if rawCandidates.count - corruptIds.count <= 1 { break }
            }
        }
        if !entries.isEmpty {
            return (commitToken, illusts, entries)
        }
        let rotatedIllusts = Self.rotatedCandidates(
            illusts,
            idExtractor: \.illustId,
            family: family,
            referenceDate: baseDate,
            manualRefreshNonce: refreshNonce
        )
        guard let folder = AppWidgetDBManager.illustFolder(), !illusts.isEmpty else {
            return (commitToken, rotatedIllusts, [])
        }
        var decodedFolderImages: [Int: UIImage] = [:]
        var missingOrCorruptIds = Set<Int>()
        let folderSlotCount = min(clampedMax, illusts.count)
        for slotIndex in 0..<folderSlotCount {
            let entryDate = Self.timelineEntryDate(baseDate: baseDate, slotIndex: slotIndex)
            let ordered = Self.rotatedCandidates(
                illusts,
                idExtractor: \.illustId,
                family: family,
                referenceDate: entryDate,
                manualRefreshNonce: refreshNonce
            )
            var picked: SimpleEntry?
            for illust in ordered {
                guard !missingOrCorruptIds.contains(illust.illustId) else { continue }
                if let cached = decodedFolderImages[illust.illustId] {
                    picked = illust.toSimple(uiImage: cached, date: entryDate, hideText: hideText)
                    break
                }
                let url = illust.largeUrl ?? illust.pictureUrl
                let suffix = url.split(separator: ".").last ?? "png"
                let path = folder.appendingPathComponent("\(illust.id).\(suffix)")
                if let source = CGImageSourceCreateWithURL(path as CFURL, Self.sourceOptions),
                   let image = thumbnail(from: source, displaySize: displaySize) {
                    decodedFolderImages[illust.illustId] = image
                    picked = illust.toSimple(uiImage: image, date: entryDate, hideText: hideText)
                    break
                } else {
                    missingOrCorruptIds.insert(illust.illustId)
                }
            }
            guard let picked else { break }
            entries.append(picked)
            if illusts.count - missingOrCorruptIds.count <= 1 { break }
        }
        return (commitToken, rotatedIllusts, entries)
    }

    private func downloadedEntry(
        from illusts: [AppWidgetIllust],
        displaySize: CGSize,
        family: WidgetFamily,
        commitToken: GlanceIllustStore.WidgetReadCommitToken
    ) async -> SimpleEntry? {
        // Compatible with databases written before the app began sharing thumbnails.
        let ordered = Self.rotatedCandidates(illusts, idExtractor: \.illustId, family: family)
        for illust in ordered.prefix(2) {
            guard AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) else { return nil }
            guard let url = URL(string: illust.pictureUrl) else { continue }
            var request = URLRequest(url: url, timeoutInterval: 4)
            request.setValue("https://app-api.pixiv.net/", forHTTPHeaderField: "Referer")
            request.setValue("PixivIOSApp/5.8.0", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await Self.ephemeralSession.data(for: request),
                  AppWidgetDBManager.isTimelineCommitAuthorized(commitToken),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let source = CGImageSourceCreateWithData(data as CFData, Self.sourceOptions),
                  let image = thumbnail(from: source, displaySize: displaySize)
            else { continue }
            return illust.toSimple(uiImage: image, hideText: commitToken.hideText)
        }
        return nil
    }

    /// Downsamples the image to match the widget's exact `displaySize` while staying strictly
    /// below WidgetKit's per-entry archival pixel-area ceiling (~718,080 px²), preventing
    /// `Widget archival failed due to image being too large` across iPad and iPhone sizes.
    private func thumbnail(from source: CGImageSource, displaySize: CGSize) -> UIImage? {
        let maxPixelSize = Self.safeMaxPixelSize(for: source, displaySize: displaySize)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: image)
    }

    private static func safeMaxPixelSize(for source: CGImageSource, displaySize: CGSize) -> Int {
        // Stay comfortably below WidgetKit's ~718,080 px² archival limit so square & wide artworks
        // never fail archival on @2x iPad small/medium/large/extraLarge widgets.
        let maxPixelArea: CGFloat = 660_000
        let safeW = (displaySize.width.isFinite && displaySize.width > 40) ? displaySize.width : 170
        let safeH = (displaySize.height.isFinite && displaySize.height > 40) ? displaySize.height : 170
        let targetScale: CGFloat = max(safeW, safeH) <= 210 ? 2.5 : 2.0
        let needW = safeW * targetScale
        let needH = safeH * targetScale

        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawW = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let rawH = props[kCGImagePropertyPixelHeight] as? CGFloat,
              rawW > 0, rawH > 0 else {
            return min(800, max(320, Int(ceil(max(needW, needH)))))
        }

        let orientation = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let isRotated = (5...8).contains(orientation)
        let imgW = isRotated ? rawH : rawW
        let imgH = isRotated ? rawW : rawH

        let fillScale = min(1.0, max(needW / imgW, needH / imgH))
        var targetW = imgW * fillScale
        var targetH = imgH * fillScale

        let area = targetW * targetH
        if area > maxPixelArea {
            let areaScale = sqrt(maxPixelArea / area)
            targetW *= areaScale
            targetH *= areaScale
        }
        return max(160, Int(floor(max(targetW, targetH))))
    }
}

extension AppWidgetIllust {
    func toSimple(uiImage: UIImage, date: Date = .now, hideText: Bool = false) -> SimpleEntry {
        SimpleEntry(date: date, uiImage: uiImage, id: id, illustId: illustId, userId: userId, pictureUrl: pictureUrl, title: title, userName: userName, time: time, type: type, hideText: hideText)
    }
}

struct SimpleEntry: TimelineEntry {
    let date: Date
    let uiImage: UIImage?
    let id: Int
    let illustId: Int
    let userId: Int
    let pictureUrl: String
    let title: String?
    let userName: String?
    let time: Int
    let type: String
    let hideText: Bool
}

struct SuperCharge: AppIntent {
    static var title: LocalizedStringResource = "Refresh recommend illust"
    static var description = IntentDescription("Refresh recommend illust")

    func perform() async throws -> some IntentResult {
        AppWidgetDBManager.bumpManualRefreshNonce()
        WidgetCenter.shared.reloadTimelines(ofKind: "Tinker")
        return .result()
    }
}

private enum TinkerScrimAssets {
    /// Explicit 32-bit sRGB RGBA vertical gradient images (2×128 px = 256 px total, negligible
    /// WidgetKit archival footprint) paired with `.widgetAccentedRenderingMode(.fullColor)` so
    /// iOS 18/26 Clear & Tinted (`.accented`) Home Screen modes preserve true dark/light scrims
    /// instead of re-tinting SwiftUI `LinearGradient` into the same color as the text.
    static let darkScrim: UIImage = makeVerticalScrim(
        white: 0.0,
        stops: [
            (0.00, 0.00),
            (0.40, 0.00),
            (0.60, 0.24),
            (0.82, 0.62),
            (1.00, 0.80),
        ]
    )

    static let lightScrim: UIImage = makeVerticalScrim(
        white: 1.0,
        stops: [
            (0.00, 0.00),
            (0.40, 0.00),
            (0.60, 0.28),
            (0.82, 0.68),
            (1.00, 0.86),
        ]
    )

    static let darkRefreshShadowSmall: UIImage = makeRefreshIconShadow(
        pointSize: 16,
        canvasPt: 38,
        shadowWhite: 0.0,
        shadowAlpha: 0.55
    )

    static let lightRefreshShadowSmall: UIImage = makeRefreshIconShadow(
        pointSize: 16,
        canvasPt: 38,
        shadowWhite: 1.0,
        shadowAlpha: 0.72
    )

    static let darkRefreshShadowLarge: UIImage = makeRefreshIconShadow(
        pointSize: 18.5,
        canvasPt: 42,
        shadowWhite: 0.0,
        shadowAlpha: 0.55
    )

    static let lightRefreshShadowLarge: UIImage = makeRefreshIconShadow(
        pointSize: 18.5,
        canvasPt: 42,
        shadowWhite: 1.0,
        shadowAlpha: 0.72
    )

    private static func makeVerticalScrim(white: CGFloat, stops: [(CGFloat, CGFloat)]) -> UIImage {
        let width = 2
        let height = 128
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return UIImage()
        }

        let colors = stops.map { _, alpha in
            CGColor(colorSpace: colorSpace, components: [white, white, white, alpha])!
        } as CFArray
        let locations = stops.map(\.0)
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
            // CoreGraphics origin (0, 0) is bottom-left; drawing from y=height (top) to y=0 (bottom)
            // places location 0.0 (transparent) at the top of the UIImage and 1.0 (scrim) at the bottom.
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: CGFloat(height)),
                end: CGPoint(x: 0, y: 0),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
        guard let cgImage = ctx.makeImage() else { return UIImage() }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up).withRenderingMode(.alwaysOriginal)
    }

    /// Renders only the soft inverse-color glyph shadow of `arrow.clockwise` into a 32-bit sRGB
    /// image (punching out the glyph interior via `.destinationOut`), so `.accented` widgets show
    /// a subtle contrasting drop shadow without being monochrome-re-tinted to match the icon.
    private static func makeRefreshIconShadow(
        pointSize: CGFloat,
        canvasPt: CGFloat,
        shadowWhite: CGFloat,
        shadowAlpha: CGFloat
    ) -> UIImage {
        let scale: CGFloat = 2
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        guard let symbol = UIImage(systemName: "arrow.clockwise", withConfiguration: config) else {
            return UIImage()
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        let renderedSymbol = UIGraphicsImageRenderer(
            size: CGSize(width: canvasPt, height: canvasPt),
            format: format
        ).image { _ in
            let drawRect = CGRect(
                x: (canvasPt - symbol.size.width) / 2,
                y: (canvasPt - symbol.size.height) / 2,
                width: symbol.size.width,
                height: symbol.size.height
            )
            symbol.withTintColor(.black, renderingMode: .alwaysOriginal).draw(in: drawRect)
        }
        guard let symbolCGImage = renderedSymbol.cgImage else { return UIImage() }

        let pxSize = Int(round(canvasPt * scale))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(
            data: nil,
            width: pxSize,
            height: pxSize,
            bitsPerComponent: 8,
            bytesPerRow: pxSize * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return UIImage()
        }

        let fullRect = CGRect(x: 0, y: 0, width: pxSize, height: pxSize)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        if let shadowColor = CGColor(
            colorSpace: colorSpace,
            components: [shadowWhite, shadowWhite, shadowWhite, shadowAlpha]
        ) {
            ctx.saveGState()
            // Unflipped CGContext: negative y shifts shadow downward visually.
            ctx.setShadow(
                offset: CGSize(width: 0, height: -0.75 * scale),
                blur: 2.5 * scale,
                color: shadowColor
            )
            ctx.draw(symbolCGImage, in: fullRect)
            ctx.restoreGState()

            ctx.saveGState()
            ctx.setBlendMode(.destinationOut)
            ctx.draw(symbolCGImage, in: fullRect)
            ctx.restoreGState()
        }

        guard let cgImage = ctx.makeImage() else { return UIImage() }
        return UIImage(cgImage: cgImage, scale: scale, orientation: .up).withRenderingMode(.alwaysOriginal)
    }
}

private struct TinkerModernEntryView: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.showsWidgetContainerBackground) private var showsContainerBackground
    @Environment(\.widgetFamily) private var family
    let entry: Provider.Entry

    private var isFullColor: Bool {
        renderingMode == .fullColor
    }

    private var isAccented: Bool {
        renderingMode == .accented
    }

    private var isLargeCanvas: Bool {
        switch family {
        case .systemLarge, .systemExtraLarge:
            return true
        default:
            if #available(iOS 27.0, *), family == .systemExtraLargePortrait {
                return true
            }
            return false
        }
    }

    private var isSmallCanvas: Bool {
        family == .systemSmall
    }

    private var edgePadding: CGFloat { isLargeCanvas ? 18 : 14 }
    private var refreshButtonSize: CGFloat { isLargeCanvas ? 34 : 30 }
    private var refreshIconSize: CGFloat { isLargeCanvas ? 18.5 : 16 }
    private var refreshShadowCanvasSize: CGFloat { isLargeCanvas ? 42 : 38 }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // In iOS 18/26 transparent/tinted/Liquid Glass Home Screen (`.accented`) mode
                // or Lock Screen / StandBy (`!showsContainerBackground` / `.vibrant`), WidgetKit
                // strips `.containerBackground`, so draw the artwork full-bleed inside the content layer.
                if (!isFullColor || !showsContainerBackground), let image = entry.uiImage {
                    inlineBackgroundImage(image)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    Color.clear
                }

                // 用户决策：小组件底部幕布与刷新图标阴影必须与当前模式前景颜色反向高对比：
                // - 全彩（fullColor）：使用原生深色 LinearGradient + 刷新图标柔和深色阴影 + 文字阴影；
                // - 透明/色调（accented）：严禁使用会被系统单色重染成同色块的 SwiftUI Gradient/Shape/Shadow，
                //   改用显式 32-bit sRGB `UIImage` + `.widgetAccentedRenderingMode(.fullColor)`，深色透明（白图标/字）叠柔黑幕布与柔黑反色阴影，浅色透明（黑图标/字）叠柔白幕布与柔白反色阴影；
                // - 锁屏/vibrant：不绘制任何深色渐变或阴影防止被染成与文字同色的色块；
                // - 开启「小组件隐藏文字」且已有作品图时：不绘制底部幕布与文字，仅保留右上角无背景刷新图标。
                if entry.uiImage != nil, !entry.hideText {
                    if isFullColor {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.38),
                                .init(color: .black.opacity(0.24), location: 0.58),
                                .init(color: .black.opacity(0.62), location: 0.82),
                                .init(color: .black.opacity(0.80), location: 1.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    } else if isAccented {
                        Image(uiImage: colorScheme == .light ? TinkerScrimAssets.lightScrim : TinkerScrimAssets.darkScrim)
                            .resizable()
                            .widgetAccentedRenderingMode(.fullColor)
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }

                VStack {
                    HStack(alignment: .top) {
                        Spacer()
                        Button(intent: SuperCharge()) {
                            refreshButtonLabel
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Refresh artwork")
                    }
                    Spacer()
                    if entry.uiImage == nil || !entry.hideText {
                        HStack {
                            let isPlaceholder = (entry.uiImage == nil)
                            let needsStandByEmptyPlate = !showsContainerBackground && isPlaceholder && isFullColor
                            VStack(alignment: .leading, spacing: isLargeCanvas ? 3 : 2) {
                                widgetText(
                                    entry.title ?? String(localized: "Open PixAP to load artworks"),
                                    font: isLargeCanvas
                                        ? .title3.weight(.semibold)
                                        : (isPlaceholder && isSmallCanvas ? .subheadline.weight(.semibold) : .headline.weight(.semibold)),
                                    opacity: 1.0,
                                    lineLimit: isPlaceholder ? 2 : 1
                                )
                                if !isPlaceholder, let userName = entry.userName, !userName.isEmpty {
                                    widgetText(
                                        "@" + userName,
                                        font: isLargeCanvas ? .subheadline.weight(.medium) : .caption.weight(.medium),
                                        opacity: 0.92,
                                        lineLimit: 1
                                    )
                                }
                            }
                            .padding(.horizontal, needsStandByEmptyPlate ? 10 : 0)
                            .padding(.vertical, needsStandByEmptyPlate ? 6 : 0)
                            .background {
                                if needsStandByEmptyPlate {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color.black.opacity(0.55))
                                }
                            }
                            Spacer()
                        }
                    }
                }
                .padding(edgePadding)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .widgetURL(URL(string: entry.type == "empty" ? "pixap://pixiv.net" : "pixap://pixiv.net/artworks/\(entry.illustId)"))
        .containerBackground(for: .widget) {
            if !isFullColor || !showsContainerBackground {
                Color.clear
            } else {
                ZStack {
                    Color(white: 0.18)
                    if let image = entry.uiImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var refreshButtonLabel: some View {
        let icon = Image(systemName: "arrow.clockwise")
            .font(.system(size: refreshIconSize, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: refreshButtonSize, height: refreshButtonSize)
            .contentShape(Rectangle())

        if isFullColor {
            icon
                .shadow(color: .black.opacity(0.55), radius: 2.5, x: 0, y: 0.75)
        } else if isAccented {
            let shadowImage: UIImage = {
                if colorScheme == .light {
                    return isLargeCanvas ? TinkerScrimAssets.lightRefreshShadowLarge : TinkerScrimAssets.lightRefreshShadowSmall
                }
                return isLargeCanvas ? TinkerScrimAssets.darkRefreshShadowLarge : TinkerScrimAssets.darkRefreshShadowSmall
            }()
            icon
                .background(
                    Image(uiImage: shadowImage)
                        .resizable()
                        .widgetAccentedRenderingMode(.fullColor)
                        .frame(width: refreshShadowCanvasSize, height: refreshShadowCanvasSize)
                )
        } else {
            icon
        }
    }

    @ViewBuilder
    private func widgetText(_ text: String, font: Font, opacity: Double, lineLimit: Int = 1) -> some View {
        let base = Text(text)
            .font(font)
            .foregroundStyle(opacity >= 0.99 ? Color.white : Color.white.opacity(opacity))
            .lineLimit(lineLimit)
            .minimumScaleFactor(lineLimit > 1 ? 0.88 : 1.0)
            .multilineTextAlignment(.leading)

        if isFullColor {
            base.shadow(color: .black.opacity(0.82), radius: 2, x: 0, y: 1)
        } else {
            base
        }
    }

    @ViewBuilder
    private func inlineBackgroundImage(_ image: UIImage) -> some View {
        if isAccented {
            Image(uiImage: image)
                .resizable()
                .widgetAccentedRenderingMode(.fullColor)
                .scaledToFill()
        } else {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        }
    }
}

struct Tinker: Widget {
    let kind: String = "Tinker"

    private static var supportedWidgetFamilies: [WidgetFamily] {
        if #available(iOS 27.0, *) {
            return [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .systemExtraLargePortrait]
        }
        return [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
    }

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: TinkerConfigurationIntent.self, provider: Provider()) { entry in
            TinkerModernEntryView(entry: entry)
        }
        .configurationDisplayName("PixAP Artworks")
        .description("Display artwork from your PixAP library.")
        .supportedFamilies(Self.supportedWidgetFamilies)
        .contentMarginsDisabled()
    }
}

struct Tinker_Previews: PreviewProvider {
    static var previews: some View {
        let entry = SimpleEntry(date: .now, uiImage: nil, id: 1, illustId: 1, userId: 1, pictureUrl: "https://pixiv.net//", title: "Title", userName: "User", time: 0, type: "", hideText: false)
        Group {
            TinkerModernEntryView(entry: entry)
                .previewContext(WidgetPreviewContext(family: .systemSmall))
            TinkerModernEntryView(entry: entry)
                .previewContext(WidgetPreviewContext(family: .systemExtraLarge))
        }
    }
}

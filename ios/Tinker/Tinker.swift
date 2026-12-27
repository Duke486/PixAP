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

struct Provider: TimelineProvider {
    var placeHolderEntry: SimpleEntry {
        return SimpleEntry(date: .now, uiImage: nil, id: 1, illustId: 1, userId: 1, pictureUrl: "https://pixiv.net//", title: nil, userName: nil, time: 0, type: "empty")
    }

    func placeholder(in context: Context) -> SimpleEntry {
        placeHolderEntry
    }

    func getSnapshot(in context: Context, completion: @escaping (SimpleEntry) -> ()) {
        let displaySize = context.displaySize
        Task.detached(priority: .utility) {
            let (commitToken, _, entries) = resolveCachedEntries(displaySize: displaySize, maxEntries: 1)
            let authorizedEntry = AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) ? entries.first : nil
            completion(authorizedEntry ?? placeHolderEntry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> ()) {
        let displaySize = context.displaySize
        Task.detached(priority: .utility) {
            let (commitToken, illusts, cachedEntries) = resolveCachedEntries(displaySize: displaySize, maxEntries: 8)
            if !cachedEntries.isEmpty, AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) {
                completion(Timeline(entries: cachedEntries, policy: .atEnd))
                return
            }
            var entry: SimpleEntry?
            if AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) {
                entry = await downloadedEntry(from: illusts, displaySize: displaySize, commitToken: commitToken)
            }
            if !AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) {
                entry = nil
            }
            let refreshDate = Date.now.addingTimeInterval(entry == nil ? 15 * 60 : 30 * 60)
            completion(Timeline(entries: [entry ?? placeHolderEntry], policy: .after(refreshDate)))
        }
    }

    private static let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary

    private static let ephemeralSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 4
        return URLSession(configuration: cfg)
    }()

    private func resolveCachedEntries(
        displaySize: CGSize,
        maxEntries: Int = 8
    ) -> (GlanceIllustStore.WidgetReadCommitToken, [AppWidgetIllust], [SimpleEntry]) {
        let clampedMax = max(1, min(maxEntries, 8))
        // Copy raw JPEG BLOBs inside the read transaction and close the SQLite SHARED lock immediately
        // BEFORE running ImageIO Lanczos decoding so Main App `.rollbackFull` writes never hit SQLITE_BUSY.
        let (commitToken, illusts, rawCandidates): (GlanceIllustStore.WidgetReadCommitToken, [AppWidgetIllust], [(AppWidgetIllust, Data)]) = AppWidgetDBManager.withReadSession { illusts, readThumbnail, token in
            var pairs: [(AppWidgetIllust, Data)] = []
            pairs.reserveCapacity(clampedMax)
            for illust in illusts {
                guard let data = readThumbnail(illust) else {
                    // Metadata query orders `(thumbnail IS NOT NULL) DESC`, so the first nil ends BLOB rows.
                    break
                }
                if !data.isEmpty {
                    pairs.append((illust, data))
                    if pairs.count >= clampedMax { break }
                }
            }
            return (token, illusts, pairs)
        }
        guard AppWidgetDBManager.isTimelineCommitAuthorized(commitToken) else {
            return (commitToken, [], [])
        }
        let baseDate = Date.now
        var entries: [SimpleEntry] = []
        entries.reserveCapacity(clampedMax)
        for (illust, data) in rawCandidates {
            if let found: SimpleEntry = autoreleasepool(invoking: {
                guard let source = CGImageSourceCreateWithData(data as CFData, Self.sourceOptions),
                      let image = thumbnail(from: source, displaySize: displaySize) else {
                    return nil
                }
                let entryDate = baseDate.addingTimeInterval(TimeInterval(entries.count) * 30 * 60)
                return illust.toSimple(uiImage: image, date: entryDate)
            }) {
                entries.append(found)
                if entries.count >= clampedMax { break }
            }
        }
        if !entries.isEmpty {
            return (commitToken, illusts, entries)
        }
        guard let folder = AppWidgetDBManager.illustFolder() else { return (commitToken, illusts, []) }
        for illust in illusts {
            let url = illust.largeUrl ?? illust.pictureUrl
            let suffix = url.split(separator: ".").last ?? "png"
            let path = folder.appendingPathComponent("\(illust.id).\(suffix)")
            if let source = CGImageSourceCreateWithURL(path as CFURL, Self.sourceOptions),
               let image = thumbnail(from: source, displaySize: displaySize) {
                let entryDate = baseDate.addingTimeInterval(TimeInterval(entries.count) * 30 * 60)
                entries.append(illust.toSimple(uiImage: image, date: entryDate))
                if entries.count >= clampedMax { break }
            }
        }
        return (commitToken, illusts, entries)
    }

    private func downloadedEntry(
        from illusts: [AppWidgetIllust],
        displaySize: CGSize,
        commitToken: GlanceIllustStore.WidgetReadCommitToken
    ) async -> SimpleEntry? {
        // Compatible with databases written before the app began sharing thumbnails.
        for illust in illusts.prefix(2) {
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
            return illust.toSimple(uiImage: image)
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
    func toSimple(uiImage: UIImage, date: Date = .now) -> SimpleEntry {
        SimpleEntry(date: date, uiImage: uiImage, id: id, illustId: illustId, userId: userId, pictureUrl: pictureUrl, title: title, userName: userName, time: time, type: type)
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
}

struct SuperCharge: AppIntent {
    static var title: LocalizedStringResource = "Refresh recommend illust"
    static var description = IntentDescription("Refresh recommend illust")

    func perform() async throws -> some IntentResult {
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

    static let darkRefreshBadge: UIImage = makeRefreshCircleBadge(
        fillWhite: 0.0,
        fillAlpha: 0.44,
        strokeWhite: 1.0,
        strokeAlpha: 0.24
    )

    static let lightRefreshBadge: UIImage = makeRefreshCircleBadge(
        fillWhite: 1.0,
        fillAlpha: 0.64,
        strokeWhite: 0.0,
        strokeAlpha: 0.14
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

    private static func makeRefreshCircleBadge(
        fillWhite: CGFloat,
        fillAlpha: CGFloat,
        strokeWhite: CGFloat,
        strokeAlpha: CGFloat
    ) -> UIImage {
        let size = 64
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return UIImage()
        }

        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let fillRect = bounds.insetBy(dx: 1, dy: 1)
        if let fillColor = CGColor(colorSpace: colorSpace, components: [fillWhite, fillWhite, fillWhite, fillAlpha]) {
            ctx.setFillColor(fillColor)
            ctx.fillEllipse(in: fillRect)
        }

        let strokeRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        if let strokeColor = CGColor(colorSpace: colorSpace, components: [strokeWhite, strokeWhite, strokeWhite, strokeAlpha]) {
            ctx.setStrokeColor(strokeColor)
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: strokeRect)
        }

        guard let cgImage = ctx.makeImage() else { return UIImage() }
        return UIImage(cgImage: cgImage, scale: 2, orientation: .up).withRenderingMode(.alwaysOriginal)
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

    private var edgePadding: CGFloat { isLargeCanvas ? 18 : 14 }
    private var refreshButtonSize: CGFloat { isLargeCanvas ? 32 : 28 }
    private var refreshIconSize: CGFloat { isLargeCanvas ? 14 : 12.5 }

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

                // 用户决策：小组件底部幕布与刷新钮圆徽必须与当前模式文字颜色反向高对比：
                // - 全彩（fullColor）：使用原生深色 LinearGradient + 深底圆徽 + 文字阴影；
                // - 透明/色调（accented）：严禁使用会被系统单色重染成白底/黑底的 SwiftUI Gradient/Shape/Shadow，
                //   改用显式 32-bit sRGB `UIImage` + `.widgetAccentedRenderingMode(.fullColor)`，深色透明（白字）叠柔黑幕布，浅色透明（黑字）叠柔白幕布；
                // - 锁屏/vibrant：不绘制任何深色渐变或阴影防止被染成与文字同色的色块。
                if entry.uiImage != nil {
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
                    HStack {
                        let needsStandByEmptyPlate = !showsContainerBackground && entry.uiImage == nil && isFullColor
                        VStack(alignment: .leading, spacing: isLargeCanvas ? 3 : 2) {
                            widgetText(
                                entry.title ?? String(localized: "Open PixAP to load artworks"),
                                font: isLargeCanvas ? .title3.weight(.semibold) : .headline.weight(.semibold),
                                opacity: 1.0
                            )
                            if let userName = entry.userName, !userName.isEmpty {
                                widgetText(
                                    "@" + userName,
                                    font: isLargeCanvas ? .subheadline.weight(.medium) : .caption.weight(.medium),
                                    opacity: 0.92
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

        if isFullColor {
            icon
                .background(
                    Circle()
                        .fill(Color.black.opacity(0.42))
                )
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 1)
        } else if isAccented, entry.uiImage != nil {
            icon
                .background(
                    Image(uiImage: colorScheme == .light ? TinkerScrimAssets.lightRefreshBadge : TinkerScrimAssets.darkRefreshBadge)
                        .resizable()
                        .widgetAccentedRenderingMode(.fullColor)
                )
        } else {
            icon
        }
    }

    @ViewBuilder
    private func widgetText(_ text: String, font: Font, opacity: Double) -> some View {
        let base = Text(text)
            .font(font)
            .foregroundStyle(opacity >= 0.99 ? Color.white : Color.white.opacity(opacity))
            .lineLimit(1)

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
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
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
        let entry = SimpleEntry(date: .now, uiImage: nil, id: 1, illustId: 1, userId: 1, pictureUrl: "https://pixiv.net//", title: "Title", userName: "User", time: 0, type: "")
        Group {
            TinkerModernEntryView(entry: entry)
                .previewContext(WidgetPreviewContext(family: .systemSmall))
            TinkerModernEntryView(entry: entry)
                .previewContext(WidgetPreviewContext(family: .systemExtraLarge))
        }
    }
}

import CoreGraphics
import PixAPCore
import SwiftUI
import UIKit

private func novelEditorialL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

private func novelEditorialL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    String(format: novelEditorialL10n(key, fallback: fallback), arguments: args)
}

// MARK: - Novel Text & Metrics Helpers

enum NovelTextMetadataHelper {
    private static let decimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        return f
    }()

    static func formattedCount(_ value: Int) -> String {
        decimalFormatter.string(from: NSNumber(value: max(0, value))) ?? "\(max(0, value))"
    }

    static func estimatedReadMinutes(textLength: Int) -> Int {
        max(1, Int((Double(max(1, textLength)) / 500.0).rounded()))
    }

    static func cleanSynopsis(from raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        let stripped = raw
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeBasicEntities(stripped)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanExcerpt(from raw: String) -> String {
        let synopsis = cleanSynopsis(from: raw)
        guard !synopsis.isEmpty else { return "" }
        return synopsis
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeBasicEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
    }
}

// MARK: - Lightweight Cover Dominant Color Extractor (Zero Extra I/O)

@MainActor
final class NovelCoverColorCache {
    static let shared = NovelCoverColorCache()

    private let cache: NSCache<NSString, UIColor> = {
        let c = NSCache<NSString, UIColor>()
        c.countLimit = 64
        return c
    }()

    private init() {}

    func cachedColor(for key: String) -> Color? {
        guard !key.isEmpty, let ui = cache.object(forKey: key as NSString) else { return nil }
        return Color(uiColor: ui)
    }

    func extractAndCache(from image: UIImage, key: String, completion: @escaping @MainActor (Color) -> Void) {
        guard !key.isEmpty else { return }
        if let cached = cache.object(forKey: key as NSString) {
            completion(Color(uiColor: cached))
            return
        }
        guard let cgImage = image.cgImage else { return }
        Task.detached(priority: .utility) {
            let sampled = Self.sampleAccentUIColor(from: cgImage)
            await MainActor.run {
                self.cache.setObject(sampled, forKey: key as NSString)
                completion(Color(uiColor: sampled))
            }
        }
    }

    private nonisolated static func sampleAccentUIColor(from cgImage: CGImage) -> UIColor {
        let dim = 8
        var pixels = [UInt8](repeating: 0, count: dim * dim * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: &pixels,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: dim * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return .systemBlue
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dim, height: dim))

        var bestR: CGFloat = 0
        var bestG: CGFloat = 0
        var bestB: CGFloat = 0
        var bestWeight: CGFloat = 0
        var sumR: CGFloat = 0
        var sumG: CGFloat = 0
        var sumB: CGFloat = 0
        var totalPixels: CGFloat = 0

        for idx in 0..<(dim * dim) {
            let base = idx * 4
            let a = CGFloat(pixels[base + 3]) / 255.0
            guard a > 0.25 else { continue }
            let r = CGFloat(pixels[base]) / 255.0
            let g = CGFloat(pixels[base + 1]) / 255.0
            let b = CGFloat(pixels[base + 2]) / 255.0
            sumR += r
            sumG += g
            sumB += b
            totalPixels += 1

            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let sat = maxC > 0.01 ? (maxC - minC) / maxC : 0
            let lum = 0.299 * r + 0.587 * g + 0.114 * b
            let lumWeight = (lum > 0.14 && lum < 0.88) ? 1.0 : 0.35
            let w = (sat * 1.6 + 0.15) * lumWeight
            bestR += r * w
            bestG += g * w
            bestB += b * w
            bestWeight += w
        }

        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
        if bestWeight > 0.01 {
            r = bestR / bestWeight
            g = bestG / bestWeight
            b = bestB / bestWeight
        } else if totalPixels > 0 {
            r = sumR / totalPixels
            g = sumG / totalPixels
            b = sumB / totalPixels
        } else {
            return .systemBlue
        }

        var h: CGFloat = 0
        var s: CGFloat = 0
        var v: CGFloat = 0
        var alpha: CGFloat = 1
        let raw = UIColor(red: r, green: g, blue: b, alpha: 1)
        if raw.getHue(&h, saturation: &s, brightness: &v, alpha: &alpha) {
            let clampedS = min(max(s, 0.22), 0.72)
            let clampedV = min(max(v, 0.42), 0.82)
            return UIColor(hue: h, saturation: clampedS, brightness: clampedV, alpha: 1)
        }
        return raw
    }
}

// MARK: - Restrained Cover-Anchored Ambient Light Halo
// 用户决策：封面漫射光必须极其克制，位于滚动内容内部并随封面自然上下移动；作品详情居中聚焦，连载页锚定左上叠书封面。

struct NovelCoverAmbientHaloView: View {
    @Environment(\.colorScheme) private var colorScheme
    let tint: Color
    var center: UnitPoint = .center
    var endRadius: CGFloat = 220

    var body: some View {
        let isDark = colorScheme == .dark
        RadialGradient(
            colors: [
                tint.opacity(isDark ? 0.22 : 0.135),
                tint.opacity(isDark ? 0.075 : 0.045),
                .clear,
            ],
            center: center,
            startRadius: 8,
            endRadius: endRadius
        )
        .allowsHitTesting(false)
    }
}

// MARK: - Bunko Book Cover & Stacked Series Cover

struct NovelCoverBookView: View {
    @Environment(\.colorScheme) private var colorScheme
    let source: String?
    var coverMaskMode: String = "show"
    var seed: Int = 0
    var width: CGFloat = 80
    var height: CGFloat = 114
    var cornerRadius: CGFloat = 11
    var isR18: Bool = false
    var isAI: Bool = false
    var showBadges: Bool = true
    var showShadow: Bool = true
    var onImageLoaded: ((UIImage) -> Void)? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark
        ZStack(alignment: .topLeading) {
            ZStack {
                NovelAsyncImageView(
                    source: coverMaskMode == "replace" ? nil : source,
                    contentMode: .fill,
                    blurred: coverMaskMode == "mask",
                    onImageLoaded: onImageLoaded
                )
                if coverMaskMode != "show" {
                    NovelNsfwStarMaskOverlay(mode: coverMaskMode, seed: seed)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: width, height: height)
            .overlay(alignment: .leading) {
                // Subtle physical bunko paper-book spine crease & highlight
                HStack(spacing: 0) {
                    LinearGradient(
                        colors: [.black.opacity(0.20), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 4)
                    Rectangle()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 1)
                    LinearGradient(
                        colors: [.black.opacity(0.10), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 4)
                }
                .allowsHitTesting(false)
            }
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                    lineWidth: 0.5
                )
            )
            .background {
                if showShadow {
                    shape
                        .fill(Color(uiColor: .secondarySystemFill))
                        .shadow(
                            color: Color.black.opacity(isDark ? 0.36 : 0.12),
                            radius: 8,
                            x: 0,
                            y: 4
                        )
                }
            }

            if showBadges && (isR18 || isAI) {
                HStack(spacing: 3) {
                    if isR18 {
                        Text("R-18")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.86), in: Capsule())
                    }
                    if isAI {
                        Text("AI")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.65), in: Capsule())
                    }
                }
                .padding(5)
            }
        }
        .frame(width: width, height: height)
    }
}

struct NovelStackedSeriesCoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    let source: String?
    var coverMaskMode: String = "show"
    var seed: Int = 0
    var width: CGFloat = 86
    var height: CGFloat = 122
    var cornerRadius: CGFloat = 12
    var onImageLoaded: ((UIImage) -> Void)? = nil

    var body: some View {
        let isDark = colorScheme == .dark
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: cornerRadius - 2, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
                .frame(width: width - 8, height: height - 12)
                .offset(x: 12, y: -6)

            RoundedRectangle(cornerRadius: cornerRadius - 1, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.13))
                .frame(width: width - 4, height: height - 6)
                .offset(x: 6, y: -3)

            NovelCoverBookView(
                source: source,
                coverMaskMode: coverMaskMode,
                seed: seed,
                width: width,
                height: height,
                cornerRadius: cornerRadius,
                showBadges: false,
                showShadow: true,
                onImageLoaded: coverMaskMode == "replace" ? nil : onImageLoaded
            )
        }
        .frame(width: width + 10, height: height + 6, alignment: .bottomLeading)
    }
}

// MARK: - Editorial Novel List Card Content
// 用户决策：小说卡片封面不放任何数字角标；信息排布严格为「标题+收藏 → 作者+系列 → 紧凑三项数字指标 → 2行简介 → 简介下方最多2-3行自动换行标签」。

struct NovelEditorialCardContent: View {
    @Environment(\.colorScheme) private var colorScheme
    let novel: PixivNovel
    let coverMaskMode: String
    var isLargeCover: Bool = false
    var zoomSourceGroup: String = "default"
    let displayTitle: String
    let displaySeriesTitle: String?
    let displayExcerpt: String
    let translatedTags: [String: String]
    let hasAnyTranslation: Bool
    let showingOriginal: Bool
    let onToggleOriginal: () -> Void
    let onTapAuthor: () -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (Bool) -> Void

    var body: some View {
        let isDark = colorScheme == .dark
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let readMin = NovelTextMetadataHelper.estimatedReadMinutes(textLength: novel.textLength)
        let showTranslatedTags = !showingOriginal && TranslationService.shared.isFeatureAvailable

        HStack(alignment: .top, spacing: isLargeCover ? 14 : 13) {
            // 用户决策：小说卡片 `.zoom` 一镜到底锚点精准绑定至封面区域，实现封面到详情页封面的平滑无缝过渡。
            NovelCoverBookView(
                source: novel.imageUrls.medium,
                coverMaskMode: coverMaskMode,
                seed: novel.id,
                width: isLargeCover ? 96 : 80,
                height: isLargeCover ? 136 : 114,
                cornerRadius: isLargeCover ? 12 : 11,
                isR18: novel.isR18,
                isAI: novel.isAI,
                showBadges: true,
                showShadow: true
            )
            .novelZoomSource(id: novel.id, group: zoomSourceGroup)

            VStack(alignment: .leading, spacing: 5) {
                // 1) Character-like inline bubbleless 文A toggle (no background, line 2 starts flush-left at x=0) + Heart
                HStack(alignment: .top, spacing: 6) {
                    ZStack(alignment: .topLeading) {
                        Group {
                            if hasAnyTranslation {
                                Text("\(Image(uiImage: PixAPTranslateIcon.inlineIndentSpacer(width: 19)))\(displayTitle)")
                            } else {
                                Text(displayTitle)
                            }
                        }
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                        if hasAnyTranslation {
                            // 用户决策：小说标题前方「文A」按钮无背景，采用字符级首行内联占位排版，不影响第二行左对齐起点。
                            Button(action: onToggleOriginal) {
                                PixAPTranslateIcon(size: 13.5, lineWidth: 1.35)
                                    .foregroundStyle(showingOriginal ? Color.accentColor : Color(uiColor: .secondaryLabel))
                                    .frame(width: 24, height: 22, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .offset(y: -1)
                            .accessibilityLabel(
                                showingOriginal
                                    ? novelEditorialL10n("novel_show_translation", fallback: "显示译文")
                                    : novelEditorialL10n("novel_show_original", fallback: "显示原文")
                            )
                        }
                    }

                    Spacer(minLength: 2)

                    // 用户决策：小说卡片单点心形收藏遵循「默认私密收藏」设置，长按菜单保留显式公开/私密选项。
                    Button {
                        onToggleBookmark(PixAPRuntime.shared.settings.defaultPrivateLike)
                    } label: {
                        Image(systemName: novel.isBookmarked ? "heart.fill" : "heart")
                            .font(.system(size: 16.5, weight: .medium))
                            .foregroundStyle(novel.isBookmarked ? .pink : .secondary)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            onToggleBookmark(false)
                        } label: {
                            Label(
                                novel.isBookmarked
                                    ? novelEditorialL10n("unbookmark", fallback: "取消收藏")
                                    : novelEditorialL10n("public_bookmark", fallback: "公开收藏"),
                                systemImage: novel.isBookmarked ? "heart.slash" : "heart"
                            )
                        }
                        if !novel.isBookmarked {
                            Button {
                                onToggleBookmark(true)
                            } label: {
                                Label(novelEditorialL10n("private_bookmark", fallback: "私密收藏"), systemImage: "lock")
                            }
                        }
                    }
                }

                // 2) Author + Series capsule on one crisp row
                HStack(spacing: 6) {
                    Button(action: onTapAuthor) {
                        HStack(spacing: 5) {
                            NovelAsyncImageView(source: novel.user.profileImageUrls.medium, contentMode: .fill)
                                .frame(width: 17, height: 17)
                                .clipShape(Circle())
                                .profileZoomSource(userId: novel.user.id)
                            Text(novel.user.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .layoutPriority(1)

                    if let sid = novel.series.id, sid > 0, let stitle = displaySeriesTitle, !stitle.isEmpty {
                        Button {
                            onTapSeries(sid)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "books.vertical")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(stitle)
                                    .lineLimit(1)
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color.accentColor.opacity(0.11), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                // 3) Compact small numeric metrics ABOVE the excerpt
                HStack(spacing: 5) {
                    Text(novelEditorialL10nFormat("novel_word_count_format", fallback: "%d 字", novel.textLength))
                    Text("·")
                    Text(novelEditorialL10nFormat("novel_read_minutes_format", fallback: "%d 分钟", readMin))
                    Text("·")
                    HStack(spacing: 2) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 8.5))
                        Text(NovelTextMetadataHelper.formattedCount(novel.totalBookmarks))
                    }
                    if novel.pageCount > 1 {
                        Text("·")
                        Text(novelEditorialL10nFormat("novel_page_count_format", fallback: "%d 页", novel.pageCount))
                    }
                }
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)

                // 4) 2-line story excerpt (translated when available, omitted if empty)
                if !displayExcerpt.isEmpty {
                    Text(displayExcerpt)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2.5)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .padding(.top, 1)
                }

                // 5) Multi-line wrapping tags BELOW excerpt (capped to 3 rows, AI/official translated & cached)
                if !novel.tags.isEmpty {
                    PixAPFlowLayout(horizontalSpacing: 5, verticalSpacing: 5, maxLines: 3) {
                        ForEach(Array(novel.tags.prefix(10).enumerated()), id: \.offset) { _, tag in
                            let displayTag: String = {
                                guard showTranslatedTags else { return tag.name }
                                if let ai = translatedTags[tag.name], !ai.isEmpty {
                                    return ai
                                }
                                if let tr = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
                                    return tr
                                }
                                return tag.name
                            }()
                            Text("#\(displayTag)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .padding(.top, 2)
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(13)
        // 用户决策：同行小说卡片高度严格统一（不做瀑布流），并将阴影挂载在纯圆角矩形背景层以消除 `.zoom` 转场离屏光栅化掉帧。
        .background(
            cardShape
                .fill(Color.pixapCardBackground)
                .shadow(
                    color: Color.black.opacity(isDark ? 0.22 : 0.035),
                    radius: isDark ? 8 : 6,
                    x: 0,
                    y: 2
                )
        )
        .overlay(
            cardShape.strokeBorder(
                isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.055),
                lineWidth: 0.5
            )
        )
    }
}

// MARK: - Top Floating Chrome Scrim

struct NovelFloatingTopScrim: View {
    let height: CGFloat

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: Color.pixapGroupedBackground.opacity(0.95), location: 0),
                .init(color: Color.pixapGroupedBackground.opacity(0.76), location: 0.62),
                .init(color: Color.pixapGroupedBackground.opacity(0), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}

// MARK: - Upgraded Dynamic Marker & Watchlist Cards

struct NovelCloudMarkerEditorialCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let item: PixivMarkedNovel
    let coverMaskMode: String

    @State private var translatedTitle: String?
    @State private var titleHandle: TranslationHandle?
    @State private var requestToken: UInt64 = 0

    var body: some View {
        let isDark = colorScheme == .dark
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let totalPages = max(1, item.novel.pageCount)
        let progress = min(max(Double(item.novelMarker.page) / Double(totalPages), 0.06), 1.0)
        let displayTitle = (TranslationService.shared.isFeatureAvailable ? translatedTitle : nil) ?? item.novel.title

        HStack(alignment: .top, spacing: 13) {
            ZStack(alignment: .topTrailing) {
                NovelCoverBookView(
                    source: item.novel.imageUrls.medium,
                    coverMaskMode: coverMaskMode,
                    seed: item.novel.id,
                    width: 68,
                    height: 96,
                    cornerRadius: 10,
                    showBadges: false,
                    showShadow: true
                )
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 4)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 4, x: 0, y: 2)
                    .offset(x: -5, y: -2)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(displayTitle)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    NovelAsyncImageView(source: item.novel.user.profileImageUrls.medium, contentMode: .fill)
                        .frame(width: 17, height: 17)
                        .clipShape(Circle())
                    Text(item.novel.user.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    Label(
                        novelEditorialL10nFormat("novel_marker_page_badge", fallback: "书签 · 第 %d 页", item.novelMarker.page),
                        systemImage: "bookmark.fill"
                    )
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())

                    Text(novelEditorialL10nFormat("novel_word_count_format", fallback: "%d 字", item.novel.textLength))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                ZStack(alignment: .leading) {
                    Capsule().fill(Color(uiColor: .tertiarySystemFill))
                    Capsule()
                        .fill(Color.accentColor)
                        .scaleEffect(x: min(max(progress, 0.04), 1.0), y: 1, anchor: .leading)
                }
                .clipShape(Capsule())
                .frame(height: 3.5)
                .padding(.top, 2)
            }

            Spacer(minLength: 2)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .padding(13)
        .background(Color.pixapCardBackground, in: cardShape)
        .overlay(
            cardShape.strokeBorder(
                isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.055),
                lineWidth: 0.5
            )
        )
        .onAppear { translateTitle() }
        .onChange(of: item.novel.id) { _, _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndTranslate() }
        .onDisappear {
            requestToken &+= 1
            titleHandle?.cancel()
            titleHandle = nil
        }
    }

    private func resetAndTranslate() {
        translatedTitle = nil
        translateTitle()
    }

    private func translateTitle() {
        requestToken &+= 1
        let expected = requestToken
        titleHandle?.cancel()
        titleHandle = nil
        guard TranslationService.shared.canTranslate else { return }
        let orig = item.novel.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !orig.isEmpty else { return }
        titleHandle = TranslationService.shared.translate(text: orig, priority: .normal, context: .none, debounceMs: 30) { result in
            guard self.requestToken == expected else { return }
            if case .translated(let out, _) = result, out != orig {
                translatedTitle = out
            }
        }
    }
}

extension NovelContentFilter {
    /// Uses strictly authoritative Pixiv restriction signals (`mask_text` and official `limit_r18` placeholder URLs),
    /// never substring-matching `item.title` (which would falsely classify titles like "Chapter18" or "Star18").
    private static func watchlistRestrictionFlags(_ item: PixivNovelWatchlistItem) -> (isR18: Bool, isR18G: Bool) {
        let mask = (item.maskText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let url = (item.url ?? "").lowercased()
        let isR18G = mask.contains("r-18g") || mask.contains("r18g") || url.contains("limit_r18g")
        let isR18 = isR18G
            || mask.contains("r-18") || mask.contains("r18")
            || url.contains("limit_r18")
        return (isR18, isR18G)
    }

    /// Evaluates strictly the R-18 / R-18G dimensions actually returned by `/v1/watchlist/novel`.
    static func decision(forWatchlistItem item: PixivNovelWatchlistItem) -> ContentFilterDecision {
        let flags = watchlistRestrictionFlags(item)
        let settings = PixAPRuntime.shared.settings
        let r18Rule = settings.r18FilterRule
        let r18gRule = settings.r18gFilterRule
        let isR18Only = flags.isR18 && !flags.isR18G

        let rule: ContentFilterRule? = flags.isR18G ? r18gRule : (isR18Only ? r18Rule : nil)
        switch rule {
        case .hide: return .hide
        case .replace: return .replace
        case .mask: return .mask
        case .show, .none: return .show
        }
    }

    static func shouldDisplayWatchlistItem(_ item: PixivNovelWatchlistItem) -> Bool {
        let muteStore = PixAPRuntime.shared.muteStore
        if let uid = item.user?.id, muteStore.snapshot().isUserMuted(userId: uid) {
            return false
        }
        if muteStore.isNovelMuted(title: item.title, seriesTitle: item.title, caption: "") {
            return false
        }
        return decision(forWatchlistItem: item) != .hide
    }

    static func coverMaskMode(forWatchlistItem item: PixivNovelWatchlistItem) -> String {
        switch decision(forWatchlistItem: item) {
        case .show: return "show"
        case .mask: return "mask"
        case .replace, .hide: return "replace"
        }
    }
}

struct NovelWatchlistEditorialCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let series: PixivNovelWatchlistItem
    var coverMaskMode: String = "show"

    @State private var translatedTitle: String?
    @State private var titleHandle: TranslationHandle?
    @State private var requestToken: UInt64 = 0

    var body: some View {
        let isDark = colorScheme == .dark
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let displayTitle = (TranslationService.shared.isFeatureAvailable ? translatedTitle : nil) ?? series.title

        HStack(spacing: 14) {
            NovelStackedSeriesCoverView(
                source: series.url,
                coverMaskMode: coverMaskMode,
                seed: series.id,
                width: 64,
                height: 90,
                cornerRadius: 10
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(displayTitle)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let author = series.user?.name, !author.isEmpty {
                    Text(author)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 7) {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                    Text(novelEditorialL10nFormat("novel_series_published_count_format", fallback: "已更 %d 话", series.publishedContentCount))
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(String(series.lastPublishedContentDatetime.prefix(10)))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 2)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(13)
        .background(Color.pixapCardBackground, in: cardShape)
        .overlay(
            cardShape.strokeBorder(
                isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.055),
                lineWidth: 0.5
            )
        )
        .onAppear { translateTitle() }
        .onChange(of: series.id) { _, _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndTranslate() }
        .onDisappear {
            requestToken &+= 1
            titleHandle?.cancel()
            titleHandle = nil
        }
    }

    private func resetAndTranslate() {
        translatedTitle = nil
        translateTitle()
    }

    private func translateTitle() {
        requestToken &+= 1
        let expected = requestToken
        titleHandle?.cancel()
        titleHandle = nil
        guard TranslationService.shared.canTranslate else { return }
        let orig = series.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !orig.isEmpty else { return }
        titleHandle = TranslationService.shared.translate(text: orig, priority: .normal, context: .none, debounceMs: 30) { result in
            guard self.requestToken == expected else { return }
            if case .translated(let out, _) = result, out != orig {
                translatedTitle = out
            }
        }
    }
}

// MARK: - Translated Novel History Row

struct NovelHistoryEditorialRowView: View {
    let record: NovelHistoryRecord
    var onOpen: (() -> Void)? = nil

    @State private var translatedTitle: String?
    @State private var showingOriginal = false
    @State private var titleHandle: TranslationHandle?
    @State private var requestToken: UInt64 = 0

    private var hasTranslation: Bool {
        guard TranslationService.shared.isFeatureAvailable,
              let tr = translatedTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tr.isEmpty else {
            return false
        }
        return tr != record.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // 用户决策：小说历史记录页接入标题自动翻译与原文切换（遵循全局翻译开关，优先命中本地缓存）；
    // 历史行主点击区与译文切换按钮分离避免嵌套 `Button` 交互冲突。
    var body: some View {
        let displayTitle = (!showingOriginal && hasTranslation ? translatedTitle : nil) ?? record.title
        HStack(spacing: 12) {
            NovelCoverBookView(
                source: record.pictureUrl,
                width: 50,
                height: 68,
                cornerRadius: 9,
                showBadges: false,
                showShadow: false
            )
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    Group {
                        if hasTranslation {
                            Text("\(Image(uiImage: PixAPTranslateIcon.inlineIndentSpacer(width: 18)))\(displayTitle)")
                        } else {
                            Text(displayTitle)
                        }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                    if hasTranslation {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showingOriginal.toggle()
                            }
                        } label: {
                            PixAPTranslateIcon(size: 13, lineWidth: 1.3)
                                .foregroundStyle(showingOriginal ? Color.accentColor : Color(uiColor: .secondaryLabel))
                                .frame(width: 28, height: 26, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(y: -2)
                        .accessibilityLabel(
                            showingOriginal
                                ? novelEditorialL10n("novel_show_translation", fallback: "显示译文")
                                : novelEditorialL10n("novel_show_original", fallback: "显示原文")
                        )
                    }
                }
                Text(record.userName)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture { onOpen?() }
        .onAppear { triggerTranslation() }
        .onChange(of: record.novelId) { _, _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndTranslate() }
        .onDisappear {
            requestToken &+= 1
            titleHandle?.cancel()
            titleHandle = nil
        }
    }

    private func resetAndTranslate() {
        translatedTitle = nil
        showingOriginal = false
        triggerTranslation()
    }

    private func triggerTranslation() {
        requestToken &+= 1
        let expected = requestToken
        titleHandle?.cancel()
        titleHandle = nil
        guard TranslationService.shared.canTranslate else { return }
        let orig = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !orig.isEmpty else { return }
        titleHandle = TranslationService.shared.translate(
            text: orig,
            priority: .normal,
            context: .none,
            debounceMs: 30
        ) { result in
            guard self.requestToken == expected else { return }
            if case .translated(let out, _) = result, out != orig {
                translatedTitle = out
            }
        }
    }
}


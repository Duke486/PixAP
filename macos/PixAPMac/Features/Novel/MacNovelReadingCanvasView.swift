import AppKit
import PixAPCore
import SwiftUI

// MARK: - Smooth-Scrolling Novel Reading Canvas (Centered Single-Column + Wide Side-by-Side Bilingual)

/// Renders the smooth-scrolling desktop reading canvas for `MacNovelReaderView`.
/// Supports centered single-column (`maxWidth: 740`) with optional inline bilingual prose,
/// wide side-by-side 2-column bilingual alignment (`maxWidth: 1180`, left original / right translated),
/// `[chapter:]` headings, `[newpage]` dividers, `[rb:]` ruby annotations, `[pixivimage:]` /
/// `[uploadedimage:]` inline images, and prev/next series chapter navigation.
struct MacNovelReadingCanvasView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.macWindowNavigator) private var windowNavigator

    let theme: MacNovelTheme
    let settings: AppSettingsStore
    let novel: PixivNovel?
    let webData: PixivNovelWebResponse?
    let document: MacNovelParsedDocument
    let resolvedTitle: String
    let isSideBySideBilingual: Bool
    let showTranslation: Bool
    let isTranslating: Bool
    let translatedTitle: String?
    let translatedChapters: [Int: String]
    let translatedBlocks: [Int: String]
    let prevEpisode: (id: Int, title: String)?
    let nextEpisode: (id: Int, title: String)?
    @Binding var pendingScrollTargetBlockId: Int?
    let onVisibleBlockChanged: (Int) -> Void
    let onScrollProgressChanged: (Double) -> Void
    let onSelectEpisode: (Int) -> Void

    var body: some View {
        let maxColWidth: CGFloat = isSideBySideBilingual ? 1180 : 740
        let hPad = MacNovelFontResolver.horizontalPadding(for: settings.novelMarginPreset)
        let paraSpacing = CGFloat(max(8, settings.novelParagraphSpacing + 6))

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: paraSpacing) {
                    novelHeaderBanner

                    if isSideBySideBilingual {
                        bilingualColumnHeaders
                    }

                    ForEach(document.blocks) { block in
                        readerBlockView(block)
                            .id(block.id)
                            .onAppear { onVisibleBlockChanged(block.id) }
                    }

                    seriesChapterNavigationFooter
                }
                .frame(maxWidth: maxColWidth, alignment: .leading)
                .padding(.horizontal, hPad)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .onScrollGeometryChange(for: Double.self) { geo in
                let maxOffset = max(1, geo.contentSize.height - geo.containerSize.height)
                return min(max(geo.contentOffset.y / maxOffset, 0), 1)
            } action: { _, ratio in
                onScrollProgressChanged(ratio)
            }
            .onChange(of: pendingScrollTargetBlockId) { _, targetId in
                guard let targetId else { return }
                withAnimation(.easeInOut(duration: 0.28)) {
                    proxy.scrollTo(targetId, anchor: .top)
                }
                pendingScrollTargetBlockId = nil
            }
        }
    }

    // MARK: - Header & Bilingual Column Labels

    private var novelHeaderBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let seriesTitle = novel?.series.title ?? webData?.seriesTitle,
               let seriesId = novel?.series.id ?? webData?.seriesId,
               seriesId > 0, !seriesTitle.isEmpty {
                Button {
                    if let windowNavigator {
                        windowNavigator(.novelSeries(id: seriesId, title: seriesTitle))
                    } else {
                        appState.openNovelSeries(id: seriesId, title: seriesTitle)
                    }
                } label: {
                    Label(seriesTitle, systemImage: "books.vertical")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }

            Text(showTranslation ? (translatedTitle ?? resolvedTitle) : resolvedTitle)
                .font(.system(
                    size: min(34, settings.novelFontSize + 9),
                    weight: .bold,
                    design: settings.novelReaderFontFamily == "serif" ? .serif : .default
                ))
                .foregroundStyle(theme.primaryTextColor)
                .textSelection(.enabled)

            if showTranslation, let translatedTitle, !translatedTitle.isEmpty, translatedTitle != resolvedTitle {
                Text(resolvedTitle)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryTextColor)
                    .textSelection(.enabled)
            }

            if let novel {
                HStack(spacing: 14) {
                    Button {
                        if let windowNavigator {
                            windowNavigator(.artist(userId: novel.user.id, name: novel.user.name))
                        } else {
                            appState.openArtist(userId: novel.user.id, name: novel.user.name)
                        }
                    } label: {
                        Text(novel.user.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    .buttonStyle(.plain)

                    Text("·").foregroundStyle(theme.secondaryTextColor)
                    Text(String(
                        format: appState.l10n("novel_word_count_format", fallback: "%d 字"),
                        novel.textLength
                    ))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.secondaryTextColor)
                    Text("·").foregroundStyle(theme.secondaryTextColor)
                    Text(String(
                        format: appState.l10n("novel_read_minutes_format", fallback: "%d 分钟"),
                        NovelTextMetadataHelper.estimatedReadMinutes(textLength: novel.textLength)
                    ))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(theme.secondaryTextColor)
                }
            }

            Divider().overlay(theme.dividerColor).padding(.top, 8)
        }
        .padding(.bottom, 12)
    }

    private var bilingualColumnHeaders: some View {
        HStack(spacing: 28) {
            Text(appState.l10n("original_text", fallback: "原文"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(appState.l10n("translated_text", fallback: "译文"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, 4)
    }

    // MARK: - Block Renderers

    @ViewBuilder
    private func readerBlockView(_ block: MacNovelReaderBlock) -> some View {
        let bodyFont = MacNovelFontResolver.font(
            family: settings.novelReaderFontFamily,
            size: settings.novelFontSize,
            bold: settings.novelBoldText
        )
        let lineSpacingPts = CGFloat(max(2, (settings.novelLineSpacing - 1.0) * settings.novelFontSize))

        switch block {
        case let .chapter(id, title, _, _):
            chapterHeadingView(id: id, title: title)

        case let .pageBreak(_, pageNumber):
            HStack(spacing: 12) {
                Rectangle().fill(theme.dividerColor).frame(height: 1)
                Text("P\(pageNumber)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(theme.secondaryTextColor)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(theme.cardSurfaceColor, in: Capsule())
                Rectangle().fill(theme.dividerColor).frame(height: 1)
            }
            .padding(.vertical, 14)

        case let .paragraph(id, runs, _, _):
            paragraphBlockView(id: id, runs: runs, bodyFont: bodyFont, lineSpacingPts: lineSpacingPts)

        case let .pixivImage(_, illustId, pageIndex, previewURL):
            Button {
                if let windowNavigator {
                    windowNavigator(.illust(id: illustId, title: nil, initialPageIndex: pageIndex))
                } else {
                    appState.openIllust(id: illustId, title: nil, initialPageIndex: pageIndex)
                }
            } label: {
                VStack(spacing: 6) {
                    if let previewURL, !previewURL.isEmpty {
                        MacAsyncImageView(urlString: previewURL, maxPixelSize: 1200, contentMode: .fit)
                            .frame(maxWidth: 540, maxHeight: 420)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        Label("Pixiv Artwork #\(illustId)", systemImage: "photo.artframe")
                            .font(.callout.weight(.medium))
                            .padding(16)
                            .background(theme.cardSurfaceColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    Text("pixiv #\(illustId) · P\(pageIndex + 1)")
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryTextColor)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)

        case let .uploadedImage(_, _, url):
            HStack {
                Spacer(minLength: 0)
                MacAsyncImageView(urlString: url, maxPixelSize: 1200, contentMode: .fit)
                    .frame(maxWidth: 580, maxHeight: 460)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func chapterHeadingView(id: Int, title: String) -> some View {
        let translated = showTranslation ? translatedChapters[id] : nil
        let font = MacNovelFontResolver.headingFont(family: settings.novelReaderFontFamily, size: settings.novelFontSize)
        if isSideBySideBilingual {
            HStack(alignment: .top, spacing: 28) {
                Text(title)
                    .font(font)
                    .foregroundStyle(theme.primaryTextColor)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(translated ?? title)
                    .font(font)
                    .foregroundStyle(translated != nil ? theme.translatedTextColor : theme.secondaryTextColor)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 18).padding(.bottom, 6)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(translated ?? title)
                    .font(font)
                    .foregroundStyle(theme.primaryTextColor)
                    .textSelection(.enabled)
                if let translated, translated != title {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                }
            }
            .padding(.top, 18).padding(.bottom, 6)
        }
    }

    @ViewBuilder
    private func paragraphBlockView(
        id: Int,
        runs: [MacNovelInlineRun],
        bodyFont: Font,
        lineSpacingPts: CGFloat
    ) -> some View {
        let originalAttr = makeAttributedParagraph(runs: runs)
        let translated = translatedBlocks[id]
        if isSideBySideBilingual {
            HStack(alignment: .top, spacing: 28) {
                Text(originalAttr)
                    .font(bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineSpacing(lineSpacingPts)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Rectangle()
                    .fill(theme.dividerColor)
                    .frame(width: 1)

                Group {
                    if let translated, !translated.isEmpty {
                        Text(settings.novelFirstLineIndent ? "　　\(translated)" : translated)
                            .font(bodyFont)
                            .foregroundStyle(theme.translatedTextColor)
                            .lineSpacing(lineSpacingPts)
                            .textSelection(.enabled)
                    } else if isTranslating {
                        Text("…")
                            .font(bodyFont)
                            .foregroundStyle(theme.secondaryTextColor.opacity(0.6))
                    } else {
                        Text(showTranslation ? "—" : appState.l10n("novel_bilingual_hint", fallback: "点击顶部「翻译」生成双语对照"))
                            .font(.caption)
                            .foregroundStyle(theme.secondaryTextColor.opacity(0.55))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(originalAttr)
                    .font(bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineSpacing(lineSpacingPts)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                if showTranslation, let translated, !translated.isEmpty {
                    Text(settings.novelFirstLineIndent ? "　　\(translated)" : translated)
                        .font(bodyFont)
                        .foregroundStyle(theme.translatedTextColor)
                        .lineSpacing(lineSpacingPts)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color.accentColor.opacity(0.45))
                                .frame(width: 2.5)
                        }
                }
            }
        }
    }

    private func makeAttributedParagraph(runs: [MacNovelInlineRun]) -> AttributedString {
        var result = AttributedString()
        if settings.novelFirstLineIndent {
            result.append(AttributedString("　　"))
        }
        for run in runs {
            switch run {
            case let .text(str):
                result.append(AttributedString(str))
            case let .ruby(base, reading):
                result.append(AttributedString(base))
                if !reading.isEmpty {
                    var rubyAttr = AttributedString("（\(reading)）")
                    rubyAttr.font = .system(size: max(10, settings.novelFontSize * 0.68))
                    rubyAttr.foregroundColor = theme.secondaryTextColor
                    result.append(rubyAttr)
                }
            case let .link(title, url):
                var linkAttr = AttributedString(title)
                linkAttr.foregroundColor = Color.accentColor
                linkAttr.underlineStyle = .single
                if let parsed = URL(string: url) { linkAttr.link = parsed }
                result.append(linkAttr)
            case let .pageJump(pageNumber):
                var jumpAttr = AttributedString(" [P\(pageNumber)] ")
                jumpAttr.foregroundColor = Color.accentColor
                result.append(jumpAttr)
            }
        }
        return result
    }

    // MARK: - Series Chapter Footer

    private var seriesChapterNavigationFooter: some View {
        VStack(spacing: 16) {
            Divider().overlay(theme.dividerColor).padding(.top, 20)
            HStack(spacing: 14) {
                if let prev = prevEpisode {
                    Button { onSelectEpisode(prev.id) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.left")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(appState.l10n("prev_chapter", fallback: "上一章"))
                                    .font(.caption2).foregroundStyle(theme.secondaryTextColor)
                                Text(prev.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.cardSurfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Spacer().frame(maxWidth: .infinity)
                }

                if let next = nextEpisode {
                    Button { onSelectEpisode(next.id) } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(appState.l10n("next_chapter", fallback: "下一章"))
                                    .font(.caption2).foregroundStyle(theme.secondaryTextColor)
                                Text(next.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            }
                            Image(systemName: "chevron.right")
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .background(theme.cardSurfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Spacer().frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 32)
    }
}

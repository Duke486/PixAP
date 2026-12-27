import AppKit
import PixAPCore
import SwiftUI

// MARK: - Smooth-Scrolling Novel Reading Canvas (Single-Column Scroll & Side-by-Side Bilingual)

/// Renders the smooth-scrolling desktop reading canvas for `MacNovelReaderView`:
/// - **Single Scroll** (`maxWidth: 740`): centered column showing translated prose (when translation ON) or original prose.
/// - **Side-by-Side Bilingual** (`maxWidth: 1220`): strictly left-original / right-translated vertical scrolling,
///   with fine-grained 1:1 paragraph alignment, subtle block separation, and hover-linked pair highlighting.
/// (Two-Column Book Spread paging is handled separately by `MacNovelPaginatedSpreadView`.)
struct MacNovelReadingCanvasView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.macWindowNavigator) private var windowNavigator

    let theme: MacNovelTheme
    let settings: AppSettingsStore
    let layoutMode: MacNovelDesktopLayout
    let novel: PixivNovel?
    let webData: PixivNovelWebResponse?
    let document: MacNovelParsedDocument
    let resolvedTitle: String
    let showTranslation: Bool
    let canTranslate: Bool
    let translatedTitle: String?
    let translatedChapters: [Int: String]
    let translatedBlocks: [Int: String]
    let activeTranslatingBlockIDs: Set<Int>
    let prevEpisode: (id: Int, title: String)?
    let nextEpisode: (id: Int, title: String)?
    @Binding var pendingScrollTargetBlockId: Int?
    let onBlockAppear: (Int) -> Void
    let onBlockDisappear: (Int) -> Void
    let onScrollProgressChanged: (Double) -> Void
    let onSelectEpisode: (Int) -> Void
    let onRetranslateBlock: (Int, String) -> Void

    @State private var hoveredBlockId: Int?
    @State private var hoveredSegmentId: Int?

    var body: some View {
        let isBilingual = (layoutMode == .bilingual)
        let maxColWidth: CGFloat = isBilingual ? 1220 : 740
        let hPad = MacNovelFontResolver.horizontalPadding(for: settings.novelMarginPreset)
        let paraSpacing = CGFloat(max(8, settings.novelParagraphSpacing + 6))

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: isBilingual ? max(4, paraSpacing * 0.45) : paraSpacing) {
                    novelHeaderBanner

                    if isBilingual {
                        bilingualColumnHeaders
                    }

                    ForEach(document.blocks) { block in
                        readerBlockView(block, paraSpacing: paraSpacing)
                            .id(block.id)
                            .onAppear { onBlockAppear(block.id) }
                            .onDisappear { onBlockDisappear(block.id) }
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
            .onAppear {
                if let targetId = pendingScrollTargetBlockId {
                    DispatchQueue.main.async {
                        proxy.scrollTo(targetId, anchor: .top)
                        if pendingScrollTargetBlockId == targetId {
                            pendingScrollTargetBlockId = nil
                        }
                    }
                }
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
                    HStack(spacing: 5) {
                        Image(systemName: "books.vertical")
                        MacTranslatedText(
                            seriesTitle,
                            priority: .high,
                            context: TranslationContext(artworkTitle: resolvedTitle, knownTags: [], isR18: novel?.isR18 ?? false)
                        )
                    }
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
                            windowNavigator(.artist(userId: novel.user.id, name: novel.user.name, sourceMode: .novel))
                        } else {
                            appState.openArtist(userId: novel.user.id, name: novel.user.name, sourceMode: .novel)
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
        HStack(spacing: 24) {
            Text(appState.l10n("original_text", fallback: "原文"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: 1)
            Text(appState.l10n("translated_text", fallback: "译文"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    // MARK: - Block Renderers

    @ViewBuilder
    private func readerBlockView(_ block: MacNovelReaderBlock, paraSpacing: CGFloat) -> some View {
        let isBold = settings.novelBoldText
        let bodyFont = MacNovelFontResolver.font(
            family: settings.novelReaderFontFamily,
            size: settings.novelFontSize,
            bold: isBold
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

        case let .paragraph(id, lines, plainText, segments, _):
            paragraphBlockView(
                id: id,
                lines: lines,
                plainText: plainText,
                segments: segments,
                bodyFont: bodyFont,
                isBold: isBold,
                lineSpacingPts: lineSpacingPts,
                paraSpacing: paraSpacing
            )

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
        if layoutMode == .bilingual {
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
        lines: [[MacNovelInlineRun]],
        plainText: String,
        segments: [MacNovelParagraphSegment],
        bodyFont: Font,
        isBold: Bool,
        lineSpacingPts: CGFloat,
        paraSpacing: CGFloat
    ) -> some View {
        let translated = MacNovelParsedDocument.resolvedTranslation(for: segments, translatedBlocks: translatedBlocks)
        let isBlockTranslating = segments.contains { activeTranslatingBlockIDs.contains($0.id) }
        let isMultiSegmentLongParagraph = segments.count > 1
        let originalLinesView = VStack(alignment: .leading, spacing: max(4, paraSpacing * 0.72)) {
            ForEach(Array(lines.enumerated()), id: \.offset) { lineIdx, lineRuns in
                Text(makeAttributedParagraph(runs: lineRuns, bodyFont: bodyFont, isBold: isBold, shouldIndent: lineIdx == 0))
                    .font(bodyFont)
                    .fontWeight(isBold ? .bold : .regular)
                    .bold(isBold)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineSpacing(lineSpacingPts)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        Group {
            if layoutMode == .bilingual {
                let isHovered = hoveredBlockId == id
                // For multi-segment long paragraphs, keep the outer card highlight super subtle so
                // the active inline sentence sub-segment highlight stands out crisply on both sides!
                let hoverFill = isMultiSegmentLongParagraph
                    ? Color.accentColor.opacity(theme == .night ? 0.055 : 0.03)
                    : Color.accentColor.opacity(theme == .night ? 0.14 : 0.075)
                let hoverBorder = Color.accentColor.opacity(theme == .night ? 0.28 : 0.20)
                VStack(spacing: 0) {
                    ZStack(alignment: .topTrailing) {
                        HStack(alignment: .top, spacing: 24) {
                            Group {
                                if isMultiSegmentLongParagraph {
                                    MacBilingualHoverTextView(
                                        segments: segments.map { ($0.id, $0.plainText) },
                                        font: MacNovelFontResolver.nsFont(
                                            family: settings.novelReaderFontFamily,
                                            size: settings.novelFontSize,
                                            bold: isBold
                                        ),
                                        textColor: theme.primaryNSColor,
                                        highlightColor: NSColor.controlAccentColor.withAlphaComponent(theme == .night ? 0.28 : 0.16),
                                        lineSpacing: lineSpacingPts,
                                        firstLineIndent: settings.novelFirstLineIndent,
                                        hoveredSegmentId: $hoveredSegmentId,
                                        contextActions: makeHoverContextActions(
                                            blockId: id,
                                            plainOriginal: plainText,
                                            translated: translated
                                        )
                                    )
                                } else {
                                    originalLinesView
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Rectangle()
                                .fill(isHovered ? Color.accentColor.opacity(0.45) : theme.dividerColor.opacity(0.75))
                                .frame(width: 1)

                            Group {
                                if isMultiSegmentLongParagraph, translated != nil {
                                    MacBilingualHoverTextView(
                                        segments: segments.map { seg in
                                            let tr = translatedBlocks[seg.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
                                            return (seg.id, (tr?.isEmpty == false) ? tr! : seg.plainText)
                                        },
                                        font: MacNovelFontResolver.nsFont(
                                            family: settings.novelReaderFontFamily,
                                            size: settings.novelFontSize,
                                            bold: isBold
                                        ),
                                        textColor: theme.translatedNSColor,
                                        highlightColor: NSColor.controlAccentColor.withAlphaComponent(theme == .night ? 0.28 : 0.16),
                                        lineSpacing: lineSpacingPts,
                                        firstLineIndent: settings.novelFirstLineIndent,
                                        hoveredSegmentId: $hoveredSegmentId,
                                        contextActions: makeHoverContextActions(
                                            blockId: id,
                                            plainOriginal: plainText,
                                            translated: translated
                                        )
                                    )
                                } else if let translated, !translated.isEmpty {
                                    translatedLinesStack(
                                        translated,
                                        bodyFont: bodyFont,
                                        isBold: isBold,
                                        lineSpacingPts: lineSpacingPts,
                                        paraSpacing: paraSpacing
                                    )
                                } else if isBlockTranslating {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.mini)
                                        Text(appState.l10n("translating", fallback: "翻译中…"))
                                            .font(.caption)
                                            .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                                    }
                                    .padding(.top, 4)
                                } else {
                                    Text(showTranslation ? "—" : appState.l10n("novel_bilingual_hint", fallback: "点击顶部「翻译」生成双语对照"))
                                        .font(.caption)
                                        .foregroundStyle(theme.secondaryTextColor.opacity(0.55))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isHovered ? hoverFill : Color.clear)
                        )
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(Color.accentColor.opacity(isHovered ? 0.85 : 0))
                                .frame(width: 3)
                                .padding(.vertical, 8)
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isHovered ? hoverBorder : Color.clear, lineWidth: 0.75)
                        )

                        if isHovered {
                            HStack(spacing: 4) {
                                if canTranslate {
                                    Button {
                                        onRetranslateBlock(id, plainText)
                                    } label: {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(theme.secondaryTextColor)
                                            .frame(width: 22, height: 22)
                                            .background(theme.chromeSurfaceColor.opacity(0.92), in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                    .help(appState.l10n("retranslate_paragraph", fallback: "重新翻译此段"))
                                }
                                Button {
                                    if let translated, !translated.isEmpty {
                                        copyToPasteboard("\(plainText)\n\n\(translated)")
                                    } else {
                                        copyToPasteboard(plainText)
                                    }
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(theme.secondaryTextColor)
                                        .frame(width: 22, height: 22)
                                        .background(theme.chromeSurfaceColor.opacity(0.92), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .help(appState.l10n("copy_bilingual", fallback: "复制双语"))
                            }
                            .padding(.top, 0)
                            .padding(.trailing, 10)
                            .offset(y: -11)
                            .shadow(color: Color.black.opacity(theme == .night ? 0.35 : 0.12), radius: 4, y: 1)
                            .transition(.opacity)
                        }
                    }
                    .zIndex(isHovered ? 2 : 0)

                    Rectangle()
                        .fill(theme.dividerColor.opacity(isHovered ? 0.0 : 0.35))
                        .frame(height: 0.5)
                        .padding(.horizontal, 14)
                        .padding(.top, 2)
                }
                .contentShape(Rectangle())
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        if hovering {
                            hoveredBlockId = id
                        } else if hoveredBlockId == id {
                            hoveredBlockId = nil
                            if isMultiSegmentLongParagraph {
                                hoveredSegmentId = nil
                            }
                        }
                    }
                }
            } else if showTranslation, let translated, !translated.isEmpty {
                // Single & Two-Column with translation ON: show crisp translated prose cleanly
                // (users wanting side-by-side original + translated pick 双语对照).
                translatedLinesStack(
                    translated,
                    bodyFont: bodyFont,
                    isBold: isBold,
                    lineSpacingPts: lineSpacingPts,
                    paraSpacing: paraSpacing
                )
            } else {
                originalLinesView
            }
        }
        .contextMenu {
            if canTranslate {
                Button {
                    onRetranslateBlock(id, plainText)
                } label: {
                    Label(appState.l10n("retranslate_paragraph", fallback: "重新翻译此段"), systemImage: "arrow.clockwise")
                }
            }
            Button {
                copyToPasteboard(plainText)
            } label: {
                Label(appState.l10n("copy_original", fallback: "复制原文"), systemImage: "doc.on.doc")
            }
            if let translated, !translated.isEmpty {
                Button {
                    copyToPasteboard(translated)
                } label: {
                    Label(appState.l10n("copy_translation", fallback: "复制译文"), systemImage: "doc.on.doc.fill")
                }
                Button {
                    copyToPasteboard("\(plainText)\n\n\(translated)")
                } label: {
                    Label(appState.l10n("copy_bilingual", fallback: "复制双语"), systemImage: "rectangle.split.2x1")
                }
            }
        }
    }

    private func translatedLinesStack(
        _ translated: String,
        bodyFont: Font,
        isBold: Bool,
        lineSpacingPts: CGFloat,
        paraSpacing: CGFloat
    ) -> some View {
        let lines = translated
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return VStack(alignment: .leading, spacing: max(4, paraSpacing * 0.72)) {
            ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                let needsIndent = settings.novelFirstLineIndent && idx == 0 && !line.hasPrefix("　")
                Text(needsIndent ? "　　\(line)" : line)
                    .font(bodyFont)
                    .fontWeight(isBold ? .bold : .regular)
                    .bold(isBold)
                    .foregroundStyle(layoutMode == .bilingual ? theme.translatedTextColor : theme.primaryTextColor)
                    .lineSpacing(lineSpacingPts)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func makeAttributedParagraph(
        runs: [MacNovelInlineRun],
        bodyFont: Font,
        isBold: Bool,
        shouldIndent: Bool = true
    ) -> AttributedString {
        var result = AttributedString()
        let startsWithFullWidthIndent: Bool = {
            if case let .text(str) = runs.first {
                return str.hasPrefix("　")
            }
            return false
        }()
        if settings.novelFirstLineIndent && shouldIndent && !startsWithFullWidthIndent {
            var indent = AttributedString("　　")
            indent.font = bodyFont
            result.append(indent)
        }
        for run in runs {
            switch run {
            case let .text(str):
                var part = AttributedString(str)
                part.font = bodyFont
                if isBold { part.inlinePresentationIntent = .stronglyEmphasized }
                result.append(part)
            case let .ruby(base, reading):
                var baseAttr = AttributedString(base)
                baseAttr.font = bodyFont
                if isBold { baseAttr.inlinePresentationIntent = .stronglyEmphasized }
                result.append(baseAttr)
                if !reading.isEmpty {
                    var rubyAttr = AttributedString("（\(reading)）")
                    rubyAttr.font = .system(size: max(10, settings.novelFontSize * 0.68), weight: isBold ? .semibold : .regular)
                    rubyAttr.foregroundColor = theme.secondaryTextColor
                    result.append(rubyAttr)
                }
            case let .link(title, url):
                var linkAttr = AttributedString(title)
                linkAttr.font = bodyFont
                linkAttr.foregroundColor = Color.accentColor
                linkAttr.underlineStyle = .single
                if let parsed = URL(string: url) { linkAttr.link = parsed }
                result.append(linkAttr)
            case let .pageJump(pageNumber):
                var jumpAttr = AttributedString(" [P\(pageNumber)] ")
                jumpAttr.font = bodyFont
                jumpAttr.foregroundColor = Color.accentColor
                result.append(jumpAttr)
            }
        }
        return result
    }

    private func makeHoverContextActions(
        blockId: Int,
        plainOriginal: String,
        translated: String?
    ) -> MacBilingualHoverContextActions {
        MacBilingualHoverContextActions(
            retranslateTitle: canTranslate ? appState.l10n("retranslate_paragraph", fallback: "重新翻译此段") : nil,
            copyOriginalTitle: appState.l10n("copy_original", fallback: "复制原文"),
            copyTranslationTitle: (translated?.isEmpty == false) ? appState.l10n("copy_translation", fallback: "复制译文") : nil,
            copyBilingualTitle: (translated?.isEmpty == false) ? appState.l10n("copy_bilingual", fallback: "复制双语") : nil,
            onRetranslate: { onRetranslateBlock(blockId, plainOriginal) },
            onCopyOriginal: { copyToPasteboard(plainOriginal) },
            onCopyTranslation: { if let translated { copyToPasteboard(translated) } },
            onCopyBilingual: { if let translated { copyToPasteboard("\(plainOriginal)\n\n\(translated)") } }
        )
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        appState.showToast(appState.l10n("copied", fallback: "已复制"))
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
                                MacTranslatedText(prev.title, priority: .normal, debounceMs: 20)
                                    .font(.subheadline.weight(.medium)).lineLimit(1)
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
                                MacTranslatedText(next.title, priority: .normal, debounceMs: 20)
                                    .font(.subheadline.weight(.medium)).lineLimit(1)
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

// MARK: - Inline Sub-Segment Hover Highlight Text View (Unbroken Long Paragraphs)

/// Renders a multi-segment long paragraph as ONE single continuous paragraph with zero artificial
/// line breaks, while tracking pointer position over individual characters so hovering ANY sentence
/// sub-segment highlights its exact corresponding character range on both original and translated sides.
private struct MacBilingualHoverContextActions {
    let retranslateTitle: String?
    let copyOriginalTitle: String
    let copyTranslationTitle: String?
    let copyBilingualTitle: String?
    let onRetranslate: () -> Void
    let onCopyOriginal: () -> Void
    let onCopyTranslation: () -> Void
    let onCopyBilingual: () -> Void
}

private struct MacBilingualHoverTextView: NSViewRepresentable {
    let segments: [(id: Int, text: String)]
    let font: NSFont
    let textColor: NSColor
    let highlightColor: NSColor
    let lineSpacing: CGFloat
    let firstLineIndent: Bool
    @Binding var hoveredSegmentId: Int?
    let contextActions: MacBilingualHoverContextActions

    func makeNSView(context: Context) -> MacHoverSegmentedTextNSView {
        let tv = MacHoverSegmentedTextNSView()
        tv.onHoveredSegmentChange = { nextId in
            if hoveredSegmentId != nextId {
                hoveredSegmentId = nextId
            }
        }
        tv.onHoverExitedOwnedCheck = { ownedIDs in
            if let current = hoveredSegmentId, ownedIDs.contains(current) {
                hoveredSegmentId = nil
            }
        }
        tv.contextActions = contextActions
        tv.configure(
            segments: segments,
            font: font,
            textColor: textColor,
            highlightColor: highlightColor,
            lineSpacing: lineSpacing,
            firstLineIndent: firstLineIndent,
            hoveredSegmentId: hoveredSegmentId
        )
        return tv
    }

    func updateNSView(_ nsView: MacHoverSegmentedTextNSView, context: Context) {
        nsView.onHoveredSegmentChange = { nextId in
            if hoveredSegmentId != nextId {
                hoveredSegmentId = nextId
            }
        }
        nsView.onHoverExitedOwnedCheck = { ownedIDs in
            if let current = hoveredSegmentId, ownedIDs.contains(current) {
                hoveredSegmentId = nil
            }
        }
        nsView.contextActions = contextActions
        nsView.configure(
            segments: segments,
            font: font,
            textColor: textColor,
            highlightColor: highlightColor,
            lineSpacing: lineSpacing,
            firstLineIndent: firstLineIndent,
            hoveredSegmentId: hoveredSegmentId
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MacHoverSegmentedTextNSView, context: Context) -> CGSize? {
        let width = max(120, proposal.width ?? 480)
        return CGSize(width: width, height: nsView.measuredHeight(forWidth: width))
    }
}

private final class MacHoverSegmentedTextNSView: NSTextView {
    private var segmentRanges: [(id: Int, range: NSRange)] = []
    private var ownedSegmentIDs: Set<Int> = []
    private var lastContentKey: String = ""
    private var lastHighlightId: Int?
    private var lastHighlightColorKey: String = ""
    private var cachedMeasuredWidth: CGFloat = 0
    private var cachedMeasuredHeight: CGFloat = 0
    private var highlightColor: NSColor = NSColor.controlAccentColor.withAlphaComponent(0.16)
    private var hoverTrackingArea: NSTrackingArea?
    var contextActions: MacBilingualHoverContextActions?
    var onHoveredSegmentChange: ((Int?) -> Void)?
    var onHoverExitedOwnedCheck: ((Set<Int>) -> Void)?

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        commonSetup()
    }

    convenience init() {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 480, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        self.init(frame: .zero, textContainer: container)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func commonSetup() {
        isEditable = false
        isSelectable = true
        drawsBackground = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        isVerticallyResizable = false
        isHorizontallyResizable = false
        autoresizingMask = []
    }

    override func layout() {
        super.layout()
        if let tc = textContainer, bounds.width > 10, abs(tc.containerSize.width - bounds.width) > 0.5 {
            tc.containerSize = NSSize(width: bounds.width, height: CGFloat.greatestFiniteMagnitude)
            layoutManager?.ensureLayout(for: tc)
        }
    }

    func configure(
        segments: [(id: Int, text: String)],
        font: NSFont,
        textColor: NSColor,
        highlightColor: NSColor,
        lineSpacing: CGFloat,
        firstLineIndent: Bool,
        hoveredSegmentId: Int?
    ) {
        self.highlightColor = highlightColor
        let contentKey = "\(segments.count)|\(segments.first?.id ?? 0)|\(segments.last?.id ?? 0)|\(segments.reduce(0) { $0 &+ $1.text.hashValue })|\(font.fontName)|\(Int(font.pointSize * 10))|\(Int(lineSpacing * 10))|\(firstLineIndent ? 1 : 0)|\(textColor.description)"
        if contentKey != lastContentKey {
            lastContentKey = contentKey
            cachedMeasuredWidth = 0
            cachedMeasuredHeight = 0
            let para = NSMutableParagraphStyle()
            para.lineSpacing = lineSpacing
            para.lineBreakMode = .byWordWrapping
            let startsWithFullWidthIndent = segments.first?.text.hasPrefix("　") ?? false
            if firstLineIndent && !startsWithFullWidthIndent {
                para.firstLineHeadIndent = font.pointSize * 2.0
            }
            let baseAttrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: para,
            ]
            let built = NSMutableAttributedString()
            var ranges: [(id: Int, range: NSRange)] = []
            ranges.reserveCapacity(segments.count)
            for seg in segments {
                let start = built.length
                built.append(NSAttributedString(string: seg.text, attributes: baseAttrs))
                let len = built.length - start
                if len > 0 {
                    ranges.append((id: seg.id, range: NSRange(location: start, length: len)))
                }
            }
            segmentRanges = ranges
            ownedSegmentIDs = Set(ranges.map(\.id))
            textStorage?.setAttributedString(built)
            lastHighlightId = nil
            invalidateIntrinsicContentSize()
        }

        applyHighlight(hoveredSegmentId)
    }

    private func applyHighlight(_ targetId: Int?) {
        let colorKey = highlightColor.description
        guard (lastHighlightId != targetId || lastHighlightColorKey != colorKey),
              let storage = textStorage, storage.length > 0 else { return }
        lastHighlightId = targetId
        lastHighlightColorKey = colorKey
        storage.beginEditing()
        storage.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: storage.length))
        if let targetId, let entry = segmentRanges.first(where: { $0.id == targetId }) {
            let safeLoc = min(entry.range.location, storage.length)
            let safeLen = min(entry.range.length, storage.length - safeLoc)
            if safeLen > 0 {
                storage.addAttribute(.backgroundColor, value: highlightColor, range: NSRange(location: safeLoc, length: safeLen))
            }
        }
        storage.endEditing()
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        guard let storage = textStorage, storage.length > 0 else { return 24 }
        let quantizedW = floor(width * 2) / 2
        if abs(quantizedW - cachedMeasuredWidth) < 0.5, cachedMeasuredHeight > 0 {
            return cachedMeasuredHeight
        }
        // Measure on a dedicated ephemeral layout container so probing never mutates live `textContainer`.
        let measureLM = NSLayoutManager()
        let measureTC = NSTextContainer(size: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        measureTC.lineFragmentPadding = 0
        measureLM.addTextContainer(measureTC)
        let copyStorage = NSTextStorage(attributedString: storage)
        copyStorage.addLayoutManager(measureLM)
        measureLM.ensureLayout(for: measureTC)
        let height = ceil(max(20, measureLM.usedRect(for: measureTC).height))
        cachedMeasuredWidth = quantizedW
        cachedMeasuredHeight = height
        return height
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard let lm = layoutManager, let tc = textContainer else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let glyphIdx = lm.glyphIndex(for: pt, in: tc, fractionOfDistanceThroughGlyph: nil)
        let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: glyphIdx, length: 1), in: tc)
        guard glyphRect.insetBy(dx: -4, dy: -2).contains(pt) else {
            onHoverExitedOwnedCheck?(ownedSegmentIDs)
            return
        }
        let charIdx = lm.characterIndexForGlyph(at: glyphIdx)
        if let hit = segmentRanges.first(where: { NSLocationInRange(charIdx, $0.range) }) {
            onHoveredSegmentChange?(hit.id)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverExitedOwnedCheck?(ownedSegmentIDs)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if let actions = contextActions {
            if let title = actions.retranslateTitle {
                let item = NSMenuItem(title: title, action: #selector(handleRetranslateAction), keyEquivalent: "")
                item.target = self
                item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
                menu.addItem(item)
            }
            let copyOrig = NSMenuItem(title: actions.copyOriginalTitle, action: #selector(handleCopyOriginalAction), keyEquivalent: "")
            copyOrig.target = self
            copyOrig.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            menu.addItem(copyOrig)

            if let title = actions.copyTranslationTitle {
                let item = NSMenuItem(title: title, action: #selector(handleCopyTranslationAction), keyEquivalent: "")
                item.target = self
                item.image = NSImage(systemSymbolName: "doc.on.doc.fill", accessibilityDescription: nil)
                menu.addItem(item)
            }
            if let title = actions.copyBilingualTitle {
                let item = NSMenuItem(title: title, action: #selector(handleCopyBilingualAction), keyEquivalent: "")
                item.target = self
                item.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)
                menu.addItem(item)
            }
            if selectedRange().length > 0 {
                menu.addItem(.separator())
                let copySel = NSMenuItem(title: NSLocalizedString("Copy", comment: ""), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
                menu.addItem(copySel)
            }
            return menu
        }
        return super.menu(for: event)
    }

    @objc private func handleRetranslateAction() { contextActions?.onRetranslate() }
    @objc private func handleCopyOriginalAction() { contextActions?.onCopyOriginal() }
    @objc private func handleCopyTranslationAction() { contextActions?.onCopyTranslation() }
    @objc private func handleCopyBilingualAction() { contextActions?.onCopyBilingual() }
}

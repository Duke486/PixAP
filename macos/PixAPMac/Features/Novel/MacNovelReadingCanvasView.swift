import AppKit
import PixAPCore
import SwiftUI

// MARK: - Smooth-Scrolling Novel Reading Canvas (Single / Two-Column / Side-by-Side Bilingual)

/// Renders the smooth-scrolling desktop reading canvas for `MacNovelReaderView`.
/// Supports:
/// - **Single** (`maxWidth: 740`): centered column with optional inline translated prose below each scene block.
/// - **Two-Column** (`maxWidth: 1160`): balanced 2-column desktop book spread with clean center gutter.
/// - **Bilingual** (`maxWidth: 1180`): wide side-by-side 2-column alignment (left original / right translated).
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

    private enum TwoColumnRow: Identifiable {
        case fullWidth(MacNovelReaderBlock)
        case spread(id: Int, left: [MacNovelReaderBlock], right: [MacNovelReaderBlock])

        var id: String {
            switch self {
            case let .fullWidth(block): return "full-\(block.id)"
            case let .spread(id, _, _): return "spread-\(id)"
            }
        }
    }

    var body: some View {
        let maxColWidth: CGFloat = switch layoutMode {
        case .single: 740
        case .twoColumn: 1160
        case .bilingual: 1180
        }
        let hPad = MacNovelFontResolver.horizontalPadding(for: settings.novelMarginPreset)
        let paraSpacing = CGFloat(max(8, settings.novelParagraphSpacing + 6))

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: paraSpacing) {
                    novelHeaderBanner

                    if layoutMode == .bilingual {
                        bilingualColumnHeaders
                    }

                    if layoutMode == .twoColumn {
                        let rows = buildTwoColumnRows(from: document.blocks)
                        ForEach(rows) { row in
                            twoColumnRowView(row, paraSpacing: paraSpacing)
                        }
                    } else {
                        ForEach(document.blocks) { block in
                            readerBlockView(block, paraSpacing: paraSpacing)
                                .id(block.id)
                                .onAppear { onBlockAppear(block.id) }
                                .onDisappear { onBlockDisappear(block.id) }
                        }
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

    // MARK: - Balanced Two-Column Book Spread Partitioner

    private func buildTwoColumnRows(from blocks: [MacNovelReaderBlock]) -> [TwoColumnRow] {
        var rows: [TwoColumnRow] = []
        var pendingProse: [MacNovelReaderBlock] = []
        let targetSpreadChars = 1_150

        func flushPendingSpreads() {
            guard !pendingProse.isEmpty else { return }
            var cursor = 0
            while cursor < pendingProse.count {
                var slice: [MacNovelReaderBlock] = []
                var chars = 0
                while cursor < pendingProse.count {
                    let b = pendingProse[cursor]
                    let len = blockCharLength(b)
                    if !slice.isEmpty && chars + len > targetSpreadChars && slice.count >= 2 {
                        break
                    }
                    slice.append(b)
                    chars += len
                    cursor += 1
                }
                if slice.count == 1 {
                    rows.append(.spread(id: slice[0].id, left: slice, right: []))
                } else {
                    let half = max(1, chars / 2)
                    var left: [MacNovelReaderBlock] = []
                    var right: [MacNovelReaderBlock] = []
                    var leftChars = 0
                    for (idx, item) in slice.enumerated() {
                        if left.isEmpty || (leftChars < half && idx < slice.count - 1) {
                            left.append(item)
                            leftChars += blockCharLength(item)
                        } else {
                            right.append(item)
                        }
                    }
                    rows.append(.spread(id: slice[0].id, left: left, right: right))
                }
            }
            pendingProse.removeAll(keepingCapacity: true)
        }

        for block in blocks {
            if case .paragraph = block {
                pendingProse.append(block)
            } else {
                flushPendingSpreads()
                rows.append(.fullWidth(block))
            }
        }
        flushPendingSpreads()
        return rows
    }

    private func blockCharLength(_ block: MacNovelReaderBlock) -> Int {
        if case let .paragraph(_, _, plainText, _) = block {
            return max(40, plainText.count)
        }
        return 60
    }

    @ViewBuilder
    private func twoColumnRowView(_ row: TwoColumnRow, paraSpacing: CGFloat) -> some View {
        switch row {
        case let .fullWidth(block):
            readerBlockView(block, paraSpacing: paraSpacing)
                .id(block.id)
                .onAppear { onBlockAppear(block.id) }
                .onDisappear { onBlockDisappear(block.id) }

        case let .spread(_, left, right):
            HStack(alignment: .top, spacing: 34) {
                VStack(alignment: .leading, spacing: paraSpacing) {
                    ForEach(left) { block in
                        readerBlockView(block, paraSpacing: paraSpacing)
                            .id(block.id)
                            .onAppear { onBlockAppear(block.id) }
                            .onDisappear { onBlockDisappear(block.id) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Rectangle()
                    .fill(theme.dividerColor.opacity(0.65))
                    .frame(width: 1)

                VStack(alignment: .leading, spacing: paraSpacing) {
                    ForEach(right) { block in
                        readerBlockView(block, paraSpacing: paraSpacing)
                            .id(block.id)
                            .onAppear { onBlockAppear(block.id) }
                            .onDisappear { onBlockDisappear(block.id) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 8)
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

        case let .paragraph(id, lines, plainText, _):
            paragraphBlockView(
                id: id,
                lines: lines,
                plainText: plainText,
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
        bodyFont: Font,
        isBold: Bool,
        lineSpacingPts: CGFloat,
        paraSpacing: CGFloat
    ) -> some View {
        let translated = translatedBlocks[id]
        let isBlockTranslating = activeTranslatingBlockIDs.contains(id)
        let originalLinesView = VStack(alignment: .leading, spacing: max(4, paraSpacing * 0.72)) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, lineRuns in
                Text(makeAttributedParagraph(runs: lineRuns, bodyFont: bodyFont, isBold: isBold))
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
                HStack(alignment: .top, spacing: 28) {
                    originalLinesView
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Rectangle()
                        .fill(theme.dividerColor)
                        .frame(width: 1)

                    Group {
                        if let translated, !translated.isEmpty {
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
                .padding(.vertical, 2)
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
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(settings.novelFirstLineIndent ? "　　\(line)" : line)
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
        isBold: Bool
    ) -> AttributedString {
        var result = AttributedString()
        if settings.novelFirstLineIndent {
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

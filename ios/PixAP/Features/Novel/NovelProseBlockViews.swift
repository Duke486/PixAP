import CoreText
import PixAPCore
import SwiftUI
import UIKit

/// Lightweight prose block view that renders plain text & translated prose with native SwiftUI
/// `Text` (120 FPS in `LazyVStack`, zero UIViewRepresentable sizing overhead) and falls back to
/// cached `NovelTextKit2View` only when original inline ruby or clickable links are present.
// 用户决策：小说正文段落支持长按快捷菜单（重新翻译此段、复制原文/译文/双语对照）。
struct NovelProseBlockRow: View, Equatable {
    let novelId: Int
    let blockID: Int
    let segments: [NovelParsedSegment]
    let plainText: String
    let translatedOverride: String?
    let isBilingualMode: Bool
    let isRetranslating: Bool
    let canRetranslate: Bool
    let fontSize: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let fontFamily: String
    let isBoldText: Bool
    let isJustifiedText: Bool
    let firstLineIndent: Bool
    let fontRevision: Int
    let theme: NovelReaderTheme
    let onTapLink: (URL) -> Void
    let onRetranslate: () -> Void

    static func == (lhs: NovelProseBlockRow, rhs: NovelProseBlockRow) -> Bool {
        lhs.novelId == rhs.novelId
            && lhs.blockID == rhs.blockID
            && lhs.plainText == rhs.plainText
            && lhs.translatedOverride == rhs.translatedOverride
            && lhs.isBilingualMode == rhs.isBilingualMode
            && lhs.isRetranslating == rhs.isRetranslating
            && lhs.canRetranslate == rhs.canRetranslate
            && lhs.fontSize == rhs.fontSize
            && lhs.lineSpacing == rhs.lineSpacing
            && lhs.paragraphSpacing == rhs.paragraphSpacing
            && lhs.fontFamily == rhs.fontFamily
            && lhs.isBoldText == rhs.isBoldText
            && lhs.isJustifiedText == rhs.isJustifiedText
            && lhs.firstLineIndent == rhs.firstLineIndent
            && lhs.fontRevision == rhs.fontRevision
            && lhs.theme == rhs.theme
    }

    private var hasRichInlineSegments: Bool {
        segments.contains { seg in
            switch seg {
            case .ruby, .link, .pageJump:
                return true
            default:
                return false
            }
        }
    }

    private nonisolated static func hasRichSegments(_ segments: [NovelParsedSegment]) -> Bool {
        segments.contains { seg in
            switch seg {
            case .ruby, .link, .pageJump:
                return true
            default:
                return false
            }
        }
    }

    /// Splits inline prose segments by newline boundaries while preserving ruby annotations,
    /// external links (`[[jumpuri:...]]`), and page jumps (`[jump:N]`) per paragraph.
    private nonisolated static func splitSegmentsIntoParagraphs(
        _ segments: [NovelParsedSegment]
    ) -> [(plain: String, segments: [NovelParsedSegment])] {
        var result: [(plain: String, segments: [NovelParsedSegment])] = []
        var currentSegs: [NovelParsedSegment] = []
        var currentPlain = ""

        func trimEdgeWhitespace(from segs: [NovelParsedSegment]) -> [NovelParsedSegment] {
            var out = segs
            while let first = out.first, case let .text(str) = first {
                let trimmed = String(str.drop(while: { $0.isWhitespace || $0.isNewline }))
                if trimmed.isEmpty {
                    out.removeFirst()
                } else {
                    out[0] = .text(trimmed)
                    break
                }
            }
            while let last = out.last, case let .text(str) = last {
                var end = str.endIndex
                while end > str.startIndex {
                    let prev = str.index(before: end)
                    if str[prev].isWhitespace || str[prev].isNewline {
                        end = prev
                    } else {
                        break
                    }
                }
                let trimmed = String(str[..<end])
                if trimmed.isEmpty {
                    out.removeLast()
                } else {
                    out[out.count - 1] = .text(trimmed)
                    break
                }
            }
            return out
        }

        func flush() {
            let trimmedPlain = currentPlain.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedPlain.isEmpty {
                let cleanedSegs = trimEdgeWhitespace(from: currentSegs)
                result.append((plain: trimmedPlain, segments: cleanedSegs))
            }
            currentSegs.removeAll(keepingCapacity: true)
            currentPlain.removeAll(keepingCapacity: true)
        }

        for seg in segments {
            switch seg {
            case let .text(raw):
                let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
                let parts = normalized.split(separator: "\n", omittingEmptySubsequences: false)
                for (idx, part) in parts.enumerated() {
                    if idx > 0 {
                        flush()
                    }
                    let piece = String(part)
                    if !piece.isEmpty {
                        currentSegs.append(.text(piece))
                        currentPlain.append(piece)
                    }
                }
            case let .ruby(base, _):
                currentSegs.append(seg)
                currentPlain.append(base)
            case let .link(title, _):
                currentSegs.append(seg)
                currentPlain.append(title)
            case let .pageJump(n):
                currentSegs.append(seg)
                currentPlain.append(novelReaderL10nFormat("novel_page_jump_badge_format", fallback: "[跳转至第 %d 页]", n))
            default:
                break
            }
        }
        flush()
        return result
    }

    /// Builds paragraph-aligned bilingual pairs while preserving original inline ruby, `[jump:N]`,
    /// and external links on the original-text side whenever present.
    nonisolated static func richBilingualPairs(
        translated: String,
        original: String,
        originalSegments: [NovelParsedSegment]
    ) -> [(translated: String, original: String, originalSegments: [NovelParsedSegment]?)] {
        guard hasRichSegments(originalSegments) else {
            return bilingualPairs(translated: translated, original: original).map {
                (translated: $0.translated, original: $0.original, originalSegments: nil)
            }
        }

        let tParas = translated
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let oRichParas = splitSegmentsIntoParagraphs(originalSegments)
        guard !tParas.isEmpty, !oRichParas.isEmpty else {
            return bilingualPairs(translated: translated, original: original).map {
                (translated: $0.translated, original: $0.original, originalSegments: nil)
            }
        }
        guard tParas.joined(separator: "\n") != oRichParas.map(\.plain).joined(separator: "\n") else {
            return []
        }

        let tCount = tParas.count
        let oCount = oRichParas.count
        if tCount == oCount {
            return zip(tParas, oRichParas).map {
                (translated: $0, original: $1.plain, originalSegments: hasRichSegments($1.segments) ? $1.segments : nil)
            }
        }

        var pairs: [(translated: String, original: String, originalSegments: [NovelParsedSegment]?)] = []
        if tCount < oCount {
            pairs.reserveCapacity(tCount)
            for i in 0..<tCount {
                let start = (i * oCount) / tCount
                let end = ((i + 1) * oCount) / tCount
                let slice = oRichParas[start..<end]
                let origPlain = slice.map(\.plain).joined(separator: "\n")
                var mergedSegs: [NovelParsedSegment] = []
                for (offset, item) in slice.enumerated() {
                    if offset > 0 {
                        mergedSegs.append(.text("\n"))
                    }
                    mergedSegs.append(contentsOf: item.segments)
                }
                pairs.append((
                    translated: tParas[i],
                    original: origPlain,
                    originalSegments: hasRichSegments(mergedSegs) ? mergedSegs : nil
                ))
            }
        } else {
            pairs.reserveCapacity(oCount)
            for i in 0..<oCount {
                let start = (i * tCount) / oCount
                let end = ((i + 1) * tCount) / oCount
                let transSlice = tParas[start..<end].joined(separator: "\n")
                let item = oRichParas[i]
                pairs.append((
                    translated: transSlice,
                    original: item.plain,
                    originalSegments: hasRichSegments(item.segments) ? item.segments : nil
                ))
            }
        }
        return pairs
    }

    nonisolated static func bilingualPairs(translated: String, original: String) -> [(translated: String, original: String)] {
        let tParas = translated
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let oParas = original
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tParas.isEmpty, !oParas.isEmpty else { return [] }
        guard tParas.joined(separator: "\n") != oParas.joined(separator: "\n") else { return [] }

        let tCount = tParas.count
        let oCount = oParas.count
        if tCount == oCount {
            return zip(tParas, oParas).map { (translated: $0, original: $1) }
        }
        var pairs: [(translated: String, original: String)] = []
        if tCount < oCount {
            pairs.reserveCapacity(tCount)
            for i in 0..<tCount {
                let start = (i * oCount) / tCount
                let end = ((i + 1) * oCount) / tCount
                let origSlice = oParas[start..<end].joined(separator: "\n")
                pairs.append((translated: tParas[i], original: origSlice))
            }
        } else {
            pairs.reserveCapacity(oCount)
            for i in 0..<oCount {
                let start = (i * tCount) / oCount
                let end = ((i + 1) * tCount) / oCount
                let transSlice = tParas[start..<end].joined(separator: "\n")
                pairs.append((translated: transSlice, original: oParas[i]))
            }
        }
        return pairs
    }

    private var trimmedTranslation: String? {
        guard let raw = translatedOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private func formattedBilingualCopy(translated: String) -> String {
        let pairs = Self.bilingualPairs(translated: translated, original: plainText)
        if !pairs.isEmpty {
            return pairs.map { pair in
                pair.translated == pair.original
                    ? pair.translated
                    : "\(pair.translated)\n\(pair.original)"
            }.joined(separator: "\n\n")
        }
        let cleanTrans = NovelTypography.formatProse(translated, firstLineIndent: false)
        let cleanOrig = NovelTypography.formatProse(plainText, firstLineIndent: false)
        return cleanTrans == cleanOrig ? cleanTrans : "\(cleanTrans)\n\(cleanOrig)"
    }

    @ViewBuilder
    private func renderPlainProse(
        _ formatted: String,
        size: Double,
        bold: Bool,
        color: Color,
        uiColor: UIColor,
        extraLineSpacing: CGFloat,
        keyTag: String,
        attachParagraphMenu: Bool = false,
        isTranslatedBlock: Bool = false
    ) -> some View {
        let paraGap = CGFloat(min(max(paragraphSpacing, 0), 28))
        if isJustifiedText {
            let lines = formatted.components(separatedBy: "\n")
            if attachParagraphMenu && lines.count > 1 {
                VStack(alignment: .leading, spacing: paraGap) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                        if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(" ")
                                .font(NovelTypography.swiftUIFont(size: size, family: fontFamily, bold: bold))
                                .lineSpacing(extraLineSpacing)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityHidden(true)
                        } else {
                            let fingerprint = NovelTypography.stableTextFingerprint(line)
                            let key = "\(novelId)|\(blockID)|\(keyTag)-p\(idx)|\(Int(size * 10))|\(Int(lineSpacing * 100))|\(Int(extraLineSpacing * 10))|\(Int(paraGap * 10))|\(fontFamily)|\(bold ? 1 : 0)|j|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                            let attr = NovelTypography.buildPlainAttributedProse(
                                text: line,
                                fontSize: size,
                                lineSpacing: lineSpacing,
                                extraLineSpacingOverride: extraLineSpacing,
                                paragraphSpacing: 0,
                                fontFamily: fontFamily,
                                bold: bold,
                                justified: true,
                                textColor: uiColor
                            )
                            NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                                .contentShape(Rectangle())
                                .modifier(paragraphActionMenu(for: line, isTranslated: isTranslatedBlock))
                        }
                    }
                }
            } else {
                let fingerprint = NovelTypography.stableTextFingerprint(formatted)
                let key = "\(novelId)|\(blockID)|\(keyTag)|\(Int(size * 10))|\(Int(lineSpacing * 100))|\(Int(extraLineSpacing * 10))|\(Int(paraGap * 10))|\(fontFamily)|\(bold ? 1 : 0)|j|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                let attr = NovelTypography.buildPlainAttributedProse(
                    text: formatted,
                    fontSize: size,
                    lineSpacing: lineSpacing,
                    extraLineSpacingOverride: extraLineSpacing,
                    paragraphSpacing: paraGap,
                    fontFamily: fontFamily,
                    bold: bold,
                    justified: true,
                    textColor: uiColor
                )
                if attachParagraphMenu {
                    NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                        .contentShape(Rectangle())
                        .modifier(paragraphActionMenu(for: formatted, isTranslated: isTranslatedBlock))
                } else {
                    NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                }
            }
        } else {
            let font = NovelTypography.swiftUIFont(size: size, family: fontFamily, bold: bold)
            let lines = formatted.components(separatedBy: "\n")
            if lines.count > 1 {
                VStack(alignment: .leading, spacing: paraGap) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(" ")
                                .font(font)
                                .lineSpacing(extraLineSpacing)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityHidden(true)
                        } else if attachParagraphMenu {
                            Text(line)
                                .font(font)
                                .foregroundStyle(color)
                                .lineSpacing(extraLineSpacing)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .modifier(paragraphActionMenu(for: line, isTranslated: isTranslatedBlock))
                        } else {
                            Text(line)
                                .font(font)
                                .foregroundStyle(color)
                                .lineSpacing(extraLineSpacing)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else if attachParagraphMenu {
                Text(formatted)
                    .font(font)
                    .foregroundStyle(color)
                    .lineSpacing(extraLineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .modifier(paragraphActionMenu(for: formatted, isTranslated: isTranslatedBlock))
            } else {
                Text(formatted)
                    .font(font)
                    .foregroundStyle(color)
                    .lineSpacing(extraLineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func paragraphActionMenu(
        for paragraphDisplayText: String,
        isTranslated: Bool
    ) -> NovelProseActionMenuModifier {
        let cleanParagraph = NovelTypography.formatProse(paragraphDisplayText, firstLineIndent: false)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if isTranslated, let translatedBlock = trimmedTranslation {
            // Defer O(L²) bilingual paragraph alignment until the user actually invokes a copy action
            // inside the long-press menu instead of running it eagerly per line inside SwiftUI `body`.
            return NovelProseActionMenuModifier(
                excerptText: cleanParagraph,
                secondaryExcerptText: nil,
                originalText: plainText,
                translatedText: cleanParagraph,
                bilingualCopyText: nil,
                lazyOriginalMatchContext: (translatedBlock: translatedBlock, originalBlock: plainText),
                theme: theme,
                fontFamily: fontFamily,
                fontSize: fontSize,
                canRetranslate: canRetranslate,
                isRetranslating: isRetranslating,
                onRetranslate: onRetranslate
            )
        } else {
            return NovelProseActionMenuModifier(
                excerptText: cleanParagraph,
                secondaryExcerptText: nil,
                originalText: cleanParagraph,
                translatedText: nil,
                bilingualCopyText: nil,
                theme: theme,
                fontFamily: fontFamily,
                fontSize: fontSize,
                canRetranslate: canRetranslate,
                isRetranslating: isRetranslating,
                onRetranslate: onRetranslate
            )
        }
    }

    @ViewBuilder
    private var proseContent: some View {
        let extraLineSpacing = CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15))
        let paraGap = CGFloat(min(max(paragraphSpacing, 0), 28))
        if let translated = trimmedTranslation {
            let pairs = isBilingualMode
                ? Self.richBilingualPairs(translated: translated, original: plainText, originalSegments: segments)
                : []
            if isBilingualMode && !pairs.isEmpty {
                let origFontSize = max(12.0, fontSize - 2.0)
                let origLineSpacing = CGFloat(origFontSize) * CGFloat(max(0.12, lineSpacing - 1.2))
                // 用户决策：双语对照采用逐段交错排版（每段译文紧跟对应原文），避免长块译文把原文顶出屏幕。
                VStack(alignment: .leading, spacing: max(8, paraGap + 2)) {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { idx, pair in
                        let pairTranslatedClean = NovelTypography.formatProse(pair.translated, firstLineIndent: false)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let pairOriginalClean = NovelTypography.formatProse(pair.original, firstLineIndent: false)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let pairBilingualCopy = pairTranslatedClean == pairOriginalClean
                            ? pairTranslatedClean
                            : "\(pairTranslatedClean)\n\(pairOriginalClean)"
                        VStack(alignment: .leading, spacing: 5) {
                            renderPlainProse(
                                NovelTypography.formatProse(pair.translated, firstLineIndent: firstLineIndent),
                                size: fontSize,
                                bold: isBoldText,
                                color: theme.primaryTextColor,
                                uiColor: theme.primaryUITextColor,
                                extraLineSpacing: extraLineSpacing,
                                keyTag: "bt-\(idx)"
                            )

                            let origSegs = pair.originalSegments
                            let hasRichOrig = origSegs.map { Self.hasRichSegments($0) } ?? false
                            if pair.translated != pair.original || hasRichOrig {
                                Group {
                                    if hasRichOrig, let origSegs {
                                        let attr = NovelTypography.buildAttributedProse(
                                            segments: origSegs,
                                            fontSize: origFontSize,
                                            lineSpacing: lineSpacing,
                                            extraLineSpacingOverride: origLineSpacing,
                                            paragraphSpacing: paraGap,
                                            fontFamily: fontFamily,
                                            bold: false,
                                            firstLineIndent: false,
                                            justified: isJustifiedText,
                                            textColor: theme.secondaryUITextColor,
                                            secondaryColor: theme.secondaryUITextColor.withAlphaComponent(0.82),
                                            translatedOverride: nil
                                        )
                                        let fingerprint = NovelTypography.stableTextFingerprint(attr.string)
                                        let key = "\(novelId)|\(blockID)|bo-rich-\(idx)|\(Int(origFontSize * 10))|\(Int(lineSpacing * 100))|\(Int(paraGap * 10))|\(fontFamily)|\(isJustifiedText ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                                        NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                                    } else {
                                        renderPlainProse(
                                            NovelTypography.formatProse(pair.original, firstLineIndent: false),
                                            size: origFontSize,
                                            bold: false,
                                            color: theme.secondaryTextColor,
                                            uiColor: theme.secondaryUITextColor,
                                            extraLineSpacing: origLineSpacing,
                                            keyTag: "bo-\(idx)"
                                        )
                                    }
                                }
                                .padding(.leading, 10)
                                .padding(.vertical, 4)
                                .padding(.trailing, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(theme.secondaryTextColor.opacity(theme == .night ? 0.08 : 0.045))
                                )
                                .overlay(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                        .fill(Color.accentColor.opacity(theme == .night ? 0.50 : 0.40))
                                        .frame(width: 2.5)
                                        .padding(.vertical, 4)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .modifier(
                            NovelProseActionMenuModifier(
                                excerptText: pairTranslatedClean.isEmpty ? pairOriginalClean : pairTranslatedClean,
                                secondaryExcerptText: (pairOriginalClean.isEmpty || pairOriginalClean == pairTranslatedClean) ? nil : pairOriginalClean,
                                originalText: pairOriginalClean.isEmpty ? plainText : pairOriginalClean,
                                translatedText: pairTranslatedClean.isEmpty ? nil : pairTranslatedClean,
                                bilingualCopyText: pairBilingualCopy,
                                theme: theme,
                                fontFamily: fontFamily,
                                fontSize: fontSize,
                                canRetranslate: canRetranslate,
                                isRetranslating: isRetranslating,
                                onRetranslate: onRetranslate
                            )
                        )
                    }
                }
            } else {
                renderPlainProse(
                    NovelTypography.formatProse(translated, firstLineIndent: firstLineIndent),
                    size: fontSize,
                    bold: isBoldText,
                    color: theme.primaryTextColor,
                    uiColor: theme.primaryUITextColor,
                    extraLineSpacing: extraLineSpacing,
                    keyTag: "tr",
                    attachParagraphMenu: true,
                    isTranslatedBlock: true
                )
            }
        } else if !hasRichInlineSegments {
            renderPlainProse(
                NovelTypography.formatProse(plainText, firstLineIndent: firstLineIndent),
                size: fontSize,
                bold: isBoldText,
                color: theme.primaryTextColor,
                uiColor: theme.primaryUITextColor,
                extraLineSpacing: extraLineSpacing,
                keyTag: "pl",
                attachParagraphMenu: true,
                isTranslatedBlock: false
            )
        } else {
            let richParas = Self.splitSegmentsIntoParagraphs(segments)
            if richParas.count > 1 {
                VStack(alignment: .leading, spacing: paraGap) {
                    ForEach(Array(richParas.enumerated()), id: \.offset) { idx, item in
                        let attr = NovelTypography.buildAttributedProse(
                            segments: item.segments,
                            fontSize: fontSize,
                            lineSpacing: lineSpacing,
                            paragraphSpacing: 0,
                            fontFamily: fontFamily,
                            bold: isBoldText,
                            firstLineIndent: firstLineIndent,
                            justified: isJustifiedText,
                            textColor: theme.primaryUITextColor,
                            secondaryColor: theme.secondaryUITextColor,
                            translatedOverride: nil
                        )
                        let fingerprint = NovelTypography.stableTextFingerprint(attr.string)
                        let key = "\(novelId)|\(blockID)|rich-\(idx)|\(Int(fontSize * 10))|\(Int(lineSpacing * 100))|\(Int(paraGap * 10))|\(fontFamily)|\(isBoldText ? 1 : 0)|\(isJustifiedText ? 1 : 0)|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                        NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                            .contentShape(Rectangle())
                            .modifier(paragraphActionMenu(for: item.plain, isTranslated: false))
                    }
                }
            } else {
                let attr = NovelTypography.buildAttributedProse(
                    segments: segments,
                    fontSize: fontSize,
                    lineSpacing: lineSpacing,
                    paragraphSpacing: paraGap,
                    fontFamily: fontFamily,
                    bold: isBoldText,
                    firstLineIndent: firstLineIndent,
                    justified: isJustifiedText,
                    textColor: theme.primaryUITextColor,
                    secondaryColor: theme.secondaryUITextColor,
                    translatedOverride: nil
                )
                let fingerprint = NovelTypography.stableTextFingerprint(attr.string)
                let key = "\(novelId)|\(blockID)|rich|\(Int(fontSize * 10))|\(Int(lineSpacing * 100))|\(Int(paraGap * 10))|\(fontFamily)|\(isBoldText ? 1 : 0)|\(isJustifiedText ? 1 : 0)|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
                NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
                    .contentShape(Rectangle())
                    .modifier(paragraphActionMenu(for: plainText, isTranslated: false))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isRetranslating {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Color.accentColor)
                    Text(novelReaderL10n("novel_retranslating_paragraph", fallback: "正在重新翻译此段…"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.secondaryTextColor)
                }
                .transition(.opacity)
            }

            proseContent
                .opacity(isRetranslating ? 0.72 : 1.0)
        }
    }
}

/// Shared paragraph-matching and native `UIMenu` builder for CoreText & SwiftUI paragraph context menus.
@MainActor
private enum NovelProseMenuBuilder {
    private static func normalizedForMatch(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{3000}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matchedOriginalParagraph(
        forTouchedTranslated touched: String,
        translatedBlock: String,
        originalBlock: String
    ) -> String? {
        let needle = normalizedForMatch(touched)
        guard !needle.isEmpty else { return nil }
        let pairs = NovelProseBlockRow.bilingualPairs(translated: translatedBlock, original: originalBlock)
        guard !pairs.isEmpty else { return nil }
        if let exact = pairs.first(where: { normalizedForMatch($0.translated) == needle }) {
            return exact.original
        }
        if let containing = pairs.first(where: {
            let candidate = normalizedForMatch($0.translated)
            return !candidate.isEmpty && (candidate.contains(needle) || needle.contains(candidate))
        }) {
            return containing.original
        }
        return nil
    }

    static func makeUIMenu(
        touchedParagraph: String,
        originalBlockText: String,
        translatedBlockText: String?,
        canRetranslate: Bool,
        isRetranslating: Bool,
        onRetranslate: @escaping () -> Void
    ) -> UIMenu {
        let cleanTouched = NovelTypography.formatProse(touchedParagraph, firstLineIndent: false)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var copyActions: [UIAction] = []

        if let translatedBlock = translatedBlockText, !translatedBlock.isEmpty {
            let matchedOrig = matchedOriginalParagraph(
                forTouchedTranslated: cleanTouched,
                translatedBlock: translatedBlock,
                originalBlock: originalBlockText
            )
            let origForCopy = NovelTypography.formatProse(matchedOrig ?? originalBlockText, firstLineIndent: false)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            copyActions.append(UIAction(
                title: novelReaderL10n("novel_copy_translation", fallback: "复制译文"),
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                UIPasteboard.general.string = cleanTouched
                PixAPHaptics.selection()
                NativeHUD.showSuccess(novelReaderL10n("novel_copied_translation", fallback: "已复制译文"))
            })

            let bilingualCopy = cleanTouched == origForCopy ? cleanTouched : "\(cleanTouched)\n\(origForCopy)"
            copyActions.append(UIAction(
                title: novelReaderL10n("novel_copy_bilingual", fallback: "复制双语对照"),
                image: UIImage(systemName: "rectangle.split.1x2")
            ) { _ in
                UIPasteboard.general.string = bilingualCopy
                PixAPHaptics.selection()
                NativeHUD.showSuccess(novelReaderL10n("novel_copied_bilingual", fallback: "已复制双语对照"))
            })

            copyActions.append(UIAction(
                title: novelReaderL10n("novel_copy_original", fallback: "复制原文"),
                image: UIImage(systemName: "doc.plaintext")
            ) { _ in
                UIPasteboard.general.string = origForCopy
                PixAPHaptics.selection()
                NativeHUD.showSuccess(novelReaderL10n("novel_copied_original", fallback: "已复制原文"))
            })
        } else {
            copyActions.append(UIAction(
                title: novelReaderL10n("novel_copy_original", fallback: "复制原文"),
                image: UIImage(systemName: "doc.plaintext")
            ) { _ in
                UIPasteboard.general.string = cleanTouched
                PixAPHaptics.selection()
                NativeHUD.showSuccess(novelReaderL10n("novel_copied_original", fallback: "已复制原文"))
            })
        }

        var children: [UIMenuElement] = copyActions
        if canRetranslate {
            let retranslateAction = UIAction(
                title: novelReaderL10n(
                    isRetranslating ? "novel_retranslating_short" : "novel_retranslate_block",
                    fallback: isRetranslating ? "正在重新翻译…" : "重新翻译此段"
                ),
                image: UIImage(systemName: "arrow.clockwise"),
                attributes: isRetranslating ? [.disabled] : []
            ) { _ in
                onRetranslate()
            }
            children.append(UIMenu(options: .displayInline, children: [retranslateAction]))
        }
        return UIMenu(children: children)
    }
}

/// Native iOS `.contextMenu` attached at single-paragraph granularity with a compact themed excerpt preview.
/// Preserves Apple's fluid spring lift, backdrop blur, and Liquid Glass menu morph animation
/// while ensuring only the touched paragraph shrinks and previews — never an entire page or multi-paragraph chunk.
// 用户决策：小说段落长按必须按单个自然段触发原生 `.contextMenu`（单段缩小 + 单段预览卡），严禁对整页或整块多段正文触发缩小预览。
private struct NovelProseActionMenuModifier: ViewModifier {
    let excerptText: String
    let secondaryExcerptText: String?
    let originalText: String
    let translatedText: String?
    let bilingualCopyText: String?
    var lazyOriginalMatchContext: (translatedBlock: String, originalBlock: String)? = nil
    let theme: NovelReaderTheme
    let fontFamily: String
    let fontSize: Double
    let canRetranslate: Bool
    let isRetranslating: Bool
    let onRetranslate: () -> Void

    @Environment(\.colorScheme) private var systemColorScheme

    private var effectiveColorScheme: ColorScheme {
        switch theme {
        case .night: return .dark
        case .paper, .sepia, .sage: return .light
        case .auto: return systemColorScheme
        }
    }

    private func clampedExcerpt(_ raw: String, limit: Int) -> String {
        let formatted = NovelTypography.formatProse(raw, firstLineIndent: false)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if formatted.count <= limit { return formatted }
        return String(formatted.prefix(limit)) + "…"
    }

    private var previewExcerpt: String {
        clampedExcerpt(excerptText, limit: secondaryExcerptText == nil ? 220 : 140)
    }

    private var secondaryPreviewExcerpt: String? {
        guard let secondary = secondaryExcerptText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !secondary.isEmpty else { return nil }
        return clampedExcerpt(secondary, limit: 120)
    }

    func body(content: Content) -> some View {
        content
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contextMenu {
                if let translated = translatedText {
                    Button {
                        NovelProseMenuCoordinator.markLongPressTriggered()
                        UIPasteboard.general.string = NovelTypography.formatProse(translated, firstLineIndent: false)
                        PixAPHaptics.selection()
                        NativeHUD.showSuccess(novelReaderL10n("novel_copied_translation", fallback: "已复制译文"))
                    } label: {
                        Label(novelReaderL10n("novel_copy_translation", fallback: "复制译文"), systemImage: "doc.on.doc")
                    }

                    if bilingualCopyText != nil || lazyOriginalMatchContext != nil {
                        Button {
                            NovelProseMenuCoordinator.markLongPressTriggered()
                            let bilingual: String
                            if let precomputed = bilingualCopyText {
                                bilingual = precomputed
                            } else if let ctx = lazyOriginalMatchContext {
                                let matched = NovelProseMenuBuilder.matchedOriginalParagraph(
                                    forTouchedTranslated: translated,
                                    translatedBlock: ctx.translatedBlock,
                                    originalBlock: ctx.originalBlock
                                ) ?? ctx.originalBlock
                                bilingual = translated == matched ? translated : "\(translated)\n\(matched)"
                            } else {
                                bilingual = translated
                            }
                            UIPasteboard.general.string = bilingual
                            PixAPHaptics.selection()
                            NativeHUD.showSuccess(novelReaderL10n("novel_copied_bilingual", fallback: "已复制双语对照"))
                        } label: {
                            Label(novelReaderL10n("novel_copy_bilingual", fallback: "复制双语对照"), systemImage: "rectangle.split.1x2")
                        }
                    }
                }

                Button {
                    NovelProseMenuCoordinator.markLongPressTriggered()
                    let resolvedOriginal: String
                    if let ctx = lazyOriginalMatchContext, let translated = translatedText {
                        resolvedOriginal = NovelProseMenuBuilder.matchedOriginalParagraph(
                            forTouchedTranslated: translated,
                            translatedBlock: ctx.translatedBlock,
                            originalBlock: ctx.originalBlock
                        ) ?? ctx.originalBlock
                    } else {
                        resolvedOriginal = originalText
                    }
                    UIPasteboard.general.string = NovelTypography.formatProse(resolvedOriginal, firstLineIndent: false)
                    PixAPHaptics.selection()
                    NativeHUD.showSuccess(novelReaderL10n("novel_copied_original", fallback: "已复制原文"))
                } label: {
                    Label(novelReaderL10n("novel_copy_original", fallback: "复制原文"), systemImage: "doc.plaintext")
                }

                if canRetranslate {
                    Divider()
                    Button {
                        NovelProseMenuCoordinator.markLongPressTriggered()
                        onRetranslate()
                    } label: {
                        Label(
                            novelReaderL10n(
                                isRetranslating ? "novel_retranslating_short" : "novel_retranslate_block",
                                fallback: isRetranslating ? "正在重新翻译…" : "重新翻译此段"
                            ),
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .disabled(isRetranslating)
                }
            } preview: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(previewExcerpt)
                        .font(NovelTypography.swiftUIFont(size: min(max(fontSize, 14.5), 18.0), family: fontFamily, bold: false))
                        .foregroundStyle(theme.primaryTextColor)
                        .lineSpacing(5)
                        .lineLimit(secondaryPreviewExcerpt == nil ? 6 : 4)
                        .multilineTextAlignment(.leading)

                    if let secondary = secondaryPreviewExcerpt {
                        Text(secondary)
                            .font(NovelTypography.swiftUIFont(size: min(max(fontSize - 2.0, 12.5), 15.5), family: fontFamily, bold: false))
                            .foregroundStyle(theme.secondaryTextColor)
                            .lineSpacing(4)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 1, style: .continuous)
                                    .fill(theme.secondaryTextColor.opacity(0.28))
                                    .frame(width: 2)
                                    .padding(.vertical, 2)
                            }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
                .frame(minWidth: 260, idealWidth: 316, maxWidth: 340, alignment: .leading)
                .background(theme.backgroundColor)
                .environment(\.colorScheme, effectiveColorScheme)
            }
    }
}

/// Lightweight observable container for total rendered pages so paged footers refresh
/// `"X / N"` and percentage labels in place without invalidating the 3D curl page host hash.
@MainActor
final class NovelTotalPagesBox: ObservableObject {
    @Published var totalPages: Int

    init(totalPages: Int) {
        self.totalPages = max(1, totalPages)
    }
}

/// Tiny leaf footer view observing `NovelTotalPagesBox` so total-page changes during background
/// pre-translation never trigger re-layout or destruction of the main CoreText prose column.
private struct NovelPagedFooterTotalPagesView: View {
    let pageIndexZeroBased: Int
    let isTwoColumnBlankEnding: Bool
    let fontFamily: String
    let textColor: Color
    let chromeHidden: Bool
    let showImmersiveStatusBar: Bool
    let isLivePage: Bool
    @ObservedObject var totalPagesBox: NovelTotalPagesBox

    private var liveTotalPages: Int {
        max(1, totalPagesBox.totalPages)
    }

    private var liveProgressPercent: Int {
        guard liveTotalPages > 1 else { return 100 }
        let idx = min(liveTotalPages - 1, max(0, pageIndexZeroBased))
        return Int(((Double(idx) / Double(liveTotalPages - 1)) * 100.0).rounded())
    }

    var body: some View {
        if isTwoColumnBlankEnding {
            let label = NovelReaderCopy.totalPagesLabel(liveTotalPages)
            if chromeHidden && showImmersiveStatusBar {
                NovelImmersiveStatusInfoView(
                    fontFamily: fontFamily,
                    textColor: textColor,
                    trailingText: label,
                    isLive: isLivePage
                )
            } else {
                Text(label)
                    .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                    .foregroundStyle(textColor)
            }
        } else {
            HStack {
                Text(NovelReaderCopy.pageFractionLabel(pageIndexZeroBased + 1, total: liveTotalPages))
                    .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                    .foregroundStyle(textColor)
                Spacer()
                if chromeHidden && showImmersiveStatusBar {
                    NovelImmersiveStatusInfoView(
                        fontFamily: fontFamily,
                        textColor: textColor,
                        trailingText: "\(liveProgressPercent)%",
                        isLive: isLivePage
                    )
                } else {
                    Text("\(liveProgressPercent)%")
                        .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                        .foregroundStyle(textColor)
                }
            }
        }
    }
}

/// Standalone value-snapshot page view rendered inside `NovelPageCurlView`'s child `UIHostingController`.
/// Never captures or invokes methods on `NovelReaderRootView` (`@State` / `@Environment`), eliminating
/// SwiftUI nested-hosting-controller re-entrancy crashes while filling 100% of the screen edge-to-edge.
struct NovelReaderCurlPageSnapshotView: View {
    let slotIndex: Int
    let isTwoColumn: Bool
    let pages: [NovelRenderedPage]
    let totalPages: Int
    let totalPagesBox: NovelTotalPagesBox
    let novel: PixivNovel?
    let seriesNavigation: PixivNovelSeriesNavigation?
    let chapterTitle: String?
    let metrics: NovelReaderViewModel.PagedLayoutMetrics
    let theme: NovelReaderTheme
    let isDarkSurface: Bool
    let chromeHidden: Bool
    let showImmersiveStatusBar: Bool
    let isLivePage: Bool
    let novelId: Int
    let paginationRevision: Int
    let showTranslation: Bool
    let isBilingualMode: Bool
    let translatedTitle: String?
    let translatedChapters: [Int: String]
    let translatedBlocks: [Int: String]
    let retranslatingBlockIDs: Set<Int>
    let fontSize: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let fontFamily: String
    let isBoldText: Bool
    let isJustifiedText: Bool
    let firstLineIndent: Bool
    let fontRevision: Int
    let onOpenArtwork: (Int) -> Void
    let onOpenNovel: (Int) -> Void
    let onOpenComments: () -> Void
    let onSaveUploadedImage: (String) -> Void
    let onTapLink: (URL) -> Void
    let onRetranslate: (Int, String) -> Void

    private var page: NovelRenderedPage? {
        pages.indices.contains(slotIndex) ? pages[slotIndex] : nil
    }

    private var isLeftHalf: Bool {
        slotIndex % 2 == 0
    }

    private var isFinalPage: Bool {
        if isTwoColumn {
            return !isLeftHalf && (slotIndex + 1 >= totalPages)
        }
        return (page?.id ?? slotIndex) + 1 >= totalPages
    }

    var body: some View {
        let hPad = metrics.horizontalPadding
        VStack(spacing: 0) {
            // Full-bleed top band containing safe-area inset + running chapter header
            VStack(spacing: 0) {
                Color.clear.frame(height: metrics.safeTopInset)
                Group {
                    if chromeHidden && showImmersiveStatusBar && slotIndex > (isTwoColumn ? (isLeftHalf ? 0 : 1) : 0) {
                        HStack {
                            if !isTwoColumn || isLeftHalf {
                                if let chapterTitle {
                                    Text(chapterTitle)
                                        .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                                        .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                                        .lineLimit(1)
                                }
                                Spacer()
                            } else {
                                Spacer()
                                Text(NovelReaderCopy.twoColumnLabel)
                                    .font(NovelTypography.swiftUIFont(size: 11, family: fontFamily, bold: false))
                                    .foregroundStyle(theme.secondaryTextColor.opacity(0.6))
                            }
                        }
                        .padding(.leading, isTwoColumn ? (isLeftHalf ? metrics.safeLeadingInset + hPad : 24) : metrics.safeLeadingInset + hPad)
                        .padding(.trailing, isTwoColumn ? (isLeftHalf ? 24 : metrics.safeTrailingInset + hPad) : metrics.safeTrailingInset + hPad)
                        .frame(maxWidth: isTwoColumn ? 640 : 740, maxHeight: .infinity, alignment: .center)
                        .frame(maxWidth: .infinity, alignment: isTwoColumn ? (isLeftHalf ? .trailing : .leading) : .center)
                    } else {
                        Color.clear
                    }
                }
                .frame(height: metrics.headerBandHeight)
            }
            .frame(height: metrics.topInset)

            // Main page prose column
            Group {
                if let page {
                    pageColumnBody(page: page)
                        .frame(width: metrics.usableWidth, alignment: .topLeading)
                        .padding(.leading, isTwoColumn ? (isLeftHalf ? metrics.safeLeadingInset + hPad : 24) : metrics.safeLeadingInset)
                        .padding(.trailing, isTwoColumn ? (isLeftHalf ? 24 : metrics.safeTrailingInset + hPad) : metrics.safeTrailingInset)
                        .frame(maxWidth: isTwoColumn ? 640 : .infinity, maxHeight: .infinity, alignment: isTwoColumn ? (isLeftHalf ? .topTrailing : .topLeading) : .top)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTwoColumn ? (isLeftHalf ? .topTrailing : .topLeading) : .top)
                } else if isTwoColumn && !isLeftHalf {
                    VStack(alignment: .leading, spacing: 14) {
                        Spacer(minLength: 24)
                        Text(novelReaderL10n("novel_the_end", fallback: "全篇完"))
                            .font(NovelTypography.swiftUIFont(size: 13, family: fontFamily, bold: false))
                            .foregroundStyle(theme.secondaryTextColor)
                            .frame(maxWidth: .infinity, alignment: .center)
                        if let nav = seriesNavigation, (nav.prevNovel != nil || nav.nextNovel != nil) {
                            endingNavigationCard(nav)
                        }
                        endingCommentsButton
                        Spacer()
                    }
                    .padding(.leading, 24)
                    .padding(.trailing, metrics.safeTrailingInset + hPad)
                    .frame(maxWidth: 640, maxHeight: .infinity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
            }

            // Full-bleed bottom footer band containing page number / status info + bottom safe-area inset
            VStack(spacing: 0) {
                HStack {
                    if isTwoColumn {
                        if isLeftHalf {
                            Text(NovelReaderCopy.singlePageLabel(slotIndex + 1))
                                .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                                .foregroundStyle(theme.secondaryTextColor.opacity(0.72))
                            Spacer()
                        } else {
                            Spacer()
                            if page != nil {
                                let label = NovelReaderCopy.singlePageLabel(slotIndex + 1)
                                if chromeHidden && showImmersiveStatusBar {
                                    NovelImmersiveStatusInfoView(
                                        fontFamily: fontFamily,
                                        textColor: theme.secondaryTextColor.opacity(0.72),
                                        trailingText: label,
                                        isLive: isLivePage
                                    )
                                } else {
                                    Text(label)
                                        .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                                        .foregroundStyle(theme.secondaryTextColor.opacity(0.72))
                                }
                            } else {
                                NovelPagedFooterTotalPagesView(
                                    pageIndexZeroBased: slotIndex,
                                    isTwoColumnBlankEnding: true,
                                    fontFamily: fontFamily,
                                    textColor: theme.secondaryTextColor.opacity(0.72),
                                    chromeHidden: chromeHidden,
                                    showImmersiveStatusBar: showImmersiveStatusBar,
                                    isLivePage: isLivePage,
                                    totalPagesBox: totalPagesBox
                                )
                            }
                        }
                    } else {
                        NovelPagedFooterTotalPagesView(
                            pageIndexZeroBased: page?.id ?? slotIndex,
                            isTwoColumnBlankEnding: false,
                            fontFamily: fontFamily,
                            textColor: theme.secondaryTextColor.opacity(0.72),
                            chromeHidden: chromeHidden,
                            showImmersiveStatusBar: showImmersiveStatusBar,
                            isLivePage: isLivePage,
                            totalPagesBox: totalPagesBox
                        )
                    }
                }
                .padding(.leading, isTwoColumn ? (isLeftHalf ? metrics.safeLeadingInset + hPad : 24) : metrics.safeLeadingInset + hPad)
                .padding(.trailing, isTwoColumn ? (isLeftHalf ? 24 : metrics.safeTrailingInset + hPad) : metrics.safeTrailingInset + hPad)
                .frame(maxWidth: isTwoColumn ? 640 : 740)
                .frame(maxWidth: .infinity, alignment: isTwoColumn ? (isLeftHalf ? .trailing : .leading) : .center)
                .frame(height: metrics.bottomFooterHeight, alignment: .center)

                Color.clear.frame(height: metrics.safeBottomInset)
            }
            .frame(height: metrics.bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.backgroundColor)
        .overlay(alignment: isLeftHalf ? .trailing : .leading) {
            if isTwoColumn {
                HStack(spacing: 0) {
                    if !isLeftHalf {
                        Rectangle()
                            .fill(theme.secondaryTextColor.opacity(0.18))
                            .frame(width: 0.75)
                    }
                    LinearGradient(
                        colors: isLeftHalf
                            ? [.clear, Color.black.opacity(isDarkSurface ? 0.16 : 0.045)]
                            : [Color.black.opacity(isDarkSurface ? 0.16 : 0.045), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 10)
                }
                .allowsHitTesting(false)
            }
        }
        .environment(\.colorScheme, isDarkSurface ? .dark : .light)
    }

    @ViewBuilder
    private func pageColumnBody(page: NovelRenderedPage) -> some View {
        let needsEndingFallbackScroll = isFinalPage
            && (page.hasImage || (page.estimatedUsedHeight + 165) > metrics.usableHeight)

        let stack = VStack(alignment: .leading, spacing: metrics.sliceSpacing) {
            if page.id == 0, let novel {
                bookTitleHeader(novel: novel)
            }
            ForEach(page.slices) { slice in
                sliceRow(slice)
            }
            if isFinalPage {
                if let nav = seriesNavigation, (nav.prevNovel != nil || nav.nextNovel != nil) {
                    endingNavigationCard(nav)
                        .padding(.top, 8)
                }
                endingCommentsButton
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, metrics.columnVerticalPadding)
        .frame(width: metrics.usableWidth, alignment: .topLeading)

        if needsEndingFallbackScroll {
            ScrollView(.vertical, showsIndicators: false) {
                stack
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            stack
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        }
    }

    private func bookTitleHeader(novel: PixivNovel) -> some View {
        let translated = showTranslation ? translatedTitle : nil
        return VStack(alignment: .leading, spacing: 6) {
            Text(translated ?? novel.title)
                .font(NovelTypography.swiftUIFont(size: min(26, fontSize + 5), family: fontFamily, bold: true))
                .foregroundStyle(theme.primaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showTranslation && isBilingualMode,
               let tr = translated,
               tr.trimmingCharacters(in: .whitespacesAndNewlines) != novel.title.trimmingCharacters(in: .whitespacesAndNewlines) {
                Text(novel.title)
                    .font(NovelTypography.swiftUIFont(size: max(12, fontSize - 1.5), family: fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(novel.user.name)
                .font(NovelTypography.swiftUIFont(size: max(12.5, fontSize - 3.5), family: fontFamily, bold: false))
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle()
                .fill(theme.secondaryTextColor.opacity(0.22))
                .frame(height: 0.5)
                .padding(.top, 6)
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func sliceRow(_ slice: NovelPageSlice) -> some View {
        switch slice {
        case let .chapter(_, _, title, translatedTitle, _):
            // Render strictly from the paginated slice's measured translation so headers never expand ahead of repagination.
            let liveTranslated = showTranslation ? translatedTitle : nil
            let displayTitle = liveTranslated ?? title
            VStack(alignment: .leading, spacing: 6) {
                Text(displayTitle)
                    .font(NovelTypography.swiftUIFont(size: min(26, fontSize + 4), family: fontFamily, bold: true))
                    .foregroundStyle(theme.primaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showTranslation && isBilingualMode,
                   let tr = liveTranslated,
                   tr.trimmingCharacters(in: .whitespacesAndNewlines) != title.trimmingCharacters(in: .whitespacesAndNewlines) {
                    Text(title)
                        .font(NovelTypography.swiftUIFont(size: max(12, fontSize - 2), family: fontFamily, bold: false))
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle()
                    .fill(Color.accentColor.opacity(0.35))
                    .frame(width: 44, height: 2.5)
                    .clipShape(Capsule())
            }
            .padding(.top, 10)

        case let .proseSlice(sliceID, sourceBlockID, text, originalText, translatedText, _, _, _, _, attributedSlice, measuredHeight):
            let liveTranslation = showTranslation
                ? (translatedBlocks[sourceBlockID] ?? translatedText)
                : nil
            NovelPagedProseSliceRow(
                novelId: novelId,
                paginationRevision: paginationRevision,
                sliceID: sliceID,
                sourceBlockID: sourceBlockID,
                displayText: text,
                attributedSlice: attributedSlice,
                measuredHeight: measuredHeight,
                usableWidth: metrics.usableWidth,
                bilingualPairs: nil,
                originalBlockText: originalText,
                liveTranslatedBlockText: liveTranslation,
                isRetranslating: retranslatingBlockIDs.contains(sourceBlockID),
                canRetranslate: TranslationService.shared.canTranslate,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                paragraphSpacing: paragraphSpacing,
                fontFamily: fontFamily,
                isBoldText: isBoldText,
                isJustifiedText: isJustifiedText,
                firstLineIndent: firstLineIndent,
                fontRevision: fontRevision,
                theme: theme,
                onTapLink: onTapLink,
                onRetranslate: { onRetranslate(sourceBlockID, originalText) }
            )

        case let .bilingualProseSlice(sliceID, sourceBlockID, pairs, originalText, translatedText, _):
            let liveTranslation = showTranslation
                ? (translatedBlocks[sourceBlockID] ?? translatedText)
                : translatedText
            NovelPagedProseSliceRow(
                novelId: novelId,
                paginationRevision: paginationRevision,
                sliceID: sliceID,
                sourceBlockID: sourceBlockID,
                displayText: "",
                attributedSlice: nil,
                measuredHeight: 0,
                usableWidth: metrics.usableWidth,
                bilingualPairs: pairs,
                originalBlockText: originalText,
                liveTranslatedBlockText: liveTranslation,
                isRetranslating: retranslatingBlockIDs.contains(sourceBlockID),
                canRetranslate: TranslationService.shared.canTranslate,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                paragraphSpacing: paragraphSpacing,
                fontFamily: fontFamily,
                isBoldText: isBoldText,
                isJustifiedText: isJustifiedText,
                firstLineIndent: firstLineIndent,
                fontRevision: fontRevision,
                theme: theme,
                onTapLink: onTapLink,
                onRetranslate: { onRetranslate(sourceBlockID, originalText) }
            )

        case let .pixivImage(_, _, illustId, _, previewURL):
            let imgMaxH = metrics.imageMaxRenderHeight
            Button {
                onOpenArtwork(illustId)
            } label: {
                VStack(alignment: .center, spacing: 8) {
                    NovelAsyncImageView(
                        source: previewURL,
                        contentMode: .fit,
                        cornerRadius: 14,
                        placeholderMinHeight: min(140, imgMaxH)
                    )
                    .frame(maxHeight: imgMaxH)
                    HStack(spacing: 10) {
                        Label(NovelReaderCopy.illustLabel(illustId), systemImage: "photo")
                        Text("·")
                        Text(NovelReaderCopy.tapToViewArtwork)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                }
                .padding(10)
                .frame(maxHeight: metrics.imageCardReservedHeight)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(theme.surfaceColor)
                )
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .center)

        case let .uploadedImage(_, _, _, url):
            let imgMaxH = metrics.imageMaxRenderHeight
            VStack(alignment: .trailing, spacing: 6) {
                NovelAsyncImageView(
                    source: url,
                    contentMode: .fit,
                    cornerRadius: 14,
                    placeholderMinHeight: min(140, imgMaxH)
                )
                .frame(maxHeight: imgMaxH)
                .contextMenu {
                    Button {
                        onSaveUploadedImage(url)
                    } label: {
                        Label(NovelReaderCopy.saveImage, systemImage: "square.and.arrow.down")
                    }
                }
                Button {
                    onSaveUploadedImage(url)
                } label: {
                    Label(NovelReaderCopy.saveImage, systemImage: "arrow.down.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(10)
            .frame(maxHeight: metrics.imageCardReservedHeight)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(theme.surfaceColor)
            )
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func endingNavigationCard(_ nav: PixivNovelSeriesNavigation) -> some View {
        NovelSeriesNavCardView(
            nav: nav,
            showTranslation: showTranslation,
            cardSurfaceColor: theme.surfaceColor,
            onOpenNovel: onOpenNovel
        )
    }

    private var endingCommentsButton: some View {
        Button(action: onOpenComments) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right")
                Text(novelReaderL10nFormat("novel_view_comments_count_format", fallback: "查看评论 (%d)", novel?.totalComments ?? 0))
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}

/// Screen-fitted paged prose slice view backed by pixel-identical CoreText measurement & `CTFrameDraw` rendering.
/// Renders pre-formatted single-language slices, bilingual pair slices, or rich ruby/link slices
/// with 0% `...` truncation and 0% vertical half-line clipping, while preserving the full block-level
/// long-press context menu (retranslate & copy original / translation / bilingual).
private struct NovelPagedProseSliceRow: View, Equatable {
    let novelId: Int
    let paginationRevision: Int
    let sliceID: String
    let sourceBlockID: Int
    let displayText: String
    let attributedSlice: NSAttributedString?
    let measuredHeight: CGFloat
    let usableWidth: CGFloat
    let bilingualPairs: [NovelBilingualPair]?
    let originalBlockText: String
    let liveTranslatedBlockText: String?
    let isRetranslating: Bool
    let canRetranslate: Bool
    let fontSize: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let fontFamily: String
    let isBoldText: Bool
    let isJustifiedText: Bool
    let firstLineIndent: Bool
    let fontRevision: Int
    let theme: NovelReaderTheme
    let onTapLink: (URL) -> Void
    let onRetranslate: () -> Void

    static func == (lhs: NovelPagedProseSliceRow, rhs: NovelPagedProseSliceRow) -> Bool {
        lhs.novelId == rhs.novelId
            && lhs.paginationRevision == rhs.paginationRevision
            && lhs.sliceID == rhs.sliceID
            && lhs.sourceBlockID == rhs.sourceBlockID
            && lhs.displayText == rhs.displayText
            && lhs.attributedSlice == rhs.attributedSlice
            && abs(lhs.measuredHeight - rhs.measuredHeight) < 0.5
            && abs(lhs.usableWidth - rhs.usableWidth) < 0.5
            && lhs.bilingualPairs == rhs.bilingualPairs
            && lhs.originalBlockText == rhs.originalBlockText
            && lhs.liveTranslatedBlockText == rhs.liveTranslatedBlockText
            && lhs.isRetranslating == rhs.isRetranslating
            && lhs.canRetranslate == rhs.canRetranslate
            && lhs.fontSize == rhs.fontSize
            && lhs.lineSpacing == rhs.lineSpacing
            && lhs.paragraphSpacing == rhs.paragraphSpacing
            && lhs.fontFamily == rhs.fontFamily
            && lhs.isBoldText == rhs.isBoldText
            && lhs.isJustifiedText == rhs.isJustifiedText
            && lhs.firstLineIndent == rhs.firstLineIndent
            && lhs.fontRevision == rhs.fontRevision
            && lhs.theme == rhs.theme
    }

    private var trimmedTranslation: String? {
        guard let raw = liveTranslatedBlockText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private func formattedBilingualCopy(translated: String) -> String {
        let pairs = NovelProseBlockRow.bilingualPairs(translated: translated, original: originalBlockText)
        if !pairs.isEmpty {
            return pairs.map { pair in
                pair.translated == pair.original
                    ? pair.translated
                    : "\(pair.translated)\n\(pair.original)"
            }.joined(separator: "\n\n")
        }
        let cleanTrans = NovelTypography.formatProse(translated, firstLineIndent: false)
        let cleanOrig = NovelTypography.formatProse(originalBlockText, firstLineIndent: false)
        return cleanTrans == cleanOrig ? cleanTrans : "\(cleanTrans)\n\(cleanOrig)"
    }

    private func makeSingleParagraphMenuHandler() -> NovelCoreTextParagraphMenuHandler {
        let currentTheme = theme
        let origBlock = originalBlockText
        let transBlock = trimmedTranslation
        let allowRetranslate = canRetranslate
        let retranslating = isRetranslating
        let retranslateAction = onRetranslate
        return NovelCoreTextParagraphMenuHandler(
            backgroundColor: { currentTheme.backgroundUIColor },
            interfaceStyle: currentTheme.uiUserInterfaceStyle,
            makeMenu: { paragraphText in
                NovelProseMenuBuilder.makeUIMenu(
                    touchedParagraph: paragraphText,
                    originalBlockText: origBlock,
                    translatedBlockText: transBlock,
                    canRetranslate: allowRetranslate,
                    isRetranslating: retranslating,
                    onRetranslate: retranslateAction
                )
            },
            onInteractionTriggered: {
                NovelProseMenuCoordinator.markLongPressTriggered()
            }
        )
    }

    @ViewBuilder
    private func renderCoreTextSlice(
        attributed: NSAttributedString,
        width: CGFloat,
        height: CGFloat,
        keyTag: String,
        allowLinks: Bool,
        paragraphMenuHandler: NovelCoreTextParagraphMenuHandler? = nil
    ) -> some View {
        let safeW = max(60, floor(width))
        let safeH = height > 0 ? height : NovelCoreTextEngine.measureHeight(attributed: attributed, width: safeW)
        let fingerprint = NovelTypography.stableTextFingerprint(attributed.string)
        let key = "\(novelId)|\(paginationRevision)|\(sliceID)|\(keyTag)|\(Int(safeW))|\(Int(fontSize * 10))|\(Int(lineSpacing * 100))|\(Int(paragraphSpacing * 10))|\(fontFamily)|\(isBoldText ? 1 : 0)|\(isJustifiedText ? 1 : 0)|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)|\(fingerprint)"
        NovelCoreTextSliceView(
            contentKey: key,
            attributedText: attributed,
            preferredWidth: safeW,
            premeasuredHeight: safeH,
            onTapLink: allowLinks ? onTapLink : nil,
            paragraphMenuHandler: paragraphMenuHandler
        )
        .frame(width: safeW, height: max(1, safeH), alignment: .topLeading)
    }

    @ViewBuilder
    private var sliceContent: some View {
        let extraLineSpacing = CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15))
        let paraGap = CGFloat(min(max(paragraphSpacing, 0), 28))

        if let pairs = bilingualPairs, !pairs.isEmpty {
            let origFontSize = max(12.0, fontSize - 2.0)
            let origLineSpacing = CGFloat(origFontSize) * CGFloat(max(0.12, lineSpacing - 1.2))
            let origWidth = max(60, usableWidth - 10)
            VStack(alignment: .leading, spacing: max(8, paraGap + 2)) {
                ForEach(pairs) { pair in
                    let pairTransClean = NovelTypography.formatProse(pair.translated, firstLineIndent: false)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let pairOrigClean = NovelTypography.formatProse(pair.original, firstLineIndent: false)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let pairBilingualCopy: String? = {
                        guard !pairTransClean.isEmpty else { return nil }
                        if pairOrigClean.isEmpty || pairTransClean == pairOrigClean {
                            return pairTransClean
                        }
                        return "\(pairTransClean)\n\(pairOrigClean)"
                    }()
                    VStack(alignment: .leading, spacing: 5) {
                        if !pair.translated.isEmpty {
                            let tAttr = pair.translatedAttributed ?? NovelTypography.buildPlainAttributedProse(
                                text: pair.translated,
                                fontSize: fontSize,
                                lineSpacing: lineSpacing,
                                extraLineSpacingOverride: extraLineSpacing,
                                paragraphSpacing: paraGap,
                                fontFamily: fontFamily,
                                bold: isBoldText,
                                justified: isJustifiedText,
                                textColor: theme.primaryUITextColor
                            )
                            renderCoreTextSlice(
                                attributed: tAttr,
                                width: usableWidth,
                                height: pair.translatedHeight,
                                keyTag: "pt-\(pair.id)",
                                allowLinks: false
                            )
                        }
                        if !pair.original.isEmpty {
                            let oAttr = pair.originalAttributed ?? NovelTypography.buildPlainAttributedProse(
                                text: pair.original,
                                fontSize: origFontSize,
                                lineSpacing: lineSpacing,
                                extraLineSpacingOverride: origLineSpacing,
                                paragraphSpacing: paraGap,
                                fontFamily: fontFamily,
                                bold: false,
                                justified: isJustifiedText,
                                textColor: theme.secondaryUITextColor
                            )
                            renderCoreTextSlice(
                                attributed: oAttr,
                                width: origWidth,
                                height: pair.originalHeight,
                                keyTag: "po-\(pair.id)",
                                allowLinks: true
                            )
                            .padding(.leading, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(theme.secondaryTextColor.opacity(theme == .night ? 0.075 : 0.04))
                            )
                            .overlay(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(Color.accentColor.opacity(theme == .night ? 0.48 : 0.38))
                                    .frame(width: 2.5)
                                    .padding(.vertical, 2)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .modifier(
                        NovelProseActionMenuModifier(
                            excerptText: pairTransClean.isEmpty ? pairOrigClean : pairTransClean,
                            secondaryExcerptText: (pairOrigClean.isEmpty || pairOrigClean == pairTransClean) ? nil : pairOrigClean,
                            originalText: pairOrigClean.isEmpty ? originalBlockText : pairOrigClean,
                            translatedText: pairTransClean.isEmpty ? nil : pairTransClean,
                            bilingualCopyText: pairBilingualCopy,
                            theme: theme,
                            fontFamily: fontFamily,
                            fontSize: fontSize,
                            canRetranslate: canRetranslate,
                            isRetranslating: isRetranslating,
                            onRetranslate: onRetranslate
                        )
                    )
                }
            }
        } else if let attributedSlice {
            renderCoreTextSlice(
                attributed: attributedSlice,
                width: usableWidth,
                height: measuredHeight,
                keyTag: "ct",
                allowLinks: true,
                paragraphMenuHandler: makeSingleParagraphMenuHandler()
            )
        } else {
            let fallbackAttr = NovelTypography.buildPlainAttributedProse(
                text: displayText,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                extraLineSpacingOverride: extraLineSpacing,
                paragraphSpacing: paraGap,
                fontFamily: fontFamily,
                bold: isBoldText,
                justified: isJustifiedText,
                textColor: theme.primaryUITextColor
            )
            renderCoreTextSlice(
                attributed: fallbackAttr,
                width: usableWidth,
                height: measuredHeight,
                keyTag: "pl",
                allowLinks: false,
                paragraphMenuHandler: makeSingleParagraphMenuHandler()
            )
        }
    }

    var body: some View {
        sliceContent
            .opacity(isRetranslating ? 0.72 : 1.0)
            .overlay(alignment: .topTrailing) {
                if isRetranslating {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(Color.accentColor)
                        Text(novelReaderL10n("novel_retranslating_badge", fallback: "重译中…"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.surfaceColor.opacity(0.92), in: Capsule())
                    .allowsHitTesting(false)
                }
            }
    }
}

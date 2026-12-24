import CoreText
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Alice in Wonderland Live Reader Preview Viewport
// 用户决策：偏好设置「小说阅读设置」顶部展示实时阅读效果视口（含背景、字体、双语、翻译、翻页动效），示例文本采用《爱丽丝梦游仙境》开篇数句。

private enum NovelPreviewDisplayMode: Int, CaseIterable {
    case original = 0
    case translated = 1
    case bilingual = 2

    var title: String {
        switch self {
        case .original: return novelSettingsL10n("novel_preview_original", fallback: "原文")
        case .translated: return novelSettingsL10n("novel_preview_translated", fallback: "译文")
        case .bilingual: return novelSettingsL10n("novel_preview_bilingual", fallback: "双语")
        }
    }
}

private struct AlicePreviewParagraph: Identifiable {
    let id: Int
    let originalRaw: String
    let originalPlain: String
    let translated: String

    var parsedSegments: [NovelParsedSegment] {
        NovelMarkupParser.parseSegments(text: originalRaw, images: [:], illusts: [:])
    }
}

/// Original AI-drafted Japanese/Chinese preview excerpt translated directly from the
/// 1865 public-domain English text of *Alice's Adventures in Wonderland* by Lewis Carroll.
private enum AlicePreviewContent {
    static let originalTitle = "不思議の国のアリス"
    static let translatedTitle = "爱丽丝梦游仙境"
    static let originalChapter = "第一章　白兎の巣穴をどこまでも"
    static let translatedChapter = "第一章　掉进白兔洞"

    static let paragraphs: [AlicePreviewParagraph] = [
        AlicePreviewParagraph(
            id: 0,
            originalRaw: "川岸の斜面に腰をおろし、姉のそばで手持ち無沙汰にしていたアリスは、そろそろ退屈の極みに達していた。二度ほど姉の手元の書物を横目でのぞいてみたものの、挿絵ひとつ、台詞ひとつ見当たらない。「絵も会話も載っていない本に、いったい何の取り柄があるの？」――アリスは胸の内でつぶやいた。",
            originalPlain: "川岸の斜面に腰をおろし、姉のそばで手持ち無沙汰にしていたアリスは、そろそろ退屈の極みに達していた。二度ほど姉の手元の書物を横目でのぞいてみたものの、挿絵ひとつ、台詞ひとつ見当たらない。「絵も会話も載っていない本に、いったい何の取り柄があるの？」――アリスは胸の内でつぶやいた。",
            translated: "爱丽丝坐在河岸斜坡上，挨着姐姐百无聊赖，渐渐觉得无聊透顶。她偷偷瞥了一两眼姐姐捧着的书，可上面既没有插画，也没有对白。“一本既没插画又没对话的书，到底有什么可看的？”爱丽丝在心里嘀咕。"
        ),
        AlicePreviewParagraph(
            id: 1,
            originalRaw: "ちょうどその折、淡紅色の瞳をした一羽の白兎が、目の前をすれすれに駆け抜けたのである。それ自体にさほど[[rb:奇妙 > きみょう]]なところはなかった。ところが、その白兎がチョッキの内ポケットから[[rb:懐中時計 > かいちゅうどけい]]を抜き出して盤面を確かめ、一段と足を速めた瞬間、アリスは弾かれたように立ち上がった。",
            originalPlain: "ちょうどその折、淡紅色の瞳をした一羽の白兎が、目の前をすれすれに駆け抜けたのである。それ自体にさほど奇妙なところはなかった。ところが、その白兎がチョッキの内ポケットから懐中時計を抜き出して盤面を確かめ、一段と足を速めた瞬間、アリスは弾かれたように立ち上がった。",
            translated: "恰在此时，一只淡红眼眸的白兔贴着她身旁飞掠而过。光凭这一点还不算太稀奇；可当这只白兔竟从马甲内袋掏出怀表看了一眼、随即加快脚步奔去时，爱丽丝像被弹簧弹起般猛地站了起来。"
        ),
        AlicePreviewParagraph(
            id: 2,
            originalRaw: "抑えきれない[[rb:探求心 > たんきゅうしん]]に背中を押され、アリスは草地を突っ切って後を追い、生け垣の根元にぽっかり口を開けた巣穴へ兎がすべり込む姿をぎりぎり見届けた。次の瞬間、帰り道の算段など頭をよぎりもせず、アリスもまた同じ穴へと身を躍らせていた。",
            originalPlain: "抑えきれない探求心に背中を押され、アリスは草地を突っ切って後を追い、生け垣の根元にぽっかり口を開けた巣穴へ兎がすべり込む姿をぎりぎり見届けた。次の瞬間、帰り道の算段など頭をよぎりもせず、アリスもまた同じ穴へと身を躍らせていた。",
            translated: "在按捺不住的好奇心驱使下，爱丽丝穿过草地紧追不舍，勉强看见白兔钻进了树篱根部一个敞开的洞口。下一刻，她压根没顾上盘算怎么回来，便也跟着纵身跳了进去。"
        ),
    ]
}

// MARK: - Narrow-Viewport Pixel-Exact CoreText Preview Pagination Models
// 用户决策：小说阅读设置顶部展示区采用与正式阅读器同源的 CoreText 精确分页，窄高度下原文/译文/双语均无省略号截断与上下半行裁剪，且仿真/覆盖翻页铺满整个展示卡片。

private struct NovelPreviewBilingualPair: Identifiable, Equatable {
    let id: Int
    let translatedAttributed: NSAttributedString?
    let originalAttributed: NSAttributedString?
    let translatedHeight: CGFloat
    let originalHeight: CGFloat
}

private enum NovelPreviewSlice: Identifiable, Equatable {
    case chapter(id: String, primaryTitle: String, secondaryTitle: String?)
    case prose(id: String, attributed: NSAttributedString, height: CGFloat)
    case bilingual(id: String, pairs: [NovelPreviewBilingualPair])

    var id: String {
        switch self {
        case let .chapter(id, _, _),
             let .prose(id, _, _),
             let .bilingual(id, _):
            return id
        }
    }
}

private struct NovelPreviewPage: Identifiable, Equatable {
    let id: Int
    let slices: [NovelPreviewSlice]
}

private struct NovelPreviewLayoutMetrics: Equatable {
    let cardSize: CGSize
    let isTwoColumn: Bool
    let horizontalPadding: CGFloat
    let headerHeight: CGFloat
    let footerHeight: CGFloat
    let verticalPadding: CGFloat
    let sliceSpacing: CGFloat
    let usableWidth: CGFloat
    let usableHeight: CGFloat
}

private struct NovelPreviewPaginationSignature: Equatable {
    let widthPx: Int
    let heightPx: Int
    let isTwoColumn: Bool
    let previewMode: Int
    let fontSizeTenth: Int
    let lineSpacingHundredth: Int
    let paragraphSpacingTenth: Int
    let fontFamily: String
    let marginPreset: String
    let isBoldText: Bool
    let isJustifiedText: Bool
    let firstLineIndent: Bool
    let themeRaw: String
    let isDark: Bool
    let fontRevision: Int
}

// MARK: - Preferences -> 小说阅读设置 Page

struct NovelReaderSettingsView: View {
    @ObservedObject var model: MoreSettingsModel
    @StateObject private var store = NovelReaderAppearanceStore()
    @StateObject private var statusClockLease = NovelStatusClockLeaseHolder()
    @ObservedObject private var fontManager = NovelFontManager.shared
    @Environment(\.colorScheme) private var systemColorScheme

    @State private var previewMode: NovelPreviewDisplayMode = .bilingual
    @State private var previewPageIndex: Int = 0
    @State private var previewTurnProgress: CGFloat = 0
    @State private var isDraggingPreview = false
    @State private var inFlightPreviewDirection: Int = 0
    @State private var previewTurnToken: UInt64 = 0
    @State private var curlTurnRequest = NovelCurlTurnRequest()
    @State private var previewCardSize: CGSize = CGSize(
        width: UIDevice.current.isPadOrMac ? 600 : 358,
        height: UIDevice.current.isPadOrMac ? 286 : 244
    )
    @State private var cachedPreviewPages: [NovelPreviewPage] = []
    @State private var lastPreviewPaginationSignature: NovelPreviewPaginationSignature?

    private var isJapaneseAppLanguage: Bool {
        PixAPRuntime.shared.settings.language == .ja
    }

    // 用户决策：日语界面下隐藏爱丽丝预览窗的原文/译文/双语切换胶囊，直接展示日文原文排版预览。
    private var showsTranslationPreviewControls: Bool {
        !isJapaneseAppLanguage && TranslationService.shared.isFeatureAvailable
    }

    private var effectivePreviewDark: Bool {
        switch store.readerTheme {
        case .night: return true
        case .paper, .sepia, .sage: return false
        case .auto: return systemColorScheme == .dark
        }
    }

    private func previewTwoColumn(for width: CGFloat) -> Bool {
        store.readingMode == "paged_two_col" && UIDevice.current.isPadOrMac && width >= 540
    }

    private func previewStep(for width: CGFloat) -> Int {
        previewTwoColumn(for: width) ? 2 : 1
    }

    private func previewHorizontalPadding(isTwoColumn: Bool) -> CGFloat {
        let base = store.marginPreset.horizontalPadding(isPadOrMac: false)
        return isTwoColumn ? max(12, base * 0.72) : max(12, base * 0.85)
    }

    private func previewLayoutMetrics(for size: CGSize) -> NovelPreviewLayoutMetrics {
        let safeW = (size.width.isFinite && size.width > 120) ? size.width : max(240, previewCardSize.width)
        let safeH = (size.height.isFinite && size.height > 120) ? size.height : (UIDevice.current.isPadOrMac ? 286 : 244)
        let twoCol = previewTwoColumn(for: safeW)
        let hPad = previewHorizontalPadding(isTwoColumn: twoCol)
        let headerH: CGFloat = 42
        let footerH: CGFloat = 28
        let vPad: CGFloat = 4
        let sliceSpacing = max(4, CGFloat(store.paragraphSpacing))
        let usableWidth: CGFloat
        if twoCol {
            usableWidth = max(80, floor((safeW - hPad * 2 - 29) / 2.0))
        } else {
            usableWidth = max(100, floor(safeW - hPad * 2))
        }
        let usableHeight = max(60, floor(safeH - headerH - footerH - vPad * 2))
        return NovelPreviewLayoutMetrics(
            cardSize: CGSize(width: safeW, height: safeH),
            isTwoColumn: twoCol,
            horizontalPadding: hPad,
            headerHeight: headerH,
            footerHeight: footerH,
            verticalPadding: vPad,
            sliceSpacing: sliceSpacing,
            usableWidth: usableWidth,
            usableHeight: usableHeight
        )
    }

    private func makePreviewSignature(for size: CGSize, theme: NovelReaderTheme) -> NovelPreviewPaginationSignature {
        let safeW = (size.width.isFinite && size.width > 120) ? size.width : previewCardSize.width
        let safeH = (size.height.isFinite && size.height > 120) ? size.height : previewCardSize.height
        return NovelPreviewPaginationSignature(
            widthPx: Int(safeW.rounded()),
            heightPx: Int(safeH.rounded()),
            isTwoColumn: previewTwoColumn(for: safeW),
            previewMode: previewMode.rawValue,
            fontSizeTenth: Int((store.fontSize * 10).rounded()),
            lineSpacingHundredth: Int((store.lineSpacing * 100).rounded()),
            paragraphSpacingTenth: Int((store.paragraphSpacing * 10).rounded()),
            fontFamily: store.fontFamily,
            marginPreset: store.marginPreset.rawValue,
            isBoldText: store.isBoldText,
            isJustifiedText: store.isJustifiedText,
            firstLineIndent: store.firstLineIndent,
            themeRaw: theme.rawValue,
            isDark: effectivePreviewDark,
            fontRevision: fontManager.fontRevision
        )
    }

    private func computePreviewPages(metrics: NovelPreviewLayoutMetrics, theme: NovelReaderTheme) -> [NovelPreviewPage] {
        let usableWidth = metrics.usableWidth
        let usableHeight = metrics.usableHeight
        let sliceSpacing = metrics.sliceSpacing
        let paraSpacing = CGFloat(min(max(store.paragraphSpacing, 0), 28))

        let bodyFont = NovelTypography.font(
            size: store.fontSize,
            family: store.fontFamily,
            weight: store.isBoldText ? .semibold : .regular
        )
        let bodyExtraLineSpacing = CGFloat(store.fontSize) * CGFloat(max(0.15, store.lineSpacing - 1.15))
        let origFontSize = max(12.0, store.fontSize - 2.0)
        let origFont = NovelTypography.font(size: origFontSize, family: store.fontFamily, weight: .regular)
        let origExtraLineSpacing = CGFloat(origFontSize) * CGFloat(max(0.12, store.lineSpacing - 1.2))
        let origMeasureWidth = max(60, usableWidth - 10)

        var pages: [NovelPreviewPage] = []
        var currentSlices: [NovelPreviewSlice] = []
        var usedHeight: CGFloat = 0
        var serial = 0

        func commitPage() {
            guard !currentSlices.isEmpty else { return }
            pages.append(NovelPreviewPage(id: pages.count, slices: currentSlices))
            currentSlices.removeAll(keepingCapacity: true)
            usedHeight = 0
        }

        func appendSlice(_ slice: NovelPreviewSlice, height: CGFloat) {
            let gap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
            currentSlices.append(slice)
            usedHeight += gap + height
        }

        func skipLeadingNewlines(in nsText: NSString, from start: Int) -> Int {
            var idx = start
            while idx < nsText.length && nsText.character(at: idx) == 0x0A {
                idx += 1
            }
            return idx
        }

        // 1) Chapter heading (measured with exact CoreText height, never truncated with `...`)
        let headingSize = min(22.0, store.fontSize + 2.5)
        let chPrimaryTitle = previewMode == .original
            ? AlicePreviewContent.originalChapter
            : AlicePreviewContent.translatedChapter
        let chSecondaryTitle: String? = previewMode == .bilingual ? AlicePreviewContent.originalChapter : nil
        let chPrimaryFont = NovelTypography.font(size: headingSize, family: store.fontFamily, weight: .semibold)
        var chHeight = NovelCoreTextEngine.measurePlainTextHeight(chPrimaryTitle, font: chPrimaryFont, width: usableWidth)
        if let sec = chSecondaryTitle {
            let chSubFont = NovelTypography.font(size: max(11.0, store.fontSize - 3.0), family: store.fontFamily, weight: .regular)
            chHeight += 3 + NovelCoreTextEngine.measurePlainTextHeight(sec, font: chSubFont, width: usableWidth)
        }
        // Accent bar (2pt + 3pt spacing) + 2pt safety
        chHeight += 7
        serial += 1
        appendSlice(.chapter(id: "pch-\(serial)", primaryTitle: chPrimaryTitle, secondaryTitle: chSecondaryTitle), height: chHeight)

        // 2) Paginate all Alice paragraphs cleanly into narrow viewport bounds
        func paginateAttributed(_ fullAttr: NSAttributedString, clearContinuationIndent: Bool) {
            let nsText = fullAttr.string as NSString
            let totalLen = nsText.length
            guard totalLen > 0 else { return }
            let framesetter = CTFramesetterCreateWithAttributedString(fullAttr)
            var offset = 0
            while offset < totalLen {
                if currentSlices.isEmpty {
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    guard offset < totalLen else { break }
                }
                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                let remaining = usableHeight - usedHeight - topGap
                guard let fitted = NovelCoreTextEngine.nextFittedSlice(
                    framesetter: framesetter,
                    nsText: nsText,
                    offset: offset,
                    width: usableWidth,
                    maxHeight: remaining,
                    fallbackFont: bodyFont,
                    forceAtLeastOneLine: currentSlices.isEmpty
                ) else {
                    if !currentSlices.isEmpty {
                        commitPage()
                        continue
                    }
                    break
                }
                let start = offset
                let rawEnd = min(totalLen, start + fitted.length)
                let isContinuation = start > 0 && nsText.character(at: start - 1) != 0x0A
                var displayEnd = rawEnd
                while displayEnd > start && nsText.character(at: displayEnd - 1) == 0x0A {
                    displayEnd -= 1
                }
                if displayEnd > start {
                    let sub = NSMutableAttributedString(attributedString: fullAttr.attributedSubstring(from: NSRange(location: start, length: displayEnd - start)))
                    var didModifyIndent = false
                    if clearContinuationIndent && isContinuation && store.firstLineIndent {
                        let subNS = sub.string as NSString
                        let firstPara = subNS.paragraphRange(for: NSRange(location: 0, length: 0))
                        if let existingPara = sub.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
                           existingPara.firstLineHeadIndent > 0,
                           let copied = existingPara.mutableCopy() as? NSMutableParagraphStyle {
                            copied.firstLineHeadIndent = 0
                            sub.addAttribute(.paragraphStyle, value: copied, range: firstPara)
                            didModifyIndent = true
                        }
                    }
                    if !sub.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let exactH = (!didModifyIndent && (rawEnd - displayEnd) <= 1)
                            ? fitted.height
                            : NovelCoreTextEngine.measureHeight(attributed: sub, width: usableWidth)
                        serial += 1
                        appendSlice(.prose(id: "pp-\(serial)", attributed: sub, height: exactH), height: exactH)
                    }
                }
                offset = max(rawEnd, start + 1)
                if offset < totalLen {
                    if nsText.character(at: offset) == 0x0A { offset += 1 }
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    if offset < totalLen {
                        commitPage()
                    }
                }
            }
        }

        func paginateBilingualParagraph(_ para: AlicePreviewParagraph) {
            let tFormatted = NovelTypography.formatProse(para.translated, firstLineIndent: store.firstLineIndent)
            let oFormatted = NovelTypography.formatProse(para.originalPlain, firstLineIndent: false)
            let tFullAttr = NovelTypography.buildPlainAttributedProse(
                text: tFormatted,
                fontSize: store.fontSize,
                lineSpacing: store.lineSpacing,
                extraLineSpacingOverride: bodyExtraLineSpacing,
                paragraphSpacing: paraSpacing,
                fontFamily: store.fontFamily,
                bold: store.isBoldText,
                justified: store.isJustifiedText,
                textColor: theme.primaryUITextColor
            )
            let oFullAttr = NovelTypography.buildPlainAttributedProse(
                text: oFormatted,
                fontSize: origFontSize,
                lineSpacing: store.lineSpacing,
                extraLineSpacingOverride: origExtraLineSpacing,
                paragraphSpacing: paraSpacing,
                fontFamily: store.fontFamily,
                bold: false,
                justified: store.isJustifiedText,
                textColor: theme.secondaryUITextColor
            )
            let tNS = tFullAttr.string as NSString
            let oNS = oFullAttr.string as NSString
            let tFS = CTFramesetterCreateWithAttributedString(tFullAttr)
            let oFS = CTFramesetterCreateWithAttributedString(oFullAttr)

            var tOffset = 0
            var oOffset = 0
            while tOffset < tNS.length || oOffset < oNS.length {
                tOffset = skipLeadingNewlines(in: tNS, from: tOffset)
                oOffset = skipLeadingNewlines(in: oNS, from: oOffset)
                guard tOffset < tNS.length || oOffset < oNS.length else { break }

                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                let avail = usableHeight - usedHeight - topGap
                let hasT = tOffset < tNS.length
                let hasO = oOffset < oNS.length
                let minT = hasT ? NovelCoreTextEngine.firstLineMinHeight(framesetter: tFS, totalLength: tNS.length, offset: tOffset, width: usableWidth, fallbackFont: bodyFont) : 0
                let minO = hasO ? NovelCoreTextEngine.firstLineMinHeight(framesetter: oFS, totalLength: oNS.length, offset: oOffset, width: origMeasureWidth, fallbackFont: origFont) : 0

                var tAttrSlice: NSAttributedString? = nil
                var tUsedH: CGFloat = 0
                var oAttrSlice: NSAttributedString? = nil
                var oUsedH: CGFloat = 0

                if hasT && hasO {
                    if (minT + 5 + minO) <= avail {
                        let remTH = NovelCoreTextEngine.measureRemainingHeight(framesetter: tFS, totalLength: tNS.length, offset: tOffset, width: usableWidth)
                        let remOH = NovelCoreTextEngine.measureRemainingHeight(framesetter: oFS, totalLength: oNS.length, offset: oOffset, width: origMeasureWidth)
                        let idealOReserve = min(remOH, max(minO, floor((avail - 5) * 0.44)))
                        let maxTBudget = max(minT, avail - 5 - minO)
                        let tBudget = min(remTH, min(maxTBudget, max(minT, avail - 5 - idealOReserve)))
                        if let tFit = NovelCoreTextEngine.nextFittedSlice(
                            framesetter: tFS,
                            nsText: tNS,
                            offset: tOffset,
                            width: usableWidth,
                            maxHeight: tBudget,
                            fallbackFont: bodyFont,
                            forceAtLeastOneLine: true
                        ) {
                            let end = min(tNS.length, tOffset + tFit.length)
                            var trimEnd = end
                            while trimEnd > tOffset && tNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                            if trimEnd > tOffset {
                                let sub = tFullAttr.attributedSubstring(from: NSRange(location: tOffset, length: trimEnd - tOffset))
                                tAttrSlice = sub
                                tUsedH = (end - trimEnd) <= 1
                                    ? tFit.height
                                    : NovelCoreTextEngine.measureHeight(attributed: sub, width: usableWidth)
                            }
                            tOffset = max(end, tOffset + 1)
                        }

                        let oBudget = max(minO, avail - tUsedH - (tUsedH > 0 ? 5 : 0))
                        if let oFit = NovelCoreTextEngine.nextFittedSlice(
                            framesetter: oFS,
                            nsText: oNS,
                            offset: oOffset,
                            width: origMeasureWidth,
                            maxHeight: oBudget,
                            fallbackFont: origFont,
                            forceAtLeastOneLine: true
                        ) {
                            let end = min(oNS.length, oOffset + oFit.length)
                            var trimEnd = end
                            while trimEnd > oOffset && oNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                            if trimEnd > oOffset {
                                let sub = oFullAttr.attributedSubstring(from: NSRange(location: oOffset, length: trimEnd - oOffset))
                                oAttrSlice = sub
                                oUsedH = (end - trimEnd) <= 1
                                    ? oFit.height
                                    : NovelCoreTextEngine.measureHeight(attributed: sub, width: origMeasureWidth)
                            }
                            oOffset = max(end, oOffset + 1)
                        }
                    } else if !currentSlices.isEmpty {
                        commitPage()
                        continue
                    } else {
                        if let tFit = NovelCoreTextEngine.nextFittedSlice(
                            framesetter: tFS,
                            nsText: tNS,
                            offset: tOffset,
                            width: usableWidth,
                            maxHeight: avail,
                            fallbackFont: bodyFont,
                            forceAtLeastOneLine: true
                        ) {
                            let end = min(tNS.length, tOffset + tFit.length)
                            var trimEnd = end
                            while trimEnd > tOffset && tNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                            if trimEnd > tOffset {
                                let sub = tFullAttr.attributedSubstring(from: NSRange(location: tOffset, length: trimEnd - tOffset))
                                tAttrSlice = sub
                                tUsedH = (end - trimEnd) <= 1
                                    ? tFit.height
                                    : NovelCoreTextEngine.measureHeight(attributed: sub, width: usableWidth)
                            }
                            tOffset = max(end, tOffset + 1)
                        }
                    }
                } else if hasT {
                    if minT > avail && !currentSlices.isEmpty {
                        commitPage()
                        continue
                    }
                    if let tFit = NovelCoreTextEngine.nextFittedSlice(
                        framesetter: tFS,
                        nsText: tNS,
                        offset: tOffset,
                        width: usableWidth,
                        maxHeight: avail,
                        fallbackFont: bodyFont,
                        forceAtLeastOneLine: currentSlices.isEmpty
                    ) {
                        let end = min(tNS.length, tOffset + tFit.length)
                        var trimEnd = end
                        while trimEnd > tOffset && tNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                        if trimEnd > tOffset {
                            let sub = tFullAttr.attributedSubstring(from: NSRange(location: tOffset, length: trimEnd - tOffset))
                            tAttrSlice = sub
                            tUsedH = (end - trimEnd) <= 1
                                ? tFit.height
                                : NovelCoreTextEngine.measureHeight(attributed: sub, width: usableWidth)
                        }
                        tOffset = max(end, tOffset + 1)
                    } else if !currentSlices.isEmpty {
                        commitPage()
                        continue
                    }
                } else if hasO {
                    if minO > avail && !currentSlices.isEmpty {
                        commitPage()
                        continue
                    }
                    if let oFit = NovelCoreTextEngine.nextFittedSlice(
                        framesetter: oFS,
                        nsText: oNS,
                        offset: oOffset,
                        width: origMeasureWidth,
                        maxHeight: avail,
                        fallbackFont: origFont,
                        forceAtLeastOneLine: currentSlices.isEmpty
                    ) {
                        let end = min(oNS.length, oOffset + oFit.length)
                        var trimEnd = end
                        while trimEnd > oOffset && oNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                        if trimEnd > oOffset {
                            let sub = oFullAttr.attributedSubstring(from: NSRange(location: oOffset, length: trimEnd - oOffset))
                            oAttrSlice = sub
                            oUsedH = (end - trimEnd) <= 1
                                ? oFit.height
                                : NovelCoreTextEngine.measureHeight(attributed: sub, width: origMeasureWidth)
                        }
                        oOffset = max(end, oOffset + 1)
                    } else if !currentSlices.isEmpty {
                        commitPage()
                        continue
                    }
                }

                if tAttrSlice != nil || oAttrSlice != nil {
                    serial += 1
                    let pair = NovelPreviewBilingualPair(
                        id: serial,
                        translatedAttributed: tAttrSlice,
                        originalAttributed: oAttrSlice,
                        translatedHeight: tUsedH,
                        originalHeight: oUsedH
                    )
                    let addedH = tUsedH + (tAttrSlice != nil && oAttrSlice != nil ? 5 : 0) + oUsedH
                    appendSlice(.bilingual(id: "pb-\(serial)", pairs: [pair]), height: addedH)
                }

                if tOffset < tNS.length || oOffset < oNS.length {
                    commitPage()
                }
            }
        }

        for para in AlicePreviewContent.paragraphs {
            switch previewMode {
            case .original:
                let hasRuby = para.parsedSegments.contains {
                    if case .ruby = $0 { return true }
                    return false
                }
                if hasRuby {
                    let attr = NovelTypography.buildAttributedProse(
                        segments: para.parsedSegments,
                        fontSize: store.fontSize,
                        lineSpacing: store.lineSpacing,
                        paragraphSpacing: paraSpacing,
                        fontFamily: store.fontFamily,
                        bold: store.isBoldText,
                        firstLineIndent: store.firstLineIndent,
                        justified: store.isJustifiedText,
                        textColor: theme.primaryUITextColor,
                        secondaryColor: theme.secondaryUITextColor
                    )
                    paginateAttributed(attr, clearContinuationIndent: true)
                } else {
                    let formatted = NovelTypography.formatProse(para.originalPlain, firstLineIndent: store.firstLineIndent)
                    let attr = NovelTypography.buildPlainAttributedProse(
                        text: formatted,
                        fontSize: store.fontSize,
                        lineSpacing: store.lineSpacing,
                        extraLineSpacingOverride: bodyExtraLineSpacing,
                        paragraphSpacing: paraSpacing,
                        fontFamily: store.fontFamily,
                        bold: store.isBoldText,
                        justified: store.isJustifiedText,
                        textColor: theme.primaryUITextColor
                    )
                    paginateAttributed(attr, clearContinuationIndent: false)
                }

            case .translated:
                let formatted = NovelTypography.formatProse(para.translated, firstLineIndent: store.firstLineIndent)
                let attr = NovelTypography.buildPlainAttributedProse(
                    text: formatted,
                    fontSize: store.fontSize,
                    lineSpacing: store.lineSpacing,
                    extraLineSpacingOverride: bodyExtraLineSpacing,
                    paragraphSpacing: paraSpacing,
                    fontFamily: store.fontFamily,
                    bold: store.isBoldText,
                    justified: store.isJustifiedText,
                    textColor: theme.primaryUITextColor
                )
                paginateAttributed(attr, clearContinuationIndent: false)

            case .bilingual:
                paginateBilingualParagraph(para)
            }
        }
        commitPage()

        if pages.isEmpty {
            pages = [NovelPreviewPage(id: 0, slices: [])]
        }
        return pages
    }

    private func rebuildPreviewPagesIfNeeded(size: CGSize) {
        let theme = store.readerTheme
        let sig = makePreviewSignature(for: size, theme: theme)
        guard lastPreviewPaginationSignature != sig || cachedPreviewPages.isEmpty else { return }
        let metrics = previewLayoutMetrics(for: size)
        let built = computePreviewPages(metrics: metrics, theme: theme)
        lastPreviewPaginationSignature = sig
        cachedPreviewPages = built
        let step = metrics.isTwoColumn ? 2 : 1
        let maxStart = max(0, built.count - step)
        if previewPageIndex > maxStart {
            let clamped = min(max(0, previewPageIndex), max(0, built.count - 1))
            previewPageIndex = metrics.isTwoColumn ? (clamped - (clamped % 2)) : clamped
        }
    }

    // 用户决策：预览分页统一仅在状态变更回调中重建缓存，body 直接读取 cachedPreviewPages，杜绝滑块拖动单帧双算 CoreText 分页。
    private var displayedPreviewPages: [NovelPreviewPage] {
        cachedPreviewPages.isEmpty ? [NovelPreviewPage(id: 0, slices: [])] : cachedPreviewPages
    }

    private func resetPreviewTurnState() {
        inFlightPreviewDirection = 0
        isDraggingPreview = false
        previewTurnToken &+= 1
        previewTurnProgress = 0
    }

    private func flushPreviewInFlight(width: CGFloat, totalPages: Int) {
        guard inFlightPreviewDirection != 0 else { return }
        let dir = inFlightPreviewDirection
        let step = previewStep(for: width)
        inFlightPreviewDirection = 0
        previewTurnToken &+= 1
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            if dir > 0, previewPageIndex + step < totalPages {
                previewPageIndex += step
            } else if dir < 0, previewPageIndex > 0 {
                previewPageIndex = max(0, previewPageIndex - step)
            }
            previewTurnProgress = 0
        }
    }

    private func triggerPreviewTurn(
        direction: Int,
        width: CGFloat,
        totalPages: Int,
        velocityX: CGFloat = 0,
        fromDrag: Bool = false
    ) {
        let step = previewStep(for: width)
        if store.pageTurnStyle == .curl {
            curlTurnRequest = NovelCurlTurnRequest(token: curlTurnRequest.token &+ 1, direction: direction)
            return
        }
        flushPreviewInFlight(width: width, totalPages: totalPages)
        let allowed = direction > 0 ? (previewPageIndex + step < totalPages) : (previewPageIndex > 0)
        guard allowed else {
            withAnimation(NovelPageTurnTiming.snapBackAnimation(currentProgress: previewTurnProgress)) {
                previewTurnProgress = 0
            }
            return
        }
        if store.pageTurnStyle == .none {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                previewPageIndex = direction > 0
                    ? min(max(0, totalPages - 1), previewPageIndex + step)
                    : max(0, previewPageIndex - step)
                previewTurnProgress = 0
            }
            return
        }
        previewTurnToken &+= 1
        let token = previewTurnToken
        inFlightPreviewDirection = direction
        let target: CGFloat = direction > 0 ? -1.0 : 1.0
        let remaining = max(0, 1.0 - abs(previewTurnProgress))
        let anim: Animation = fromDrag
            ? NovelPageTurnTiming.releaseCommitAnimation(
                style: store.pageTurnStyle,
                remainingProgress: remaining,
                pageWidth: width,
                velocityX: velocityX
            )
            : (store.pageTurnStyle == .fade ? NovelPageTurnTiming.tapFadeCurve : NovelPageTurnTiming.tapSlideCurve)

        withAnimation(anim) {
            previewTurnProgress = target
        } completion: {
            guard previewTurnToken == token else { return }
            inFlightPreviewDirection = 0
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                previewPageIndex = direction > 0
                    ? min(max(0, totalPages - 1), previewPageIndex + step)
                    : max(0, previewPageIndex - step)
                previewTurnProgress = 0
            }
        }
    }

    var body: some View {
        let _ = model.settingsRevision
        let viewportHeight: CGFloat = UIDevice.current.isPadOrMac ? 286 : 244
        let currentSig = makePreviewSignature(for: previewCardSize, theme: store.readerTheme)

        VStack(spacing: 0) {
            // Pinned live Alice in Wonderland full-card edge-to-edge reader preview viewport
            previewCard
                .frame(height: viewportHeight)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 10)
                .frame(maxWidth: UIDevice.current.isPadOrMac ? 760 : .infinity)

            Divider()
                .opacity(0.45)

            ScrollView {
                NovelReaderAppearanceControls(
                    fontSize: $store.fontSize,
                    lineSpacing: $store.lineSpacing,
                    paragraphSpacing: $store.paragraphSpacing,
                    fontFamily: store.fontFamily,
                    readingMode: $store.readingMode,
                    pageTurnStyle: $store.pageTurnStyle,
                    readerTheme: $store.readerTheme,
                    marginPreset: $store.marginPreset,
                    isBoldText: $store.isBoldText,
                    isJustifiedText: $store.isJustifiedText,
                    firstLineIndent: $store.firstLineIndent,
                    keepScreenAwake: $store.keepScreenAwake,
                    showImmersiveStatusBar: $store.showImmersiveStatusBar,
                    isBilingualMode: store.isBilingualMode,
                    showBilingualToggle: showsTranslationPreviewControls,
                    bilingualAutoSplitLong: store.bilingualAutoSplitLongParagraphs,
                    onAdjustFontSize: { delta in
                        store.adjustFontSize(delta: delta)
                    },
                    onCommitFontSizeSlider: {
                        store.persist()
                    },
                    onSelectFont: { choice in
                        store.selectFont(choice)
                    },
                    onToggleBilingual: {
                        store.toggleBilingual()
                        if showsTranslationPreviewControls {
                            if store.isBilingualMode {
                                previewMode = .bilingual
                            } else if previewMode == .bilingual {
                                previewMode = .translated
                            }
                        } else {
                            previewMode = .original
                        }
                    },
                    onToggleBilingualAutoSplitLong: {
                        store.toggleBilingualAutoSplitLongParagraphs()
                    },
                    onChanged: { _ in
                        store.persist()
                    }
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: UIDevice.current.isPadOrMac ? 760 : .infinity)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(model.l10n("novel_reading_settings", fallback: "小说阅读设置"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings-page-novel_reader")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(novelSettingsL10n("novel_reset_defaults", fallback: "恢复默认")) {
                    store.resetTypographyDefaults()
                }
                .font(.system(size: 14, weight: .medium))
            }
        }
        .onAppear {
            store.syncFromSettings()
            fontManager.refreshInstalledChoices()
            fontManager.reactivatePersistedFontsIfNeeded()
            if !showsTranslationPreviewControls {
                previewMode = .original
            } else if store.isBilingualMode {
                previewMode = .bilingual
            } else if TranslationService.shared.canTranslate {
                previewMode = .translated
            } else {
                previewMode = .original
            }
            rebuildPreviewPagesIfNeeded(size: previewCardSize)
            statusClockLease.setActive(store.showImmersiveStatusBar)
        }
        .onDisappear {
            statusClockLease.release()
        }
        .onChange(of: store.showImmersiveStatusBar) { _, enabled in
            statusClockLease.setActive(enabled)
        }
        .onChange(of: currentSig) { _, _ in
            rebuildPreviewPagesIfNeeded(size: previewCardSize)
        }
        .onChange(of: model.settingsRevision) { _, _ in
            if !showsTranslationPreviewControls && previewMode != .original {
                resetPreviewTurnState()
                previewPageIndex = 0
                previewMode = .original
            }
        }
        .onChange(of: store.isBilingualMode) { _, bilingual in
            guard showsTranslationPreviewControls else {
                previewMode = .original
                return
            }
            if bilingual {
                previewMode = .bilingual
            } else if previewMode == .bilingual {
                previewMode = .translated
            }
        }
        .onChange(of: store.readingMode) { _, _ in
            resetPreviewTurnState()
            previewPageIndex = 0
        }
        .onChange(of: store.pageTurnStyle) { _, _ in
            resetPreviewTurnState()
        }
    }

    private var previewCard: some View {
        let theme = store.readerTheme
        let headerTitle = previewMode == .original
            ? AlicePreviewContent.originalTitle
            : AlicePreviewContent.translatedTitle

        return ZStack(alignment: .topTrailing) {
            // Full-card edge-to-edge reader canvas (Curl, Cover, Slide, Fade, None all turn the entire card!)
            GeometryReader { geo in
                let size = geo.size
                if size.width.isFinite && size.height.isFinite && size.width > 1 && size.height > 1 {
                    let metrics = previewLayoutMetrics(for: size)
                    if store.isPagedMode {
                        let pages = displayedPreviewPages
                        pagedPreviewBody(
                            size: size,
                            metrics: metrics,
                            pages: pages,
                            headerTitle: headerTitle,
                            theme: theme
                        )
                    } else {
                        scrollPreviewCard(
                            metrics: metrics,
                            headerTitle: headerTitle,
                            theme: theme
                        )
                    }
                } else {
                    theme.backgroundColor
                }
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                guard newSize.width.isFinite, newSize.height.isFinite, newSize.width > 100, newSize.height > 100 else { return }
                if abs(newSize.width - previewCardSize.width) > 1 || abs(newSize.height - previewCardSize.height) > 1 {
                    previewCardSize = newSize
                    rebuildPreviewPagesIfNeeded(size: newSize)
                }
            }

            // Floating Original / Translated / Bilingual switcher layered cleanly above the full-card canvas.
            // Hidden in Japanese UI where JP->JP translation preview is unnecessary.
            if showsTranslationPreviewControls {
                LiquidGlassSegmentedBar(
                    titles: NovelPreviewDisplayMode.allCases.map(\.title),
                    selectedIndex: Binding<Int>(
                        get: { previewMode.rawValue },
                        set: { idx in
                            guard let mode = NovelPreviewDisplayMode(rawValue: idx) else { return }
                            resetPreviewTurnState()
                            previewPageIndex = 0
                            previewMode = mode
                        }
                    ),
                    height: 28,
                    apportionsByContent: false,
                    horizontalItemPadding: 8,
                    fontSize: 11.5
                )
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: 28)
                .padding(.top, 7)
                .padding(.trailing, 10)
                .zIndex(10)
            }
        }
        .background(theme.backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    effectivePreviewDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                    lineWidth: 0.75
                )
        )
        .shadow(color: Color.black.opacity(effectivePreviewDark ? 0.25 : 0.06), radius: 10, y: 3)
        .environment(\.colorScheme, effectivePreviewDark ? .dark : .light)
    }

    private func scrollPreviewCard(
        metrics: NovelPreviewLayoutMetrics,
        headerTitle: String,
        theme: NovelReaderTheme
    ) -> some View {
        let hPad = previewHorizontalPadding(isTwoColumn: false)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(headerTitle)
                    .font(NovelTypography.swiftUIFont(size: 11.5, family: store.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: showsTranslationPreviewControls ? 136 : 8)
            }
            .padding(.horizontal, 14)
            .frame(height: metrics.headerHeight, alignment: .center)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: max(4, CGFloat(store.paragraphSpacing))) {
                    previewChapterHeading(
                        primaryTitle: previewMode == .original ? AlicePreviewContent.originalChapter : AlicePreviewContent.translatedChapter,
                        secondaryTitle: previewMode == .bilingual ? AlicePreviewContent.originalChapter : nil,
                        theme: theme
                    )
                    ForEach(AlicePreviewContent.paragraphs) { para in
                        previewParagraphView(para, theme: theme)
                    }
                }
                .padding(.horizontal, hPad)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipped()

            HStack(spacing: 8) {
                Text(novelSettingsL10n("novel_preview_scroll_mode", fallback: "上下滚动模式"))
                    .font(NovelTypography.swiftUIFont(size: 11, family: store.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if store.showImmersiveStatusBar {
                    NovelImmersiveStatusInfoView(
                        fontFamily: store.fontFamily,
                        textColor: theme.secondaryTextColor.opacity(0.75)
                    )
                } else {
                    Text(novelSettingsL10n("novel_preview_scroll_hint", fallback: "可上下滑动预览排版"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.secondaryTextColor.opacity(0.65))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: metrics.footerHeight, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.backgroundColor)
    }

    private func previewCurlContentVersion(size: CGSize, theme: NovelReaderTheme) -> Int {
        var hasher = Hasher()
        hasher.combine(Int(size.width.rounded()))
        hasher.combine(Int(size.height.rounded()))
        hasher.combine(previewMode.rawValue)
        hasher.combine(store.fontSize)
        hasher.combine(store.lineSpacing)
        hasher.combine(store.paragraphSpacing)
        hasher.combine(store.fontFamily)
        hasher.combine(store.marginPreset.rawValue)
        hasher.combine(store.isBoldText)
        hasher.combine(store.isJustifiedText)
        hasher.combine(store.firstLineIndent)
        hasher.combine(store.showImmersiveStatusBar)
        hasher.combine(store.pageTurnStyle.rawValue)
        hasher.combine(theme.rawValue)
        hasher.combine(effectivePreviewDark)
        hasher.combine(fontManager.fontRevision)
        return hasher.finalize()
    }

    @ViewBuilder
    private func pagedPreviewBody(
        size: CGSize,
        metrics: NovelPreviewLayoutMetrics,
        pages: [NovelPreviewPage],
        headerTitle: String,
        theme: NovelReaderTheme
    ) -> some View {
        let isTwoColumn = metrics.isTwoColumn
        let totalPages = max(1, pages.count)
        let w = max(size.width, 1)
        let step = isTwoColumn ? 2 : 1
        let safeCurrent = min(max(0, previewPageIndex), max(0, totalPages - 1))
        let alignedCurrent = isTwoColumn ? (safeCurrent - (safeCurrent % 2)) : safeCurrent
        let prevIdx = max(0, alignedCurrent - step)
        let nextIdx = alignedCurrent + step
        let canPrev = alignedCurrent > 0
        let canNext = nextIdx < totalPages

        if store.pageTurnStyle == .curl {
            let version = previewCurlContentVersion(size: size, theme: theme)
            let isDarkSnapshot = effectivePreviewDark
            let fontSizeSnapshot = store.fontSize
            let fontFamilySnapshot = store.fontFamily
            let showStatusSnapshot = store.showImmersiveStatusBar
            let pageTurnTitleSnapshot = store.pageTurnStyle.title
            let fontRevSnapshot = fontManager.fontRevision

            NovelPageCurlView(
                currentPageIndex: alignedCurrent,
                totalPages: totalPages,
                isTwoColumn: isTwoColumn,
                theme: theme,
                contentVersion: version,
                turnRequest: curlTurnRequest,
                allowsTapZones: true,
                leftTapRatio: 0.32,
                rightTapRatio: 0.68,
                onCommitPageIndex: { idx in
                    previewPageIndex = idx
                },
                onCenterTap: {
                    if alignedCurrent + step < totalPages {
                        curlTurnRequest = NovelCurlTurnRequest(token: curlTurnRequest.token &+ 1, direction: 1)
                    } else if alignedCurrent > 0 {
                        curlTurnRequest = NovelCurlTurnRequest(token: curlTurnRequest.token &+ 1, direction: -1)
                    }
                },
                pageBuilder: { slotIdx in
                    NovelPreviewCurlPageSnapshotView(
                        slotIndex: slotIdx,
                        pages: pages,
                        totalPages: totalPages,
                        metrics: metrics,
                        headerTitle: headerTitle,
                        reservesModePillSpace: showsTranslationPreviewControls,
                        pageTurnStyleTitle: pageTurnTitleSnapshot,
                        fontSize: fontSizeSnapshot,
                        fontFamily: fontFamilySnapshot,
                        showImmersiveStatusBar: showStatusSnapshot,
                        isLivePage: true,
                        theme: theme,
                        isDarkSurface: isDarkSnapshot,
                        fontRevision: fontRevSnapshot,
                        contentVersion: version
                    )
                }
            )
            .id(isTwoColumn)
            .frame(width: size.width, height: size.height)
        } else {
            let p = previewTurnProgress
            ZStack {
                switch store.pageTurnStyle {
                case .cover:
                    if canNext {
                        let f = p < 0 ? min(1, -p) : 0
                        previewFullSpreadPage(
                            startIndex: nextIdx,
                            pages: pages,
                            metrics: metrics,
                            headerTitle: headerTitle,
                            theme: theme,
                            isLive: false
                        )
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                        .overlay(
                            Color.black.opacity(p < 0 ? (1.0 - Double(f)) * (effectivePreviewDark ? 0.20 : 0.09) : 0)
                                .allowsHitTesting(false)
                        )
                        .zIndex(0)
                    }

                    previewFullSpreadPage(
                        startIndex: alignedCurrent,
                        pages: pages,
                        metrics: metrics,
                        headerTitle: headerTitle,
                        theme: theme,
                        isLive: true
                    )
                    .frame(width: size.width, height: size.height)
                    .background(theme.backgroundColor)
                    .overlay(
                        Color.black.opacity(p > 0 && canPrev ? Double(min(1, p)) * (effectivePreviewDark ? 0.20 : 0.09) : 0)
                            .allowsHitTesting(false)
                    )
                    .overlay(alignment: .trailing) {
                        if p < 0 && canNext {
                            NovelPageEdgeShadow(
                                progress: min(1, -p),
                                width: 22,
                                isDarkTheme: effectivePreviewDark,
                                isCoverStyle: true
                            )
                            .offset(x: 22)
                        }
                    }
                    .offset(x: (p < 0 || !canPrev) ? p * w : 0)
                    .zIndex(1)

                    if canPrev {
                        let b = p > 0 ? min(1, p) : 0
                        previewFullSpreadPage(
                            startIndex: prevIdx,
                            pages: pages,
                            metrics: metrics,
                            headerTitle: headerTitle,
                            theme: theme,
                            isLive: false
                        )
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                        .overlay(alignment: .trailing) {
                            if p > 0 {
                                NovelPageEdgeShadow(
                                    progress: b,
                                    width: 22,
                                    isDarkTheme: effectivePreviewDark,
                                    isCoverStyle: true
                                )
                                .offset(x: 22)
                            }
                        }
                        .offset(x: p > 0 ? (-1.0 + b) * w : -w)
                        .zIndex(2)
                    }

                case .slide:
                    if canPrev {
                        previewFullSpreadPage(
                            startIndex: prevIdx,
                            pages: pages,
                            metrics: metrics,
                            headerTitle: headerTitle,
                            theme: theme,
                            isLive: false
                        )
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                        .overlay(alignment: .trailing) {
                            if p > 0 {
                                NovelPageEdgeShadow(
                                    progress: min(1, p),
                                    width: 14,
                                    isDarkTheme: effectivePreviewDark,
                                    isCoverStyle: false
                                )
                                .offset(x: 14)
                            }
                        }
                        .offset(x: (-1.0 + p) * w)
                    }

                    previewFullSpreadPage(
                        startIndex: alignedCurrent,
                        pages: pages,
                        metrics: metrics,
                        headerTitle: headerTitle,
                        theme: theme,
                        isLive: true
                    )
                    .frame(width: size.width, height: size.height)
                    .background(theme.backgroundColor)
                    .overlay(alignment: .trailing) {
                        if p < 0 && canNext {
                            NovelPageEdgeShadow(
                                progress: min(1, -p),
                                width: 14,
                                isDarkTheme: effectivePreviewDark,
                                isCoverStyle: false
                            )
                            .offset(x: 14)
                        }
                    }
                    .offset(x: p * w)
                    .zIndex(1)

                    if canNext {
                        previewFullSpreadPage(
                            startIndex: nextIdx,
                            pages: pages,
                            metrics: metrics,
                            headerTitle: headerTitle,
                            theme: theme,
                            isLive: false
                        )
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                        .offset(x: (1.0 + p) * w)
                    }

                case .fade:
                    let validFade = (p < 0 && canNext) || (p > 0 && canPrev)
                    if canPrev {
                        previewFullSpreadPage(
                            startIndex: prevIdx,
                            pages: pages,
                            metrics: metrics,
                            headerTitle: headerTitle,
                            theme: theme,
                            isLive: false
                        )
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                        .modifier(NovelFadePhaseModifier(progress: p > 0 ? min(1, p) : 0, isIncoming: true))
                        .allowsHitTesting(false)
                    }
                    if canNext {
                        previewFullSpreadPage(
                            startIndex: nextIdx,
                            pages: pages,
                            metrics: metrics,
                            headerTitle: headerTitle,
                            theme: theme,
                            isLive: false
                        )
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                        .modifier(NovelFadePhaseModifier(progress: p < 0 ? min(1, -p) : 0, isIncoming: true))
                        .allowsHitTesting(false)
                    }
                    previewFullSpreadPage(
                        startIndex: alignedCurrent,
                        pages: pages,
                        metrics: metrics,
                        headerTitle: headerTitle,
                        theme: theme,
                        isLive: true
                    )
                    .frame(width: size.width, height: size.height)
                    .background(theme.backgroundColor)
                    .modifier(NovelFadePhaseModifier(progress: validFade ? min(1, abs(p)) : 0, isIncoming: false))
                    .offset(x: validFade ? 0 : p * 18)

                case .none, .curl:
                    previewFullSpreadPage(
                        startIndex: alignedCurrent,
                        pages: pages,
                        metrics: metrics,
                        headerTitle: headerTitle,
                        theme: theme,
                        isLive: true
                    )
                    .frame(width: size.width, height: size.height)
                    .background(theme.backgroundColor)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { loc in
                let ratio = loc.x / w
                if ratio < 0.36 {
                    triggerPreviewTurn(direction: -1, width: w, totalPages: totalPages)
                } else {
                    if canNext {
                        triggerPreviewTurn(direction: 1, width: w, totalPages: totalPages)
                    } else if canPrev {
                        triggerPreviewTurn(direction: -1, width: w, totalPages: totalPages)
                    }
                }
            }
            .gesture(
                NovelHorizontalPagePanGesture(
                    leftEdgeExclusionWidth: 28,
                    horizontalBias: 1.1,
                    onChanged: { dx, _ in
                        if inFlightPreviewDirection != 0 {
                            flushPreviewInFlight(width: w, totalPages: totalPages)
                        }
                        if !isDraggingPreview {
                            isDraggingPreview = true
                        }
                        if (dx > 0 && !canPrev) || (dx < 0 && !canNext) {
                            previewTurnProgress = NovelPageTurnTiming.rubberBandProgress(dx: dx, pageWidth: w)
                        } else if store.pageTurnStyle == .none {
                            previewTurnProgress = 0
                        } else if store.pageTurnStyle == .fade {
                            previewTurnProgress = max(-1, min(1, dx / (w * 0.50)))
                        } else {
                            previewTurnProgress = max(-1, min(1, dx / w))
                        }
                    },
                    onEnded: { dx, vx in
                        guard isDraggingPreview else { return }
                        isDraggingPreview = false
                        let decision = NovelPageTurnTiming.evaluateDragCommit(
                            dx: dx,
                            velocityX: vx,
                            pageWidth: w,
                            canGoNext: canNext,
                            canGoPrev: canPrev
                        )
                        if decision != 0 {
                            triggerPreviewTurn(direction: decision, width: w, totalPages: totalPages, velocityX: vx, fromDrag: true)
                        } else {
                            withAnimation(NovelPageTurnTiming.snapBackAnimation(currentProgress: previewTurnProgress)) {
                                previewTurnProgress = 0
                            }
                        }
                    },
                    onCancelled: {
                        guard isDraggingPreview else { return }
                        isDraggingPreview = false
                        if inFlightPreviewDirection == 0 && abs(previewTurnProgress) > 0.001 {
                            withAnimation(NovelPageTurnTiming.snapBackAnimation(currentProgress: previewTurnProgress)) {
                                previewTurnProgress = 0
                            }
                        }
                    }
                )
            )
        }
    }

    private func previewFooterLabel(startIndex: Int, totalPages: Int, isTwoColumn: Bool) -> String {
        if isTwoColumn && (startIndex + 1) < totalPages {
            return String(
                format: novelSettingsL10n("novel_preview_page_range_format", fallback: "第 %d–%d / %d 页 · %@"),
                startIndex + 1,
                startIndex + 2,
                totalPages,
                store.pageTurnStyle.title
            )
        }
        return String(
            format: novelSettingsL10n("novel_preview_page_single_format", fallback: "第 %d / %d 页 · %@"),
            min(startIndex + 1, totalPages),
            totalPages,
            store.pageTurnStyle.title
        )
    }

    private func previewFullSpreadPage(
        startIndex: Int,
        pages: [NovelPreviewPage],
        metrics: NovelPreviewLayoutMetrics,
        headerTitle: String,
        theme: NovelReaderTheme,
        isLive: Bool
    ) -> some View {
        let totalPages = max(1, pages.count)
        let hPad = metrics.horizontalPadding
        let version = previewCurlContentVersion(size: metrics.cardSize, theme: theme)
        return VStack(spacing: 0) {
            // Top header bar embedded inside each page so the full preview card turns edge-to-edge
            HStack(spacing: 8) {
                Text(headerTitle)
                    .font(NovelTypography.swiftUIFont(size: 11.5, family: store.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.85))
                    .lineLimit(1)
                Spacer(minLength: showsTranslationPreviewControls ? 136 : 8)
            }
            .padding(.horizontal, 14)
            .frame(height: metrics.headerHeight, alignment: .center)

            // Middle CoreText-paginated body
            Group {
                if metrics.isTwoColumn {
                    HStack(alignment: .top, spacing: 0) {
                        previewPaginatedColumn(
                            page: pages.indices.contains(startIndex) ? pages[startIndex] : nil,
                            metrics: metrics,
                            theme: theme,
                            version: version
                        )
                        .padding(.leading, hPad)
                        .padding(.trailing, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                        Rectangle()
                            .fill(theme.secondaryTextColor.opacity(0.18))
                            .frame(width: 0.75)
                            .padding(.vertical, 6)

                        previewPaginatedColumn(
                            page: pages.indices.contains(startIndex + 1) ? pages[startIndex + 1] : nil,
                            metrics: metrics,
                            theme: theme,
                            version: version
                        )
                        .padding(.leading, 14)
                        .padding(.trailing, hPad)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                } else {
                    previewPaginatedColumn(
                        page: pages.indices.contains(startIndex) ? pages[startIndex] : nil,
                        metrics: metrics,
                        theme: theme,
                        version: version
                    )
                    .frame(width: metrics.usableWidth, alignment: .topLeading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .padding(.vertical, metrics.verticalPadding)
            .frame(maxHeight: .infinity, alignment: .top)

            // Bottom footer bar embedded inside each page
            HStack(spacing: 8) {
                Text(previewFooterLabel(startIndex: startIndex, totalPages: totalPages, isTwoColumn: metrics.isTwoColumn))
                    .font(NovelTypography.swiftUIFont(size: 11, family: store.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                    .lineLimit(1)

                Spacer(minLength: 8)

                if store.showImmersiveStatusBar {
                    NovelImmersiveStatusInfoView(
                        fontFamily: store.fontFamily,
                        textColor: theme.secondaryTextColor.opacity(0.75),
                        isLive: isLive
                    )
                } else {
                    Text(novelSettingsL10n("novel_preview_paged_hint", fallback: "轻点或左右滑动试翻"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.secondaryTextColor.opacity(0.65))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: metrics.footerHeight, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func previewPaginatedColumn(
        page: NovelPreviewPage?,
        metrics: NovelPreviewLayoutMetrics,
        theme: NovelReaderTheme,
        version: Int
    ) -> some View {
        if let page {
            VStack(alignment: .leading, spacing: metrics.sliceSpacing) {
                ForEach(page.slices) { slice in
                    renderPreviewSlice(slice, metrics: metrics, theme: theme, version: version)
                }
            }
            .frame(width: metrics.usableWidth, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        } else {
            VStack {
                Spacer()
                Text(novelSettingsL10n("novel_preview_sample_end", fallback: "—— 示例终 ——"))
                    .font(NovelTypography.swiftUIFont(size: 12, family: store.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.7))
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func renderPreviewSlice(
        _ slice: NovelPreviewSlice,
        metrics: NovelPreviewLayoutMetrics,
        theme: NovelReaderTheme,
        version: Int
    ) -> some View {
        switch slice {
        case let .chapter(_, primaryTitle, secondaryTitle):
            previewChapterHeading(primaryTitle: primaryTitle, secondaryTitle: secondaryTitle, theme: theme)

        case let .prose(id, attributed, height):
            let key = "prev|\(id)|\(version)|\(Int(metrics.usableWidth))|\(NovelTypography.stableTextFingerprint(attributed.string))"
            NovelCoreTextSliceView(
                contentKey: key,
                attributedText: attributed,
                preferredWidth: metrics.usableWidth,
                premeasuredHeight: height
            )
            .frame(width: metrics.usableWidth, height: max(1, height), alignment: .topLeading)
            .allowsHitTesting(false)

        case let .bilingual(id, pairs):
            let origWidth = max(60, metrics.usableWidth - 10)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(pairs) { pair in
                    if let tAttr = pair.translatedAttributed, tAttr.length > 0 {
                        let key = "prev-bt|\(id)|\(pair.id)|\(version)|\(Int(metrics.usableWidth))|\(NovelTypography.stableTextFingerprint(tAttr.string))"
                        NovelCoreTextSliceView(
                            contentKey: key,
                            attributedText: tAttr,
                            preferredWidth: metrics.usableWidth,
                            premeasuredHeight: pair.translatedHeight
                        )
                        .frame(width: metrics.usableWidth, height: max(1, pair.translatedHeight), alignment: .topLeading)
                        .allowsHitTesting(false)
                    }
                    if let oAttr = pair.originalAttributed, oAttr.length > 0 {
                        let key = "prev-bo|\(id)|\(pair.id)|\(version)|\(Int(origWidth))|\(NovelTypography.stableTextFingerprint(oAttr.string))"
                        NovelCoreTextSliceView(
                            contentKey: key,
                            attributedText: oAttr,
                            preferredWidth: origWidth,
                            premeasuredHeight: pair.originalHeight
                        )
                        .frame(width: origWidth, height: max(1, pair.originalHeight), alignment: .topLeading)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(theme.secondaryTextColor.opacity(0.28))
                                .frame(width: 2)
                                .padding(.vertical, 2)
                        }
                        .allowsHitTesting(false)
                    }
                }
            }
        }
    }

    private func previewChapterHeading(primaryTitle: String, secondaryTitle: String?, theme: NovelReaderTheme) -> some View {
        let headingSize = min(22, store.fontSize + 2.5)
        return VStack(alignment: .leading, spacing: 3) {
            Text(primaryTitle)
                .font(NovelTypography.swiftUIFont(size: headingSize, family: store.fontFamily, bold: true))
                .foregroundStyle(theme.primaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let secondaryTitle, !secondaryTitle.isEmpty {
                Text(secondaryTitle)
                    .font(NovelTypography.swiftUIFont(size: max(11, store.fontSize - 3), family: store.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Rectangle()
                .fill(Color.accentColor.opacity(0.35))
                .frame(width: 34, height: 2)
                .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private func previewParagraphView(_ para: AlicePreviewParagraph, theme: NovelReaderTheme) -> some View {
        let _ = fontManager.fontRevision
        let extraLineSpacing = CGFloat(store.fontSize) * CGFloat(max(0.15, store.lineSpacing - 1.15))
        let bodyFont = NovelTypography.swiftUIFont(size: store.fontSize, family: store.fontFamily, bold: store.isBoldText)
        let paraSpacingCG = CGFloat(store.paragraphSpacing)

        switch previewMode {
        case .original:
            let hasRuby = para.parsedSegments.contains {
                if case .ruby = $0 { return true }
                return false
            }
            if hasRuby {
                let attributed = NovelTypography.buildAttributedProse(
                    segments: para.parsedSegments,
                    fontSize: store.fontSize,
                    lineSpacing: store.lineSpacing,
                    paragraphSpacing: paraSpacingCG,
                    fontFamily: store.fontFamily,
                    bold: store.isBoldText,
                    firstLineIndent: store.firstLineIndent,
                    justified: store.isJustifiedText,
                    textColor: theme.primaryUITextColor,
                    secondaryColor: theme.secondaryUITextColor
                )
                NovelTextKit2View(
                    contentKey: "alice-preview-ruby-\(para.id)-\(store.fontSize)-\(store.lineSpacing)-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isBoldText)-\(store.isJustifiedText)-\(store.firstLineIndent)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(attributed.string))",
                    attributedText: attributed
                ) { _ in }
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let formatted = NovelTypography.formatProse(para.originalPlain, firstLineIndent: store.firstLineIndent)
                if store.isJustifiedText {
                    let attributed = NovelTypography.buildPlainAttributedProse(
                        text: formatted,
                        fontSize: store.fontSize,
                        lineSpacing: store.lineSpacing,
                        paragraphSpacing: paraSpacingCG,
                        fontFamily: store.fontFamily,
                        bold: store.isBoldText,
                        justified: true,
                        textColor: theme.primaryUITextColor
                    )
                    NovelTextKit2View(
                        contentKey: "alice-preview-orig-\(para.id)-\(store.fontSize)-\(store.lineSpacing)-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isBoldText)-\(store.isJustifiedText)-\(store.firstLineIndent)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(formatted))",
                        attributedText: attributed
                    ) { _ in }
                        .allowsHitTesting(false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(formatted)
                        .font(bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .lineSpacing(extraLineSpacing)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

        case .translated:
            let formatted = NovelTypography.formatProse(para.translated, firstLineIndent: store.firstLineIndent)
            if store.isJustifiedText {
                let attributed = NovelTypography.buildPlainAttributedProse(
                    text: formatted,
                    fontSize: store.fontSize,
                    lineSpacing: store.lineSpacing,
                    paragraphSpacing: paraSpacingCG,
                    fontFamily: store.fontFamily,
                    bold: store.isBoldText,
                    justified: true,
                    textColor: theme.primaryUITextColor
                )
                NovelTextKit2View(
                    contentKey: "alice-preview-trans-\(para.id)-\(store.fontSize)-\(store.lineSpacing)-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isBoldText)-\(store.isJustifiedText)-\(store.firstLineIndent)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(formatted))",
                    attributedText: attributed
                ) { _ in }
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(formatted)
                    .font(bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineSpacing(extraLineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

        case .bilingual:
            let origSize = max(12.0, store.fontSize - 2.0)
            let origFont = NovelTypography.swiftUIFont(size: origSize, family: store.fontFamily, bold: false)
            let origLineSpacing = CGFloat(origSize) * CGFloat(max(0.12, store.lineSpacing - 1.2))
            let formattedTranslated = NovelTypography.formatProse(para.translated, firstLineIndent: store.firstLineIndent)
            let formattedOriginal = NovelTypography.formatProse(para.originalPlain, firstLineIndent: false)
            VStack(alignment: .leading, spacing: 5) {
                if store.isJustifiedText {
                    let translatedAttr = NovelTypography.buildPlainAttributedProse(
                        text: formattedTranslated,
                        fontSize: store.fontSize,
                        lineSpacing: store.lineSpacing,
                        paragraphSpacing: paraSpacingCG,
                        fontFamily: store.fontFamily,
                        bold: store.isBoldText,
                        justified: true,
                        textColor: theme.primaryUITextColor
                    )
                    NovelTextKit2View(
                        contentKey: "alice-preview-bi-tr-\(para.id)-\(store.fontSize)-\(store.lineSpacing)-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isBoldText)-\(store.isJustifiedText)-\(store.firstLineIndent)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(formattedTranslated))",
                        attributedText: translatedAttr
                    ) { _ in }
                        .allowsHitTesting(false)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    let originalAttr = NovelTypography.buildPlainAttributedProse(
                        text: formattedOriginal,
                        fontSize: origSize,
                        lineSpacing: store.lineSpacing,
                        extraLineSpacingOverride: origLineSpacing,
                        paragraphSpacing: paraSpacingCG,
                        fontFamily: store.fontFamily,
                        bold: false,
                        justified: true,
                        textColor: theme.secondaryUITextColor
                    )
                    NovelTextKit2View(
                        contentKey: "alice-preview-bi-orig-\(para.id)-\(origSize)-\(store.lineSpacing)-\(Int(origLineSpacing * 10))-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isJustifiedText)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(formattedOriginal))",
                        attributedText: originalAttr
                    ) { _ in }
                        .allowsHitTesting(false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(theme.secondaryTextColor.opacity(0.28))
                                .frame(width: 2)
                                .padding(.vertical, 2)
                        }
                } else {
                    Text(formattedTranslated)
                        .font(bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .lineSpacing(extraLineSpacing)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(formattedOriginal)
                        .font(origFont)
                        .foregroundStyle(theme.secondaryTextColor)
                        .lineSpacing(origLineSpacing)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(theme.secondaryTextColor.opacity(0.28))
                                .frame(width: 2)
                                .padding(.vertical, 2)
                        }
                }
            }
        }
    }
}

/// Standalone value-snapshot preview page rendered inside `NovelPageCurlView` for Preferences -> 小说阅读设置.
/// Fills 100% of the preview card edge-to-edge (header, CoreText-paginated body, footer, and background)
/// without capturing `NovelReaderSettingsView`'s `@State` / `@Environment`.
private struct NovelPreviewCurlPageSnapshotView: View {
    let slotIndex: Int
    let pages: [NovelPreviewPage]
    let totalPages: Int
    let metrics: NovelPreviewLayoutMetrics
    let headerTitle: String
    let reservesModePillSpace: Bool
    let pageTurnStyleTitle: String
    let fontSize: Double
    let fontFamily: String
    let showImmersiveStatusBar: Bool
    let isLivePage: Bool
    let theme: NovelReaderTheme
    let isDarkSurface: Bool
    let fontRevision: Int
    let contentVersion: Int

    private var page: NovelPreviewPage? {
        pages.indices.contains(slotIndex) ? pages[slotIndex] : nil
    }

    private var isLeftHalf: Bool {
        metrics.isTwoColumn && (slotIndex % 2 == 0)
    }

    private var isRightHalf: Bool {
        metrics.isTwoColumn && (slotIndex % 2 == 1)
    }

    var body: some View {
        let hPad = metrics.horizontalPadding
        VStack(spacing: 0) {
            // Top header bar embedded inside each curl sheet
            HStack(spacing: 8) {
                if !isRightHalf {
                    Text(headerTitle)
                        .font(NovelTypography.swiftUIFont(size: 11.5, family: fontFamily, bold: false))
                        .foregroundStyle(theme.secondaryTextColor.opacity(0.85))
                        .lineLimit(1)
                }
                Spacer(minLength: (metrics.isTwoColumn || !reservesModePillSpace) ? 8 : 136)
            }
            .padding(.leading, isRightHalf ? 14 : 14)
            .padding(.trailing, isLeftHalf ? 14 : 14)
            .frame(height: metrics.headerHeight, alignment: .center)

            // Middle CoreText-paginated column
            Group {
                if let page {
                    VStack(alignment: .leading, spacing: metrics.sliceSpacing) {
                        ForEach(page.slices) { slice in
                            sliceRow(slice)
                        }
                    }
                    .frame(width: metrics.usableWidth, alignment: .topLeading)
                    .padding(.leading, isRightHalf ? 14 : hPad)
                    .padding(.trailing, isLeftHalf ? 14 : hPad)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                } else {
                    VStack {
                        Spacer()
                        Text(novelSettingsL10n("novel_preview_sample_end", fallback: "—— 示例终 ——"))
                            .font(NovelTypography.swiftUIFont(size: 12, family: fontFamily, bold: false))
                            .foregroundStyle(theme.secondaryTextColor.opacity(0.7))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.vertical, metrics.verticalPadding)
            .frame(maxHeight: .infinity, alignment: .top)

            // Bottom footer bar embedded inside each curl sheet
            HStack(spacing: 8) {
                if metrics.isTwoColumn {
                    if isLeftHalf {
                        Text(
                            String(
                                format: novelSettingsL10n("novel_preview_page_single_format", fallback: "第 %d / %d 页 · %@"),
                                min(slotIndex + 1, totalPages),
                                totalPages,
                                pageTurnStyleTitle
                            )
                        )
                        .font(NovelTypography.swiftUIFont(size: 11, family: fontFamily, bold: false))
                        .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                        .lineLimit(1)
                        Spacer()
                    } else {
                        Spacer()
                        if showImmersiveStatusBar {
                            NovelImmersiveStatusInfoView(
                                fontFamily: fontFamily,
                                textColor: theme.secondaryTextColor.opacity(0.75),
                                trailingText: page != nil
                                    ? String(format: novelSettingsL10n("novel_page_number_format", fallback: "第 %d 页"), slotIndex + 1)
                                    : nil,
                                isLive: isLivePage
                            )
                        } else {
                            Text(novelSettingsL10n("novel_preview_paged_hint", fallback: "轻点或左右滑动试翻"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(theme.secondaryTextColor.opacity(0.65))
                                .lineLimit(1)
                        }
                    }
                } else {
                    Text(
                        String(
                            format: novelSettingsL10n("novel_preview_page_single_format", fallback: "第 %d / %d 页 · %@"),
                            min(slotIndex + 1, totalPages),
                            totalPages,
                            pageTurnStyleTitle
                        )
                    )
                    .font(NovelTypography.swiftUIFont(size: 11, family: fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                    .lineLimit(1)

                    Spacer(minLength: 8)

                    if showImmersiveStatusBar {
                        NovelImmersiveStatusInfoView(
                            fontFamily: fontFamily,
                            textColor: theme.secondaryTextColor.opacity(0.75),
                            isLive: isLivePage
                        )
                    } else {
                        Text(novelSettingsL10n("novel_preview_paged_hint", fallback: "轻点或左右滑动试翻"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.secondaryTextColor.opacity(0.65))
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: metrics.footerHeight, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.backgroundColor)
        .overlay(alignment: .leading) {
            if isRightHalf {
                Rectangle()
                    .fill(theme.secondaryTextColor.opacity(0.18))
                    .frame(width: 0.75)
                    .padding(.vertical, 6)
            }
        }
        .environment(\.colorScheme, isDarkSurface ? .dark : .light)
    }

    @ViewBuilder
    private func sliceRow(_ slice: NovelPreviewSlice) -> some View {
        switch slice {
        case let .chapter(_, primaryTitle, secondaryTitle):
            let headingSize = min(22, fontSize + 2.5)
            VStack(alignment: .leading, spacing: 3) {
                Text(primaryTitle)
                    .font(NovelTypography.swiftUIFont(size: headingSize, family: fontFamily, bold: true))
                    .foregroundStyle(theme.primaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let secondaryTitle, !secondaryTitle.isEmpty {
                    Text(secondaryTitle)
                        .font(NovelTypography.swiftUIFont(size: max(11, fontSize - 3), family: fontFamily, bold: false))
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Rectangle()
                    .fill(Color.accentColor.opacity(0.35))
                    .frame(width: 34, height: 2)
                    .clipShape(Capsule())
            }

        case let .prose(id, attributed, height):
            let key = "curl-prev|\(id)|\(contentVersion)|\(fontRevision)|\(Int(metrics.usableWidth))|\(NovelTypography.stableTextFingerprint(attributed.string))"
            NovelCoreTextSliceView(
                contentKey: key,
                attributedText: attributed,
                preferredWidth: metrics.usableWidth,
                premeasuredHeight: height
            )
            .frame(width: metrics.usableWidth, height: max(1, height), alignment: .topLeading)
            .allowsHitTesting(false)

        case let .bilingual(id, pairs):
            let origWidth = max(60, metrics.usableWidth - 10)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(pairs) { pair in
                    if let tAttr = pair.translatedAttributed, tAttr.length > 0 {
                        let key = "curl-prev-bt|\(id)|\(pair.id)|\(contentVersion)|\(fontRevision)|\(Int(metrics.usableWidth))|\(NovelTypography.stableTextFingerprint(tAttr.string))"
                        NovelCoreTextSliceView(
                            contentKey: key,
                            attributedText: tAttr,
                            preferredWidth: metrics.usableWidth,
                            premeasuredHeight: pair.translatedHeight
                        )
                        .frame(width: metrics.usableWidth, height: max(1, pair.translatedHeight), alignment: .topLeading)
                        .allowsHitTesting(false)
                    }
                    if let oAttr = pair.originalAttributed, oAttr.length > 0 {
                        let key = "curl-prev-bo|\(id)|\(pair.id)|\(contentVersion)|\(fontRevision)|\(Int(origWidth))|\(NovelTypography.stableTextFingerprint(oAttr.string))"
                        NovelCoreTextSliceView(
                            contentKey: key,
                            attributedText: oAttr,
                            preferredWidth: origWidth,
                            premeasuredHeight: pair.originalHeight
                        )
                        .frame(width: origWidth, height: max(1, pair.originalHeight), alignment: .topLeading)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(theme.secondaryTextColor.opacity(0.28))
                                .frame(width: 2)
                                .padding(.vertical, 2)
                        }
                        .allowsHitTesting(false)
                    }
                }
            }
        }
    }
}

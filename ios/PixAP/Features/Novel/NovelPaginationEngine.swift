import CoreText
import PixAPCore
import SwiftUI
import UIKit

extension NovelReaderViewModel {
    struct PaginationJob: @unchecked Sendable {
        let novelId: Int
        let novelTitle: String?
        let novelAuthorName: String?
        let allBlocks: [NovelRenderBlock]
        let startBlockArrayIdx: Int
        let prefixPages: [NovelRenderedPage]
        let initialPixivPage: Int
        let metrics: PagedLayoutMetrics
        let fontSize: Double
        let lineSpacing: Double
        let paragraphSpacing: Double
        let fontFamily: String
        let isBoldText: Bool
        let isJustifiedText: Bool
        let firstLineIndent: Bool
        let showTranslation: Bool
        let isBilingualMode: Bool
        let readerTheme: NovelReaderTheme
        let paginatedTranslatedTitle: String?
        let translatedChapters: [Int: String]
        let completedProseBlockIDs: Set<Int>
        let translatedBlocks: [Int: String]
        let checkCancellation: Bool
    }

    nonisolated static func computeRenderedPages(job: PaginationJob) -> [NovelRenderedPage] {
        let metrics = job.metrics
        let usableWidth = metrics.usableWidth
        let usableHeight = metrics.usableHeight
        let sliceSpacing = metrics.sliceSpacing
        let allBlocks = job.allBlocks
        let startBlockArrayIdx = job.startBlockArrayIdx
        let prefixCount = job.prefixPages.count
        let initialPixivPage = job.initialPixivPage
        let fontSize = job.fontSize
        let lineSpacing = job.lineSpacing
        let paragraphSpacing = job.paragraphSpacing
        let fontFamily = job.fontFamily
        let isBoldText = job.isBoldText
        let isJustifiedText = job.isJustifiedText
        let firstLineIndent = job.firstLineIndent
        let showTranslation = job.showTranslation
        let isBilingualMode = job.isBilingualMode
        let readerTheme = job.readerTheme
        let paginatedTranslatedTitle = job.paginatedTranslatedTitle
        let translatedChapters = job.translatedChapters
        let completedProseBlockIDs = job.completedProseBlockIDs
        let translatedBlocks = job.translatedBlocks

        let bodyFont = NovelTypography.font(
            size: fontSize,
            family: fontFamily,
            weight: isBoldText ? .semibold : .regular
        )
        let bodyExtraLineSpacing = CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15))
        let bodyLinePitch = bodyFont.lineHeight + bodyExtraLineSpacing
        let paraSpacing = CGFloat(min(max(paragraphSpacing, 0), 28))
        let justified = isJustifiedText

        let origFontSize = max(12.0, fontSize - 2.0)
        let origFont = NovelTypography.font(size: origFontSize, family: fontFamily, weight: .regular)
        let origExtraLineSpacing = CGFloat(origFontSize) * CGFloat(max(0.12, lineSpacing - 1.2))
        let origMeasureWidth = max(60, usableWidth - 10)

        let bilingualActive = showTranslation && isBilingualMode

        // Measure exact Page 0 book title header height with CoreText
        let page0HeaderHeight: CGFloat = {
            guard let novelTitle = job.novelTitle, let novelAuthorName = job.novelAuthorName else { return 0 }
            let translated = paginatedTranslatedTitle
            let primaryTitle = translated ?? novelTitle
            let titleFont = NovelTypography.font(size: min(26, fontSize + 5), family: fontFamily, weight: .semibold)
            var h = NovelCoreTextEngine.measurePlainTextHeight(primaryTitle, font: titleFont, extraLineSpacing: 0, width: usableWidth)
            if bilingualActive,
               let tr = translated,
               tr.trimmingCharacters(in: .whitespacesAndNewlines) != novelTitle.trimmingCharacters(in: .whitespacesAndNewlines) {
                let subFont = NovelTypography.font(size: max(12, fontSize - 1.5), family: fontFamily, weight: .regular)
                h += 6 + NovelCoreTextEngine.measurePlainTextHeight(novelTitle, font: subFont, extraLineSpacing: 0, width: usableWidth)
            }
            let authorFont = NovelTypography.font(size: max(12.5, fontSize - 3.5), family: fontFamily, weight: .regular)
            h += 6 + NovelCoreTextEngine.measurePlainTextHeight(novelAuthorName, font: authorFont, extraLineSpacing: 0, width: usableWidth)
            // Divider (0.5pt + 6pt top padding + 6pt VStack spacing) + bottom padding (4pt) + VStack sliceSpacing + 2pt safety
            h += 12.5 + 4 + sliceSpacing + 2
            return ceil(h)
        }()

        var pages: [NovelRenderedPage] = job.prefixPages
        var currentSlices: [NovelPageSlice] = []
        var usedHeight: CGFloat = prefixCount > 0 ? 0 : page0HeaderHeight
        var currentHasImage = false
        var pixivPage = initialPixivPage
        var pageStartPixivPage = initialPixivPage
        var pageMaxPixivPage = initialPixivPage
        var sliceSerial = 0

        func pageHasHeaderOrSlices() -> Bool {
            !currentSlices.isEmpty || (pages.isEmpty && page0HeaderHeight > 0)
        }

        func commitPage(allowTitleOnlyPage0: Bool = false) {
            let canCommit = !currentSlices.isEmpty || (allowTitleOnlyPage0 && pages.isEmpty && page0HeaderHeight > 0)
            guard canCommit else { return }
            pages.append(
                NovelRenderedPage(
                    id: pages.count,
                    pixivPageNumber: pageStartPixivPage,
                    maxPixivPageNumber: max(pageStartPixivPage, pageMaxPixivPage),
                    slices: currentSlices,
                    estimatedUsedHeight: usedHeight,
                    hasImage: currentHasImage
                )
            )
            currentSlices.removeAll(keepingCapacity: true)
            usedHeight = 0
            currentHasImage = false
            pageStartPixivPage = pixivPage
            pageMaxPixivPage = pixivPage
        }

        func appendSlice(_ slice: NovelPageSlice, addedHeight: CGFloat, isImage: Bool = false) {
            if currentSlices.isEmpty {
                pageStartPixivPage = pixivPage
                pageMaxPixivPage = pixivPage
            } else {
                pageMaxPixivPage = max(pageMaxPixivPage, pixivPage)
            }
            let gap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
            currentSlices.append(slice)
            usedHeight += gap + addedHeight
            if isImage { currentHasImage = true }
        }

        func skipLeadingNewlines(in nsText: NSString, from start: Int) -> Int {
            var idx = start
            while idx < nsText.length && nsText.character(at: idx) == 0x0A {
                idx += 1
            }
            return idx
        }

        func paginatePlainProse(
            blockID: Int,
            displayRaw: String,
            originalText: String,
            translatedText: String?,
            isShowingTranslation: Bool,
            segments: [NovelParsedSegment]
        ) {
            let formatted = NovelTypography.formatProse(displayRaw, firstLineIndent: firstLineIndent)
            guard !formatted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

            let fullAttr = NovelTypography.buildPlainAttributedProse(
                text: formatted,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                extraLineSpacingOverride: bodyExtraLineSpacing,
                paragraphSpacing: paraSpacing,
                fontFamily: fontFamily,
                bold: isBoldText,
                justified: justified,
                textColor: readerTheme.primaryUITextColor
            )
            let nsText = fullAttr.string as NSString
            let totalLength = nsText.length
            guard totalLength > 0 else { return }

            let framesetter = CTFramesetterCreateWithAttributedString(fullAttr)

            var offset = 0
            while offset < totalLength {
                if job.checkCancellation && Task.isCancelled { return }
                if currentSlices.isEmpty {
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    guard offset < totalLength else { break }
                }

                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                let remainingHeight = usableHeight - usedHeight - topGap
                let hasOccupied = pageHasHeaderOrSlices()

                guard let fitted = NovelCoreTextEngine.nextFittedSlice(
                    framesetter: framesetter,
                    nsText: nsText,
                    offset: offset,
                    width: usableWidth,
                    maxHeight: remainingHeight,
                    fallbackFont: bodyFont,
                    forceAtLeastOneLine: !hasOccupied
                ) else {
                    if hasOccupied {
                        commitPage(allowTitleOnlyPage0: true)
                        continue
                    } else {
                        break
                    }
                }

                let sliceStart = offset
                let rawEnd = min(totalLength, offset + fitted.length)
                let isContinuation = sliceStart > 0 && nsText.character(at: sliceStart - 1) != 0x0A

                var displayEnd = rawEnd
                while displayEnd > sliceStart && nsText.character(at: displayEnd - 1) == 0x0A {
                    displayEnd -= 1
                }

                if displayEnd > sliceStart {
                    let subRange = NSRange(location: sliceStart, length: displayEnd - sliceStart)
                    let rawSub = fullAttr.attributedSubstring(from: subRange)
                    let sliceAttr: NSAttributedString
                    var didModifyIndent = false
                    if isContinuation && firstLineIndent {
                        let mutableSub = NSMutableAttributedString(attributedString: rawSub)
                        let subNS = mutableSub.string as NSString
                        let firstParaRange = subNS.paragraphRange(for: NSRange(location: 0, length: 0))
                        if let existingPara = mutableSub.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
                           existingPara.firstLineHeadIndent > 0,
                           let copiedPara = existingPara.mutableCopy() as? NSMutableParagraphStyle {
                            copiedPara.firstLineHeadIndent = 0
                            mutableSub.addAttribute(.paragraphStyle, value: copiedPara, range: firstParaRange)
                            didModifyIndent = true
                        }
                        sliceAttr = didModifyIndent ? mutableSub : rawSub
                    } else {
                        sliceAttr = rawSub
                    }
                    let sliceText = sliceAttr.string
                    if !sliceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sliceSerial += 1
                        let relOffset = Double(sliceStart) / Double(max(1, totalLength))
                        let sliceHeight = (!didModifyIndent && (rawEnd - displayEnd) <= 1)
                            ? fitted.height
                            : NovelCoreTextEngine.measureHeight(attributed: sliceAttr, width: usableWidth)
                        appendSlice(
                            .proseSlice(
                                id: "p-\(blockID)-\(sliceSerial)",
                                sourceBlockID: blockID,
                                text: sliceText,
                                originalText: originalText,
                                translatedText: translatedText,
                                isShowingTranslation: isShowingTranslation,
                                isContinuation: isContinuation,
                                relativeOffset: relOffset,
                                segments: segments,
                                attributedSlice: sliceAttr,
                                measuredHeight: sliceHeight
                            ),
                            addedHeight: sliceHeight
                        )
                    }
                }

                offset = max(rawEnd, sliceStart + 1)
                if offset < totalLength {
                    if nsText.character(at: offset) == 0x0A {
                        offset += 1
                    }
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    if offset < totalLength {
                        commitPage()
                    }
                }
            }
        }

        func paginateRichAttributedProse(
            blockID: Int,
            segments: [NovelParsedSegment],
            originalText: String
        ) {
            let fullAttr = NovelTypography.buildAttributedProse(
                segments: segments,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                paragraphSpacing: paraSpacing,
                fontFamily: fontFamily,
                bold: isBoldText,
                firstLineIndent: firstLineIndent,
                justified: justified,
                textColor: readerTheme.primaryUITextColor,
                secondaryColor: readerTheme.secondaryUITextColor,
                translatedOverride: nil
            )
            let nsText = fullAttr.string as NSString
            let totalLength = nsText.length
            guard totalLength > 0 else { return }

            let framesetter = CTFramesetterCreateWithAttributedString(fullAttr)
            var offset = 0
            while offset < totalLength {
                if job.checkCancellation && Task.isCancelled { return }
                if currentSlices.isEmpty {
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    guard offset < totalLength else { break }
                }
                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                let remainingHeight = usableHeight - usedHeight - topGap
                let hasOccupied = pageHasHeaderOrSlices()

                guard let fitted = NovelCoreTextEngine.nextFittedSlice(
                    framesetter: framesetter,
                    nsText: nsText,
                    offset: offset,
                    width: usableWidth,
                    maxHeight: remainingHeight,
                    fallbackFont: bodyFont,
                    forceAtLeastOneLine: !hasOccupied
                ) else {
                    if hasOccupied {
                        commitPage(allowTitleOnlyPage0: true)
                        continue
                    } else {
                        break
                    }
                }

                let sliceStart = offset
                let rawEnd = min(totalLength, offset + fitted.length)
                let isContinuation = sliceStart > 0 && nsText.character(at: sliceStart - 1) != 0x0A

                var displayEnd = rawEnd
                while displayEnd > sliceStart && nsText.character(at: displayEnd - 1) == 0x0A {
                    displayEnd -= 1
                }

                if displayEnd > sliceStart {
                    let subRange = NSRange(location: sliceStart, length: displayEnd - sliceStart)
                    let mutableSub = NSMutableAttributedString(attributedString: fullAttr.attributedSubstring(from: subRange))
                    var didModifyIndent = false
                    if isContinuation && firstLineIndent {
                        // Clear firstLineHeadIndent on the first paragraph of a mid-paragraph continuation slice
                        let subNS = mutableSub.string as NSString
                        let firstParaRange = subNS.paragraphRange(for: NSRange(location: 0, length: 0))
                        if let existingPara = mutableSub.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
                           existingPara.firstLineHeadIndent > 0,
                           let copiedPara = existingPara.mutableCopy() as? NSMutableParagraphStyle {
                            copiedPara.firstLineHeadIndent = 0
                            mutableSub.addAttribute(.paragraphStyle, value: copiedPara, range: firstParaRange)
                            didModifyIndent = true
                        }
                    }
                    let slicePlain = mutableSub.string
                    if !slicePlain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sliceSerial += 1
                        let relOffset = Double(sliceStart) / Double(max(1, totalLength))
                        let exactH = (!didModifyIndent && (rawEnd - displayEnd) <= 1)
                            ? fitted.height
                            : NovelCoreTextEngine.measureHeight(attributed: mutableSub, width: usableWidth)
                        appendSlice(
                            .proseSlice(
                                id: "r-\(blockID)-\(sliceSerial)",
                                sourceBlockID: blockID,
                                text: slicePlain,
                                originalText: originalText,
                                translatedText: nil,
                                isShowingTranslation: false,
                                isContinuation: isContinuation,
                                relativeOffset: relOffset,
                                segments: segments,
                                attributedSlice: mutableSub,
                                measuredHeight: exactH
                            ),
                            addedHeight: exactH
                        )
                    }
                }

                offset = max(rawEnd, sliceStart + 1)
                if offset < totalLength {
                    if nsText.character(at: offset) == 0x0A {
                        offset += 1
                    }
                    offset = skipLeadingNewlines(in: nsText, from: offset)
                    if offset < totalLength {
                        commitPage()
                    }
                }
            }
        }

        func paginateBilingualProse(
            blockID: Int,
            translatedText: String,
            originalText: String,
            pairs: [(translated: String, original: String, originalSegments: [NovelParsedSegment]?)]
        ) {
            let totalPairs = max(1, pairs.count)
            var pendingPairs: [NovelBilingualPair] = []
            var pendingHeight: CGFloat = 0
            var pendingFirstPairIndex = 0
            var pairSerial = 0

            func flushPending() {
                guard !pendingPairs.isEmpty else { return }
                sliceSerial += 1
                let relOffset = Double(pendingFirstPairIndex) / Double(totalPairs)
                appendSlice(
                    .bilingualProseSlice(
                        id: "b-\(blockID)-\(sliceSerial)",
                        sourceBlockID: blockID,
                        pairs: pendingPairs,
                        originalText: originalText,
                        translatedText: translatedText,
                        relativeOffset: relOffset
                    ),
                    addedHeight: pendingHeight
                )
                pendingPairs.removeAll(keepingCapacity: true)
                pendingHeight = 0
            }

            // 用户决策：双语翻页排版遇到当前页剩余空间不足以容纳整段时，必须在当前页剩余空间内按行精确拆分并平滑续接至下一页，严禁整段踢走留下大片空白。
            func strippingFirstParagraphIndent(from attr: NSAttributedString, clearIndent: Bool) -> (attributed: NSAttributedString, didModify: Bool) {
                guard clearIndent && firstLineIndent && attr.length > 0 else { return (attr, false) }
                guard let existingPara = attr.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
                      existingPara.firstLineHeadIndent > 0,
                      let copiedPara = existingPara.mutableCopy() as? NSMutableParagraphStyle else {
                    return (attr, false)
                }
                let mutable = NSMutableAttributedString(attributedString: attr)
                let subNS = mutable.string as NSString
                let firstParaRange = subNS.paragraphRange(for: NSRange(location: 0, length: 0))
                copiedPara.firstLineHeadIndent = 0
                mutable.addAttribute(.paragraphStyle, value: copiedPara, range: firstParaRange)
                return (mutable, true)
            }

            func splitOversizedPair(
                pairIndex: Int,
                tFullAttr: NSAttributedString,
                oFullAttr: NSAttributedString,
                tFS: CTFramesetter,
                oFS: CTFramesetter?,
                initialTH: CGFloat,
                initialOH: CGFloat,
                showOrig: Bool
            ) {
                let tNS = tFullAttr.string as NSString
                let oNS = (showOrig ? oFullAttr.string : "") as NSString

                var tOffset = 0
                var oOffset = 0
                var firstChunk = true

                while tOffset < tNS.length || oOffset < oNS.length {
                    tOffset = skipLeadingNewlines(in: tNS, from: tOffset)
                    oOffset = skipLeadingNewlines(in: oNS, from: oOffset)
                    guard tOffset < tNS.length || oOffset < oNS.length else { break }

                    let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                    let avail = usableHeight - usedHeight - topGap
                    let hasOccupied = pageHasHeaderOrSlices()
                    let hasT = tOffset < tNS.length
                    let hasO = oFS != nil && oOffset < oNS.length

                    let minT = hasT
                        ? NovelCoreTextEngine.firstLineMinHeight(framesetter: tFS, totalLength: tNS.length, offset: tOffset, width: usableWidth, fallbackFont: bodyFont)
                        : 0
                    let minO: CGFloat = if hasO, let oFS {
                        NovelCoreTextEngine.firstLineMinHeight(framesetter: oFS, totalLength: oNS.length, offset: oOffset, width: origMeasureWidth, fallbackFont: origFont)
                    } else {
                        0
                    }

                    var tSliceText = ""
                    var tSliceAttr: NSAttributedString? = nil
                    var tUsedH: CGFloat = 0
                    var oSliceText = ""
                    var oSliceAttr: NSAttributedString? = nil
                    var oUsedH: CGFloat = 0

                    if hasT && hasO, let oFS {
                        if (minT + 5 + minO) <= avail {
                            // Reuse initial whole-pair measurements at offset 0 and existing CTFramesetters on continuation chunks.
                            let remTH = tOffset == 0
                                ? initialTH
                                : NovelCoreTextEngine.measureRemainingHeight(framesetter: tFS, totalLength: tNS.length, offset: tOffset, width: usableWidth)
                            let remOH = oOffset == 0
                                ? initialOH
                                : NovelCoreTextEngine.measureRemainingHeight(framesetter: oFS, totalLength: oNS.length, offset: oOffset, width: origMeasureWidth)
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
                                    let rawSub = tFullAttr.attributedSubstring(from: NSRange(location: tOffset, length: trimEnd - tOffset))
                                    let isMidPara = tOffset > 0 && tNS.character(at: tOffset - 1) != 0x0A
                                    let (sub, didModify) = strippingFirstParagraphIndent(from: rawSub, clearIndent: isMidPara)
                                    tSliceText = sub.string
                                    tSliceAttr = sub
                                    tUsedH = (!didModify && (end - trimEnd) <= 1)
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
                                    oSliceText = sub.string
                                    oSliceAttr = sub
                                    oUsedH = (end - trimEnd) <= 1
                                        ? oFit.height
                                        : NovelCoreTextEngine.measureHeight(attributed: sub, width: origMeasureWidth)
                                }
                                oOffset = max(end, oOffset + 1)
                            }
                        } else if hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        } else {
                            // Narrow viewport + large font where 1 line of translation + 1 line of original won't both fit:
                            // render translation lines cleanly on this page, then original on the following page (zero clipping!).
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
                                    let rawSub = tFullAttr.attributedSubstring(from: NSRange(location: tOffset, length: trimEnd - tOffset))
                                    let isMidPara = tOffset > 0 && tNS.character(at: tOffset - 1) != 0x0A
                                    let (sub, didModify) = strippingFirstParagraphIndent(from: rawSub, clearIndent: isMidPara)
                                    tSliceText = sub.string
                                    tSliceAttr = sub
                                    tUsedH = (!didModify && (end - trimEnd) <= 1)
                                        ? tFit.height
                                        : NovelCoreTextEngine.measureHeight(attributed: sub, width: usableWidth)
                                }
                                tOffset = max(end, tOffset + 1)
                            }
                        }
                    } else if hasT {
                        if minT > avail && hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        }
                        if let tFit = NovelCoreTextEngine.nextFittedSlice(
                            framesetter: tFS,
                            nsText: tNS,
                            offset: tOffset,
                            width: usableWidth,
                            maxHeight: avail,
                            fallbackFont: bodyFont,
                            forceAtLeastOneLine: !hasOccupied
                        ) {
                            let end = min(tNS.length, tOffset + tFit.length)
                            var trimEnd = end
                            while trimEnd > tOffset && tNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                            if trimEnd > tOffset {
                                let rawSub = tFullAttr.attributedSubstring(from: NSRange(location: tOffset, length: trimEnd - tOffset))
                                let isMidPara = tOffset > 0 && tNS.character(at: tOffset - 1) != 0x0A
                                let (sub, didModify) = strippingFirstParagraphIndent(from: rawSub, clearIndent: isMidPara)
                                tSliceText = sub.string
                                tSliceAttr = sub
                                tUsedH = (!didModify && (end - trimEnd) <= 1)
                                    ? tFit.height
                                    : NovelCoreTextEngine.measureHeight(attributed: sub, width: usableWidth)
                            }
                            tOffset = max(end, tOffset + 1)
                        } else if hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        }
                    } else if hasO, let oFS {
                        if minO > avail && hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        }
                        if let oFit = NovelCoreTextEngine.nextFittedSlice(
                            framesetter: oFS,
                            nsText: oNS,
                            offset: oOffset,
                            width: origMeasureWidth,
                            maxHeight: avail,
                            fallbackFont: origFont,
                            forceAtLeastOneLine: !hasOccupied
                        ) {
                            let end = min(oNS.length, oOffset + oFit.length)
                            var trimEnd = end
                            while trimEnd > oOffset && oNS.character(at: trimEnd - 1) == 0x0A { trimEnd -= 1 }
                            if trimEnd > oOffset {
                                let sub = oFullAttr.attributedSubstring(from: NSRange(location: oOffset, length: trimEnd - oOffset))
                                oSliceText = sub.string
                                oSliceAttr = sub
                                oUsedH = (end - trimEnd) <= 1
                                    ? oFit.height
                                    : NovelCoreTextEngine.measureHeight(attributed: sub, width: origMeasureWidth)
                            }
                            oOffset = max(end, oOffset + 1)
                        } else if hasOccupied {
                            commitPage(allowTitleOnlyPage0: true)
                            continue
                        }
                    }

                    if !tSliceText.isEmpty || !oSliceText.isEmpty {
                        pairSerial += 1
                        sliceSerial += 1
                        let subPair = NovelBilingualPair(
                            id: pairSerial,
                            translated: tSliceText,
                            original: oSliceText,
                            isContinuation: !firstChunk,
                            translatedAttributed: tSliceAttr,
                            originalAttributed: oSliceAttr,
                            translatedHeight: tUsedH,
                            originalHeight: oUsedH
                        )
                        let subH = tUsedH + (!tSliceText.isEmpty && !oSliceText.isEmpty ? 5 : 0) + oUsedH
                        let relOffset = Double(pairIndex) / Double(totalPairs)
                        appendSlice(
                            .bilingualProseSlice(
                                id: "b-\(blockID)-\(sliceSerial)",
                                sourceBlockID: blockID,
                                pairs: [subPair],
                                originalText: originalText,
                                translatedText: translatedText,
                                relativeOffset: relOffset
                            ),
                            addedHeight: subH
                        )
                        firstChunk = false
                    }

                    if tOffset < tNS.length || oOffset < oNS.length {
                        commitPage()
                    }
                }
            }

            for (idx, pair) in pairs.enumerated() {
                if job.checkCancellation && Task.isCancelled { return }
                let tFormatted = NovelTypography.formatProse(pair.translated, firstLineIndent: firstLineIndent)
                let oFormatted = NovelTypography.formatProse(pair.original, firstLineIndent: false)
                let tAttr = NovelTypography.buildPlainAttributedProse(
                    text: tFormatted,
                    fontSize: fontSize,
                    lineSpacing: lineSpacing,
                    extraLineSpacingOverride: bodyExtraLineSpacing,
                    paragraphSpacing: paraSpacing,
                    fontFamily: fontFamily,
                    bold: isBoldText,
                    justified: justified,
                    textColor: readerTheme.primaryUITextColor
                )
                let origSegs = pair.originalSegments
                let hasRichOrig = origSegs.map { Self.hasRichInlineSegments($0) } ?? false
                let showOrig = !oFormatted.isEmpty && (pair.translated != pair.original || hasRichOrig)
                let oAttr: NSAttributedString
                if showOrig, hasRichOrig, let origSegs {
                    oAttr = NovelTypography.buildAttributedProse(
                        segments: origSegs,
                        fontSize: origFontSize,
                        lineSpacing: lineSpacing,
                        extraLineSpacingOverride: origExtraLineSpacing,
                        paragraphSpacing: paraSpacing,
                        fontFamily: fontFamily,
                        bold: false,
                        firstLineIndent: false,
                        justified: justified,
                        textColor: readerTheme.secondaryUITextColor,
                        secondaryColor: readerTheme.secondaryUITextColor.withAlphaComponent(0.82),
                        translatedOverride: nil
                    )
                } else {
                    oAttr = NovelTypography.buildPlainAttributedProse(
                        text: showOrig ? oFormatted : "",
                        fontSize: origFontSize,
                        lineSpacing: lineSpacing,
                        extraLineSpacingOverride: origExtraLineSpacing,
                        paragraphSpacing: paraSpacing,
                        fontFamily: fontFamily,
                        bold: false,
                        justified: justified,
                        textColor: readerTheme.secondaryUITextColor
                    )
                }

                let tNS = tAttr.string as NSString
                let oNS = (showOrig ? oAttr.string : "") as NSString
                let tFS = CTFramesetterCreateWithAttributedString(tAttr)
                let oFS: CTFramesetter? = (showOrig && oNS.length > 0) ? CTFramesetterCreateWithAttributedString(oAttr) : nil

                let tH = tNS.length > 0
                    ? NovelCoreTextEngine.measureRemainingHeight(framesetter: tFS, totalLength: tNS.length, offset: 0, width: usableWidth)
                    : 0
                let oH: CGFloat = if let oFS {
                    NovelCoreTextEngine.measureRemainingHeight(framesetter: oFS, totalLength: oNS.length, offset: 0, width: origMeasureWidth)
                } else {
                    0
                }
                let pairHeight = tH + (showOrig ? (5 + oH) : 0)

                let baseGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                let interPairGap: CGFloat = pendingPairs.isEmpty ? 0 : max(8, paraSpacing + 2)
                let projectedHeight = usedHeight + (pendingPairs.isEmpty ? baseGap : (baseGap + pendingHeight)) + interPairGap + pairHeight

                if projectedHeight > usableHeight {
                    // Flush already-fitted pairs onto the current page first, WITHOUT abandoning remaining space.
                    flushPending()

                    let topGapAfterFlush: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                    let availAfterFlush = usableHeight - usedHeight - topGapAfterFlush

                    if pairHeight > availAfterFlush {
                        let minT = tNS.length > 0
                            ? NovelCoreTextEngine.firstLineMinHeight(framesetter: tFS, totalLength: tNS.length, offset: 0, width: usableWidth, fallbackFont: bodyFont)
                            : 0
                        let minO: CGFloat = if let oFS {
                            NovelCoreTextEngine.firstLineMinHeight(framesetter: oFS, totalLength: oNS.length, offset: 0, width: origMeasureWidth, fallbackFont: origFont)
                        } else {
                            0
                        }
                        let minRequired = minT + (showOrig && minO > 0 ? (5 + minO) : 0)

                        if !pageHasHeaderOrSlices() || availAfterFlush >= minRequired {
                            // Split cleanly across the remaining space of the current page instead of kicking the entire paragraph off-screen.
                            splitOversizedPair(
                                pairIndex: idx,
                                tFullAttr: tAttr,
                                oFullAttr: oAttr,
                                tFS: tFS,
                                oFS: oFS,
                                initialTH: tH,
                                initialOH: oH,
                                showOrig: showOrig
                            )
                            continue
                        } else {
                            // Fewer than one bilingual line left on this page: advance cleanly to the next page.
                            commitPage(allowTitleOnlyPage0: true)
                            let freshAvail = usableHeight - usedHeight
                            if pairHeight > freshAvail {
                                splitOversizedPair(
                                    pairIndex: idx,
                                    tFullAttr: tAttr,
                                    oFullAttr: oAttr,
                                    tFS: tFS,
                                    oFS: oFS,
                                    initialTH: tH,
                                    initialOH: oH,
                                    showOrig: showOrig
                                )
                                continue
                            }
                        }
                    }
                }

                if pendingPairs.isEmpty {
                    pendingFirstPairIndex = idx
                } else {
                    pendingHeight += max(8, paraSpacing + 2)
                }
                pairSerial += 1
                pendingPairs.append(
                    NovelBilingualPair(
                        id: pairSerial,
                        translated: tFormatted,
                        original: showOrig ? oFormatted : "",
                        isContinuation: false,
                        translatedAttributed: tAttr,
                        originalAttributed: showOrig ? oAttr : nil,
                        translatedHeight: tH,
                        originalHeight: oH
                    )
                )
                pendingHeight += pairHeight
            }
            flushPending()
        }

        for block in allBlocks[startBlockArrayIdx...] {
            if job.checkCancellation && Task.isCancelled {
                return []
            }
            switch block {
            case let .pageBreak(_, pageNum):
                // Never force a screen page break on Pixiv `[newpage]` — track Pixiv page silently for cloud bookmarks.
                pixivPage = max(pixivPage + 1, pageNum)
                continue

            case let .chapter(id, title, pageIndex):
                let translatedChapter = showTranslation ? translatedChapters[id] : nil
                let displayTitle = translatedChapter ?? title
                let chTitleFont = NovelTypography.font(size: min(26, fontSize + 4), family: fontFamily, weight: .semibold)
                var chHeight = NovelCoreTextEngine.measurePlainTextHeight(displayTitle, font: chTitleFont, extraLineSpacing: 0, width: usableWidth)
                if bilingualActive,
                   let tr = translatedChapter,
                   tr.trimmingCharacters(in: .whitespacesAndNewlines) != title.trimmingCharacters(in: .whitespacesAndNewlines) {
                    let chSubFont = NovelTypography.font(size: max(12, fontSize - 2), family: fontFamily, weight: .regular)
                    chHeight += 6 + NovelCoreTextEngine.measurePlainTextHeight(title, font: chSubFont, extraLineSpacing: 0, width: usableWidth)
                }
                // Accent capsule bar (2.5pt + 6pt VStack spacing) + top padding (10pt) + 2pt safety
                chHeight += 8.5 + 10 + 2

                // Only break before a chapter heading if the current page already used > 78% of its vertical height
                // OR there isn't room for the heading + at least 2–3 lines of body below it (preventing orphan headings).
                let minFollowingBody = bodyLinePitch * 2.5 + sliceSpacing
                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                if pageHasHeaderOrSlices() && (usedHeight > usableHeight * 0.78 || (usedHeight + topGap + chHeight + minFollowingBody) > usableHeight) {
                    commitPage(allowTitleOnlyPage0: true)
                }
                sliceSerial += 1
                appendSlice(
                    .chapter(
                        id: "c-\(id)-\(sliceSerial)",
                        sourceBlockID: id,
                        title: title,
                        translatedTitle: translatedChapter,
                        pageIndex: pageIndex
                    ),
                    addedHeight: chHeight
                )

            case let .prose(id, segments, plainText):
                // 用户决策：翻页分页严禁以未完成的流式中间态译文参与排版，采用正向白名单仅读取已进入 completedProseBlockIDs 的定稿译文。
                let trimmedTranslation: String? = {
                    guard showTranslation,
                          completedProseBlockIDs.contains(id),
                          let raw = translatedBlocks[id]?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !raw.isEmpty else { return nil }
                    return raw
                }()

                if bilingualActive, let translated = trimmedTranslation {
                    let pairs = NovelProseBlockRow.richBilingualPairs(
                        translated: translated,
                        original: plainText,
                        originalSegments: segments
                    )
                    if !pairs.isEmpty {
                        paginateBilingualProse(
                            blockID: id,
                            translatedText: translated,
                            originalText: plainText,
                            pairs: pairs
                        )
                        continue
                    }
                }

                let trimmedPlain = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if let translated = trimmedTranslation,
                   translated != trimmedPlain || !Self.hasRichInlineSegments(segments) {
                    paginatePlainProse(
                        blockID: id,
                        displayRaw: translated,
                        originalText: plainText,
                        translatedText: translated,
                        isShowingTranslation: true,
                        segments: segments
                    )
                } else if Self.hasRichInlineSegments(segments) {
                    paginateRichAttributedProse(
                        blockID: id,
                        segments: segments,
                        originalText: plainText
                    )
                } else {
                    paginatePlainProse(
                        blockID: id,
                        displayRaw: plainText,
                        originalText: plainText,
                        translatedText: nil,
                        isShowingTranslation: false,
                        segments: segments
                    )
                }

            case let .pixivImage(id, illustId, pageIndex, previewURL):
                let cardHeight = metrics.imageCardReservedHeight
                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                if pageHasHeaderOrSlices() && (usedHeight + topGap + cardHeight) > usableHeight {
                    commitPage(allowTitleOnlyPage0: true)
                }
                sliceSerial += 1
                appendSlice(
                    .pixivImage(
                        id: "pi-\(id)-\(sliceSerial)",
                        sourceBlockID: id,
                        illustId: illustId,
                        pageIndex: pageIndex,
                        previewURL: previewURL
                    ),
                    addedHeight: cardHeight,
                    isImage: true
                )

            case let .uploadedImage(id, imageId, url):
                let cardHeight = metrics.imageCardReservedHeight
                let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceSpacing
                if pageHasHeaderOrSlices() && (usedHeight + topGap + cardHeight) > usableHeight {
                    commitPage(allowTitleOnlyPage0: true)
                }
                sliceSerial += 1
                appendSlice(
                    .uploadedImage(
                        id: "ui-\(id)-\(sliceSerial)",
                        sourceBlockID: id,
                        imageId: imageId,
                        url: url
                    ),
                    addedHeight: cardHeight,
                    isImage: true
                )
            }
        }
        commitPage()

        if pages.isEmpty {
            pages = [
                NovelRenderedPage(
                    id: 0,
                    pixivPageNumber: 1,
                    maxPixivPageNumber: 1,
                    slices: [],
                    estimatedUsedHeight: 0,
                    hasImage: false
                ),
            ]
        }
        return pages
    }
}

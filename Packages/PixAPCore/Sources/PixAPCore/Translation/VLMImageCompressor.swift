import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Platform-agnostic CoreGraphics + CoreText + ImageIO image preparation for VLM probes and
/// Set-of-Mark (SoM) comic/illustration translation uploads (`1280–1440px` long side, `<= 380 KB` JPEG).
public enum VLMImageCompressor {
    private static let somPaletteRGB: [(r: CGFloat, g: CGFloat, b: CGFloat)] = [
        (0.00, 0.68, 0.96),
        (0.92, 0.16, 0.48),
        (0.08, 0.72, 0.36),
        (0.96, 0.48, 0.05),
        (0.56, 0.24, 0.92),
    ]

    /// Generates a tiny 96×96 high-contrast JPEG containing "739" for cheap vision capability probing (~2 KB).
    public static func makeVisionProbeJPEGData() -> Data? {
        let width = 96
        let height = 96
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let cg = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return nil
        }

        let white = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!
        let black = CGColor(colorSpace: colorSpace, components: [0, 0, 0, 1])!
        cg.setFillColor(white)
        cg.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = makeBoldCTFont(size: 34)
        let attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: black,
        ]
        guard let attrStr = CFAttributedStringCreate(nil, "739" as CFString, attrs as CFDictionary) else {
            return nil
        }
        let line = CTLineCreateWithAttributedString(attrStr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let originX = floor((CGFloat(width) - lineWidth) * 0.5)
        let baselineY = floor((CGFloat(height) - (ascent + descent)) * 0.5 + descent)
        cg.textMatrix = .identity
        cg.textPosition = CGPoint(x: originX, y: baselineY)
        CTLineDraw(line, cg)

        guard let outputImage = cg.makeImage() else { return nil }
        return encodeJPEG(outputImage, quality: 0.85)
    }

    /// Scales and compresses an artwork `CGImage` to keep VLM payload fast & lightweight (`<= 380 KB`),
    /// optionally drawing non-occluding Set-of-Mark (SoM) numbered outlines onto the temporary VLM copy
    /// so the model grounds every anchor visually from pixels with zero OCR-text hallucination poisoning.
    public static func compressImageForVLM(
        _ cgImage: CGImage,
        anchors: [ImageTextAnchor] = []
    ) -> (data: Data, width: CGFloat, height: CGFloat)? {
        let srcW = CGFloat(cgImage.width)
        let srcH = CGFloat(cgImage.height)
        guard srcW > 4, srcH > 4, srcW.isFinite, srcH.isFinite else { return nil }

        let aspect = max(srcW / srcH, srcH / srcW)
        let maxSide: CGFloat = aspect > 1.85 ? 1440 : 1280
        let ratio = min(1.0, maxSide / max(srcW, srcH))
        let targetW = max(1, (srcW * ratio).rounded())
        let targetH = max(1, (srcH * ratio).rounded())
        let aspectRatio = targetW / max(1, targetH)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let cg = CGContext(
            data: nil,
            width: Int(targetW),
            height: Int(targetH),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return nil
        }

        let white = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])!
        let whiteStroke = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.9])!
        cg.setFillColor(white)
        cg.fill(CGRect(x: 0, y: 0, width: targetW, height: targetH))
        cg.interpolationQuality = .high
        cg.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))

        if !anchors.isEmpty {
            for anchor in anchors.prefix(64) {
                let rgb = somPaletteRGB[max(0, anchor.id - 1) % somPaletteRGB.count]
                let colFill = CGColor(colorSpace: colorSpace, components: [rgb.r, rgb.g, rgb.b, 1.0])!
                let colStroke = CGColor(colorSpace: colorSpace, components: [rgb.r, rgb.g, rgb.b, 0.92])!

                let r = anchor.normalizedRect
                let uiRect = CGRect(
                    x: r.minX * targetW,
                    y: r.minY * targetH,
                    width: r.width * targetW,
                    height: r.height * targetH
                )
                let isTilted = abs(anchor.angleDeg) >= 6.0

                // Convert UIKit top-left center & clockwise angle to standard CGContext bottom-left Y-up space.
                cg.saveGState()
                cg.translateBy(x: uiRect.midX, y: targetH - uiRect.midY)
                if isTilted {
                    cg.rotate(by: -CGFloat(anchor.angleDeg * .pi / 180.0))
                }
                let loc = CGRect(
                    x: -uiRect.width * 0.5 - 2,
                    y: -uiRect.height * 0.5 - 2,
                    width: uiRect.width + 4,
                    height: uiRect.height + 4
                )
                cg.setStrokeColor(whiteStroke)
                cg.setLineWidth(3.4)
                cg.stroke(loc)
                cg.setStrokeColor(colStroke)
                cg.setLineWidth(1.8)
                cg.stroke(loc)
                cg.restoreGState()

                // Compact corner number badge placed outside top-left edge so glyphs remain unobstructed.
                let aabb = anchor.axisAlignedRect(aspectRatio: aspectRatio)
                let badgeH: CGFloat = max(17, min(22, targetW * 0.022))
                let labelStr = "\(anchor.id)"
                let badgeW: CGFloat = max(badgeH, badgeH * 0.72 * CGFloat(labelStr.count) + 6)
                let bx = min(max(2, aabb.minX * targetW - 2), targetW - badgeW - 2)
                let byUI = max(2, aabb.minY * targetH - badgeH + 2)
                let badgeRectCG = CGRect(
                    x: bx,
                    y: targetH - byUI - badgeH,
                    width: badgeW,
                    height: badgeH
                )

                let pillPath = CGPath(roundedRect: badgeRectCG, cornerWidth: 4, cornerHeight: 4, transform: nil)
                cg.saveGState()
                cg.addPath(pillPath)
                cg.setFillColor(colFill)
                cg.fillPath()
                cg.addPath(pillPath)
                cg.setStrokeColor(white)
                cg.setLineWidth(1.2)
                cg.strokePath()
                cg.restoreGState()

                let badgeFont = makeBoldCTFont(size: badgeH * 0.68)
                let attrs: [CFString: Any] = [
                    kCTFontAttributeName: badgeFont,
                    kCTForegroundColorAttributeName: white,
                ]
                if let attrStr = CFAttributedStringCreate(nil, labelStr as CFString, attrs as CFDictionary) {
                    let line = CTLineCreateWithAttributedString(attrStr)
                    var ascent: CGFloat = 0
                    var descent: CGFloat = 0
                    var leading: CGFloat = 0
                    let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
                    let textX = badgeRectCG.midX - textWidth * 0.5
                    let baselineY = badgeRectCG.minY + (badgeRectCG.height - (ascent + descent)) * 0.5 + descent
                    cg.textMatrix = .identity
                    cg.textPosition = CGPoint(x: textX, y: baselineY)
                    CTLineDraw(line, cg)
                }
            }
        }

        guard let outputImage = cg.makeImage() else { return nil }

        let maxBytes = 380 * 1024
        let initialQualities: [CGFloat] = [0.80, 0.70, 0.58, 0.50, 0.40, 0.32]
        let retryQualities: [CGFloat] = [0.58, 0.45, 0.35, 0.25]
        var currentImage = outputImage
        var currentW = targetW
        var currentH = targetH
        var smallestData: Data?
        var smallestW = currentW
        var smallestH = currentH

        for round in 0...2 {
            if round > 0 {
                let nextW = max(1, (currentW * 0.80).rounded())
                let nextH = max(1, (currentH * 0.80).rounded())
                guard let downscaled = downscaleCGImage(currentImage, width: Int(nextW), height: Int(nextH)) else {
                    break
                }
                currentImage = downscaled
                currentW = nextW
                currentH = nextH
            }
            let qualities = round == 0 ? initialQualities : retryQualities
            for quality in qualities {
                if let data = encodeJPEG(currentImage, quality: quality) {
                    if smallestData == nil || data.count < smallestData!.count {
                        smallestData = data
                        smallestW = currentW
                        smallestH = currentH
                    }
                    if data.count <= maxBytes {
                        return (data, currentW, currentH)
                    }
                }
            }
        }
        guard let fallback = smallestData else { return nil }
        return (fallback, smallestW, smallestH)
    }

    private static func downscaleCGImage(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private static func makeBoldCTFont(size: CGFloat) -> CTFont {
        if let base = CTFontCreateUIFontForLanguage(.system, size, nil) {
            if let bold = CTFontCreateCopyWithSymbolicTraits(base, size, nil, .boldTrait, .boldTrait) {
                return bold
            }
            return base
        }
        return CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    }

    private static func encodeJPEG(_ cgImage: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
        ]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}

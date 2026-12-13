import CoreGraphics
import Foundation

/// Geometry snapshot of a single rendered comic translation bubble projected into the
/// full-screen viewer coordinate space, used to pick the largest eligible spotlight target.
public struct ComicSpotlightCandidate: Sendable, Equatable {
    public let index: Int
    public let center: CGPoint
    /// Unrotated width/height of the rendered bubble on screen (already scaled by zoom).
    public let size: CGSize
    public let rotationRadians: CGFloat
    public let cornerRadius: CGFloat
    /// Axis-aligned bounding rectangle of the (possibly rotated) bubble in viewer coordinates.
    public let boundingRect: CGRect
    /// Normalized area (`normalizedRect.width * normalizedRect.height`) relative to the artwork.
    public let normalizedArea: CGFloat
    public let hasTranslatedText: Bool
    public let isPeekingOriginal: Bool

    public init(
        index: Int,
        center: CGPoint,
        size: CGSize,
        rotationRadians: CGFloat,
        cornerRadius: CGFloat,
        boundingRect: CGRect,
        normalizedArea: CGFloat,
        hasTranslatedText: Bool,
        isPeekingOriginal: Bool
    ) {
        self.index = index
        self.center = center
        self.size = size
        self.rotationRadians = rotationRadians
        self.cornerRadius = cornerRadius
        self.boundingRect = boundingRect
        self.normalizedArea = normalizedArea
        self.hasTranslatedText = hasTranslatedText
        self.isPeekingOriginal = isPeekingOriginal
    }
}

public struct ComicSpotlightSelection: Sendable, Equatable {
    public let candidate: ComicSpotlightCandidate
    public let visibleRect: CGRect
    public let effectiveVisibleArea: CGFloat
    public let visibleFraction: CGFloat

    public init(
        candidate: ComicSpotlightCandidate,
        visibleRect: CGRect,
        effectiveVisibleArea: CGFloat,
        visibleFraction: CGFloat
    ) {
        self.candidate = candidate
        self.visibleRect = visibleRect
        self.effectiveVisibleArea = effectiveVisibleArea
        self.visibleFraction = visibleFraction
    }
}

public enum ComicSpotlightPointerDirection: Sendable, Equatable {
    case up
    case down
    case left
    case right
    case none
}

public struct ComicSpotlightCardPlacement: Sendable, Equatable {
    public let cardFrame: CGRect
    public let pointerDirection: ComicSpotlightPointerDirection
    public let pointerCenter: CGPoint

    public init(
        cardFrame: CGRect,
        pointerDirection: ComicSpotlightPointerDirection,
        pointerCenter: CGPoint
    ) {
        self.cardFrame = cardFrame
        self.pointerDirection = pointerDirection
        self.pointerCenter = pointerCenter
    }
}

/// Pure geometric evaluator for the one-time comic translation "tap to peek original" spotlight guide.
///
/// 用户决策：仅当页面存在有效译文且有面积不是特别小的译文区域实际覆盖原图并清晰可见于当前屏幕时，
/// 才触发首次聚光引导，并聚焦屏幕上可见面积最大的单个译文气泡，同时将提示卡片智能放置在
/// 不遮挡该译文、不越出安全区的屏幕合适位置。
public enum ComicSpotlightGeometryEvaluator {
    /// Minimum short edge on screen (pt); accommodates narrow vertical CJK speech bubbles while rejecting tiny specks.
    public static let minimumShortSide: CGFloat = 24
    /// Minimum long edge on screen (pt).
    public static let minimumLongSide: CGFloat = 42
    /// Minimum visible on-screen area (pt²) — e.g. >= 40×40 pt or ~26×62 pt — so tiny SFX/numbers never trigger the guide.
    public static let minimumVisibleArea: CGFloat = 1_600
    /// Minimum normalized fraction of the artwork area (0.25%) so zooming 4x into a tiny speck never fools the area check.
    public static let minimumNormalizedArea: CGFloat = 0.0025
    /// Minimum fraction of the bubble's bounding box that must lie inside the visible viewer canvas.
    public static let minimumVisibleFraction: CGFloat = 0.65

    /// Picks the single qualifying translated bubble with the largest visible on-screen area,
    /// or `nil` if no translated bubble on screen meets the coverage/size/visibility criteria.
    public static func selectLargestEligible(
        from candidates: [ComicSpotlightCandidate],
        in viewerBounds: CGRect
    ) -> ComicSpotlightSelection? {
        guard viewerBounds.width > 100, viewerBounds.height > 100 else { return nil }
        let screenClip = viewerBounds.insetBy(dx: 4, dy: 4)
        guard screenClip.width > 40, screenClip.height > 40 else { return nil }
        let screenCenter = CGPoint(x: viewerBounds.midX, y: viewerBounds.midY)

        var best: ComicSpotlightSelection?
        for item in candidates {
            guard item.hasTranslatedText,
                  !item.isPeekingOriginal,
                  item.size.width.isFinite,
                  item.size.height.isFinite,
                  item.size.width > 4,
                  item.size.height > 4,
                  item.normalizedArea >= minimumNormalizedArea else {
                continue
            }
            let minSide = min(item.size.width, item.size.height)
            let maxSide = max(item.size.width, item.size.height)
            guard minSide >= minimumShortSide, maxSide >= minimumLongSide else { continue }

            let boundingArea = item.boundingRect.width * item.boundingRect.height
            guard boundingArea > 1 else { continue }
            let visibleRect = item.boundingRect.intersection(screenClip)
            guard !visibleRect.isNull, !visibleRect.isEmpty else { continue }

            let visibleFraction = min(1.0, (visibleRect.width * visibleRect.height) / boundingArea)
            guard visibleFraction >= minimumVisibleFraction else { continue }

            let exactOnScreenArea = item.size.width * item.size.height
            let effectiveVisibleArea = exactOnScreenArea * visibleFraction
            guard effectiveVisibleArea >= minimumVisibleArea else { continue }

            let selection = ComicSpotlightSelection(
                candidate: item,
                visibleRect: visibleRect,
                effectiveVisibleArea: effectiveVisibleArea,
                visibleFraction: visibleFraction
            )

            if let currentBest = best {
                let areaDiff = selection.effectiveVisibleArea - currentBest.effectiveVisibleArea
                if areaDiff > 1.0 {
                    best = selection
                } else if abs(areaDiff) <= 1.0 {
                    if selection.candidate.normalizedArea > currentBest.candidate.normalizedArea + 0.0001 {
                        best = selection
                    } else if abs(selection.candidate.normalizedArea - currentBest.candidate.normalizedArea) <= 0.0001 {
                        let dNew = hypot(item.center.x - screenCenter.x, item.center.y - screenCenter.y)
                        let dOld = hypot(currentBest.candidate.center.x - screenCenter.x, currentBest.candidate.center.y - screenCenter.y)
                        if dNew < dOld {
                            best = selection
                        }
                    }
                }
            } else {
                best = selection
            }
        }
        return best
    }

    /// Computes a collision-free Liquid Glass coach mark card frame + directional pointer
    /// inside `safeRect` for a spotlighted bubble at `spotlightBoundingRect`.
    public static func computeCardPlacement(
        spotlightBoundingRect: CGRect,
        spotlightCenter: CGPoint,
        safeRect: CGRect,
        measureCardSize: (_ maxWidth: CGFloat) -> CGSize,
        gap: CGFloat = 18,
        pointerInset: CGFloat = 24
    ) -> ComicSpotlightCardPlacement {
        let clampedSafe = CGRect(
            x: safeRect.minX,
            y: safeRect.minY,
            width: max(120, safeRect.width),
            height: max(100, safeRect.height)
        )
        let defaultMaxWidth = min(296, clampedSafe.width)
        let verticalCardSize = clampedCardSize(measureCardSize(defaultMaxWidth), inside: clampedSafe)

        let spaceBelow = clampedSafe.maxY - (spotlightBoundingRect.maxY + gap)
        let spaceAbove = (spotlightBoundingRect.minY - gap) - clampedSafe.minY

        let fitsBelow = spaceBelow >= verticalCardSize.height
        let fitsAbove = spaceAbove >= verticalCardSize.height

        func makeBelow() -> ComicSpotlightCardPlacement {
            let x = clamp(
                spotlightCenter.x - verticalCardSize.width * 0.5,
                min: clampedSafe.minX,
                max: max(clampedSafe.minX, clampedSafe.maxX - verticalCardSize.width)
            )
            let y = clamp(
                spotlightBoundingRect.maxY + gap,
                min: clampedSafe.minY,
                max: max(clampedSafe.minY, clampedSafe.maxY - verticalCardSize.height)
            )
            let frame = CGRect(x: x, y: y, width: verticalCardSize.width, height: verticalCardSize.height)
            let px = clamp(spotlightCenter.x, min: frame.minX + pointerInset, max: frame.maxX - pointerInset)
            let py = max(spotlightBoundingRect.maxY + 6, frame.minY - 7)
            return ComicSpotlightCardPlacement(
                cardFrame: frame,
                pointerDirection: .up,
                pointerCenter: CGPoint(x: px, y: py)
            )
        }

        func makeAbove() -> ComicSpotlightCardPlacement {
            let x = clamp(
                spotlightCenter.x - verticalCardSize.width * 0.5,
                min: clampedSafe.minX,
                max: max(clampedSafe.minX, clampedSafe.maxX - verticalCardSize.width)
            )
            let y = clamp(
                spotlightBoundingRect.minY - gap - verticalCardSize.height,
                min: clampedSafe.minY,
                max: max(clampedSafe.minY, clampedSafe.maxY - verticalCardSize.height)
            )
            let frame = CGRect(x: x, y: y, width: verticalCardSize.width, height: verticalCardSize.height)
            let px = clamp(spotlightCenter.x, min: frame.minX + pointerInset, max: frame.maxX - pointerInset)
            let py = min(spotlightBoundingRect.minY - 6, frame.maxY + 7)
            return ComicSpotlightCardPlacement(
                cardFrame: frame,
                pointerDirection: .down,
                pointerCenter: CGPoint(x: px, y: py)
            )
        }

        if fitsBelow && fitsAbove {
            return spaceBelow >= spaceAbove ? makeBelow() : makeAbove()
        } else if fitsBelow {
            return makeBelow()
        } else if fitsAbove {
            return makeAbove()
        }

        // Neither top nor bottom fits cleanly (e.g. tall vertical speech bubble or landscape phone):
        // try left and right flanking placements.
        let spaceLeft = (spotlightBoundingRect.minX - gap) - clampedSafe.minX
        let spaceRight = clampedSafe.maxX - (spotlightBoundingRect.maxX + gap)
        let minSideWidth: CGFloat = 200

        let leftSize = spaceLeft >= minSideWidth
            ? clampedCardSize(measureCardSize(min(defaultMaxWidth, spaceLeft)), inside: clampedSafe)
            : .zero
        let rightSize = spaceRight >= minSideWidth
            ? clampedCardSize(measureCardSize(min(defaultMaxWidth, spaceRight)), inside: clampedSafe)
            : .zero

        let fitsLeft = spaceLeft >= minSideWidth && leftSize.width <= spaceLeft + 1 && leftSize.height <= clampedSafe.height
        let fitsRight = spaceRight >= minSideWidth && rightSize.width <= spaceRight + 1 && rightSize.height <= clampedSafe.height

        func makeLeft() -> ComicSpotlightCardPlacement {
            let x = clamp(
                spotlightBoundingRect.minX - gap - leftSize.width,
                min: clampedSafe.minX,
                max: max(clampedSafe.minX, clampedSafe.maxX - leftSize.width)
            )
            let y = clamp(
                spotlightCenter.y - leftSize.height * 0.5,
                min: clampedSafe.minY,
                max: max(clampedSafe.minY, clampedSafe.maxY - leftSize.height)
            )
            let frame = CGRect(x: x, y: y, width: leftSize.width, height: leftSize.height)
            let px = min(spotlightBoundingRect.minX - 6, frame.maxX + 7)
            let py = clamp(spotlightCenter.y, min: frame.minY + pointerInset, max: frame.maxY - pointerInset)
            return ComicSpotlightCardPlacement(
                cardFrame: frame,
                pointerDirection: .right,
                pointerCenter: CGPoint(x: px, y: py)
            )
        }

        func makeRight() -> ComicSpotlightCardPlacement {
            let x = clamp(
                spotlightBoundingRect.maxX + gap,
                min: clampedSafe.minX,
                max: max(clampedSafe.minX, clampedSafe.maxX - rightSize.width)
            )
            let y = clamp(
                spotlightCenter.y - rightSize.height * 0.5,
                min: clampedSafe.minY,
                max: max(clampedSafe.minY, clampedSafe.maxY - rightSize.height)
            )
            let frame = CGRect(x: x, y: y, width: rightSize.width, height: rightSize.height)
            let px = max(spotlightBoundingRect.maxX + 6, frame.minX - 7)
            let py = clamp(spotlightCenter.y, min: frame.minY + pointerInset, max: frame.maxY - pointerInset)
            return ComicSpotlightCardPlacement(
                cardFrame: frame,
                pointerDirection: .left,
                pointerCenter: CGPoint(x: px, y: py)
            )
        }

        if fitsLeft && fitsRight {
            return spaceLeft >= spaceRight ? makeLeft() : makeRight()
        } else if fitsLeft {
            return makeLeft()
        } else if fitsRight {
            return makeRight()
        }

        // Extreme fallback (giant bubble covering most of the screen): dock cleanly inside the safe area
        // on whichever vertical end has more breathing room so "Got it" is always 100% reachable.
        let x = clamp(
            clampedSafe.midX - verticalCardSize.width * 0.5,
            min: clampedSafe.minX,
            max: max(clampedSafe.minX, clampedSafe.maxX - verticalCardSize.width)
        )
        let dockBottom = spaceBelow >= spaceAbove
        let y = dockBottom
            ? max(clampedSafe.minY, clampedSafe.maxY - verticalCardSize.height)
            : clampedSafe.minY
        let frame = CGRect(x: x, y: y, width: verticalCardSize.width, height: verticalCardSize.height)
        return ComicSpotlightCardPlacement(
            cardFrame: frame,
            pointerDirection: .none,
            pointerCenter: CGPoint(x: frame.midX, y: frame.midY)
        )
    }

    private static func clampedCardSize(_ raw: CGSize, inside safeRect: CGRect) -> CGSize {
        CGSize(
            width: min(max(140, ceil(raw.width)), safeRect.width),
            height: min(max(80, ceil(raw.height)), safeRect.height)
        )
    }

    private static func clamp(_ value: CGFloat, min low: CGFloat, max high: CGFloat) -> CGFloat {
        Swift.min(Swift.max(value, low), high)
    }
}

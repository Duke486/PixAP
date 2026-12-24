import SwiftUI
import UIKit

// MARK: - Circular Liquid Glass UIButton

extension UIButton {
    /// Configures a circular Liquid Glass action button using an SF Symbol.
    func configurePixAPCircleGlass(symbol: String, label: String) {
        let icon = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: PixAPLayoutTokens.circleGlassButtonIconPointSize, weight: .semibold)
        )
        configurePixAPCircleGlass(image: icon, label: label)
    }

    /// Configures a circular Liquid Glass action button using a custom `UIImage` (e.g. `PixAPExternalLinkIcon`).
    func configurePixAPCircleGlass(image: UIImage?, label: String) {
        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = image
        cfg.baseForegroundColor = .label
        cfg.contentInsets = .zero
        configuration = cfg
        applyLiquidGlassButtonStyle()
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityLabel = label
    }
}

// MARK: - Wrapping Flow Layout

/// Reusable wrapping flow layout for SwiftUI chip/tag groups.
struct PixAPFlowLayout: Layout {
    var horizontalSpacing: CGFloat
    var verticalSpacing: CGFloat
    var maxLines: Int?

    init(horizontalSpacing: CGFloat = 8, verticalSpacing: CGFloat = 8, maxLines: Int? = nil) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
        self.maxLines = maxLines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else {
            return CGSize(width: proposal.width ?? 0, height: 0)
        }
        let maxWidth = proposal.width ?? .infinity
        let childProposal = maxWidth.isFinite ? ProposedViewSize(width: maxWidth, height: nil) : .unspecified
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        var lineIndex = 1

        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            let w = maxWidth.isFinite ? min(size.width, maxWidth) : size.width
            if x > 0 && x + w > maxWidth {
                if let maxLines, lineIndex >= maxLines {
                    break
                }
                lineIndex += 1
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            x += w + horizontalSpacing
            maxRowWidth = max(maxRowWidth, x - horizontalSpacing)
            rowHeight = max(rowHeight, size.height)
        }

        let finalWidth = maxWidth.isFinite ? maxWidth : maxRowWidth
        return CGSize(width: finalWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        let childProposal = ProposedViewSize(width: maxWidth, height: nil)
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        var lineIndex = 1
        var truncated = false

        for subview in subviews {
            if truncated {
                subview.place(
                    at: CGPoint(x: bounds.minX, y: bounds.maxY + 60),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: 0, height: 0)
                )
                continue
            }
            let size = subview.sizeThatFits(childProposal)
            let w = min(size.width, maxWidth)
            if x > bounds.minX && x + w > bounds.maxX {
                if let maxLines, lineIndex >= maxLines {
                    truncated = true
                    subview.place(
                        at: CGPoint(x: bounds.minX, y: bounds.maxY + 60),
                        anchor: .topLeading,
                        proposal: ProposedViewSize(width: 0, height: 0)
                    )
                    continue
                }
                lineIndex += 1
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: w, height: size.height)
            )
            x += w + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Tactile micro-spring press style for portal cards and editorial cards.
struct PixAPCardPressButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.975

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

/// Restrained optical Liquid Glass portal entry card for the top of the More page (Manga / Novel).
struct PixAPMorePortalEntryCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let symbol: String
    let tint: Color
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        let isDark = colorScheme == .dark
        #if targetEnvironment(macCatalyst)
        let cardCorner: CGFloat = 14
        let emblemCorner: CGFloat = 9
        let emblemSize: CGFloat = 34
        let iconSize: CGFloat = 15.5
        let titleSize: CGFloat = 14.5
        let hPad: CGFloat = 13
        let vPad: CGFloat = 11
        #else
        let cardCorner: CGFloat = 22
        let emblemCorner: CGFloat = 12
        let emblemSize: CGFloat = 40
        let iconSize: CGFloat = 18
        let titleSize: CGFloat = 17
        let hPad: CGFloat = 15
        let vPad: CGFloat = 13
        #endif
        let cardShape = RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
        let emblemShape = RoundedRectangle(cornerRadius: emblemCorner, style: .continuous)
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                cardShape.fill(Color.pixapCardBackground)
                RadialGradient(
                    colors: [
                        tint.opacity(isDark ? 0.14 : 0.085),
                        tint.opacity(isDark ? 0.035 : 0.02),
                        .clear,
                    ],
                    center: UnitPoint(x: 0.22, y: 0.26),
                    startRadius: 2,
                    endRadius: 82
                )
                .clipShape(cardShape)

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        ZStack {
                            emblemShape.fill(isDark ? Color.white.opacity(0.075) : Color.white.opacity(0.84))
                            emblemShape.fill(tint.opacity(isDark ? 0.14 : 0.09))
                            Image(systemName: symbol)
                                .font(.system(size: iconSize, weight: .semibold))
                                .foregroundStyle(tint)
                        }
                        .frame(width: emblemSize, height: emblemSize)
                        .overlay(
                            emblemShape.strokeBorder(
                                isDark ? Color.white.opacity(0.12) : Color.white.opacity(0.92),
                                lineWidth: 0.75
                            )
                        )
                        .shadow(color: tint.opacity(isDark ? 0.16 : 0.10), radius: 6, x: 0, y: 3)

                        Spacer(minLength: 4)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 5)
                    }

                    Spacer(minLength: 8)

                    Text(title)
                        .font(.system(size: titleSize, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, hPad)
                .padding(.vertical, vPad)
            }
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .overlay(
                cardShape.strokeBorder(
                    LinearGradient(
                        colors: [
                            isDark ? Color.white.opacity(0.13) : Color.white.opacity(0.85),
                            isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.06),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
            )
            #if !targetEnvironment(macCatalyst)
            .shadow(color: Color.black.opacity(isDark ? 0.24 : 0.045), radius: isDark ? 10 : 8, x: 0, y: 3)
            #endif
            .contentShape(cardShape)
        }
        .buttonStyle(PixAPCardPressButtonStyle())
    }
}

// MARK: - Passthrough Container View

/// Transparent container view that forwards touches outside its interactive subviews.
final class PassthroughContainerView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

// 用户决策：搜索结果页顶部筛选胶囊栏超出屏幕宽度时必须支持流畅左右滑动（即使从按钮/下拉胶囊上起手拖拽也需取消控件跟踪并横向滚动）。
final class SearchFilterScrollView: UIScrollView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isScrollEnabled = true
        isDirectionalLockEnabled = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = true
        alwaysBounceVertical = false
        canCancelContentTouches = true
        delaysContentTouches = true
        contentInsetAdjustmentBehavior = .never
        clipsToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        true
    }
}

/// Reusable directional scroll tracker for floating secondary filter bars:
/// hides smoothly on upward scroll (browsing down) and reveals immediately on slight downward scroll or near top.
@MainActor
final class ScrollDirectionBarVisibilityController {
    private(set) var isHidden = false
    private var lastOffsetY: CGFloat = 0
    private var anchorY: CGFloat = 0
    private var direction: Int = 0
    private var animationToken = 0

    func syncAnchor(to scrollView: UIScrollView) {
        let y = max(scrollView.contentOffset.y, -scrollView.adjustedContentInset.top)
        lastOffsetY = y
        anchorY = y
        direction = 0
    }

    func update(for scrollView: UIScrollView, targetView: UIView, isEnabled: Bool) {
        guard isEnabled, scrollView.bounds.height > 0 else { return }
        let y = scrollView.contentOffset.y
        let minY = -scrollView.adjustedContentInset.top
        let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)

        if maxY - minY <= 60 {
            lastOffsetY = minY
            anchorY = minY
            direction = 0
            setHidden(false, targetView: targetView, animated: true)
            return
        }

        let isRefreshing = scrollView.refreshControl?.isRefreshing == true
        if y <= minY + 24 || (isRefreshing && y <= minY + 64) {
            let clamped = max(y, minY)
            lastOffsetY = clamped
            anchorY = clamped
            direction = 0
            setHidden(false, targetView: targetView, animated: true)
            return
        }

        if y >= maxY - 4 {
            lastOffsetY = maxY
            anchorY = maxY
            direction = 0
            return
        }

        let step = y - lastOffsetY
        lastOffsetY = y

        if step > 0.2 {
            if direction != 1 {
                direction = 1
                anchorY = y - step
            }
            if y - anchorY > 18, y > minY + 48 {
                anchorY = y
                setHidden(true, targetView: targetView, animated: true)
            }
        } else if step < -0.2 {
            if direction != -1 {
                direction = -1
                anchorY = y - step
            }
            if anchorY - y > 6, y < maxY - 10 {
                anchorY = y
                setHidden(false, targetView: targetView, animated: true)
            }
        }
    }

    func setHidden(_ hidden: Bool, targetView: UIView, animated: Bool, force: Bool = false) {
        guard force || hidden != isHidden else { return }
        isHidden = hidden
        animationToken += 1
        let token = animationToken
        let hiddenTransform = CGAffineTransform(translationX: 0, y: -22)

        if !hidden {
            let wasHidden = targetView.isHidden
            targetView.isHidden = false
            targetView.isUserInteractionEnabled = true
            if animated && !UIAccessibility.isReduceMotionEnabled {
                if wasHidden {
                    targetView.alpha = 0
                    targetView.transform = CGAffineTransform(translationX: 0, y: -18)
                }
                UIView.animate(
                    springDuration: 0.32,
                    bounce: 0.10,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    targetView.alpha = 1
                    targetView.transform = .identity
                }
            } else {
                targetView.layer.removeAllAnimations()
                targetView.alpha = 1
                targetView.transform = .identity
            }
        } else {
            targetView.isUserInteractionEnabled = false
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(
                    springDuration: 0.28,
                    bounce: 0.0,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    targetView.alpha = 0
                    targetView.transform = hiddenTransform
                } completion: { _ in
                    guard self.animationToken == token, self.isHidden else { return }
                    targetView.isHidden = true
                }
            } else {
                targetView.layer.removeAllAnimations()
                targetView.alpha = 0
                targetView.transform = hiddenTransform
                targetView.isHidden = true
            }
        }
    }
}

// MARK: - Privacy Promise Popover

struct PrivacyPromisePopoverItem: Identifiable {
    let id: UUID
    let icon: String
    let tint: Color
    let title: String
    let detail: String

    init(
        id: UUID = UUID(),
        icon: String,
        tint: Color = .accentColor,
        title: String,
        detail: String = ""
    ) {
        self.id = id
        self.icon = icon
        self.tint = tint
        self.title = title
        self.detail = detail
    }
}

/// Reusable scrollable popover presenting concise privacy and local-storage guarantees.
struct PrivacyPromisePopoverView: View {
    let title: String
    let items: [PrivacyPromisePopoverItem]
    let fixedWidth: CGFloat?
    let spacing: CGFloat
    let padding: CGFloat

    init(
        title: String,
        items: [PrivacyPromisePopoverItem],
        fixedWidth: CGFloat? = nil,
        spacing: CGFloat = 14,
        padding: CGFloat = 18
    ) {
        self.title = title
        self.items = items
        self.fixedWidth = fixedWidth
        self.spacing = spacing
        self.padding = padding
    }

    var body: some View {
        Group {
            if let fixedWidth {
                popoverBody
                    .frame(width: fixedWidth, alignment: .leading)
            } else {
                popoverBody
                    .frame(minWidth: 260, idealWidth: 308, maxWidth: 340, alignment: .leading)
            }
        }
    }

    private var popoverBody: some View {
        ViewThatFits(in: .vertical) {
            contentStack
            ScrollView(showsIndicators: true) {
                contentStack
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var contentStack: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)

            ForEach(items) { item in
                HStack(alignment: item.detail.isEmpty ? .center : .top, spacing: 11) {
                    Image(systemName: item.icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(item.tint)
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if !item.detail.isEmpty {
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

import SwiftUI
import UIKit

// MARK: - Circular Liquid Glass UIButton

extension UIButton {
    /// Configures a circular Liquid Glass action button using an SF Symbol.
    func configurePixAPCircleGlass(symbol: String, label: String) {
        let icon = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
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

    init(horizontalSpacing: CGFloat = 8, verticalSpacing: CGFloat = 8) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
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

        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            let w = maxWidth.isFinite ? min(size.width, maxWidth) : size.width
            if x > 0 && x + w > maxWidth {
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

        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            let w = min(size.width, maxWidth)
            if x > bounds.minX && x + w > bounds.maxX {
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

// MARK: - Passthrough Container View

/// Transparent container view that forwards touches outside its interactive subviews.
final class PassthroughContainerView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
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

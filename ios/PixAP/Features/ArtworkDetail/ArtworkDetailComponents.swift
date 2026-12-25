import PixAPCore
import SwiftUI
import UIKit

// MARK: - Bottom Bar Native SF Symbol Comment Button + Compact Count Badge

final class CommentCountBarButton: UIControl {
    private let iconView = UIImageView()
    private let countLabel = UILabel()
    private var iconCenterXConstraint: NSLayoutConstraint!
    private var widthConstraint: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        iconView.image = UIImage(
            systemName: "bubble.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18.5, weight: .medium)
        )
        iconView.tintColor = .label
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        let baseFont = UIFont.systemFont(ofSize: 10.5, weight: .bold)
        if let roundedDesc = baseFont.fontDescriptor.withDesign(.rounded) {
            countLabel.font = UIFont(descriptor: roundedDesc, size: 10.5)
        } else {
            countLabel.font = baseFont
        }
        countLabel.textColor = .label
        countLabel.textAlignment = .left
        countLabel.adjustsFontSizeToFitWidth = true
        countLabel.minimumScaleFactor = 0.8
        countLabel.isHidden = true
        countLabel.isUserInteractionEnabled = false
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        widthConstraint = widthAnchor.constraint(equalToConstant: 48)
        iconCenterXConstraint = iconView.centerXAnchor.constraint(equalTo: centerXAnchor)
        NSLayoutConstraint.activate([
            widthConstraint,
            heightAnchor.constraint(equalToConstant: 44),

            iconCenterXConstraint,
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),

            countLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: -2),
            countLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -1),
            countLabel.topAnchor.constraint(equalTo: iconView.topAnchor, constant: -5),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.55 : 1.0
        }
    }

    func setCount(_ count: Int, isLowerBound: Bool = false) {
        guard count > 0 else {
            countLabel.text = nil
            countLabel.isHidden = true
            iconCenterXConstraint.constant = 0
            widthConstraint.constant = 48
            return
        }
        let formatted: String
        if isLowerBound {
            if count < 1000 {
                formatted = "\(count)+"
            } else if count < 10_000 {
                let tenths = (count % 1000) / 100
                formatted = tenths > 0 ? "\(count / 1000).\(tenths)k+" : "\(count / 1000)k+"
            } else {
                formatted = "\(count / 1000)k+"
            }
        } else if count < 1000 {
            formatted = "\(count)"
        } else if count < 10_000 {
            let tenths = (count % 1000) / 100
            formatted = tenths > 0 ? "\(count / 1000).\(tenths)k" : "\(count / 1000)k"
        } else {
            formatted = "\(count / 1000)k"
        }
        countLabel.text = formatted
        countLabel.isHidden = false
        if formatted.count >= 3 {
            widthConstraint.constant = 58
            iconCenterXConstraint.constant = -9
        } else {
            widthConstraint.constant = 50
            iconCenterXConstraint.constant = -5
        }
    }
}

// MARK: - Harmonious Dynamic-Palette Wrapping Tag Chips

final class TagWrapView: UIView {
    var onSelectTag: ((String) -> Void)?
    /// Optional unified menu builder triggered on tap / press / long-press / right-click.
    /// Parameters: `(tag, visibleChipLabel, bilingualTranslation)`.
    var makeTagMenu: ((_ tag: ArtworkDetailPayload.TagItem, _ chipLabel: String, _ bilingualTranslation: String?) -> UIMenu)?
    private var buttons: [UIButton] = []
    private var currentTags: [ArtworkDetailPayload.TagItem] = []
    private var currentAITranslations: [String: String] = [:]
    private var preferTranslatedOnly: Bool = false
    private var lastSubscriptionMenuEnabled: Bool = false
    private var cachedWidth: CGFloat = -1
    private var cachedHeight: CGFloat = 0
    private var cachedButtonSizes: [CGSize] = []

    func configure(
        tags: [ArtworkDetailPayload.TagItem],
        aiTranslations: [String: String] = [:],
        preferTranslatedOnly: Bool = false,
        palette: ArtworkDynamicPalette,
        traitCollection: UITraitCollection
    ) {
        let subMenuEnabled = makeTagMenu != nil && PixAPRuntime.shared.settings.subscriptionListsEnabled
        let sameData = tags == currentTags
            && aiTranslations == currentAITranslations
            && preferTranslatedOnly == self.preferTranslatedOnly
            && subMenuEnabled == lastSubscriptionMenuEnabled
            && buttons.count == tags.count
        if sameData {
            applyPalette(palette, traitCollection: traitCollection)
            return
        }
        currentTags = tags
        currentAITranslations = aiTranslations
        self.preferTranslatedOnly = preferTranslatedOnly
        lastSubscriptionMenuEnabled = subMenuEnabled
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        cachedButtonSizes.removeAll()

        for tag in tags {
            let btn = UIButton(type: .system)
            btn.configuration = makeTagConfiguration(for: tag, palette: palette, traitCollection: traitCollection)
            if subMenuEnabled, let makeTagMenu {
                let chip = resolvedDisplayLabel(for: tag)
                let bilingual = resolvedBilingualTranslation(for: tag)
                btn.showsMenuAsPrimaryAction = true
                btn.menu = makeTagMenu(tag, chip, bilingual)
            } else {
                btn.addAction(UIAction { [weak self] _ in
                    self?.onSelectTag?(tag.name)
                }, for: .touchUpInside)
            }
            addSubview(btn)
            buttons.append(btn)
            let intrinsic = btn.intrinsicContentSize
            cachedButtonSizes.append(
                CGSize(
                    width: ceil(intrinsic.width > 1 ? intrinsic.width : 48),
                    height: ceil(intrinsic.height > 1 ? intrinsic.height : 30)
                )
            )
        }
        cachedWidth = -1
        cachedHeight = computeHeight(forWidth: bounds.width > 0 ? bounds.width : 320)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// Incrementally updates a single tag button in place when an individual AI tag
    /// translation arrives, avoiding O(N^2) teardown/rebuild and visible wrap-view flicker.
    func updateAITranslation(
        forTag tagName: String,
        translated: String,
        preferTranslatedOnly: Bool,
        palette: ArtworkDynamicPalette,
        traitCollection: UITraitCollection
    ) {
        let trimmed = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if currentAITranslations[tagName] == trimmed && self.preferTranslatedOnly == preferTranslatedOnly {
            return
        }
        currentAITranslations[tagName] = trimmed
        guard let idx = currentTags.firstIndex(where: { $0.name == tagName }),
              buttons.indices.contains(idx) else {
            return
        }

        if self.preferTranslatedOnly != preferTranslatedOnly {
            self.preferTranslatedOnly = preferTranslatedOnly
            for (i, pair) in zip(buttons, currentTags).enumerated() {
                pair.0.configuration = makeTagConfiguration(for: pair.1, palette: palette, traitCollection: traitCollection)
                if lastSubscriptionMenuEnabled, let makeTagMenu {
                    pair.0.menu = makeTagMenu(pair.1, resolvedDisplayLabel(for: pair.1), resolvedBilingualTranslation(for: pair.1))
                }
                let intrinsic = pair.0.intrinsicContentSize
                let measured = CGSize(
                    width: ceil(intrinsic.width > 1 ? intrinsic.width : 48),
                    height: ceil(intrinsic.height > 1 ? intrinsic.height : 30)
                )
                if cachedButtonSizes.indices.contains(i) {
                    cachedButtonSizes[i] = measured
                }
            }
        } else {
            let button = buttons[idx]
            let updatedConfig = makeTagConfiguration(for: currentTags[idx], palette: palette, traitCollection: traitCollection)
            if lastSubscriptionMenuEnabled, let makeTagMenu {
                let t = currentTags[idx]
                button.menu = makeTagMenu(t, resolvedDisplayLabel(for: t), resolvedBilingualTranslation(for: t))
            }
            if window != nil && !UIAccessibility.isReduceMotionEnabled {
                UIView.transition(
                    with: button,
                    duration: 0.18,
                    options: [.transitionCrossDissolve, .allowUserInteraction]
                ) {
                    button.configuration = updatedConfig
                }
            } else {
                button.configuration = updatedConfig
            }
            let intrinsic = button.intrinsicContentSize
            let measured = CGSize(
                width: ceil(intrinsic.width > 1 ? intrinsic.width : 48),
                height: ceil(intrinsic.height > 1 ? intrinsic.height : 30)
            )
            if cachedButtonSizes.indices.contains(idx) {
                cachedButtonSizes[idx] = measured
            }
        }

        cachedWidth = -1
        cachedHeight = computeHeight(forWidth: bounds.width > 0 ? bounds.width : 320)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func applyPalette(_ palette: ArtworkDynamicPalette, traitCollection: UITraitCollection) {
        for (btn, tag) in zip(buttons, currentTags) {
            btn.configuration = makeTagConfiguration(for: tag, palette: palette, traitCollection: traitCollection)
        }
    }

    private func resolvedBilingualTranslation(for tag: ArtworkDetailPayload.TagItem) -> String? {
        let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !official.isEmpty { return official }
        let ai = currentAITranslations[tag.name]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ai.isEmpty ? nil : ai
    }

    private func resolvedDisplayLabel(for tag: ArtworkDetailPayload.TagItem) -> String {
        if preferTranslatedOnly, let tr = resolvedBilingualTranslation(for: tag) {
            return tr
        }
        return tag.name
    }

    private func makeTagConfiguration(
        for tag: ArtworkDetailPayload.TagItem,
        palette: ArtworkDynamicPalette,
        traitCollection: UITraitCollection
    ) -> UIButton.Configuration {
        // Use `.plain()` with explicit dynamic background & hairline stroke instead of `.filled()`
        // so UIKit never composites muddy dark gray pills on top of Liquid Glass!
        var cfg = UIButton.Configuration.plain()
        cfg.cornerStyle = .capsule
        cfg.background.backgroundColor = palette.tagBackground.resolvedColor(with: traitCollection)
        cfg.background.strokeColor = palette.tagBorder.resolvedColor(with: traitCollection)
        cfg.background.strokeWidth = 0.5
        cfg.baseForegroundColor = palette.tagForeground.resolvedColor(with: traitCollection)
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ai = currentAITranslations[tag.name]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTranslated = !official.isEmpty ? official : ai
        if preferTranslatedOnly && !resolvedTranslated.isEmpty {
            cfg.title = "#\(resolvedTranslated)"
        } else {
            cfg.title = "#\(tag.name)"
        }
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .medium)
            return out
        }
        return cfg
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxWidth = bounds.width
        guard maxWidth > 0 else { return }
        if abs(maxWidth - cachedWidth) <= 0.5 && !buttons.isEmpty && buttons.first?.frame.height ?? 0 > 0 {
            return
        }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        let hSpacing: CGFloat = 8
        let vSpacing: CGFloat = 8

        for (i, button) in buttons.enumerated() {
            let size = cachedButtonSizes.indices.contains(i)
                ? cachedButtonSizes[i]
                : button.sizeThatFits(CGSize(width: maxWidth, height: 40))
            let w = min(size.width, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowHeight + vSpacing
                rowHeight = 0
            }
            button.frame = CGRect(x: x, y: y, width: w, height: size.height)
            x += w + hSpacing
            rowHeight = max(rowHeight, size.height)
        }
        let computedHeight = buttons.isEmpty ? 0 : (y + rowHeight)
        if abs(maxWidth - cachedWidth) > 0.5 || abs(computedHeight - cachedHeight) > 0.5 {
            cachedWidth = maxWidth
            cachedHeight = computedHeight
            invalidateIntrinsicContentSize()
        }
    }

    private func computeHeight(forWidth maxWidth: CGFloat) -> CGFloat {
        guard !buttons.isEmpty, maxWidth > 0 else { return 0 }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for (i, button) in buttons.enumerated() {
            let size = cachedButtonSizes.indices.contains(i)
                ? cachedButtonSizes[i]
                : button.sizeThatFits(CGSize(width: maxWidth, height: 40))
            let w = min(size.width, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowHeight + 8
                rowHeight = 0
            }
            x += w + 8
            rowHeight = max(rowHeight, size.height)
        }
        return y + rowHeight
    }

    override var intrinsicContentSize: CGSize {
        let h: CGFloat
        if cachedWidth > 0 && abs(bounds.width - cachedWidth) <= 0.5 {
            h = cachedHeight
        } else {
            let w = bounds.width > 0 ? bounds.width : (cachedWidth > 0 ? cachedWidth : 320)
            h = computeHeight(forWidth: w)
        }
        return CGSize(width: UIView.noIntrinsicMetric, height: h)
    }
}

/// Scroll view subclass that yields predominantly horizontal pans to ancestor horizontal pagers
/// (`ArtworkPagerViewController` / screen-edge swipe-back) and yields downward pans when already
/// scrolled to the very top so UIKit's native `.zoom` interactive pull-down transition begins on frame 1.
final class DetailScrollView: UIScrollView {
    // 用户决策：详情页纵向滚动视图不得吞掉水平滑动切换作品手势（无论是否滚动到顶部或中段），
    // 在水平分量主导时立即让位于外层作品分页器，在顶部向下拉时让位于 `.zoom` 下拉关闭。
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let velocity = panGestureRecognizer.velocity(in: self)
            let translation = panGestureRecognizer.translation(in: self)
            let useVelocity = abs(velocity.x) > 1 || abs(velocity.y) > 1
            let dx = useVelocity ? velocity.x : translation.x
            let dy = useVelocity ? velocity.y : translation.y
            if abs(dx) > abs(dy) && abs(dx) > 0.5 {
                return false
            }
            let atTop = contentOffset.y <= -adjustedContentInset.top + 1.5
            if atTop && dy > 0 && abs(dy) >= abs(dx) {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

// MARK: - Harmonious Interactive Series Banner Card

final class SeriesBannerView: UIControl {
    var onTap: (() -> Void)?

    private let iconBadge = UIView()
    private let iconView = UIImageView()
    private let textStack = UIStackView()
    private let badgeLabel = UILabel()
    private let titleLabel = UILabel()
    private let chevronView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
        addTarget(self, action: #selector(handleTouchUpInside), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            let scale: CGFloat = isHighlighted ? 0.985 : 1.0
            let targetAlpha: CGFloat = isHighlighted ? 0.72 : 1.0
            UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = CGAffineTransform(scaleX: scale, y: scale)
                self.alpha = targetAlpha
            }
        }
    }

    private func buildView() {
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityTraits = .button

        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.layer.cornerRadius = 11
        iconBadge.layer.cornerCurve = .continuous
        iconBadge.isUserInteractionEnabled = false
        addSubview(iconBadge)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(
            systemName: "books.vertical.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        )
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconBadge.addSubview(iconView)

        badgeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        badgeLabel.numberOfLines = 1

        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 2
        textStack.isUserInteractionEnabled = false
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(badgeLabel)
        textStack.addArrangedSubview(titleLabel)
        addSubview(textStack)

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        )
        chevronView.contentMode = .scaleAspectFit
        chevronView.isUserInteractionEnabled = false
        addSubview(chevronView)

        NSLayoutConstraint.activate([
            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 32),
            iconBadge.heightAnchor.constraint(equalToConstant: 32),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 10),
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -10),

            chevronView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 12),
        ])
    }

    func configure(title: String, palette: ArtworkDynamicPalette, traitCollection: UITraitCollection) {
        let lang = PixAPRuntime.shared.settings.language
        let seriesLabel = PixAPL10n.text("series_badge", language: lang, fallback: "系列")
        badgeLabel.text = seriesLabel
        titleLabel.text = title
        accessibilityLabel = "\(seriesLabel): \(title)"
        applyPalette(palette, traitCollection: traitCollection)
    }

    func applyPalette(_ palette: ArtworkDynamicPalette, traitCollection: UITraitCollection) {
        backgroundColor = palette.tagBackground.resolvedColor(with: traitCollection)
        layer.borderColor = palette.tagBorder.resolvedColor(with: traitCollection).cgColor
        let fg = palette.tagForeground.resolvedColor(with: traitCollection)
        iconBadge.backgroundColor = fg.withAlphaComponent(traitCollection.userInterfaceStyle == .dark ? 0.16 : 0.11)
        iconView.tintColor = fg
        badgeLabel.textColor = fg
        chevronView.tintColor = fg.withAlphaComponent(0.75)
    }

    @objc private func handleTouchUpInside() {
        PixAPHaptics.selection()
        onTap?()
    }
}

// MARK: - Metadata AI & Tools Wrapping Badge Pills

final class MetadataBadgeWrapView: UIView {
    private struct BadgeSpec: Equatable {
        let symbol: String
        let title: String
        let isAI: Bool
    }

    private var pills: [UIView] = []
    private var specs: [BadgeSpec] = []
    private var cachedWidth: CGFloat = -1
    private var cachedHeight: CGFloat = 0
    private var cachedPillSizes: [CGSize] = []

    func configure(
        isAI: Bool,
        tools: [String],
        palette: ArtworkDynamicPalette,
        traitCollection: UITraitCollection
    ) {
        let lang = PixAPRuntime.shared.settings.language
        var nextSpecs: [BadgeSpec] = []
        if isAI {
            nextSpecs.append(
                BadgeSpec(
                    symbol: "sparkles",
                    title: PixAPL10n.text("ai_generated_badge", language: lang, fallback: "AI 生成"),
                    isAI: true
                )
            )
        }
        for rawTool in tools {
            let trimmed = rawTool.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            nextSpecs.append(BadgeSpec(symbol: "paintbrush.pointed.fill", title: trimmed, isAI: false))
        }

        if nextSpecs == specs && pills.count == nextSpecs.count {
            applyPalette(palette, traitCollection: traitCollection)
            return
        }

        specs = nextSpecs
        pills.forEach { $0.removeFromSuperview() }
        pills.removeAll()
        cachedPillSizes.removeAll()

        for spec in nextSpecs {
            let pill = makePillView(spec: spec, palette: palette, traitCollection: traitCollection)
            addSubview(pill)
            pills.append(pill)
            let fit = pill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            cachedPillSizes.append(
                CGSize(
                    width: ceil(max(fit.width, 40)),
                    height: ceil(max(fit.height, 24))
                )
            )
        }

        cachedWidth = -1
        cachedHeight = computeHeight(forWidth: bounds.width > 0 ? bounds.width : 320)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func applyPalette(_ palette: ArtworkDynamicPalette, traitCollection: UITraitCollection) {
        for (pill, spec) in zip(pills, specs) {
            stylePill(pill, spec: spec, palette: palette, traitCollection: traitCollection)
        }
    }

    private func makePillView(
        spec: BadgeSpec,
        palette: ArtworkDynamicPalette,
        traitCollection: UITraitCollection
    ) -> UIView {
        let container = UIView()
        container.layer.cornerRadius = 12
        container.layer.cornerCurve = .continuous
        container.layer.borderWidth = 0.5
        container.clipsToBounds = true

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        let icon = UIImageView(
            image: UIImage(
                systemName: spec.symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            )
        )
        icon.contentMode = .scaleAspectFit
        icon.tag = 101

        let label = UILabel()
        label.text = spec.title
        label.font = .systemFont(ofSize: 11.5, weight: .semibold)
        label.numberOfLines = 1
        label.tag = 102

        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(label)
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -9),
        ])

        stylePill(container, spec: spec, palette: palette, traitCollection: traitCollection)
        return container
    }

    private func stylePill(
        _ container: UIView,
        spec: BadgeSpec,
        palette: ArtworkDynamicPalette,
        traitCollection: UITraitCollection
    ) {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let icon = container.viewWithTag(101) as? UIImageView
        let label = container.viewWithTag(102) as? UILabel
        if spec.isAI {
            let accent = UIColor.systemIndigo
            container.backgroundColor = accent.withAlphaComponent(isDark ? 0.24 : 0.13)
            container.layer.borderColor = accent.withAlphaComponent(isDark ? 0.45 : 0.30).cgColor
            let fg: UIColor = isDark ? UIColor(red: 0.72, green: 0.76, blue: 1.0, alpha: 1.0) : accent
            icon?.tintColor = fg
            label?.textColor = fg
        } else {
            container.backgroundColor = palette.tagBackground.resolvedColor(with: traitCollection)
            container.layer.borderColor = palette.tagBorder.resolvedColor(with: traitCollection).cgColor
            let fg = palette.tagForeground.resolvedColor(with: traitCollection)
            icon?.tintColor = fg.withAlphaComponent(0.85)
            label?.textColor = fg
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxWidth = bounds.width
        guard maxWidth > 0 else { return }
        if abs(maxWidth - cachedWidth) <= 0.5 && !pills.isEmpty && pills.first?.frame.height ?? 0 > 0 {
            return
        }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        let hSpacing: CGFloat = 6
        let vSpacing: CGFloat = 6

        for (i, pill) in pills.enumerated() {
            let size = cachedPillSizes.indices.contains(i)
                ? cachedPillSizes[i]
                : pill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            let w = min(size.width, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowHeight + vSpacing
                rowHeight = 0
            }
            pill.frame = CGRect(x: x, y: y, width: w, height: size.height)
            x += w + hSpacing
            rowHeight = max(rowHeight, size.height)
        }
        let computedHeight = pills.isEmpty ? 0 : (y + rowHeight)
        if abs(maxWidth - cachedWidth) > 0.5 || abs(computedHeight - cachedHeight) > 0.5 {
            cachedWidth = maxWidth
            cachedHeight = computedHeight
            invalidateIntrinsicContentSize()
        }
    }

    private func computeHeight(forWidth maxWidth: CGFloat) -> CGFloat {
        guard !pills.isEmpty, maxWidth > 0 else { return 0 }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for (i, pill) in pills.enumerated() {
            let size = cachedPillSizes.indices.contains(i)
                ? cachedPillSizes[i]
                : pill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            let w = min(size.width, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowHeight + 6
                rowHeight = 0
            }
            x += w + 6
            rowHeight = max(rowHeight, size.height)
        }
        return y + rowHeight
    }

    override var intrinsicContentSize: CGSize {
        let h: CGFloat
        if cachedWidth > 0 && abs(bounds.width - cachedWidth) <= 0.5 {
            h = cachedHeight
        } else {
            let w = bounds.width > 0 ? bounds.width : (cachedWidth > 0 ? cachedWidth : 320)
            h = computeHeight(forWidth: w)
        }
        return CGSize(width: UIView.noIntrinsicMetric, height: h)
    }
}

// MARK: - Native Liquid Glass Bookmark Tag Editor Sheet

@MainActor
enum BookmarkTagEditorController {
    static func present(
        from presenter: UIViewController,
        illustId: Int,
        initialTags: [String] = [],
        initiallyBookmarked: Bool = false,
        onComplete: ((Bool) -> Void)? = nil
    ) {
        weak var hostRef: UIHostingController<BookmarkTagEditorSheet>?
        let sheetView = BookmarkTagEditorSheet(
            illustId: illustId,
            initialTags: initialTags,
            initiallyBookmarked: initiallyBookmarked,
            onDismiss: {
                hostRef?.dismiss(animated: true)
            },
            onComplete: { bookmarked in
                onComplete?(bookmarked)
                hostRef?.dismiss(animated: true)
            }
        )
        let host = UIHostingController(rootView: sheetView)
        hostRef = host
        host.view.backgroundColor = .pixapGroupedBackground
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            sheet.preferredCornerRadius = 28
        }
        presenter.present(host, animated: true)
    }
}

private struct BookmarkTagEditorSheet: View {
    let illustId: Int
    let initialTags: [String]
    let initiallyBookmarked: Bool
    let onDismiss: () -> Void
    let onComplete: (Bool) -> Void

    private static let maxSelectableTags = 10

    @State private var isLoading = true
    @State private var isSaving = false
    @State private var isBookmarked: Bool
    @State private var restrictIndex: Int
    @State private var artworkTags: [String] = []
    @State private var customTags: [String] = []
    @State private var userTagsByRestrict: [String: [PixivBookmarkTag]] = [:]
    @State private var loadingRestricts: Set<String> = []
    @State private var hasCompletedInitialLoad = false
    @State private var selectedTags: Set<String> = []
    @State private var newTagText: String = ""

    private var language: AppLanguage { PixAPRuntime.shared.settings.language }
    private var currentRestrict: String { restrictIndex == 1 ? "private" : "public" }

    init(
        illustId: Int,
        initialTags: [String],
        initiallyBookmarked: Bool,
        onDismiss: @escaping () -> Void,
        onComplete: @escaping (Bool) -> Void
    ) {
        self.illustId = illustId
        self.initialTags = initialTags
        self.initiallyBookmarked = initiallyBookmarked
        self.onDismiss = onDismiss
        self.onComplete = onComplete
        self._isBookmarked = State(initialValue: initiallyBookmarked)
        let defaultPrivate = PixAPRuntime.shared.settings.defaultPrivateLike
        self._restrictIndex = State(initialValue: defaultPrivate ? 1 : 0)
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var mergedArtworkAndCustomTags: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in customTags + artworkTags where seen.insert(tag).inserted {
            result.append(tag)
        }
        return result
    }

    private var existingUserBookmarkTags: [PixivBookmarkTag] {
        let known = Set(mergedArtworkAndCustomTags)
        return (userTagsByRestrict[currentRestrict] ?? []).filter { !known.contains($0.name) }
    }

    private var orderedSelectedTags: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for tag in mergedArtworkAndCustomTags where selectedTags.contains(tag) && seen.insert(tag).inserted {
            ordered.append(tag)
        }
        for tag in (userTagsByRestrict[currentRestrict] ?? []).map(\.name) where selectedTags.contains(tag) && seen.insert(tag).inserted {
            ordered.append(tag)
        }
        for tag in selectedTags.sorted() where seen.insert(tag).inserted {
            ordered.append(tag)
        }
        return ordered
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Visibility segmented control (single-layer true Liquid Glass)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l10n("bookmark_visibility", fallback: "收藏可见性"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        LiquidGlassSegmentedBar(
                            titles: [
                                l10n("public_bookmark", fallback: "公开收藏"),
                                l10n("private_bookmark", fallback: "私密收藏"),
                            ],
                            selectedIndex: $restrictIndex,
                            height: PixAPLayoutTokens.segmentHeightStandalone
                        )
                        .frame(maxWidth: .infinity)
                    }

                    // Custom tag input card
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l10n("add_custom_tag", fallback: "添加自定义标签"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            TextField(
                                l10n("bookmark_tag_placeholder", fallback: "输入自定义标签…"),
                                text: $newTagText
                            )
                            .submitLabel(.done)
                            .onSubmit { addCustomTag() }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color.pixapCardBackground, in: Capsule())

                            Button {
                                addCustomTag()
                            } label: {
                                Text(l10n("add", fallback: "添加"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .disabled(newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .opacity(newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                        }
                    }

                    if isLoading {
                        HStack {
                            Spacer()
                            ProgressView()
                                .padding(.vertical, 24)
                            Spacer()
                        }
                    } else {
                        // Artwork & selected tags
                        if !mergedArtworkAndCustomTags.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(l10n("artwork_tags_section", fallback: "作品标签"))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if !selectedTags.isEmpty {
                                        Text("\(selectedTags.count)/\(Self.maxSelectableTags)")
                                            .font(.caption.monospacedDigit().weight(.medium))
                                            .foregroundStyle(selectedTags.count >= Self.maxSelectableTags ? Color.orange : Color.secondary)
                                    }
                                }

                                PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                                    ForEach(mergedArtworkAndCustomTags, id: \.self) { tag in
                                        tagChip(name: tag, count: nil)
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                        }

                        // Existing user bookmark tags
                        if !existingUserBookmarkTags.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(l10n("my_bookmark_tags_section", fallback: "我的收藏标签"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)

                                PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                                    ForEach(existingUserBookmarkTags, id: \.name) { item in
                                        tagChip(name: item.name, count: item.count > 0 ? item.count : nil)
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                        }

                        if isBookmarked {
                            Button(role: .destructive) {
                                removeBookmark()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "heart.slash")
                                    Text(l10n("remove_bookmark", fallback: "取消收藏"))
                                }
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .disabled(isSaving)
                            .padding(.top, 4)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(l10n("edit_bookmark_tags", fallback: "编辑收藏与标签"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("cancel", fallback: "取消")) {
                        onDismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        saveBookmark()
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text(l10n("save", fallback: "保存"))
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isSaving || isLoading)
                }
            }
        }
        .task {
            await loadInitialData()
        }
        .onChange(of: restrictIndex) { _, _ in
            guard hasCompletedInitialLoad else { return }
            let targetRestrict = currentRestrict
            Task {
                await loadUserTagsIfNeeded(for: targetRestrict)
            }
        }
    }

    @ViewBuilder
    private func tagChip(name: String, count: Int?) -> some View {
        let isSelected = selectedTags.contains(name)
        let isAtLimit = !isSelected && selectedTags.count >= Self.maxSelectableTags
        Button {
            toggleTag(name)
        } label: {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                }
                Text("#\(name)")
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                if let count {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                isSelected ? Color.accentColor : Color.secondary.opacity(0.14),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? .white : .primary)
            .opacity(isAtLimit ? 0.55 : 1.0)
        }
        .buttonStyle(.plain)
    }

    private func showTagLimitReachedToast() {
        PixAPHaptics.notification(.warning)
        NativeHUD.showInfo(l10n("bookmark_tag_limit_reached", fallback: "最多选择 10 个收藏标签"))
    }

    private func toggleTag(_ name: String) {
        if selectedTags.contains(name) {
            PixAPHaptics.selection()
            selectedTags.remove(name)
        } else if selectedTags.count >= Self.maxSelectableTags {
            showTagLimitReachedToast()
        } else {
            PixAPHaptics.selection()
            selectedTags.insert(name)
        }
    }

    private func addCustomTag() {
        let trimmed = newTagText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !selectedTags.contains(trimmed) && selectedTags.count >= Self.maxSelectableTags {
            showTagLimitReachedToast()
            return
        }
        PixAPHaptics.impact(.light)
        if !customTags.contains(trimmed) && !artworkTags.contains(trimmed) {
            customTags.insert(trimmed, at: 0)
        }
        selectedTags.insert(trimmed)
        newTagText = ""
    }

    private func loadInitialData() async {
        guard !hasCompletedInitialLoad else { return }
        isLoading = true
        let initialRestrict = currentRestrict
        loadingRestricts.insert(initialRestrict)

        async let detailTask = NativeCoreService.shared.fetchIllustBookmarkDetail(id: illustId)
        async let initialUserTagsTask = NativeCoreService.shared.fetchQuickViewBookmarkTags(restrict: initialRestrict)

        let detail = await detailTask
        let fetchedUserTags = await initialUserTagsTask

        loadingRestricts.remove(initialRestrict)
        userTagsByRestrict[initialRestrict] = fetchedUserTags

        if let detail {
            isBookmarked = detail.isBookmarked
            if detail.isBookmarked {
                restrictIndex = (detail.restrict == "private") ? 1 : 0
            }
            var seen = Set<String>()
            var combined: [String] = []
            var nextSelected = Set<String>()
            for t in detail.tags where seen.insert(t.name).inserted {
                combined.append(t.name)
                if t.isRegistered && nextSelected.count < Self.maxSelectableTags {
                    nextSelected.insert(t.name)
                }
            }
            for fallbackTag in initialTags where seen.insert(fallbackTag).inserted {
                combined.append(fallbackTag)
            }
            artworkTags = combined
            selectedTags = nextSelected
            await loadUserTagsIfNeeded(for: currentRestrict)
        } else {
            artworkTags = initialTags
        }
        hasCompletedInitialLoad = true
        isLoading = false
    }

    private func loadUserTagsIfNeeded(for restrict: String) async {
        guard userTagsByRestrict[restrict] == nil, !loadingRestricts.contains(restrict) else { return }
        loadingRestricts.insert(restrict)
        defer { loadingRestricts.remove(restrict) }
        let tags = await NativeCoreService.shared.fetchQuickViewBookmarkTags(restrict: restrict)
        userTagsByRestrict[restrict] = tags
    }

    private func saveBookmark() {
        guard !isSaving else { return }
        isSaving = true
        let restrict = currentRestrict, tags = Array(orderedSelectedTags.prefix(10)), scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task {
            let ok = await NativeCoreService.shared.saveIllustBookmark(id: illustId, restrict: restrict, tags: tags, expectedScope: scope)
            isSaving = false
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(scope) else { return }
            if ok {
                NativeHUD.showSuccess(l10n("bookmark_saved", fallback: "已保存收藏"))
                onComplete(true)
            } else {
                NativeHUD.showError(l10n("failed", fallback: "失败"))
            }
        }
    }

    private func removeBookmark() {
        guard !isSaving else { return }
        isSaving = true
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task {
            let ok = await NativeCoreService.shared.removeIllustBookmark(id: illustId, expectedScope: scope)
            isSaving = false
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(scope) else { return }
            if ok {
                NativeHUD.showSuccess(l10n("bookmark_removed", fallback: "已取消收藏"))
                onComplete(false)
            } else {
                NativeHUD.showError(l10n("failed", fallback: "失败"))
            }
        }
    }
}

// MARK: - First-Time Multi-Page (>3 Pages) Quick Jump Spotlight Coach Mark

/// Full-screen dimmed spotlight coach mark highlighting the top-right jump-to-info button
/// on the first time a user opens an artwork with > 3 pages in single-column layout.
///
/// 用户决策：首次打开大于 3 张图的多图作品时，淡入全屏暗化引导提示并高亮右上角下翻按钮，
/// 提示点击可直达作品简介；点击「我知道了」或直接点击下翻按钮一次即可永久关闭。
final class MultiPageJumpCoachMarkView: UIView {
    var onTapSpotlight: (() -> Void)?
    var onAcknowledge: (() -> Void)?

    private let dimLayer = CAShapeLayer()
    private let haloRingLayer = CAShapeLayer()
    private let pulseRingLayer = CAShapeLayer()
    private let spotlightButton = UIButton(type: .custom)

    private let pointerView = UIImageView()
    private let cardGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let titleRow = UIStackView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let acknowledgeButton = UIButton(type: .system)

    private var spotlightCenter: CGPoint = .zero
    private let spotlightRadius: CGFloat = 26
    private var cardTopConstraint: NSLayoutConstraint?
    private var cardTrailingConstraint: NSLayoutConstraint?
    private var pointerCenterXConstraint: NSLayoutConstraint?
    private var pointerTopConstraint: NSLayoutConstraint?

    init(title: String, message: String, acknowledgeTitle: String, spotlightLabel: String) {
        super.init(frame: .zero)
        buildView(
            title: title,
            message: message,
            acknowledgeTitle: acknowledgeTitle,
            spotlightLabel: spotlightLabel
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildView(
        title: String,
        message: String,
        acknowledgeTitle: String,
        spotlightLabel: String
    ) {
        backgroundColor = .clear
        isUserInteractionEnabled = true
        accessibilityIdentifier = "multi-page-jump-coach-mark"
        accessibilityViewIsModal = true

        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = UIColor.black.withAlphaComponent(0.64).cgColor
        layer.addSublayer(dimLayer)

        haloRingLayer.fillColor = UIColor.clear.cgColor
        haloRingLayer.strokeColor = UIColor.white.withAlphaComponent(0.82).cgColor
        haloRingLayer.lineWidth = 2.0
        layer.addSublayer(haloRingLayer)

        pulseRingLayer.fillColor = UIColor.clear.cgColor
        pulseRingLayer.strokeColor = UIColor.white.withAlphaComponent(0.55).cgColor
        pulseRingLayer.lineWidth = 2.0
        layer.addSublayer(pulseRingLayer)

        spotlightButton.backgroundColor = .clear
        spotlightButton.accessibilityLabel = spotlightLabel
        spotlightButton.accessibilityIdentifier = "multi-page-jump-coach-spotlight"
        spotlightButton.addTarget(self, action: #selector(handleSpotlightTap), for: .touchUpInside)
        addSubview(spotlightButton)

        pointerView.image = UIImage(
            systemName: "arrowtriangle.up.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        )
        pointerView.tintColor = UIColor.white.withAlphaComponent(0.85)
        pointerView.isUserInteractionEnabled = false
        pointerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pointerView)

        cardGlass.cornerConfiguration = .corners(radius: 22)
        cardGlass.layer.shadowColor = UIColor.black.cgColor
        cardGlass.layer.shadowOpacity = 0.24
        cardGlass.layer.shadowRadius = 20
        cardGlass.layer.shadowOffset = CGSize(width: 0, height: 8)
        cardGlass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardGlass)

        let contentStack = UIStackView()
        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        cardGlass.contentView.addSubview(contentStack)

        iconView.image = UIImage(
            systemName: "arrow.down.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        )
        iconView.tintColor = tintColor
        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        titleLabel.text = title
        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2

        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = 8
        titleRow.addArrangedSubview(iconView)
        titleRow.addArrangedSubview(titleLabel)

        messageLabel.text = message
        messageLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .regular))
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = .secondaryLabel
        messageLabel.numberOfLines = 0

        var ackCfg = UIButton.Configuration.filled()
        ackCfg.cornerStyle = .capsule
        ackCfg.title = acknowledgeTitle
        ackCfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18)
        ackCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        acknowledgeButton.configuration = ackCfg
        acknowledgeButton.accessibilityIdentifier = "multi-page-jump-coach-ack"
        acknowledgeButton.addTarget(self, action: #selector(handleAcknowledgeTap), for: .touchUpInside)

        let footerRow = UIStackView()
        footerRow.axis = .horizontal
        footerRow.alignment = .center
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        footerRow.addArrangedSubview(spacer)
        footerRow.addArrangedSubview(acknowledgeButton)

        contentStack.addArrangedSubview(titleRow)
        contentStack.addArrangedSubview(messageLabel)
        contentStack.addArrangedSubview(footerRow)

        let pTop = pointerView.topAnchor.constraint(equalTo: topAnchor, constant: 100)
        let pCenterX = pointerView.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 200)
        let cTop = cardGlass.topAnchor.constraint(equalTo: topAnchor, constant: 112)
        let cTrailing = cardGlass.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        pointerTopConstraint = pTop
        pointerCenterXConstraint = pCenterX
        cardTopConstraint = cTop
        cardTrailingConstraint = cTrailing

        NSLayoutConstraint.activate([
            pTop,
            pCenterX,

            cTop,
            cTrailing,
            cardGlass.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            cardGlass.widthAnchor.constraint(lessThanOrEqualToConstant: 292),

            contentStack.topAnchor.constraint(equalTo: cardGlass.contentView.topAnchor, constant: 16),
            contentStack.leadingAnchor.constraint(equalTo: cardGlass.contentView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: cardGlass.contentView.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: cardGlass.contentView.bottomAnchor, constant: -14),
        ])
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        iconView.tintColor = tintColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateCutoutGeometry()
    }

    func updateSpotlight(center: CGPoint) {
        spotlightCenter = center
        updateCutoutGeometry()
    }

    func presentAnimated() {
        updateCutoutGeometry()
        startPulseAnimationIfAllowed()
        if UIAccessibility.isReduceMotionEnabled {
            alpha = 1
            cardGlass.transform = .identity
            return
        }
        alpha = 0
        cardGlass.transform = CGAffineTransform(translationX: 0, y: -8).scaledBy(x: 0.94, y: 0.94)
        UIView.animate(
            springDuration: 0.34,
            bounce: 0.10,
            initialSpringVelocity: 0,
            delay: 0,
            options: [.curveEaseOut, .allowUserInteraction]
        ) {
            self.alpha = 1
            self.cardGlass.transform = .identity
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        isUserInteractionEnabled = false
        pulseRingLayer.removeAllAnimations()
        if UIAccessibility.isReduceMotionEnabled {
            removeFromSuperview()
            completion()
            return
        }
        UIView.animate(
            withDuration: 0.22,
            delay: 0,
            options: [.curveEaseOut, .beginFromCurrentState]
        ) {
            self.alpha = 0
            self.cardGlass.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.96, y: 0.96)
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    private func updateCutoutGeometry() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        dimLayer.frame = bounds
        haloRingLayer.frame = bounds
        pulseRingLayer.frame = CGRect(
            x: spotlightCenter.x - spotlightRadius,
            y: spotlightCenter.y - spotlightRadius,
            width: spotlightRadius * 2,
            height: spotlightRadius * 2
        )

        let outer = UIBezierPath(rect: bounds)
        let holeRect = CGRect(
            x: spotlightCenter.x - spotlightRadius,
            y: spotlightCenter.y - spotlightRadius,
            width: spotlightRadius * 2,
            height: spotlightRadius * 2
        )
        let hole = UIBezierPath(ovalIn: holeRect)
        outer.append(hole)
        outer.usesEvenOddFillRule = true
        dimLayer.path = outer.cgPath

        let haloRect = holeRect.insetBy(dx: -2, dy: -2)
        haloRingLayer.path = UIBezierPath(ovalIn: haloRect).cgPath
        pulseRingLayer.path = UIBezierPath(ovalIn: pulseRingLayer.bounds).cgPath
        CATransaction.commit()

        spotlightButton.frame = holeRect.insetBy(dx: -4, dy: -4)

        pointerTopConstraint?.constant = spotlightCenter.y + spotlightRadius + 8
        pointerCenterXConstraint?.constant = spotlightCenter.x
        cardTopConstraint?.constant = spotlightCenter.y + spotlightRadius + 18
        let rightMargin = max(16, bounds.width - min(bounds.width - 16, spotlightCenter.x + 68))
        cardTrailingConstraint?.constant = -rightMargin
    }

    private func startPulseAnimationIfAllowed() {
        pulseRingLayer.removeAllAnimations()
        guard !UIAccessibility.isReduceMotionEnabled else {
            pulseRingLayer.isHidden = true
            return
        }
        pulseRingLayer.isHidden = false

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 1.38

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.72
        opacity.toValue = 0.0

        let group = CAAnimationGroup()
        group.animations = [scale, opacity]
        group.duration = 1.5
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pulseRingLayer.add(group, forKey: "spotlightPulse")
    }

    @objc private func handleSpotlightTap() {
        PixAPHaptics.selection()
        onTapSpotlight?()
    }

    @objc private func handleAcknowledgeTap() {
        PixAPHaptics.selection()
        onAcknowledge?()
    }
}

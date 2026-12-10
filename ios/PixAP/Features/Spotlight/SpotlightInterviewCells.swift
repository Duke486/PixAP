import PixAPCore
import UIKit

// MARK: - Editorial Interview Cells

private final class InterviewLinkPillWrapView: UIView {
    private var buttons: [UIButton] = []
    private static let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
    private static let hSpacing: CGFloat = 8
    private static let vSpacing: CGFloat = 8
    private static let sizingButton = UIButton(type: .system)

    struct ActionChip {
        let title: String
        let symbol: String
        let isPrimary: Bool
        let handler: () -> Void
    }

    struct ChipMeasureSpec {
        let title: String
        let symbol: String
        let isPrimary: Bool
    }

    private static func makeButtonConfiguration(
        title: String,
        symbol: String,
        isPrimary: Bool
    ) -> UIButton.Configuration {
        var cfg = isPrimary ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = isPrimary ? .tintColor : .tertiarySystemFill
        cfg.baseForegroundColor = isPrimary ? .white : .label
        cfg.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        cfg.imagePadding = 5
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        cfg.title = title
        cfg.titleLineBreakMode = .byTruncatingTail
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = Self.font
            return out
        }
        return cfg
    }

    private static func measuredButtonSize(for spec: ChipMeasureSpec, maxWidth: CGFloat) -> CGSize {
        sizingButton.configuration = makeButtonConfiguration(
            title: spec.title,
            symbol: spec.symbol,
            isPrimary: spec.isPrimary
        )
        let size = sizingButton.sizeThatFits(CGSize(width: maxWidth, height: 36))
        return CGSize(
            width: min(ceil(size.width), maxWidth),
            height: max(30, ceil(size.height))
        )
    }

    func configure(chips: [ActionChip]) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        for chip in chips {
            let btn = UIButton(type: .system)
            btn.configuration = Self.makeButtonConfiguration(
                title: chip.title,
                symbol: chip.symbol,
                isPrimary: chip.isPrimary
            )
            let action = chip.handler
            btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
            addSubview(btn)
            buttons.append(btn)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxW = bounds.width
        guard maxW > 0 else { return }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for btn in buttons {
            let size = btn.sizeThatFits(CGSize(width: maxW, height: 36))
            let w = min(ceil(size.width), maxW)
            let h = max(30, ceil(size.height))
            if x > 0 && x + w > maxW {
                x = 0
                y += rowH + Self.vSpacing
                rowH = 0
            }
            btn.frame = CGRect(x: x, y: y, width: w, height: h)
            x += w + Self.hSpacing
            rowH = max(rowH, h)
        }
    }

    static func measuredHeight(specs: [ChipMeasureSpec], maxWidth: CGFloat) -> CGFloat {
        guard !specs.isEmpty, maxWidth > 0 else { return 0 }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for spec in specs {
            let measured = measuredButtonSize(for: spec, maxWidth: maxWidth)
            let w = measured.width
            let h = measured.height
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowH + vSpacing
                rowH = 0
            }
            x += w + hSpacing
            rowH = max(rowH, h)
        }
        return y + rowH
    }

    static func measuredHeight(titles: [String], maxWidth: CGFloat, symbol: String = "arrow.up.right") -> CGFloat {
        let specs = titles.map { ChipMeasureSpec(title: $0, symbol: symbol, isPrimary: false) }
        return measuredHeight(specs: specs, maxWidth: maxWidth)
    }
}

final class InterviewProfileCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewProfileCell"

    private let portraitView = UIImageView()
    private let badgeLabel = UILabel()
    private let nameLabel = UILabel()
    private let bioLabel = UILabel()
    private let linksWrap = InterviewLinkPillWrapView()

    private var avatarToken: UUID?
    private var imageLoadGeneration = 0
    private var currentBlock: SpotlightArticleViewController.InterviewBlock?
    private var currentBio: String = ""

    private static let bioFont = UIFont.systemFont(ofSize: 14.5, weight: .regular)
    private static let nameFont = UIFont.systemFont(ofSize: 19, weight: .bold)

    private static func externalLinks(for block: SpotlightArticleViewController.InterviewBlock) -> [SpotlightArticleViewController.InterviewLink] {
        let uid = block.userId ?? 0
        return (block.links ?? []).filter { link in
            if uid > 0 && link.url.contains("/users/\(uid)") {
                return false
            }
            return !link.url.isEmpty
        }
    }

    private static func chipSpecs(for block: SpotlightArticleViewController.InterviewBlock) -> [InterviewLinkPillWrapView.ChipMeasureSpec] {
        let lang = PixAPRuntime.shared.settings.language
        let pixivProfileTitle = PixAPL10n.text("spotlight_pixiv_profile", language: lang, fallback: "Pixiv 主页")
        let externalLinkTitle = PixAPL10n.text("spotlight_external_link", language: lang, fallback: "外部链接")
        var specs: [InterviewLinkPillWrapView.ChipMeasureSpec] = []
        if (block.userId ?? 0) > 0 {
            specs.append(.init(title: pixivProfileTitle, symbol: "person.crop.circle.fill", isPrimary: true))
        }
        for link in externalLinks(for: block) {
            specs.append(.init(
                title: link.label.isEmpty ? externalLinkTitle : link.label,
                symbol: "arrow.up.right",
                isPrimary: false
            ))
        }
        return specs
    }

    static func exactHeight(
        forWidth width: CGFloat,
        block: SpotlightArticleViewController.InterviewBlock,
        displayBio: String
    ) -> CGFloat {
        let pad: CGFloat = 18
        let innerW = max(120, width - pad * 2)
        var y: CGFloat = pad + 72 // Portrait + name header row
        let bioText = displayBio.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bioText.isEmpty {
            y += 14
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5
            let bioH = ceil((bioText as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: bioFont, .paragraphStyle: p],
                context: nil
            ).height)
            y += bioH
        }
        let specs = chipSpecs(for: block)
        if !specs.isEmpty {
            y += 14
            y += InterviewLinkPillWrapView.measuredHeight(specs: specs, maxWidth: innerW)
        }
        return y + pad + 2
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = 20
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.clipsToBounds = true

        portraitView.contentMode = .scaleAspectFill
        portraitView.backgroundColor = .tertiarySystemFill
        portraitView.tintColor = .tertiaryLabel
        portraitView.image = UIImage(systemName: "person.crop.square.fill")
        portraitView.layer.cornerRadius = 16
        portraitView.layer.cornerCurve = .continuous
        portraitView.layer.borderWidth = 0.5
        portraitView.clipsToBounds = true
        contentView.addSubview(portraitView)

        updateBorderColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColors()
        }

        badgeLabel.text = PixAPL10n.text(
            "spotlight_interviewee_badge",
            language: PixAPRuntime.shared.settings.language,
            fallback: "受访创作者"
        )
        badgeLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        badgeLabel.textColor = .systemTeal
        contentView.addSubview(badgeLabel)

        nameLabel.font = Self.nameFont
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 2
        contentView.addSubview(nameLabel)

        bioLabel.font = Self.bioFont
        bioLabel.textColor = .secondaryLabel
        bioLabel.numberOfLines = 0
        contentView.addSubview(bioLabel)

        contentView.addSubview(linksWrap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateBorderColors() {
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.22).resolvedColor(with: traitCollection).cgColor
        portraitView.layer.borderColor = UIColor.separator.withAlphaComponent(0.25).resolvedColor(with: traitCollection).cgColor
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageLoadGeneration &+= 1
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        TranslationRevealAnimator.cancelAnimations(on: bioLabel)
        portraitView.image = UIImage(systemName: "person.crop.square.fill")
        portraitView.alpha = 1
        currentBlock = nil
        currentBio = ""
    }

    func updateBio(_ bio: String, animated: Bool) {
        currentBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentBio.isEmpty {
            bioLabel.attributedText = nil
            bioLabel.isHidden = true
        } else {
            bioLabel.isHidden = false
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5
            let attrs: [NSAttributedString.Key: Any] = [
                .font: Self.bioFont,
                .foregroundColor: UIColor.secondaryLabel,
                .paragraphStyle: p,
            ]
            if animated && !UIAccessibility.isReduceMotionEnabled {
                TranslationRevealAnimator.applyMagicSweep(to: bioLabel, newText: currentBio, animated: true)
            }
            bioLabel.attributedText = NSAttributedString(string: currentBio, attributes: attrs)
        }
        setNeedsLayout()
    }

    func configure(
        block: SpotlightArticleViewController.InterviewBlock,
        displayBio: String,
        onTapPixivAuthor: @escaping (Int, String) -> Void,
        onTapLink: @escaping (SpotlightArticleViewController.InterviewLink) -> Void
    ) {
        let lang = PixAPRuntime.shared.settings.language
        currentBlock = block
        badgeLabel.text = PixAPL10n.text("spotlight_interviewee_badge", language: lang, fallback: "受访创作者")
        let artistName = (block.speakerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        nameLabel.text = artistName.isEmpty
            ? PixAPL10n.text("spotlight_pixiv_creator", language: lang, fallback: "Pixiv 创作者")
            : artistName
        updateBio(displayBio, animated: false)

        let pixivProfileTitle = PixAPL10n.text("spotlight_pixiv_profile", language: lang, fallback: "Pixiv 主页")
        let externalLinkTitle = PixAPL10n.text("spotlight_external_link", language: lang, fallback: "外部链接")
        var chips: [InterviewLinkPillWrapView.ActionChip] = []
        if let uid = block.userId, uid > 0 {
            let resolvedName = artistName.isEmpty ? "#\(uid)" : artistName
            chips.append(.init(
                title: pixivProfileTitle,
                symbol: "person.crop.circle.fill",
                isPrimary: true,
                handler: { onTapPixivAuthor(uid, resolvedName) }
            ))
        }
        for link in Self.externalLinks(for: block) {
            chips.append(.init(
                title: link.label.isEmpty ? externalLinkTitle : link.label,
                symbol: "arrow.up.right",
                isPrimary: false,
                handler: { onTapLink(link) }
            ))
        }
        linksWrap.configure(chips: chips)
        linksWrap.isHidden = chips.isEmpty

        imageLoadGeneration &+= 1
        let generation = imageLoadGeneration
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: block.avatarPath, url: block.avatarUrl) {
            portraitView.setArtworkImage(cached, animated: false)
        } else {
            portraitView.image = UIImage(systemName: "person.crop.square.fill")
            portraitView.alpha = 1
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: block.avatarPath,
                url: block.avatarUrl,
                priority: true
            ) { [weak self] img in
                guard let self, self.imageLoadGeneration == generation, let img else { return }
                self.portraitView.setArtworkImage(img, animated: true)
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 18
        let innerW = max(120, contentView.bounds.width - pad * 2)
        portraitView.frame = CGRect(x: pad, y: pad, width: 72, height: 72)

        let textX = portraitView.frame.maxX + 14
        let textW = max(80, contentView.bounds.width - pad - textX)
        badgeLabel.frame = CGRect(x: textX, y: pad + 10, width: textW, height: 16)
        let nameH = min(46, ceil(nameLabel.sizeThatFits(CGSize(width: textW, height: 60)).height))
        nameLabel.frame = CGRect(x: textX, y: badgeLabel.frame.maxY + 4, width: textW, height: max(24, nameH))

        var y = portraitView.frame.maxY
        if !currentBio.isEmpty {
            y += 14
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5
            let bioH = ceil((currentBio as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: Self.bioFont, .paragraphStyle: p],
                context: nil
            ).height)
            bioLabel.frame = CGRect(x: pad, y: y, width: innerW, height: bioH)
            y = bioLabel.frame.maxY
        }
        if !linksWrap.isHidden, let block = currentBlock {
            y += 14
            let linksH = InterviewLinkPillWrapView.measuredHeight(
                specs: Self.chipSpecs(for: block),
                maxWidth: innerW
            )
            linksWrap.frame = CGRect(x: pad, y: y, width: innerW, height: linksH)
            linksWrap.layoutIfNeeded()
        }
    }
}

final class InterviewHeadingCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewHeadingCell"

    private let accentBar = UIView()
    private let titleLabel = UILabel()
    private var isSubheading = false

    private static let headingFont = UIFont.systemFont(ofSize: 19, weight: .bold)
    private static let subheadingFont = UIFont.systemFont(ofSize: 16, weight: .semibold)

    static func exactHeight(forWidth width: CGFloat, title: String, isSubheading: Bool) -> CGFloat {
        let font = isSubheading ? subheadingFont : headingFont
        let topPad: CGFloat = isSubheading ? 8 : 16
        let bottomPad: CGFloat = isSubheading ? 2 : 4
        let innerW = max(100, width - 18)
        let h = ceil((title as NSString).boundingRect(
            with: CGSize(width: innerW, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).height)
        return topPad + max(22, h) + bottomPad
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        accentBar.layer.cornerRadius = 2
        contentView.addSubview(accentBar)

        titleLabel.numberOfLines = 0
        contentView.addSubview(titleLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: titleLabel)
    }

    func updateTitle(_ title: String, animated: Bool) {
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: titleLabel, newText: title, animated: true)
        } else {
            titleLabel.text = title
        }
        setNeedsLayout()
    }

    func configure(title: String, isSubheading: Bool, accentColor: UIColor = .systemBlue) {
        self.isSubheading = isSubheading
        accentBar.backgroundColor = isSubheading ? accentColor.withAlphaComponent(0.75) : accentColor
        titleLabel.font = isSubheading ? Self.subheadingFont : Self.headingFont
        titleLabel.textColor = isSubheading ? .secondaryLabel : .label
        titleLabel.text = title
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let topPad: CGFloat = isSubheading ? 8 : 16
        let bottomPad: CGFloat = isSubheading ? 2 : 4
        let barW: CGFloat = isSubheading ? 3 : 4
        let textX: CGFloat = barW + 10
        let textW = max(100, contentView.bounds.width - textX - 2)
        let textH = max(22, contentView.bounds.height - topPad - bottomPad)
        titleLabel.frame = CGRect(x: textX, y: topPad, width: textW, height: textH)
        let barH = min(isSubheading ? 16 : 22, textH)
        accentBar.frame = CGRect(x: 2, y: topPad + 2, width: barW, height: barH)
    }
}

final class InterviewParagraphCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewParagraphCell"

    private let bodyLabel = UILabel()
    private let linksWrap = InterviewLinkPillWrapView()
    private var currentText = ""
    private var currentLinks: [SpotlightArticleViewController.InterviewLink] = []

    private static let bodyFont = UIFont.systemFont(ofSize: 15, weight: .regular)

    private static func linkSpecs(for links: [SpotlightArticleViewController.InterviewLink]) -> [InterviewLinkPillWrapView.ChipMeasureSpec] {
        let openLinkTitle = PixAPL10n.text("spotlight_open_link", language: PixAPRuntime.shared.settings.language, fallback: "查看链接")
        return links.map { link in
            let isPixivUser = link.url.contains("/users/")
            return .init(
                title: link.label.isEmpty ? openLinkTitle : link.label,
                symbol: isPixivUser ? "person.crop.circle.fill" : "arrow.up.right",
                isPrimary: isPixivUser
            )
        }
    }

    static func exactHeight(
        forWidth width: CGFloat,
        text: String,
        links: [SpotlightArticleViewController.InterviewLink]
    ) -> CGFloat {
        let pad: CGFloat = 16
        let innerW = max(100, width - pad * 2)
        var y = pad
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5.5
            let h = ceil((trimmed as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: bodyFont, .paragraphStyle: p],
                context: nil
            ).height)
            y += max(20, h)
        }
        if !links.isEmpty {
            if !trimmed.isEmpty { y += 12 }
            y += InterviewLinkPillWrapView.measuredHeight(specs: linkSpecs(for: links), maxWidth: innerW)
        }
        return y + pad + 2
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        updateBorderColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColors()
        }

        bodyLabel.font = Self.bodyFont
        bodyLabel.textColor = .label
        bodyLabel.numberOfLines = 0
        contentView.addSubview(bodyLabel)
        contentView.addSubview(linksWrap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateBorderColors() {
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).resolvedColor(with: traitCollection).cgColor
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: bodyLabel)
        currentText = ""
        currentLinks = []
    }

    func updateText(_ text: String, animated: Bool) {
        currentText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentText.isEmpty {
            bodyLabel.attributedText = nil
            bodyLabel.isHidden = true
        } else {
            bodyLabel.isHidden = false
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5.5
            let attrs: [NSAttributedString.Key: Any] = [
                .font: Self.bodyFont,
                .foregroundColor: UIColor.label,
                .paragraphStyle: p,
            ]
            if animated && !UIAccessibility.isReduceMotionEnabled {
                TranslationRevealAnimator.applyMagicSweep(to: bodyLabel, newText: currentText, animated: true)
            }
            bodyLabel.attributedText = NSAttributedString(string: currentText, attributes: attrs)
        }
        setNeedsLayout()
    }

    func configure(
        text: String,
        links: [SpotlightArticleViewController.InterviewLink],
        onTapLink: @escaping (SpotlightArticleViewController.InterviewLink) -> Void
    ) {
        currentLinks = links
        updateText(text, animated: false)
        let openLinkTitle = PixAPL10n.text("spotlight_open_link", language: PixAPRuntime.shared.settings.language, fallback: "查看链接")
        let chips: [InterviewLinkPillWrapView.ActionChip] = links.map { link in
            let isPixivUser = link.url.contains("/users/")
            return .init(
                title: link.label.isEmpty ? openLinkTitle : link.label,
                symbol: isPixivUser ? "person.crop.circle.fill" : "arrow.up.right",
                isPrimary: isPixivUser,
                handler: { onTapLink(link) }
            )
        }
        linksWrap.configure(chips: chips)
        linksWrap.isHidden = chips.isEmpty
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 16
        let innerW = max(100, contentView.bounds.width - pad * 2)
        var y = pad
        if !currentText.isEmpty {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5.5
            let h = ceil((currentText as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: Self.bodyFont, .paragraphStyle: p],
                context: nil
            ).height)
            bodyLabel.frame = CGRect(x: pad, y: y, width: innerW, height: max(20, h))
            y = bodyLabel.frame.maxY
        }
        if !currentLinks.isEmpty {
            if !currentText.isEmpty { y += 12 }
            let lh = InterviewLinkPillWrapView.measuredHeight(specs: Self.linkSpecs(for: currentLinks), maxWidth: innerW)
            linksWrap.frame = CGRect(x: pad, y: y, width: innerW, height: lh)
            linksWrap.layoutIfNeeded()
        }
    }
}

final class InterviewQuestionCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewQuestionCell"

    private let accentBar = UIView()
    private let qBadge = UILabel()
    private let questionLabel = UILabel()
    private var currentText = ""

    private static let font = UIFont.systemFont(ofSize: 15.5, weight: .semibold)
    private static let tintFill = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemBlue.withAlphaComponent(0.16)
            : UIColor.systemBlue.withAlphaComponent(0.08)
    }

    static func exactHeight(forWidth width: CGFloat, text: String) -> CGFloat {
        let textW = max(100, width - 54 - 16)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4.5
        let h = ceil((text as NSString).boundingRect(
            with: CGSize(width: textW, height: 1200),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: p],
            context: nil
        ).height)
        return max(48, h + 28)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = Self.tintFill
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true

        accentBar.backgroundColor = .systemBlue
        contentView.addSubview(accentBar)

        qBadge.text = "Q"
        qBadge.font = .systemFont(ofSize: 12, weight: .heavy)
        qBadge.textAlignment = .center
        qBadge.textColor = .white
        qBadge.backgroundColor = .systemBlue
        qBadge.layer.cornerRadius = 11
        qBadge.clipsToBounds = true
        contentView.addSubview(qBadge)

        questionLabel.font = Self.font
        questionLabel.textColor = .label
        questionLabel.numberOfLines = 0
        contentView.addSubview(questionLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: questionLabel)
        currentText = ""
    }

    func updateText(_ text: String, animated: Bool) {
        currentText = text
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4.5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.font,
            .foregroundColor: UIColor.label,
            .paragraphStyle: p,
        ]
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: questionLabel, newText: text, animated: true)
        }
        questionLabel.attributedText = NSAttributedString(string: text, attributes: attrs)
        setNeedsLayout()
    }

    func configure(text: String, accentColor: UIColor = .systemBlue) {
        accentBar.backgroundColor = accentColor
        qBadge.backgroundColor = accentColor
        contentView.backgroundColor = UIColor { traits in
            accentColor.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.17 : 0.09)
        }
        updateText(text, animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        accentBar.frame = CGRect(x: 0, y: 0, width: 4, height: contentView.bounds.height)
        qBadge.frame = CGRect(x: 16, y: 14, width: 22, height: 22)
        let textX: CGFloat = 50
        let textW = max(100, contentView.bounds.width - textX - 16)
        questionLabel.frame = CGRect(x: textX, y: 14, width: textW, height: max(20, contentView.bounds.height - 28))
    }
}

final class InterviewAnswerCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewAnswerCell"

    private let avatarView = UIImageView()
    private let speakerLabel = UILabel()
    private let answerLabel = UILabel()
    private var avatarToken: UUID?
    private var imageLoadGeneration = 0
    private var currentSpeaker: String?
    private var currentText = ""

    private static let bodyFont = UIFont.systemFont(ofSize: 15, weight: .regular)

    static func exactHeight(forWidth width: CGFloat, speakerName: String?, text: String) -> CGFloat {
        let pad: CGFloat = 16
        let hasSpeaker = !(speakerName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let textX: CGFloat = pad + 40 + 12
        let textW = max(100, width - textX - pad)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 6
        let bodyH = ceil((text as NSString).boundingRect(
            with: CGSize(width: textW, height: 5000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: bodyFont, .paragraphStyle: p],
            context: nil
        ).height)
        let contentH = (hasSpeaker ? 22 : 0) + bodyH
        return pad + max(42, contentH) + pad + 2
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        updateBorderColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColors()
        }

        avatarView.contentMode = .scaleAspectFill
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.layer.cornerRadius = 20
        avatarView.clipsToBounds = true
        contentView.addSubview(avatarView)

        speakerLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        speakerLabel.textColor = .secondaryLabel
        speakerLabel.numberOfLines = 1
        contentView.addSubview(speakerLabel)

        answerLabel.font = Self.bodyFont
        answerLabel.textColor = .label
        answerLabel.numberOfLines = 0
        contentView.addSubview(answerLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateBorderColors() {
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).resolvedColor(with: traitCollection).cgColor
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageLoadGeneration &+= 1
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        TranslationRevealAnimator.cancelAnimations(on: answerLabel)
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.alpha = 1
        currentSpeaker = nil
        currentText = ""
    }

    func updateText(_ text: String, animated: Bool) {
        currentText = text
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 6
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.bodyFont,
            .foregroundColor: UIColor.label,
            .paragraphStyle: p,
        ]
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: answerLabel, newText: text, animated: true)
        }
        answerLabel.attributedText = NSAttributedString(string: text, attributes: attrs)
        setNeedsLayout()
    }

    func configure(
        speakerName: String?,
        avatarPath: String?,
        avatarUrl: String?,
        text: String
    ) {
        let cleanedSpeaker = speakerName?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentSpeaker = (cleanedSpeaker?.isEmpty == false) ? cleanedSpeaker : nil
        speakerLabel.text = currentSpeaker
        speakerLabel.isHidden = currentSpeaker == nil
        updateText(text, animated: false)

        imageLoadGeneration &+= 1
        let generation = imageLoadGeneration
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: avatarPath, url: avatarUrl) {
            avatarView.setArtworkImage(cached, animated: false)
        } else {
            avatarView.image = UIImage(systemName: "person.crop.circle.fill")
            avatarView.alpha = 1
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: avatarPath,
                url: avatarUrl
            ) { [weak self] img in
                guard let self, self.imageLoadGeneration == generation, let img else { return }
                self.avatarView.setArtworkImage(img, animated: true)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 16
        avatarView.frame = CGRect(x: pad, y: pad, width: 40, height: 40)
        let textX = avatarView.frame.maxX + 12
        let textW = max(100, contentView.bounds.width - textX - pad)
        var y = pad
        if currentSpeaker != nil {
            speakerLabel.frame = CGRect(x: textX, y: y, width: textW, height: 18)
            y = speakerLabel.frame.maxY + 4
        }
        answerLabel.frame = CGRect(x: textX, y: y, width: textW, height: max(20, contentView.bounds.height - y - pad))
    }
}

final class InterviewImageCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewImageCell"

    private let imagePlaceholder = UIView()
    private let photoView = UIImageView()
    private let captionContainer = UIView()
    private let captionLabel = UILabel()
    private var imageToken: UUID?
    private var imageLoadGeneration = 0
    private var currentCaption: String?

    var transitionImageView: UIImageView { photoView }

    private static let captionFont = UIFont.systemFont(ofSize: 13, weight: .regular)

    private static func captionHeight(forWidth width: CGFloat, caption: String?) -> CGFloat {
        guard let cap = caption?.trimmingCharacters(in: .whitespacesAndNewlines), !cap.isEmpty else {
            return 0
        }
        let textW = max(80, width - 28)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        let h = ceil((cap as NSString).boundingRect(
            with: CGSize(width: textW, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: captionFont, .paragraphStyle: p],
            context: nil
        ).height)
        return max(34, h + 18)
    }

    static func exactHeight(forWidth width: CGFloat, aspectRatio: CGFloat, caption: String?) -> CGFloat {
        (width * aspectRatio).rounded(.up) + captionHeight(forWidth: width, caption: caption)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.clipsToBounds = true
        updateBorderColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColors()
        }

        imagePlaceholder.backgroundColor = .tertiarySystemFill
        contentView.addSubview(imagePlaceholder)

        photoView.contentMode = .scaleAspectFit
        photoView.clipsToBounds = true
        photoView.backgroundColor = .clear
        contentView.addSubview(photoView)

        captionContainer.backgroundColor = .pixapCardBackground
        captionContainer.isHidden = true
        contentView.addSubview(captionContainer)

        captionLabel.font = Self.captionFont
        captionLabel.textColor = .secondaryLabel
        captionLabel.numberOfLines = 0
        captionContainer.addSubview(captionLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateBorderColors() {
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.20).resolvedColor(with: traitCollection).cgColor
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageLoadGeneration &+= 1
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        TranslationRevealAnimator.cancelAnimations(on: captionLabel)
        photoView.image = nil
        photoView.alpha = 1
        currentCaption = nil
        captionContainer.isHidden = true
        captionLabel.attributedText = nil
    }

    func updateCaption(_ caption: String?, animated: Bool) {
        let trimmed = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentCaption = (trimmed?.isEmpty == false) ? trimmed : nil
        guard let text = currentCaption else {
            captionContainer.isHidden = true
            captionLabel.attributedText = nil
            setNeedsLayout()
            return
        }
        captionContainer.isHidden = false
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.captionFont,
            .foregroundColor: UIColor.secondaryLabel,
            .paragraphStyle: p,
        ]
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: captionLabel, newText: text, animated: true)
        }
        captionLabel.attributedText = NSAttributedString(string: text, attributes: attrs)
        setNeedsLayout()
    }

    func configure(
        imagePath: String?,
        imageUrl: String?,
        caption: String?,
        onImageAspectResolved: @escaping (CGFloat) -> Void
    ) {
        updateCaption(caption, animated: false)
        imageLoadGeneration &+= 1
        let generation = imageLoadGeneration
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: imagePath, url: imageUrl) {
            photoView.setArtworkImage(cached, animated: false)
            if cached.size.width > 0 {
                onImageAspectResolved(cached.size.height / cached.size.width)
            }
        } else {
            photoView.image = nil
            photoView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: imagePath,
                url: imageUrl,
                priority: true
            ) { [weak self] img in
                guard let self, self.imageLoadGeneration == generation, let img else { return }
                self.photoView.setArtworkImage(img, animated: true)
                if img.size.width > 0 {
                    onImageAspectResolved(img.size.height / img.size.width)
                }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        let capH = Self.captionHeight(forWidth: max(120, w), caption: currentCaption)
        let imgH = max(40, contentView.bounds.height - capH)
        imagePlaceholder.frame = CGRect(x: 0, y: 0, width: w, height: imgH)
        photoView.frame = imagePlaceholder.frame
        if capH > 0 {
            captionContainer.frame = CGRect(x: 0, y: imgH, width: w, height: capH)
            captionLabel.frame = CGRect(x: 14, y: 9, width: max(80, w - 28), height: max(16, capH - 18))
        }
    }
}

final class InterviewMovieCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewMovieCell"

    private let thumbView = UIImageView()
    private let scrimView = UIView()
    private let playGlassView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let playIcon = UIImageView(image: UIImage(systemName: "play.fill"))
    private let badgeView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let badgeLabel = UILabel()
    private var imageToken: UUID?
    private var imageLoadGeneration = 0

    static func exactHeight(forWidth width: CGFloat, caption: String?) -> CGFloat {
        round(width * 9.0 / 16.0)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .tertiarySystemFill
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.clipsToBounds = true
        updateBorderColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColors()
        }

        thumbView.contentMode = .scaleAspectFill
        thumbView.clipsToBounds = true
        thumbView.backgroundColor = .black
        contentView.addSubview(thumbView)

        scrimView.backgroundColor = UIColor.black.withAlphaComponent(0.24)
        scrimView.isUserInteractionEnabled = false
        contentView.addSubview(scrimView)

        playGlassView.overrideUserInterfaceStyle = .dark
        playGlassView.layer.cornerRadius = 30
        playGlassView.clipsToBounds = true
        playGlassView.isUserInteractionEnabled = false
        contentView.addSubview(playGlassView)

        playIcon.tintColor = .white
        playIcon.contentMode = .scaleAspectFit
        playIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .bold)
        playGlassView.contentView.addSubview(playIcon)

        badgeView.overrideUserInterfaceStyle = .dark
        badgeView.layer.cornerRadius = 13
        badgeView.clipsToBounds = true
        badgeView.isUserInteractionEnabled = false
        contentView.addSubview(badgeView)

        badgeLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        badgeLabel.textColor = .white
        badgeView.contentView.addSubview(badgeLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateBorderColors() {
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.20).resolvedColor(with: traitCollection).cgColor
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageLoadGeneration &+= 1
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        thumbView.image = nil
        thumbView.alpha = 1
    }

    func configure(
        title: String,
        thumbnailPath: String?,
        thumbnailUrl: String?,
        caption: String?
    ) {
        let lang = PixAPRuntime.shared.settings.language
        let labelText = (caption?.isEmpty == false)
            ? caption!
            : String(
                format: PixAPL10n.text("spotlight_video_tap_to_play_format", language: lang, fallback: "%@ · 点击播放 ↗"),
                title
            )
        badgeLabel.text = "  \(labelText)  "

        imageLoadGeneration &+= 1
        let generation = imageLoadGeneration
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: thumbnailPath, url: thumbnailUrl) {
            thumbView.setArtworkImage(cached, animated: false)
        } else {
            thumbView.image = nil
            thumbView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: thumbnailPath,
                url: thumbnailUrl,
                priority: true
            ) { [weak self] img in
                guard let self, self.imageLoadGeneration == generation, let img else { return }
                self.thumbView.setArtworkImage(img, animated: true)
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        thumbView.frame = contentView.bounds
        scrimView.frame = contentView.bounds

        playGlassView.frame = CGRect(
            x: floor((contentView.bounds.width - 60) / 2),
            y: floor((contentView.bounds.height - 60) / 2),
            width: 60,
            height: 60
        )
        playIcon.frame = CGRect(x: 19, y: 17, width: 24, height: 26)

        let badgeSize = badgeLabel.sizeThatFits(CGSize(width: contentView.bounds.width - 28, height: 26))
        let bw = min(contentView.bounds.width - 24, ceil(badgeSize.width) + 8)
        badgeView.frame = CGRect(x: 12, y: contentView.bounds.height - 38, width: bw, height: 26)
        badgeLabel.frame = badgeView.bounds
    }
}

final class InterviewQuoteCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewQuoteCell"

    private let accentBar = UIView()
    private let quoteIcon = UIImageView(image: UIImage(systemName: "quote.opening"))
    private let badgeLabel = UILabel()
    private let bodyLabel = UILabel()
    private let sourceLabel = UILabel()
    private let linksWrap = InterviewLinkPillWrapView()
    private var currentTitle: String?
    private var currentText = ""
    private var currentSource: String?
    private var currentLinks: [SpotlightArticleViewController.InterviewLink] = []
    private var currentAccentColor: UIColor = .tintColor

    private static let bodyFont = UIFont.systemFont(ofSize: 14.5, weight: .regular)
    private static let sourceFont = UIFont.systemFont(ofSize: 12.5, weight: .medium)

    static func exactHeight(
        forWidth width: CGFloat,
        title: String?,
        text: String,
        source: String?,
        links: [SpotlightArticleViewController.InterviewLink]
    ) -> CGFloat {
        let pad: CGFloat = 16
        let leftX: CGFloat = 20
        let innerW = max(100, width - leftX - pad)
        var y: CGFloat = pad
        let hasBadge = !(title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        y += hasBadge ? 22 : 16
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5
            let h = ceil((trimmed as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: bodyFont, .paragraphStyle: p],
                context: nil
            ).height)
            y += 6 + max(20, h)
        }
        if let src = source?.trimmingCharacters(in: .whitespacesAndNewlines), !src.isEmpty {
            y += 10 + 18
        }
        if !links.isEmpty {
            let openLinkTitle = PixAPL10n.text("spotlight_open_link", language: PixAPRuntime.shared.settings.language, fallback: "查看链接")
            let titles = links.map { $0.label.isEmpty ? openLinkTitle : $0.label }
            y += 12 + InterviewLinkPillWrapView.measuredHeight(titles: titles, maxWidth: innerW)
        }
        return y + pad + 2
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.6
        contentView.clipsToBounds = true
        updateBorderColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColors()
        }

        contentView.addSubview(accentBar)

        quoteIcon.contentMode = .scaleAspectFit
        quoteIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        contentView.addSubview(quoteIcon)

        badgeLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        badgeLabel.numberOfLines = 1
        contentView.addSubview(badgeLabel)

        bodyLabel.font = Self.bodyFont
        bodyLabel.textColor = .label
        bodyLabel.numberOfLines = 0
        contentView.addSubview(bodyLabel)

        sourceLabel.font = Self.sourceFont
        sourceLabel.textColor = .secondaryLabel
        sourceLabel.numberOfLines = 1
        contentView.addSubview(sourceLabel)

        contentView.addSubview(linksWrap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: bodyLabel)
        TranslationRevealAnimator.cancelAnimations(on: sourceLabel)
        currentTitle = nil
        currentText = ""
        currentSource = nil
        currentLinks = []
    }

    func updateText(_ text: String, source: String?, animated: Bool) {
        currentText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.bodyFont,
            .foregroundColor: UIColor.label,
            .paragraphStyle: p,
        ]
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: bodyLabel, newText: currentText, animated: true)
        }
        bodyLabel.attributedText = NSAttributedString(string: currentText, attributes: attrs)

        let cleanSrc = source?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentSource = (cleanSrc?.isEmpty == false) ? cleanSrc : nil
        if let src = currentSource {
            sourceLabel.isHidden = false
            sourceLabel.text = "— \(src)"
        } else {
            sourceLabel.isHidden = true
            sourceLabel.text = nil
        }
        setNeedsLayout()
    }

    private func updateBorderColors() {
        contentView.layer.borderColor = currentAccentColor.withAlphaComponent(0.24).resolvedColor(with: traitCollection).cgColor
    }

    func configure(
        title: String?,
        text: String,
        source: String?,
        links: [SpotlightArticleViewController.InterviewLink],
        accentColor: UIColor,
        onTapLink: @escaping (SpotlightArticleViewController.InterviewLink) -> Void
    ) {
        currentAccentColor = accentColor
        accentBar.backgroundColor = accentColor
        quoteIcon.tintColor = accentColor
        badgeLabel.textColor = accentColor
        contentView.backgroundColor = UIColor { traits in
            accentColor.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.14 : 0.07)
        }
        updateBorderColors()

        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentTitle = (cleanTitle?.isEmpty == false) ? cleanTitle : nil
        badgeLabel.text = currentTitle
        badgeLabel.isHidden = currentTitle == nil

        currentLinks = links
        let openLinkTitle = PixAPL10n.text("spotlight_open_link", language: PixAPRuntime.shared.settings.language, fallback: "查看链接")
        let chips: [InterviewLinkPillWrapView.ActionChip] = links.map { link in
            .init(
                title: link.label.isEmpty ? openLinkTitle : link.label,
                symbol: "arrow.up.right",
                isPrimary: false,
                handler: { onTapLink(link) }
            )
        }
        linksWrap.configure(chips: chips)
        linksWrap.isHidden = chips.isEmpty

        updateText(text, source: source, animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 16
        let leftX: CGFloat = 20
        let innerW = max(100, contentView.bounds.width - leftX - pad)
        accentBar.frame = CGRect(x: 0, y: 0, width: 4, height: contentView.bounds.height)

        var y: CGFloat = pad
        quoteIcon.frame = CGRect(x: leftX, y: y, width: 16, height: 16)
        if currentTitle != nil {
            badgeLabel.frame = CGRect(x: leftX + 22, y: y - 1, width: max(60, innerW - 22), height: 18)
            y += 22
        } else {
            y += 16
        }

        if !currentText.isEmpty {
            y += 6
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5
            let h = ceil((currentText as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: Self.bodyFont, .paragraphStyle: p],
                context: nil
            ).height)
            bodyLabel.frame = CGRect(x: leftX, y: y, width: innerW, height: max(20, h))
            y = bodyLabel.frame.maxY
        }

        if currentSource != nil {
            y += 10
            sourceLabel.frame = CGRect(x: leftX, y: y, width: innerW, height: 18)
            y = sourceLabel.frame.maxY
        }

        if !currentLinks.isEmpty {
            y += 12
            let openLinkTitle = PixAPL10n.text("spotlight_open_link", language: PixAPRuntime.shared.settings.language, fallback: "查看链接")
            let titles = currentLinks.map { $0.label.isEmpty ? openLinkTitle : $0.label }
            let lh = InterviewLinkPillWrapView.measuredHeight(titles: titles, maxWidth: innerW)
            linksWrap.frame = CGRect(x: leftX, y: y, width: innerW, height: lh)
            linksWrap.layoutIfNeeded()
        }
    }
}

final class InterviewCreditCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewCreditCell"

    private let dotView = UIView()
    private let label = UILabel()
    private static let font = UIFont.systemFont(ofSize: 13, weight: .medium)

    static func exactHeight(forWidth width: CGFloat, text: String) -> CGFloat {
        let innerW = max(100, width - 24)
        let h = ceil((text as NSString).boundingRect(
            with: CGSize(width: innerW, height: 300),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).height)
        return max(26, h + 10)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        dotView.layer.cornerRadius = 3
        contentView.addSubview(dotView)
        label.font = Self.font
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        contentView.addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: label)
    }

    func updateText(_ text: String, animated: Bool) {
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: label, newText: text, animated: true)
        } else {
            label.text = text
        }
        setNeedsLayout()
    }

    func configure(text: String, accentColor: UIColor) {
        dotView.backgroundColor = accentColor
        label.text = text
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dotView.frame = CGRect(x: 4, y: 11, width: 6, height: 6)
        label.frame = CGRect(x: 18, y: 4, width: max(80, contentView.bounds.width - 22), height: max(18, contentView.bounds.height - 8))
    }
}

final class InterviewCalloutCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewCalloutCell"

    private let headerPill = UILabel()
    private let bodyLabel = UILabel()
    private let linksWrap = InterviewLinkPillWrapView()
    private var currentTitle: String?
    private var currentText = ""
    private var currentLinks: [SpotlightArticleViewController.InterviewLink] = []
    private var currentAccentColor: UIColor = .tintColor

    private static let bodyFont = UIFont.systemFont(ofSize: 14.5, weight: .regular)

    static func exactHeight(
        forWidth width: CGFloat,
        title: String?,
        text: String,
        links: [SpotlightArticleViewController.InterviewLink]
    ) -> CGFloat {
        let pad: CGFloat = 16
        let innerW = max(100, width - pad * 2)
        var y = pad
        let hasTitle = !(title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if hasTitle {
            y += 28
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5.5
            let h = ceil((trimmed as NSString).boundingRect(
                with: CGSize(width: innerW, height: 4800),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: bodyFont, .paragraphStyle: p],
                context: nil
            ).height)
            y += max(20, h)
        }
        if !links.isEmpty {
            let openLinkTitle = PixAPL10n.text("spotlight_open_link", language: PixAPRuntime.shared.settings.language, fallback: "查看链接")
            let titles = links.map { $0.label.isEmpty ? openLinkTitle : $0.label }
            y += 12 + InterviewLinkPillWrapView.measuredHeight(titles: titles, maxWidth: innerW)
        }
        return y + pad + 2
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.8
        updateBorderColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColors()
        }

        headerPill.font = .systemFont(ofSize: 11.5, weight: .bold)
        headerPill.textColor = .white
        headerPill.layer.cornerRadius = 9
        headerPill.clipsToBounds = true
        contentView.addSubview(headerPill)

        bodyLabel.font = Self.bodyFont
        bodyLabel.textColor = .label
        bodyLabel.numberOfLines = 0
        contentView.addSubview(bodyLabel)

        contentView.addSubview(linksWrap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: bodyLabel)
        currentTitle = nil
        currentText = ""
        currentLinks = []
    }

    func updateText(_ text: String, animated: Bool) {
        currentText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 5.5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.bodyFont,
            .foregroundColor: UIColor.label,
            .paragraphStyle: p,
        ]
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: bodyLabel, newText: currentText, animated: true)
        }
        bodyLabel.attributedText = NSAttributedString(string: currentText, attributes: attrs)
        setNeedsLayout()
    }

    private func updateBorderColors() {
        contentView.layer.borderColor = currentAccentColor.withAlphaComponent(0.30).resolvedColor(with: traitCollection).cgColor
    }

    func configure(
        title: String?,
        text: String,
        links: [SpotlightArticleViewController.InterviewLink],
        accentColor: UIColor,
        onTapLink: @escaping (SpotlightArticleViewController.InterviewLink) -> Void
    ) {
        currentAccentColor = accentColor
        contentView.backgroundColor = UIColor { traits in
            accentColor.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.15 : 0.08)
        }
        updateBorderColors()
        headerPill.backgroundColor = accentColor

        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentTitle = (cleanTitle?.isEmpty == false) ? cleanTitle : nil
        if let t = currentTitle {
            headerPill.text = "  \(t)  "
            headerPill.isHidden = false
        } else {
            headerPill.isHidden = true
        }

        currentLinks = links
        let openLinkTitle = PixAPL10n.text("spotlight_open_link", language: PixAPRuntime.shared.settings.language, fallback: "查看链接")
        let chips: [InterviewLinkPillWrapView.ActionChip] = links.map { link in
            .init(
                title: link.label.isEmpty ? openLinkTitle : link.label,
                symbol: "arrow.up.right",
                isPrimary: false,
                handler: { onTapLink(link) }
            )
        }
        linksWrap.configure(chips: chips)
        linksWrap.isHidden = chips.isEmpty

        updateText(text, animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 16
        let innerW = max(100, contentView.bounds.width - pad * 2)
        var y = pad
        if currentTitle != nil {
            let sz = headerPill.sizeThatFits(CGSize(width: innerW, height: 22))
            headerPill.frame = CGRect(x: pad, y: y, width: min(innerW, ceil(sz.width) + 4), height: 20)
            y += 28
        }
        if !currentText.isEmpty {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5.5
            let h = ceil((currentText as NSString).boundingRect(
                with: CGSize(width: innerW, height: 4800),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: Self.bodyFont, .paragraphStyle: p],
                context: nil
            ).height)
            bodyLabel.frame = CGRect(x: pad, y: y, width: innerW, height: max(20, h))
            y = bodyLabel.frame.maxY
        }
        if !currentLinks.isEmpty {
            y += 12
            let openLinkTitle = PixAPL10n.text("spotlight_open_link", language: PixAPRuntime.shared.settings.language, fallback: "查看链接")
            let titles = currentLinks.map { $0.label.isEmpty ? openLinkTitle : $0.label }
            let lh = InterviewLinkPillWrapView.measuredHeight(titles: titles, maxWidth: innerW)
            linksWrap.frame = CGRect(x: pad, y: y, width: innerW, height: lh)
            linksWrap.layoutIfNeeded()
        }
    }
}

final class InterviewActionButtonCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewActionButtonCell"

    private let button = UIButton(type: .system)
    private var onTap: (() -> Void)?

    static func exactHeight(forWidth width: CGFloat) -> CGFloat {
        52
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        button.addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        contentView.addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onTap = nil
    }

    func updateTitle(_ title: String, animated: Bool) {
        guard var cfg = button.configuration else { return }
        cfg.title = title
        button.configuration = cfg
    }

    func configure(title: String, accentColor: UIColor, onTap: @escaping () -> Void) {
        self.onTap = onTap
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = accentColor
        cfg.baseForegroundColor = .white
        cfg.title = title
        cfg.image = UIImage(
            systemName: "arrow.up.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        )
        cfg.imagePlacement = .trailing
        cfg.imagePadding = 6
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 15, weight: .semibold)
            return out
        }
        button.configuration = cfg
    }

    @objc private func handleTap() {
        onTap?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        button.frame = CGRect(x: 0, y: 4, width: contentView.bounds.width, height: 44)
    }
}

extension PixivisionInterviewBlock {
    func asWorkEntry() -> SpotlightArticleViewController.WorkEntry? {
        guard let id = illustId, id > 0 else { return nil }
        return SpotlightArticleViewController.WorkEntry(
            id: id,
            title: title ?? "#\(id)",
            authorName: authorName ?? "",
            authorId: authorId ?? 0,
            width: width,
            height: height,
            imagePath: imagePath,
            imageUrl: imageUrl,
            avatarPath: avatarPath,
            avatarUrl: avatarUrl
        )
    }

    func asCollectionEntry() -> SpotlightArticleViewController.CollectionEntry? {
        guard let id = articleId, id > 0, let url = articleUrl, !url.isEmpty else { return nil }
        return SpotlightArticleViewController.CollectionEntry(
            id: id,
            title: title ?? "Pixivision #\(id)",
            articleUrl: url,
            publishDate: publishDate,
            category: category,
            subcategoryLabel: subcategoryLabel,
            thumbnailPath: imagePath,
            thumbnailUrl: imageUrl,
            sectionHeading: nil,
            tags: tags
        )
    }
}

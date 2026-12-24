import PixAPCore
import UIKit

// MARK: - Dedicated Reader Layout (Full-Bleed Section 0 + Featured Works Section 1 + Collection Section 2)

final class SpotlightReaderLayout: UICollectionViewLayout {
    weak var delegate: WaterfallLayoutDelegate?
    var isFullWidthItem: ((IndexPath) -> Bool)?
    var worksInsets: UIEdgeInsets = UIEdgeInsets(top: 14, left: 16, bottom: 24, right: 16)
    var columnSpacing: CGFloat = 16
    var rowSpacing: CGFloat = 16

    private var cachedAttributes: [UICollectionViewLayoutAttributes] = []
    private var attributesByIndexPath: [IndexPath: UICollectionViewLayoutAttributes] = [:]
    private var contentSize: CGSize = .zero
    private let dummyWaterfall = WaterfallLayout()

    override var collectionViewContentSize: CGSize { contentSize }

    override func prepare() {
        super.prepare()
        cachedAttributes.removeAll(keepingCapacity: true)
        attributesByIndexPath.removeAll(keepingCapacity: true)
        guard let cv = collectionView, cv.bounds.width > 0 else {
            contentSize = .zero
            return
        }

        let totalW = cv.bounds.width
        var currentY: CGFloat = 0

        // Section 0: Issue Header (always full width so cover + centered info card render cleanly)
        if cv.numberOfSections > 0 && cv.numberOfItems(inSection: 0) > 0 {
            let ip = IndexPath(item: 0, section: 0)
            let h = delegate?.waterfallLayout(dummyWaterfall, heightForItemAt: ip, width: totalW) ?? 380
            let attr = UICollectionViewLayoutAttributes(forCellWith: ip)
            attr.frame = CGRect(x: 0, y: 0, width: totalW, height: ceil(h))
            attr.zIndex = 2
            cachedAttributes.append(attr)
            attributesByIndexPath[ip] = attr
            currentY = attr.frame.maxY
        }

        // Section 1 (Collection Spotlights with full-width section headings) & Section 2 (Featured Works)
        let availW = max(120, totalW - worksInsets.left - worksInsets.right)
        for sec in 1..<cv.numberOfSections {
            let count = cv.numberOfItems(inSection: sec)
            guard count > 0 else { continue }
            let cols = max(1, delegate?.waterfallLayout(dummyWaterfall, columnCountForSection: sec) ?? 1)
            let itemW = floor((availW - CGFloat(cols - 1) * columnSpacing) / CGFloat(cols))
            let startY = currentY + worksInsets.top
            var colHeights = Array(repeating: startY, count: cols)
            var hasPlacedAnyItemInSection = false

            for i in 0..<count {
                let ip = IndexPath(item: i, section: sec)
                let fullWidth = isFullWidthItem?(ip) ?? false
                if fullWidth {
                    let baseY = hasPlacedAnyItemInSection
                        ? ((colHeights.max() ?? startY) - rowSpacing + 20)
                        : startY
                    let h = ceil(delegate?.waterfallLayout(dummyWaterfall, heightForItemAt: ip, width: availW) ?? 34)
                    let attr = UICollectionViewLayoutAttributes(forCellWith: ip)
                    attr.frame = CGRect(x: worksInsets.left, y: baseY, width: availW, height: h)
                    attr.zIndex = 1
                    cachedAttributes.append(attr)
                    attributesByIndexPath[ip] = attr
                    let nextY = attr.frame.maxY + 10
                    colHeights = Array(repeating: nextY, count: cols)
                    hasPlacedAnyItemInSection = true
                } else {
                    let col = colHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
                    let h = ceil(delegate?.waterfallLayout(dummyWaterfall, heightForItemAt: ip, width: itemW) ?? 300)
                    let x = worksInsets.left + CGFloat(col) * (itemW + columnSpacing)
                    let y = colHeights[col]
                    let attr = UICollectionViewLayoutAttributes(forCellWith: ip)
                    attr.frame = CGRect(x: x, y: y, width: itemW, height: h)
                    attr.zIndex = 1
                    cachedAttributes.append(attr)
                    attributesByIndexPath[ip] = attr
                    colHeights[col] = y + h + rowSpacing
                    hasPlacedAnyItemInSection = true
                }
            }
            currentY = (colHeights.max() ?? currentY) - rowSpacing + worksInsets.bottom
        }

        contentSize = CGSize(width: totalW, height: max(currentY, cv.bounds.height + 1))
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        cachedAttributes.filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        attributesByIndexPath[indexPath]
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let cv = collectionView else { return false }
        return abs(newBounds.width - cv.bounds.width) > 0.5
    }
}

// MARK: - Editorial Header Cell (Constrained iPad Cover + Info Card + Intro + Tags)

final class SpotlightIssueHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightIssueHeaderCell"

    private let coverContainer = UIView()
    private let coverImageView = UIImageView()
    private let bottomFadeView = UIImageView()

    private let infoCard = UIView()
    private let cardAccentStrip = UIView()
    private let badgeRow = UIStackView()
    private let brandPill = UILabel()
    private let categoryLabel = UILabel()
    private let dateLabel = UILabel()
    private let headlineLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let introContainer = UIView()
    private let introLabel = UILabel()
    private let tagsWrap = SpotlightTagWrapView()
    private let countLabel = UILabel()
    private let loadingProgressBar = NonLinearHorizontalProgressBar(style: .spotlight)
    private let retryButton = UIButton(type: .system)

    private var imageToken: UUID?
    private var onRetry: (() -> Void)?

    private static let fadeImage: UIImage = {
        let size = CGSize(width: 4, height: 96)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor.black.withAlphaComponent(0.0).cgColor,
                UIColor.black.withAlphaComponent(0.32).cgColor,
            ] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        onRetry = nil
        currentTagDisplayMap = [:]
        loadingProgressBar.stopAnimating(animated: false)
    }

    private func buildView() {
        contentView.backgroundColor = .pixapGroupedBackground
        contentView.clipsToBounds = false

        coverContainer.backgroundColor = .tertiarySystemFill
        coverContainer.clipsToBounds = true
        coverContainer.layer.cornerCurve = .continuous
        contentView.addSubview(coverContainer)

        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverContainer.addSubview(coverImageView)

        bottomFadeView.image = Self.fadeImage
        bottomFadeView.contentMode = .scaleToFill
        coverContainer.addSubview(bottomFadeView)

        infoCard.backgroundColor = .pixapCardBackground
        infoCard.layer.cornerRadius = 24
        infoCard.layer.cornerCurve = .continuous
        infoCard.layer.borderWidth = 0.8
        infoCard.layer.borderColor = UIColor.separator.withAlphaComponent(0.22).cgColor
        infoCard.layer.shadowColor = UIColor.black.cgColor
        infoCard.layer.shadowOpacity = 0.08
        infoCard.layer.shadowRadius = 18
        infoCard.layer.shadowOffset = CGSize(width: 0, height: 6)
        contentView.addSubview(infoCard)

        cardAccentStrip.backgroundColor = .systemBlue
        cardAccentStrip.layer.cornerRadius = 2
        cardAccentStrip.layer.cornerCurve = .continuous
        infoCard.addSubview(cardAccentStrip)

        brandPill.text = "  PIXIVISION  "
        brandPill.font = .systemFont(ofSize: 11, weight: .bold)
        brandPill.textColor = .white
        brandPill.backgroundColor = .systemBlue
        brandPill.layer.cornerRadius = 9
        brandPill.layer.masksToBounds = true
        brandPill.setContentHuggingPriority(.required, for: .horizontal)
        brandPill.setContentCompressionResistancePriority(.required, for: .horizontal)

        categoryLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        categoryLabel.textColor = .systemBlue

        dateLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        dateLabel.textColor = .secondaryLabel

        translateToggleButton.isHidden = true
        translateToggleButton.setContentHuggingPriority(.required, for: .horizontal)
        translateToggleButton.addTarget(self, action: #selector(handleToggleTranslation), for: .touchUpInside)

        badgeRow.axis = .horizontal
        badgeRow.alignment = .center
        badgeRow.spacing = 8
        [brandPill, categoryLabel, dateLabel, UIView(), translateToggleButton].forEach { badgeRow.addArrangedSubview($0) }
        brandPill.translatesAutoresizingMaskIntoConstraints = false
        brandPill.heightAnchor.constraint(equalToConstant: 18).isActive = true

        headlineLabel.font = .systemFont(ofSize: 22, weight: .bold)
        headlineLabel.textColor = .label
        headlineLabel.numberOfLines = 0

        subtitleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0

        introContainer.backgroundColor = .tertiarySystemGroupedBackground
        introContainer.layer.cornerRadius = 14
        introContainer.layer.cornerCurve = .continuous

        introLabel.font = .systemFont(ofSize: 14.5, weight: .regular)
        introLabel.textColor = .secondaryLabel
        introLabel.numberOfLines = 0
        introContainer.addSubview(introLabel)

        countLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        countLabel.textColor = .secondaryLabel

        var retryCfg = UIButton.Configuration.filled()
        retryCfg.cornerStyle = .capsule
        retryCfg.title = "重新加载本期内容"
        retryCfg.baseBackgroundColor = .systemBlue
        retryCfg.baseForegroundColor = .white
        retryButton.configuration = retryCfg
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)

        [badgeRow, headlineLabel, subtitleLabel, introContainer, tagsWrap, countLabel, loadingProgressBar, retryButton].forEach {
            infoCard.addSubview($0)
        }
        loadingProgressBar.isHidden = true
    }

    @objc private func handleRetry() {
        onRetry?()
    }

    @objc private func handleToggleTranslation() {
        onToggleTranslation?()
    }

    func applyTranslations(
        headline: String,
        subtitle: String?,
        descriptionText: String,
        tagDisplayMap: [String: String],
        hasTranslation: Bool,
        showingOriginal: Bool,
        animated: Bool
    ) {
        currentHeadline = headline
        currentSubtitle = subtitle
        currentDescription = descriptionText
        currentTagDisplayMap = tagDisplayMap
        translateToggleButton.isHidden = !(hasTranslation && TranslationService.shared.isFeatureAvailable)
        TranslationRevealAnimator.updateToggleButton(translateToggleButton, showingOriginal: showingOriginal)

        TranslationRevealAnimator.applyMagicSweep(to: headlineLabel, newText: headline, animated: animated)
        if let sub = subtitle, !sub.isEmpty {
            subtitleLabel.isHidden = false
            TranslationRevealAnimator.applyMagicSweep(to: subtitleLabel, newText: sub, animated: animated)
        }
        if let spotlight = currentSpotlight {
            let intro = Self.resolvedIntroText(
                spotlight: spotlight, categoryStyle: currentCategoryStyle,
                descriptionText: descriptionText, workCount: currentWorkCount,
                collectionCount: currentCollectionCount, isInterview: currentIsInterview,
                isLoading: currentIsLoading, loadFailed: currentLoadFailed
            )
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 4
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 14.5, weight: .regular),
                .foregroundColor: UIColor.secondaryLabel,
                .paragraphStyle: paragraph,
            ]
            if animated && !UIAccessibility.isReduceMotionEnabled {
                TranslationRevealAnimator.applyMagicSweep(to: introLabel, newText: intro, animated: true)
                introLabel.attributedText = NSAttributedString(string: intro, attributes: attrs)
            } else {
                introLabel.attributedText = NSAttributedString(string: intro, attributes: attrs)
            }
        }
        tagsWrap.configure(tags: currentTags, displayMap: tagDisplayMap)
        setNeedsLayout()
    }

    private let translateToggleButton = TranslationRevealAnimator.makeToggleButton(accessibilityLabel: "切换特辑原文与译文")
    private var onToggleTranslation: (() -> Void)?

    private var currentSpotlight: SpotlightItem?
    private var currentCategoryStyle: SpotlightCategoryStyle = SpotlightCategoryStyle.resolve(category: nil, subcategoryLabel: nil)
    private var currentHeadline: String = ""
    private var currentSubtitle: String?
    private var currentDescription: String = ""
    private var currentTags: [String] = []
    private var currentTagDisplayMap: [String: String] = [:]
    private var currentWorkCount: Int = 0
    private var currentCollectionCount: Int = 0
    private var currentIsInterview = false
    private var currentIsLoading = false
    private var currentLoadFailed = false
    private var currentIsPad = false
    private var currentTopSafe: CGFloat = 0

    func configure(
        spotlight: SpotlightItem,
        categoryStyle: SpotlightCategoryStyle,
        displayHeadline: String,
        displaySubtitle: String?,
        descriptionText: String,
        tags: [String],
        tagDisplayMap: [String: String],
        hasTranslation: Bool,
        showingOriginal: Bool,
        workCount: Int,
        collectionCount: Int,
        isInterview: Bool = false,
        interviewBlockCount: Int = 0,
        isLoading: Bool,
        loadFailed: Bool,
        isPad: Bool,
        topSafeInset: CGFloat,
        onToggleTranslation: @escaping () -> Void,
        onSelectTag: @escaping (String) -> Void,
        onRetry: @escaping () -> Void
    ) {
        self.currentSpotlight = spotlight
        self.currentCategoryStyle = categoryStyle
        self.currentHeadline = displayHeadline
        self.currentSubtitle = displaySubtitle
        self.currentDescription = descriptionText
        self.currentTags = tags
        self.currentTagDisplayMap = tagDisplayMap
        self.currentWorkCount = workCount
        self.currentCollectionCount = collectionCount
        self.currentIsInterview = isInterview
        self.currentIsLoading = isLoading
        self.currentLoadFailed = loadFailed
        self.currentIsPad = isPad
        self.currentTopSafe = topSafeInset
        self.onToggleTranslation = onToggleTranslation
        self.onRetry = onRetry

        let accent = categoryStyle.accentColor
        brandPill.text = "  \(categoryStyle.brandPillText)  "
        brandPill.backgroundColor = accent
        cardAccentStrip.backgroundColor = accent
        infoCard.layer.borderColor = accent.withAlphaComponent(0.28).cgColor
        if var cfg = retryButton.configuration {
            cfg.baseBackgroundColor = accent
            retryButton.configuration = cfg
        }

        categoryLabel.text = categoryStyle.displayLabel
        categoryLabel.textColor = accent
        categoryLabel.isHidden = categoryStyle.brandPillText.contains(categoryStyle.displayLabel)

        let pub = spotlight.publishDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        dateLabel.text = pub.isEmpty ? "#\(spotlight.id)" : "\(pub) · #\(spotlight.id)"

        headlineLabel.text = displayHeadline
        if let sub = displaySubtitle, !sub.isEmpty {
            subtitleLabel.text = sub
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
        }

        let intro = Self.resolvedIntroText(
            spotlight: spotlight, categoryStyle: categoryStyle,
            descriptionText: descriptionText, workCount: workCount,
            collectionCount: collectionCount, isInterview: isInterview,
            isLoading: isLoading, loadFailed: loadFailed
        )
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        introLabel.attributedText = NSAttributedString(
            string: intro,
            attributes: [
                .font: UIFont.systemFont(ofSize: 14.5, weight: .regular),
                .foregroundColor: UIColor.secondaryLabel,
                .paragraphStyle: paragraph,
            ]
        )

        translateToggleButton.isHidden = !(hasTranslation && TranslationService.shared.isFeatureAvailable)
        TranslationRevealAnimator.updateToggleButton(translateToggleButton, showingOriginal: showingOriginal)

        tagsWrap.onSelectTag = onSelectTag
        tagsWrap.configure(tags: tags, displayMap: tagDisplayMap)
        tagsWrap.isHidden = tags.isEmpty

        if isLoading {
            countLabel.text = "正在整理本期内容…"
            loadingProgressBar.startAnimating()
        } else if isInterview {
            let roleTitle: String
            switch categoryStyle.kind {
            case .interview: roleTitle = "创作者专访"
            case .column: roleTitle = "Pixivision 专栏"
            case .news: roleTitle = "Pixivision 趣闻"
            case .manga: roleTitle = "精选漫画特辑"
            default: roleTitle = "\(categoryStyle.displayLabel)特辑"
            }
            if workCount > 0 {
                countLabel.text = "\(roleTitle) · 收录 \(workCount) 件作品 · 共 \(interviewBlockCount) 节图文"
            } else {
                countLabel.text = "\(roleTitle) · 共 \(interviewBlockCount) 节图文内容"
            }
            loadingProgressBar.stopAnimating(animated: true)
        } else if collectionCount > 0 && workCount > 0 {
            countLabel.text = "本期共收录 \(workCount) 件作品 · \(collectionCount) 篇相关特辑"
            loadingProgressBar.stopAnimating(animated: true)
        } else if collectionCount > 0 {
            countLabel.text = "本合集共收录 \(collectionCount) 篇亮点特辑"
            loadingProgressBar.stopAnimating(animated: true)
        } else if workCount > 0 {
            countLabel.text = "本期共收录 \(workCount) 件作品"
            loadingProgressBar.stopAnimating(animated: true)
        } else {
            countLabel.text = loadFailed ? "加载失败" : "暂无收录作品"
            loadingProgressBar.stopAnimating(animated: true)
        }
        retryButton.isHidden = !loadFailed

        setNeedsLayout()

        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: spotlight.thumbnailPath,
            url: spotlight.thumbnailUrl,
            maxPixelDimension: 1440
        ) {
            coverImageView.setArtworkImage(cached, animated: false)
        } else {
            coverImageView.image = nil
            coverImageView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: spotlight.thumbnailPath,
                url: spotlight.thumbnailUrl,
                priority: true,
                maxPixelDimension: 1440
            ) { [weak self] img in
                guard let self, let img else { return }
                self.coverImageView.setArtworkImage(img, animated: true)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let spotlight = currentSpotlight else { return }
        let geo = Self.computeGeometry(
            totalWidth: max(320, contentView.bounds.width),
            spotlight: spotlight,
            categoryStyle: currentCategoryStyle,
            displayHeadline: currentHeadline.isEmpty ? spotlight.parsedTitles.headline : currentHeadline,
            displaySubtitle: currentSubtitle,
            descriptionText: currentDescription,
            tags: currentTags,
            tagDisplayMap: currentTagDisplayMap,
            workCount: currentWorkCount,
            collectionCount: currentCollectionCount,
            isInterview: currentIsInterview,
            isLoading: currentIsLoading,
            loadFailed: currentLoadFailed,
            isPad: currentIsPad,
            topSafeInset: currentTopSafe
        )

        // Requirement #3: Constrain cover hero width on iPad with rounded bottom corners
        // (matching Figure 1 red box) and overlap green infoCard deeply into the cover!
        coverContainer.frame = geo.coverFrame
        if currentIsPad && geo.coverFrame.width < contentView.bounds.width - 4 {
            coverContainer.layer.cornerRadius = 26
            coverContainer.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        } else {
            coverContainer.layer.cornerRadius = 0
        }
        coverImageView.frame = coverContainer.bounds
        bottomFadeView.frame = CGRect(x: 0, y: max(0, coverContainer.bounds.height - 96), width: coverContainer.bounds.width, height: min(96, coverContainer.bounds.height))

        infoCard.frame = geo.cardFrame
        if infoCard.bounds.width > 0, infoCard.bounds.height > 0 {
            let shadowPath = UIBezierPath(roundedRect: infoCard.bounds, cornerRadius: 24).cgPath
            if infoCard.layer.shadowPath != shadowPath {
                infoCard.layer.shadowPath = shadowPath
            }
        }
        cardAccentStrip.frame = CGRect(x: 22, y: 0, width: max(0, geo.cardFrame.width - 44), height: 3.5)
        badgeRow.frame = geo.badgeFrame
        headlineLabel.frame = geo.headlineFrame
        subtitleLabel.frame = geo.subtitleFrame
        introContainer.frame = geo.introContainerFrame
        introLabel.frame = geo.introLabelFrame
        tagsWrap.frame = geo.tagsFrame
        tagsWrap.layoutIfNeeded()
        countLabel.frame = geo.countFrame
        loadingProgressBar.frame = geo.loadingBarFrame
        retryButton.frame = geo.retryFrame
    }

    private struct HeaderGeometry {
        let coverFrame: CGRect
        let cardFrame: CGRect
        let badgeFrame: CGRect
        let headlineFrame: CGRect
        let subtitleFrame: CGRect
        let introContainerFrame: CGRect
        let introLabelFrame: CGRect
        let tagsFrame: CGRect
        let countFrame: CGRect
        let loadingBarFrame: CGRect
        let retryFrame: CGRect
        let totalHeight: CGFloat
    }

    private static func resolvedIntroText(
        spotlight: SpotlightItem,
        categoryStyle: SpotlightCategoryStyle? = nil,
        descriptionText: String,
        workCount: Int = 0,
        collectionCount: Int,
        isInterview: Bool,
        isLoading: Bool,
        loadFailed: Bool
    ) -> String {
        let isPureCollection = !isInterview && workCount == 0 && collectionCount > 0
        let style = categoryStyle ?? SpotlightCategoryStyle.resolve(
            for: spotlight,
            isCollection: isPureCollection,
            hasInterviewQA: false
        )
        if !descriptionText.isEmpty {
            return descriptionText
        } else if isLoading {
            return "正在载入本期 Pixivision 导语与收录内容…"
        } else if loadFailed {
            return "本期文章内容暂时未能载入，可点击下方按钮重试或点击右上角浏览器图标查看原网页。"
        } else if isInterview {
            switch style.kind {
            case .interview:
                return "本期为 Pixivision 创作者深度专访（#\(spotlight.id)），下滑阅读完整访谈内容、创作过程与关联作品。"
            case .column:
                return "本期为 Pixivision 专栏文章（#\(spotlight.id)），下滑阅读完整图文随笔。"
            case .news:
                return "本期为 Pixivision 趣闻专题（#\(spotlight.id)），下滑查看热门榜单与精选作品。"
            default:
                return "本期为 Pixivision \(style.displayLabel)特辑（#\(spotlight.id)），下滑浏览完整图文与收录作品。"
            }
        } else if isPureCollection {
            return "本期为 Pixivision 亮点特辑合集（#\(spotlight.id)）。点击下方任意亮点卡片即可进入对应阅读界面。"
        } else {
            return "本期 Pixivision 精选\(style.displayLabel)特辑（#\(spotlight.id)）。点击任意作品即可进入全屏详情并左右翻阅。"
        }
    }

    private static func computeGeometry(
        totalWidth: CGFloat,
        spotlight: SpotlightItem,
        categoryStyle: SpotlightCategoryStyle? = nil,
        displayHeadline: String,
        displaySubtitle: String?,
        descriptionText: String,
        tags: [String],
        tagDisplayMap: [String: String] = [:],
        workCount: Int = 0,
        collectionCount: Int,
        isInterview: Bool,
        isLoading: Bool,
        loadFailed: Bool,
        isPad: Bool,
        topSafeInset: CGFloat
    ) -> HeaderGeometry {
        // Red Cover Hero: constrained width on iPad (wider than info card, leaving clean side margins like Fig 1).
        let cardMaxW: CGFloat = isPad ? 700 : 700
        let cardW = min(max(288, totalWidth - (isPad ? 88 : 32)), cardMaxW)
        let coverW: CGFloat = isPad ? min(totalWidth - 48, cardW + 132) : totalWidth
        let coverH: CGFloat = isPad ? 300 : 232
        let overlap: CGFloat = isPad ? 92 : 34
        let coverFrame = CGRect(x: floor((totalWidth - coverW) / 2), y: 0, width: coverW, height: coverH)

        let pad: CGFloat = isPad ? 22 : 16
        let innerW = cardW - pad * 2
        var y = pad

        let resolvedStyle = categoryStyle ?? SpotlightCategoryStyle.resolve(
            for: spotlight,
            isCollection: !isInterview && workCount == 0 && collectionCount > 0,
            hasInterviewQA: false
        )
        let badgeHeight: CGFloat = resolvedStyle.brandPillText.isEmpty ? 18 : 20
        let badgeFrame = CGRect(x: pad, y: y, width: innerW, height: badgeHeight)
        y = badgeFrame.maxY + 10

        let headlineText = displayHeadline.isEmpty ? spotlight.parsedTitles.headline : displayHeadline
        let headlineH = ceil((headlineText as NSString).boundingRect(
            with: CGSize(width: innerW, height: 600),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: UIFont.systemFont(ofSize: 22, weight: .bold)],
            context: nil
        ).height)
        let headlineFrame = CGRect(x: pad, y: y, width: innerW, height: max(26, headlineH))
        y = headlineFrame.maxY

        var subtitleFrame: CGRect = .zero
        if let sub = displaySubtitle, !sub.isEmpty {
            y += 5
            let subH = ceil((sub as NSString).boundingRect(
                with: CGSize(width: innerW, height: 300),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: UIFont.systemFont(ofSize: 15.5, weight: .semibold)],
                context: nil
            ).height)
            subtitleFrame = CGRect(x: pad, y: y, width: innerW, height: max(20, subH))
            y = subtitleFrame.maxY
        }

        y += 12
        let intro = resolvedIntroText(
            spotlight: spotlight, categoryStyle: resolvedStyle,
            descriptionText: descriptionText, workCount: workCount,
            collectionCount: collectionCount, isInterview: isInterview,
            isLoading: isLoading, loadFailed: loadFailed
        )
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let introTextW = max(120, innerW - 24)
        let introTextH = ceil((intro as NSString).boundingRect(
            with: CGSize(width: introTextW, height: 2400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [
                .font: UIFont.systemFont(ofSize: 14.5, weight: .regular),
                .paragraphStyle: paragraph,
            ],
            context: nil
        ).height)
        let introLabelFrame = CGRect(x: 12, y: 12, width: introTextW, height: max(20, introTextH))
        let introContainerFrame = CGRect(x: pad, y: y, width: innerW, height: introLabelFrame.height + 24)
        y = introContainerFrame.maxY

        var tagsFrame: CGRect = .zero
        if !tags.isEmpty {
            y += 12
            let tagsH = SpotlightTagWrapView.measuredHeight(tags: tags, displayMap: tagDisplayMap, maxWidth: innerW)
            tagsFrame = CGRect(x: pad, y: y, width: innerW, height: tagsH)
            y = tagsFrame.maxY
        }

        y += 12
        let countFrame = CGRect(x: pad, y: y, width: innerW, height: 18)
        y = countFrame.maxY

        var loadingBarFrame: CGRect = .zero
        if isLoading {
            y += 10
            loadingBarFrame = CGRect(x: pad, y: y, width: innerW, height: 4)
            y = loadingBarFrame.maxY
        }

        var retryFrame: CGRect = .zero
        if loadFailed {
            y += 12
            let btnW: CGFloat = 176
            retryFrame = CGRect(x: floor((cardW - btnW) / 2), y: y, width: btnW, height: 36)
            y = retryFrame.maxY
        }

        let cardH = y + pad
        let cardFrame = CGRect(x: floor((totalWidth - cardW) / 2), y: coverFrame.maxY - overlap, width: cardW, height: cardH)
        return HeaderGeometry(
            coverFrame: coverFrame,
            cardFrame: cardFrame,
            badgeFrame: badgeFrame,
            headlineFrame: headlineFrame,
            subtitleFrame: subtitleFrame,
            introContainerFrame: introContainerFrame,
            introLabelFrame: introLabelFrame,
            tagsFrame: tagsFrame,
            countFrame: countFrame,
            loadingBarFrame: loadingBarFrame,
            retryFrame: retryFrame,
            totalHeight: cardFrame.maxY + 4
        )
    }

    static func exactHeight(
        totalWidth: CGFloat,
        spotlight: SpotlightItem,
        categoryStyle: SpotlightCategoryStyle? = nil,
        displayHeadline: String,
        displaySubtitle: String?,
        descriptionText: String,
        tags: [String],
        tagDisplayMap: [String: String] = [:],
        workCount: Int = 0,
        collectionCount: Int,
        isInterview: Bool = false,
        isLoading: Bool,
        loadFailed: Bool,
        isPad: Bool,
        topSafeInset: CGFloat
    ) -> CGFloat {
        computeGeometry(
            totalWidth: totalWidth, spotlight: spotlight, categoryStyle: categoryStyle,
            displayHeadline: displayHeadline, displaySubtitle: displaySubtitle,
            descriptionText: descriptionText, tags: tags, tagDisplayMap: tagDisplayMap,
            workCount: workCount, collectionCount: collectionCount, isInterview: isInterview,
            isLoading: isLoading, loadFailed: loadFailed, isPad: isPad, topSafeInset: topSafeInset
        ).totalHeight
    }
}

// MARK: - Collection Section Heading Cell

final class SpotlightCollectionSectionHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightCollectionSectionHeaderCell"

    private let accentBar = UIView()
    private let titleLabel = UILabel()
    private var translationHandle: TranslationHandle?
    private var representedTitle: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear

        accentBar.backgroundColor = .systemIndigo
        accentBar.layer.cornerRadius = 2
        accentBar.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(accentBar)

        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            accentBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            accentBar.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            accentBar.widthAnchor.constraint(equalToConstant: 4),
            accentBar.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: accentBar.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        translationHandle?.cancel()
        translationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: titleLabel)
        representedTitle = nil
    }

    func configure(title: String, accentColor: UIColor = .systemIndigo) {
        representedTitle = title
        accentBar.backgroundColor = accentColor
        titleLabel.text = title
        translationHandle?.cancel()
        translationHandle = nil
        if !title.isEmpty && TranslationService.shared.canTranslate {
            let expected = title
            translationHandle = TranslationService.shared.translate(
                text: title,
                priority: .high,
                debounceMs: 120
            ) { [weak self] result in
                guard let self, self.representedTitle == expected else { return }
                if case .translated(let out, let fromCache) = result, out != title {
                    TranslationRevealAnimator.applyMagicSweep(to: self.titleLabel, newText: out, animated: !fromCache)
                }
            }
        }
    }
}

// MARK: - Collection Child Spotlight Card Cell

final class SpotlightCollectionCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightCollectionCardCell"

    private let coverView = UIImageView()
    private let categoryPill = UILabel()
    private let metaLabel = UILabel()
    private let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))
    private let headlineLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let tagsLabel = UILabel()
    private var coverHeightConstraint: NSLayoutConstraint!
    private var imageToken: UUID?
    private var headlineTranslationHandle: TranslationHandle?
    private var subtitleTranslationHandle: TranslationHandle?
    private var representedId: Int?

    var transitionImageView: UIImageView { coverView }

    static func preferredHeight(
        forWidth width: CGFloat,
        entry: SpotlightArticleViewController.CollectionEntry
    ) -> CGFloat {
        let coverH = round(width * 0.54)
        let hasTags = !(entry.tags ?? []).isEmpty
        // Text-area height follows the spotlight list card's rhythm
        // (meta 8 / headline 3 / subtitle 2 gaps); tags add one line.
        return coverH + (hasTags ? 118 : 98)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: headlineLabel)
        TranslationRevealAnimator.cancelAnimations(on: subtitleLabel)
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        representedId = nil
        coverView.image = nil
        coverView.alpha = 1
    }

    private func buildView() {
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = PixAPLayoutTokens.spotlightCardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor
        contentView.clipsToBounds = true

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = .tertiarySystemFill
        coverView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverView)

        categoryPill.font = .systemFont(ofSize: 10.5, weight: .bold)
        categoryPill.textColor = .white
        categoryPill.backgroundColor = UIColor.black.withAlphaComponent(0.54)
        categoryPill.layer.cornerRadius = 9
        categoryPill.layer.cornerCurve = .continuous
        categoryPill.clipsToBounds = true
        categoryPill.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(categoryPill)

        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 1
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        chevronView.tintColor = .tertiaryLabel
        chevronView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(chevronView)

        headlineLabel.font = .systemFont(ofSize: 15, weight: .bold)
        headlineLabel.textColor = .label
        headlineLabel.numberOfLines = 2
        headlineLabel.lineBreakMode = .byTruncatingTail
        headlineLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(headlineLabel)

        subtitleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(subtitleLabel)

        tagsLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        tagsLabel.textColor = .systemBlue
        tagsLabel.numberOfLines = 1
        tagsLabel.lineBreakMode = .byTruncatingTail
        tagsLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(tagsLabel)

        coverHeightConstraint = coverView.heightAnchor.constraint(equalToConstant: 140)
        NSLayoutConstraint.activate([
            coverView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverHeightConstraint,

            categoryPill.topAnchor.constraint(equalTo: coverView.topAnchor, constant: PixAPLayoutTokens.spotlightCardBadgeInset),
            categoryPill.leadingAnchor.constraint(equalTo: coverView.leadingAnchor, constant: PixAPLayoutTokens.spotlightCardBadgeInset),
            categoryPill.heightAnchor.constraint(equalToConstant: 20),

            metaLabel.topAnchor.constraint(equalTo: coverView.bottomAnchor, constant: 8),
            metaLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: PixAPLayoutTokens.spotlightCardTextInset),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -8),

            chevronView.centerYAnchor.constraint(equalTo: metaLabel.centerYAnchor),
            chevronView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -PixAPLayoutTokens.spotlightCardTextInset),

            headlineLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 3),
            headlineLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: PixAPLayoutTokens.spotlightCardTextInset),
            headlineLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -PixAPLayoutTokens.spotlightCardTextInset),

            subtitleLabel.topAnchor.constraint(equalTo: headlineLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: PixAPLayoutTokens.spotlightCardTextInset),
            subtitleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -PixAPLayoutTokens.spotlightCardTextInset),

            tagsLabel.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 4),
            tagsLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: PixAPLayoutTokens.spotlightCardTextInset),
            tagsLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -PixAPLayoutTokens.spotlightCardTextInset),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let desiredH = round(bounds.width * 0.54)
        if abs(coverHeightConstraint.constant - desiredH) > 0.5 {
            coverHeightConstraint.constant = desiredH
        }
    }

    func configure(with entry: SpotlightArticleViewController.CollectionEntry) {
        representedId = entry.id
        let item = entry.asSpotlightItem()
        let parsed = item.parsedTitles
        let style = SpotlightCategoryStyle.resolve(for: item)

        categoryPill.text = "  \(style.displayLabel)  "
        categoryPill.backgroundColor = style.accentColor.withAlphaComponent(0.92)
        categoryPill.isHidden = false
        contentView.layer.borderColor = style.accentColor.withAlphaComponent(0.26).cgColor
        tagsLabel.textColor = style.accentColor

        let pub = (entry.publishDate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        metaLabel.text = pub.isEmpty ? "Pixivision · #\(entry.id)" : "\(pub) · #\(entry.id)"

        headlineLabel.text = parsed.headline
        subtitleLabel.text = parsed.subtitle
        subtitleLabel.isHidden = (parsed.subtitle ?? "").isEmpty

        let tags = (entry.tags ?? []).prefix(3)
        if tags.isEmpty {
            tagsLabel.text = nil
            tagsLabel.isHidden = true
        } else {
            tagsLabel.text = tags.map { "#\($0)" }.joined(separator: "  ")
            tagsLabel.isHidden = false
        }

        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        if TranslationService.shared.canTranslate {
            let expectedID = entry.id
            if !parsed.headline.isEmpty {
                headlineTranslationHandle = TranslationService.shared.translate(
                    text: parsed.headline,
                    priority: .high,
                    debounceMs: 160
                ) { [weak self] result in
                    guard let self, self.representedId == expectedID else { return }
                    if case .translated(let out, let fromCache) = result, out != parsed.headline {
                        TranslationRevealAnimator.applyMagicSweep(to: self.headlineLabel, newText: out, animated: !fromCache)
                    }
                }
            }
            if let sub = parsed.subtitle, !sub.isEmpty {
                subtitleTranslationHandle = TranslationService.shared.translate(
                    text: sub,
                    priority: .high,
                    debounceMs: 160
                ) { [weak self] result in
                    guard let self, self.representedId == expectedID else { return }
                    if case .translated(let out, let fromCache) = result, out != sub {
                        TranslationRevealAnimator.applyMagicSweep(to: self.subtitleLabel, newText: out, animated: !fromCache)
                    }
                }
            }
        }

        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: entry.thumbnailPath, url: entry.thumbnailUrl) {
            coverView.setArtworkImage(cached, animated: false)
        } else {
            coverView.image = nil
            coverView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: entry.thumbnailPath,
                url: entry.thumbnailUrl,
                priority: true
            ) { [weak self] img in
                guard let self, self.representedId == entry.id, let img else { return }
                self.coverView.setArtworkImage(img, animated: true)
            }
        }
    }
}

// MARK: - Wrapping Pixivision Tag Chips

private final class SpotlightTagWrapView: UIView {
    var onSelectTag: ((String) -> Void)?
    private var buttons: [UIButton] = []

    private static let chipFont = UIFont.systemFont(ofSize: 12.5, weight: .medium)
    private static let chipContentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
    private static let minChipHeight: CGFloat = 28
    private static let chipWidthSafetyMargin: CGFloat = 4
    private static let chipHeightSafetyMargin: CGFloat = 2
    private static let hSpacing: CGFloat = 8
    private static let vSpacing: CGFloat = 8

    private static func displayTitle(for tag: String, displayMap: [String: String]) -> String {
        let display = displayMap[tag]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return "#\((display?.isEmpty == false) ? display! : tag)"
    }

    func configure(tags: [String], displayMap: [String: String] = [:]) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        for tag in tags {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.filled()
            cfg.cornerStyle = .capsule
            cfg.baseBackgroundColor = .tertiarySystemFill
            cfg.baseForegroundColor = .systemBlue
            cfg.contentInsets = Self.chipContentInsets
            cfg.titleLineBreakMode = .byTruncatingTail
            cfg.title = Self.displayTitle(for: tag, displayMap: displayMap)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = Self.chipFont
                return out
            }
            btn.configuration = cfg
            btn.addAction(UIAction { [weak self] _ in
                self?.onSelectTag?(tag)
            }, for: .touchUpInside)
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
            let size = btn.sizeThatFits(CGSize(width: maxW, height: 34))
            let w = min(ceil(size.width), maxW)
            let h = max(Self.minChipHeight, ceil(size.height))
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

    static func measuredHeight(
        tags: [String],
        displayMap: [String: String] = [:],
        maxWidth: CGFloat
    ) -> CGFloat {
        guard !tags.isEmpty, maxWidth > 0 else { return 0 }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        let horizontalAllowance = chipContentInsets.leading + chipContentInsets.trailing + chipWidthSafetyMargin
        let verticalAllowance = chipContentInsets.top + chipContentInsets.bottom + chipHeightSafetyMargin
        for tag in tags {
            let text = displayTitle(for: tag, displayMap: displayMap) as NSString
            let textSize = text.size(withAttributes: [.font: chipFont])
            let w = min(ceil(textSize.width) + horizontalAllowance, maxWidth)
            let chipH = max(minChipHeight, ceil(textSize.height) + verticalAllowance)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowH + vSpacing
                rowH = 0
            }
            x += w + hSpacing
            rowH = max(rowH, chipH)
        }
        return y + rowH
    }
}

// MARK: - Editorial Work Card Cell

final class SpotlightWorkCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightWorkCardCell"

    private let headerControl = UIControl()
    private let avatarView = UIImageView()
    private let workTitleLabel = UILabel()
    private let authorNameLabel = UILabel()
    private let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))
    private let artworkPlaceholder = UIView()
    private let artworkImageView = UIImageView()
    private let captionContainer = UIView()
    private let captionLabel = UILabel()
    private var artworkBottomConstraint: NSLayoutConstraint!
    private var placeholderBottomConstraint: NSLayoutConstraint!
    private var captionHeightConstraint: NSLayoutConstraint!

    private var artworkToken: UUID?
    private var avatarToken: UUID?
    private var titleTranslationHandle: TranslationHandle?
    private var representedId: Int?
    private var onTapAuthor: (() -> Void)?
    private var currentCaption: String?

    var transitionImageView: UIImageView { artworkImageView }

    private static let captionFont = UIFont.systemFont(ofSize: 13, weight: .regular)

    private static func captionBarHeight(forWidth width: CGFloat, caption: String?) -> CGFloat {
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

    static func preferredHeight(
        forWidth width: CGFloat,
        aspectRatio: CGFloat,
        caption: String? = nil
    ) -> CGFloat {
        60 + (width * aspectRatio).rounded(.up) + captionBarHeight(forWidth: width, caption: caption)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: workTitleLabel)
        TranslationRevealAnimator.cancelAnimations(on: captionLabel)
        NativeArtworkImageLoader.shared.cancel(artworkToken)
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        artworkToken = nil
        avatarToken = nil
        representedId = nil
        onTapAuthor = nil
        currentCaption = nil
        artworkImageView.image = nil
        artworkImageView.alpha = 1
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        captionContainer.isHidden = true
        captionLabel.attributedText = nil
        captionHeightConstraint.constant = 0
        artworkBottomConstraint.constant = 0
        placeholderBottomConstraint.constant = 0
    }

    private func buildView() {
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.20).cgColor
        contentView.clipsToBounds = true

        headerControl.translatesAutoresizingMaskIntoConstraints = false
        headerControl.addTarget(self, action: #selector(handleAuthorTap), for: .touchUpInside)
        contentView.addSubview(headerControl)

        avatarView.contentMode = .scaleAspectFill
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.layer.cornerRadius = 18
        avatarView.clipsToBounds = true
        avatarView.isUserInteractionEnabled = false
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        workTitleLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
        workTitleLabel.textColor = .label
        workTitleLabel.numberOfLines = 1
        workTitleLabel.lineBreakMode = .byTruncatingTail
        workTitleLabel.isUserInteractionEnabled = false
        workTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        authorNameLabel.font = .systemFont(ofSize: 12, weight: .regular)
        authorNameLabel.textColor = .secondaryLabel
        authorNameLabel.numberOfLines = 1
        authorNameLabel.lineBreakMode = .byTruncatingTail
        authorNameLabel.isUserInteractionEnabled = false
        authorNameLabel.translatesAutoresizingMaskIntoConstraints = false

        chevronView.tintColor = .tertiaryLabel
        chevronView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        chevronView.isUserInteractionEnabled = false
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        headerControl.addSubview(avatarView)
        headerControl.addSubview(workTitleLabel)
        headerControl.addSubview(authorNameLabel)
        headerControl.addSubview(chevronView)

        artworkPlaceholder.backgroundColor = .tertiarySystemFill
        artworkPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkPlaceholder)

        artworkImageView.contentMode = .scaleAspectFill
        artworkImageView.clipsToBounds = true
        artworkImageView.backgroundColor = .clear
        artworkImageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkImageView)

        captionContainer.backgroundColor = .pixapCardBackground
        captionContainer.isHidden = true
        captionContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(captionContainer)

        captionLabel.font = Self.captionFont
        captionLabel.textColor = .secondaryLabel
        captionLabel.numberOfLines = 0
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        captionContainer.addSubview(captionLabel)

        placeholderBottomConstraint = artworkPlaceholder.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        artworkBottomConstraint = artworkImageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        captionHeightConstraint = captionContainer.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            headerControl.topAnchor.constraint(equalTo: contentView.topAnchor),
            headerControl.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            headerControl.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            headerControl.heightAnchor.constraint(equalToConstant: 60),

            avatarView.leadingAnchor.constraint(equalTo: headerControl.leadingAnchor, constant: 12),
            avatarView.centerYAnchor.constraint(equalTo: headerControl.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 36),
            avatarView.heightAnchor.constraint(equalToConstant: 36),

            chevronView.trailingAnchor.constraint(equalTo: headerControl.trailingAnchor, constant: -12),
            chevronView.centerYAnchor.constraint(equalTo: headerControl.centerYAnchor),

            workTitleLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 10),
            workTitleLabel.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -8),
            workTitleLabel.topAnchor.constraint(equalTo: headerControl.topAnchor, constant: 11),

            authorNameLabel.leadingAnchor.constraint(equalTo: workTitleLabel.leadingAnchor),
            authorNameLabel.trailingAnchor.constraint(equalTo: workTitleLabel.trailingAnchor),
            authorNameLabel.topAnchor.constraint(equalTo: workTitleLabel.bottomAnchor, constant: 2),

            artworkPlaceholder.topAnchor.constraint(equalTo: headerControl.bottomAnchor),
            artworkPlaceholder.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkPlaceholder.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            placeholderBottomConstraint,

            artworkImageView.topAnchor.constraint(equalTo: headerControl.bottomAnchor),
            artworkImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkImageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            artworkBottomConstraint,

            captionContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            captionContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            captionContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            captionHeightConstraint,

            captionLabel.topAnchor.constraint(equalTo: captionContainer.topAnchor, constant: 9),
            captionLabel.leadingAnchor.constraint(equalTo: captionContainer.leadingAnchor, constant: 14),
            captionLabel.trailingAnchor.constraint(equalTo: captionContainer.trailingAnchor, constant: -14),
            captionLabel.bottomAnchor.constraint(lessThanOrEqualTo: captionContainer.bottomAnchor, constant: -8),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = Self.captionBarHeight(forWidth: max(120, contentView.bounds.width), caption: currentCaption)
        if abs(captionHeightConstraint.constant - h) > 0.5 {
            captionHeightConstraint.constant = h
            artworkBottomConstraint.constant = -h
            placeholderBottomConstraint.constant = -h
        }
    }

    @objc private func handleAuthorTap() {
        onTapAuthor?()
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
        entry: SpotlightArticleViewController.WorkEntry,
        caption: String? = nil,
        onTapAuthor: @escaping () -> Void,
        onImageAspectResolved: @escaping (CGFloat) -> Void
    ) {
        representedId = entry.id
        self.onTapAuthor = onTapAuthor
        let rawTitle = entry.title.isEmpty ? "#\(entry.id)" : entry.title
        workTitleLabel.text = rawTitle
        authorNameLabel.text = entry.authorName
        updateCaption(caption, animated: false)

        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        if !entry.title.isEmpty && TranslationService.shared.canTranslate {
            let expectedID = entry.id
            titleTranslationHandle = TranslationService.shared.translate(
                text: entry.title,
                priority: .normal,
                debounceMs: 180
            ) { [weak self] result in
                guard let self, self.representedId == expectedID else { return }
                if case .translated(let out, let fromCache) = result, out != entry.title {
                    TranslationRevealAnimator.applyMagicSweep(to: self.workTitleLabel, newText: out, animated: !fromCache)
                }
            }
        }

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(path: entry.avatarPath, url: entry.avatarUrl) {
            avatarView.setArtworkImage(cachedAvatar, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(path: entry.avatarPath, url: entry.avatarUrl) { [weak self] img in
                guard let self, self.representedId == entry.id, let img else { return }
                self.avatarView.setArtworkImage(img, animated: true)
            }
        }

        NativeArtworkImageLoader.shared.cancel(artworkToken)
        artworkToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: entry.imagePath, url: entry.imageUrl) {
            artworkImageView.setArtworkImage(cached, animated: false)
            if cached.size.width > 0 {
                onImageAspectResolved(cached.size.height / cached.size.width)
            }
        } else {
            artworkImageView.image = nil
            artworkImageView.alpha = 0
            artworkToken = NativeArtworkImageLoader.shared.loadImage(
                path: entry.imagePath,
                url: entry.imageUrl,
                priority: true
            ) { [weak self] img in
                guard let self, self.representedId == entry.id, let img else { return }
                self.artworkImageView.setArtworkImage(img, animated: true)
                if img.size.width > 0 {
                    onImageAspectResolved(img.size.height / img.size.width)
                }
            }
        }
    }
}

import Flutter
import UIKit

/// Native iOS 26/27 Pixivision (Spotlight) editorial issue reader & issue list.
///
/// - Displays the cover hero, Pixivision issue metadata (category, date, issue ID),
///   editorial title, and full issue introduction (`description`) right at the top.
/// - Top-right circular Liquid Glass button uses a browser (`safari`) icon to open
///   the original Pixivision webpage in Safari.
/// - Tapping any featured artwork opens Native `ArtworkPagerViewController` with
///   physics-driven `UIViewController.Transition.zoom` ("一镜到底") — never
///   legacy Flutter `IllustLightingPage`.
final class SpotlightArticleViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout,
    ArtworkZoomSourceProviding {

    struct WorkEntry: Codable, Hashable {
        let id: Int
        let title: String
        let authorName: String
        let authorId: Int
        let imagePath: String?
        let imageUrl: String?
        let avatarPath: String?
        let avatarUrl: String?

        var asCardItem: ArtworkCardItem {
            ArtworkCardItem(
                id: id,
                title: title,
                authorName: authorName,
                authorId: authorId,
                imagePath: imagePath,
                imageUrl: imageUrl,
                width: 1000,
                height: 1000,
                pageCount: 1,
                isBookmarked: false,
                isAI: false,
                isUgoira: false,
                isMuted: false,
                isNsfw: false,
                tags: []
            )
        }
    }

    private struct ArticlePayload: Decodable {
        let description: String?
        let loadFailed: Bool?
        let nsfwMode: String?
        let works: [WorkEntry]?
    }

    private let spotlight: SpotlightItem
    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel

    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)

    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let browserButton = UIButton(type: .system)

    private var articleDescription: String = ""
    private var works: [WorkEntry] = []
    private var nsfwMode: String = "mask"
    private var isLoading = true
    private var loadFailed = false

    init(spotlight: SpotlightItem, messenger: FlutterBinaryMessenger) {
        self.spotlight = spotlight
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        buildCollectionView()
        buildFloatingTopBar()
        fetchArticle()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaInsets
        let targetInset = UIEdgeInsets(top: 0, left: 0, bottom: safe.bottom + 24, right: 0)
        if collectionView.contentInset != targetInset {
            collectionView.contentInset = targetInset
        }
    }

    private func buildCollectionView() {
        flowLayout.scrollDirection = .vertical
        flowLayout.minimumLineSpacing = 16
        flowLayout.minimumInteritemSpacing = 16

        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.alwaysBounceVertical = true
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            SpotlightIssueHeaderCell.self,
            forCellWithReuseIdentifier: SpotlightIssueHeaderCell.reuseIdentifier
        )
        collectionView.register(
            SpotlightWorkCardCell.self,
            forCellWithReuseIdentifier: SpotlightWorkCardCell.reuseIdentifier
        )
        view.addSubview(collectionView)
    }

    private func buildFloatingTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        configureCircleGlassButton(backButton, symbol: "chevron.backward", label: "返回")
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)

        // Requirement #1: Top-right icon changed from Share to Browser (`safari`).
        configureCircleGlassButton(browserButton, symbol: "safari", label: "在浏览器中打开")
        browserButton.addTarget(self, action: #selector(handleOpenBrowser), for: .touchUpInside)

        topBar.addSubview(backButton)
        topBar.addSubview(browserButton)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            browserButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            browserButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            browserButton.widthAnchor.constraint(equalToConstant: 44),
            browserButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    private func configureCircleGlassButton(_ button: UIButton, symbol: String, label: String) {
        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        cfg.baseForegroundColor = .label
        cfg.contentInsets = .zero
        button.configuration = cfg
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
    }

    private func fetchArticle() {
        isLoading = true
        loadFailed = false
        collectionView.reloadData()

        channel.invokeMethod("fetchSpotlightArticle", arguments: ["url": spotlight.articleUrl]) { [weak self] raw in
            guard let self else { return }
            self.isLoading = false
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(ArticlePayload.self, from: data) else {
                self.loadFailed = true
                self.collectionView.reloadData()
                return
            }
            self.articleDescription = (decoded.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            self.loadFailed = decoded.loadFailed ?? false
            self.nsfwMode = decoded.nsfwMode ?? "mask"
            self.works = decoded.works ?? []
            UIView.transition(
                with: self.collectionView,
                duration: 0.22,
                options: [.transitionCrossDissolve, .allowUserInteraction]
            ) {
                self.collectionView.reloadData()
            }
        }
    }

    @objc private func handleBack() {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleOpenBrowser() {
        guard let url = URL(string: spotlight.articleUrl) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIApplication.shared.open(url)
    }

    private func openAuthor(_ authorId: Int, name: String, avatarPath: String?, avatarUrl: String?) {
        guard authorId > 0 else { return }
        let profileVC = UserProfileViewController(
            userId: authorId,
            messenger: messenger,
            initialName: name,
            initialAvatarPath: avatarPath,
            initialAvatarUrl: avatarUrl
        )
        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    // MARK: - UICollectionViewDataSource & FlowLayout

    func numberOfSections(in collectionView: UICollectionView) -> Int { 2 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        section == 0 ? 1 : works.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if indexPath.section == 0 {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SpotlightIssueHeaderCell.reuseIdentifier,
                for: indexPath
            ) as! SpotlightIssueHeaderCell
            cell.configure(
                spotlight: spotlight,
                descriptionText: articleDescription,
                workCount: works.count,
                isLoading: isLoading,
                loadFailed: loadFailed,
                topSafeInset: view.safeAreaInsets.top,
                onRetry: { [weak self] in self?.fetchArticle() }
            )
            return cell
        }

        let work = works[indexPath.item]
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: SpotlightWorkCardCell.reuseIdentifier,
            for: indexPath
        ) as! SpotlightWorkCardCell
        cell.configure(entry: work) { [weak self] in
            self?.openAuthor(
                work.authorId,
                name: work.authorName,
                avatarPath: work.avatarPath,
                avatarUrl: work.avatarUrl
            )
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        insetForSectionAt section: Int
    ) -> UIEdgeInsets {
        if section == 0 {
            return .zero
        }
        let totalW = collectionView.bounds.width
        let maxContentW: CGFloat = 720
        let side = totalW > maxContentW + 32 ? (totalW - maxContentW) / 2 : 16
        return UIEdgeInsets(top: 12, left: side, bottom: 24, right: side)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let totalW = max(320, collectionView.bounds.width)
        if indexPath.section == 0 {
            let h = SpotlightIssueHeaderCell.estimatedHeight(
                width: totalW,
                spotlight: spotlight,
                descriptionText: articleDescription,
                isLoading: isLoading,
                loadFailed: loadFailed,
                topSafeInset: view.safeAreaInsets.top
            )
            return CGSize(width: totalW, height: h)
        }
        let maxContentW: CGFloat = 720
        let cardW = min(totalW - 32, maxContentW)
        return CGSize(width: cardW, height: SpotlightWorkCardCell.preferredHeight(forWidth: cardW))
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.section == 1, works.indices.contains(indexPath.item) else { return }
        let cards = works.map(\.asCardItem)
        let pager = ArtworkPagerViewController(
            items: cards,
            initialIndex: indexPath.item,
            nsfwMode: nsfwMode,
            messenger: messenger,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        present(pager, animated: true)
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = works.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: idx, section: 1)
        if let cell = collectionView.cellForItem(at: indexPath) as? SpotlightWorkCardCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? SpotlightWorkCardCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {}
}

// MARK: - Editorial Header Cell (Cover + Pixivision Metadata + Full Intro)

private final class SpotlightIssueHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightIssueHeaderCell"

    private let coverContainer = UIView()
    private let coverImageView = UIImageView()
    private let bottomFadeView = UIImageView()

    private let infoCard = UIView()
    private let badgeRow = UIStackView()
    private let brandPill = UILabel()
    private let categoryLabel = UILabel()
    private let dateLabel = UILabel()
    private let titleLabel = UILabel()
    private let introContainer = UIView()
    private let introLabel = UILabel()
    private let countLabel = UILabel()
    private let retryButton = UIButton(type: .system)

    private var imageToken: UUID?
    private var onRetry: (() -> Void)?
    private var cardWidthConstraint: NSLayoutConstraint?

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
    }

    private func buildView() {
        contentView.backgroundColor = .systemGroupedBackground

        coverContainer.backgroundColor = .tertiarySystemFill
        coverContainer.clipsToBounds = true
        coverContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverContainer)

        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverImageView.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(coverImageView)

        bottomFadeView.image = Self.fadeImage
        bottomFadeView.contentMode = .scaleToFill
        bottomFadeView.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(bottomFadeView)

        infoCard.backgroundColor = .secondarySystemGroupedBackground
        infoCard.layer.cornerRadius = 22
        infoCard.layer.cornerCurve = .continuous
        infoCard.layer.borderWidth = 0.5
        infoCard.layer.borderColor = UIColor.separator.withAlphaComponent(0.22).cgColor
        infoCard.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(infoCard)

        brandPill.text = "  PIXIVISION  "
        brandPill.font = .systemFont(ofSize: 11, weight: .bold)
        brandPill.textColor = .white
        brandPill.backgroundColor = .systemBlue
        brandPill.layer.cornerRadius = 9
        brandPill.layer.masksToBounds = true
        brandPill.setContentHuggingPriority(.required, for: .horizontal)

        categoryLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        categoryLabel.textColor = .systemBlue

        dateLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        dateLabel.textColor = .secondaryLabel

        badgeRow.axis = .horizontal
        badgeRow.alignment = .center
        badgeRow.spacing = 8
        badgeRow.translatesAutoresizingMaskIntoConstraints = false
        [brandPill, categoryLabel, dateLabel, UIView()].forEach { badgeRow.addArrangedSubview($0) }

        titleLabel.font = .systemFont(ofSize: 21, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        introContainer.backgroundColor = .tertiarySystemGroupedBackground
        introContainer.layer.cornerRadius = 14
        introContainer.layer.cornerCurve = .continuous
        introContainer.translatesAutoresizingMaskIntoConstraints = false

        introLabel.font = .systemFont(ofSize: 14.5, weight: .regular)
        introLabel.textColor = .secondaryLabel
        introLabel.numberOfLines = 0
        introLabel.translatesAutoresizingMaskIntoConstraints = false
        introContainer.addSubview(introLabel)

        countLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        countLabel.textColor = .secondaryLabel
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        var retryCfg = UIButton.Configuration.filled()
        retryCfg.cornerStyle = .capsule
        retryCfg.title = "重新加载本期内容"
        retryCfg.baseBackgroundColor = .systemBlue
        retryCfg.baseForegroundColor = .white
        retryButton.configuration = retryCfg
        retryButton.isHidden = true
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)

        infoCard.addSubview(badgeRow)
        infoCard.addSubview(titleLabel)
        infoCard.addSubview(introContainer)
        infoCard.addSubview(countLabel)
        infoCard.addSubview(retryButton)

        let widthC = infoCard.widthAnchor.constraint(equalToConstant: 360)
        widthC.priority = .required
        cardWidthConstraint = widthC

        NSLayoutConstraint.activate([
            coverContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverContainer.heightAnchor.constraint(equalToConstant: 236),

            coverImageView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            bottomFadeView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            bottomFadeView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            bottomFadeView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),
            bottomFadeView.heightAnchor.constraint(equalToConstant: 88),

            infoCard.topAnchor.constraint(equalTo: coverContainer.bottomAnchor, constant: -26),
            infoCard.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            widthC,

            brandPill.heightAnchor.constraint(equalToConstant: 18),

            badgeRow.topAnchor.constraint(equalTo: infoCard.topAnchor, constant: 16),
            badgeRow.leadingAnchor.constraint(equalTo: infoCard.leadingAnchor, constant: 16),
            badgeRow.trailingAnchor.constraint(equalTo: infoCard.trailingAnchor, constant: -16),

            titleLabel.topAnchor.constraint(equalTo: badgeRow.bottomAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: infoCard.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: infoCard.trailingAnchor, constant: -16),

            introContainer.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            introContainer.leadingAnchor.constraint(equalTo: infoCard.leadingAnchor, constant: 16),
            introContainer.trailingAnchor.constraint(equalTo: infoCard.trailingAnchor, constant: -16),

            introLabel.topAnchor.constraint(equalTo: introContainer.topAnchor, constant: 12),
            introLabel.leadingAnchor.constraint(equalTo: introContainer.leadingAnchor, constant: 12),
            introLabel.trailingAnchor.constraint(equalTo: introContainer.trailingAnchor, constant: -12),
            introLabel.bottomAnchor.constraint(equalTo: introContainer.bottomAnchor, constant: -12),

            countLabel.topAnchor.constraint(equalTo: introContainer.bottomAnchor, constant: 12),
            countLabel.leadingAnchor.constraint(equalTo: infoCard.leadingAnchor, constant: 16),
            countLabel.trailingAnchor.constraint(equalTo: infoCard.trailingAnchor, constant: -16),
            countLabel.bottomAnchor.constraint(lessThanOrEqualTo: infoCard.bottomAnchor, constant: -16),

            retryButton.topAnchor.constraint(equalTo: countLabel.bottomAnchor, constant: 10),
            retryButton.centerXAnchor.constraint(equalTo: infoCard.centerXAnchor),
            retryButton.bottomAnchor.constraint(lessThanOrEqualTo: infoCard.bottomAnchor, constant: -16),
        ])
    }

    @objc private func handleRetry() {
        onRetry?()
    }

    func configure(
        spotlight: SpotlightItem,
        descriptionText: String,
        workCount: Int,
        isLoading: Bool,
        loadFailed: Bool,
        topSafeInset: CGFloat,
        onRetry: @escaping () -> Void
    ) {
        self.onRetry = onRetry
        let maxW = min(max(288, contentView.bounds.width - 32), 720)
        cardWidthConstraint?.constant = maxW

        let cat = [spotlight.subcategoryLabel, spotlight.category]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "特集"
        categoryLabel.text = cat

        let pub = spotlight.publishDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        dateLabel.text = pub.isEmpty ? "#\(spotlight.id)" : "\(pub) · #\(spotlight.id)"

        let cleanTitle = (spotlight.pureTitle ?? spotlight.title).trimmingCharacters(in: .whitespacesAndNewlines)
        titleLabel.text = cleanTitle.isEmpty ? "Pixivision #\(spotlight.id)" : cleanTitle

        let intro: String
        if !descriptionText.isEmpty {
            intro = descriptionText
        } else if isLoading {
            intro = "正在载入本期 Pixivision 导语与收录作品…"
        } else if loadFailed {
            intro = "本期文章内容暂时未能载入，可点击下方按钮重试或点击右上角浏览器图标查看原网页。"
        } else {
            intro = "本期 Pixivision 精选插画特辑（#\(spotlight.id)）。点击任意作品即可进入全屏详情并左右翻阅。"
        }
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

        if isLoading {
            countLabel.text = "正在整理作品列表…"
        } else if workCount > 0 {
            countLabel.text = "本期共收录 \(workCount) 件作品"
        } else {
            countLabel.text = loadFailed ? "加载失败" : "暂无收录作品"
        }
        retryButton.isHidden = !loadFailed

        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: spotlight.thumbnailPath,
            url: spotlight.thumbnailUrl
        ) {
            coverImageView.setArtworkImage(cached, animated: false)
        } else {
            coverImageView.image = nil
            coverImageView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: spotlight.thumbnailPath,
                url: spotlight.thumbnailUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.coverImageView.setArtworkImage(img, animated: true)
            }
        }
    }

    static func estimatedHeight(
        width: CGFloat,
        spotlight: SpotlightItem,
        descriptionText: String,
        isLoading: Bool,
        loadFailed: Bool,
        topSafeInset: CGFloat
    ) -> CGFloat {
        let cardW = min(max(288, width - 32), 720)
        let innerW = cardW - 32
        let cleanTitle = (spotlight.pureTitle ?? spotlight.title).trimmingCharacters(in: .whitespacesAndNewlines)
        let titleH = (cleanTitle as NSString).boundingRect(
            with: CGSize(width: innerW, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: UIFont.systemFont(ofSize: 21, weight: .bold)],
            context: nil
        ).height.rounded(.up)

        let intro: String
        if !descriptionText.isEmpty {
            intro = descriptionText
        } else if isLoading {
            intro = "正在载入本期 Pixivision 导语与收录作品…"
        } else if loadFailed {
            intro = "本期文章内容暂时未能载入，可点击下方按钮重试或点击右上角浏览器图标查看原网页。"
        } else {
            intro = "本期 Pixivision 精选插画特辑（#\(spotlight.id)）。点击任意作品即可进入全屏详情并左右翻阅。"
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let introH = (intro as NSString).boundingRect(
            with: CGSize(width: innerW - 24, height: 1200),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [
                .font: UIFont.systemFont(ofSize: 14.5, weight: .regular),
                .paragraphStyle: paragraph,
            ],
            context: nil
        ).height.rounded(.up) + 24

        let retryExtra: CGFloat = loadFailed ? 46 : 0
        let cardH = 16 + 18 + 10 + titleH + 12 + introH + 12 + 18 + 16 + retryExtra
        return 236 - 26 + cardH + 6
    }
}

// MARK: - Editorial Work Card Cell

private final class SpotlightWorkCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightWorkCardCell"

    private let headerControl = UIControl()
    private let avatarView = UIImageView()
    private let workTitleLabel = UILabel()
    private let authorNameLabel = UILabel()
    private let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))
    private let artworkPlaceholder = UIView()
    private let artworkImageView = UIImageView()

    private var artworkToken: UUID?
    private var avatarToken: UUID?
    private var representedId: Int?
    private var onTapAuthor: (() -> Void)?

    var transitionImageView: UIImageView { artworkImageView }

    static func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        64 + (width * 0.88).rounded(.up)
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
        NativeArtworkImageLoader.shared.cancel(artworkToken)
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        artworkToken = nil
        avatarToken = nil
        representedId = nil
        onTapAuthor = nil
        artworkImageView.image = nil
        artworkImageView.alpha = 1
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
    }

    private func buildView() {
        contentView.backgroundColor = .secondarySystemGroupedBackground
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
        avatarView.layer.cornerRadius = 19
        avatarView.clipsToBounds = true
        avatarView.isUserInteractionEnabled = false
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        workTitleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        workTitleLabel.textColor = .label
        workTitleLabel.numberOfLines = 1
        workTitleLabel.lineBreakMode = .byTruncatingTail
        workTitleLabel.isUserInteractionEnabled = false
        workTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        authorNameLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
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

        NSLayoutConstraint.activate([
            headerControl.topAnchor.constraint(equalTo: contentView.topAnchor),
            headerControl.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            headerControl.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            headerControl.heightAnchor.constraint(equalToConstant: 64),

            avatarView.leadingAnchor.constraint(equalTo: headerControl.leadingAnchor, constant: 14),
            avatarView.centerYAnchor.constraint(equalTo: headerControl.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 38),
            avatarView.heightAnchor.constraint(equalToConstant: 38),

            chevronView.trailingAnchor.constraint(equalTo: headerControl.trailingAnchor, constant: -14),
            chevronView.centerYAnchor.constraint(equalTo: headerControl.centerYAnchor),

            workTitleLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 10),
            workTitleLabel.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -8),
            workTitleLabel.topAnchor.constraint(equalTo: headerControl.topAnchor, constant: 13),

            authorNameLabel.leadingAnchor.constraint(equalTo: workTitleLabel.leadingAnchor),
            authorNameLabel.trailingAnchor.constraint(equalTo: workTitleLabel.trailingAnchor),
            authorNameLabel.topAnchor.constraint(equalTo: workTitleLabel.bottomAnchor, constant: 2),

            artworkPlaceholder.topAnchor.constraint(equalTo: headerControl.bottomAnchor),
            artworkPlaceholder.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkPlaceholder.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            artworkPlaceholder.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            artworkImageView.topAnchor.constraint(equalTo: headerControl.bottomAnchor),
            artworkImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkImageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            artworkImageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    @objc private func handleAuthorTap() {
        onTapAuthor?()
    }

    func configure(entry: SpotlightArticleViewController.WorkEntry, onTapAuthor: @escaping () -> Void) {
        representedId = entry.id
        self.onTapAuthor = onTapAuthor
        workTitleLabel.text = entry.title.isEmpty ? "#\(entry.id)" : entry.title
        authorNameLabel.text = entry.authorName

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
            }
        }
    }
}

// MARK: - Native Pixivision Issue List ("更多" from Home Spotlight)

final class SpotlightListViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout {

    private struct ListPayload: Decodable {
        let nextUrl: String?
        let articles: [SpotlightItem]?
    }

    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    private let refreshControl = UIRefreshControl()

    private var articles: [SpotlightItem] = []
    private var nextUrl: String?
    private var isLoadingMore = false

    init(initialArticles: [SpotlightItem], messenger: FlutterBinaryMessenger) {
        self.articles = initialArticles
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "亮点特辑"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "xmark"),
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
        )

        flowLayout.minimumLineSpacing = 14
        flowLayout.minimumInteritemSpacing = 14

        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            SpotlightListCardCell.self,
            forCellWithReuseIdentifier: SpotlightListCardCell.reuseIdentifier
        )
        refreshControl.addTarget(self, action: #selector(reloadList), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

        reloadList()
    }

    @objc private func reloadList() {
        channel.invokeMethod("fetchSpotlightList", arguments: nil) { [weak self] raw in
            guard let self else { return }
            self.refreshControl.endRefreshing()
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let payload = try? JSONDecoder().decode(ListPayload.self, from: data) else {
                return
            }
            self.nextUrl = payload.nextUrl
            if let list = payload.articles, !list.isEmpty {
                self.articles = list
                self.collectionView.reloadData()
            }
        }
    }

    private func loadMoreIfNeeded() {
        guard !isLoadingMore, let next = nextUrl, !next.isEmpty else { return }
        isLoadingMore = true
        channel.invokeMethod("fetchSpotlightList", arguments: next) { [weak self] raw in
            guard let self else { return }
            self.isLoadingMore = false
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let payload = try? JSONDecoder().decode(ListPayload.self, from: data) else {
                return
            }
            self.nextUrl = payload.nextUrl
            if let more = payload.articles, !more.isEmpty {
                self.articles.append(contentsOf: more)
                self.collectionView.reloadData()
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        articles.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: SpotlightListCardCell.reuseIdentifier,
            for: indexPath
        ) as! SpotlightListCardCell
        cell.configure(with: articles[indexPath.item])
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if indexPath.item >= max(0, articles.count - 4) {
            loadMoreIfNeeded()
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        insetForSectionAt section: Int
    ) -> UIEdgeInsets {
        UIEdgeInsets(top: 12, left: 16, bottom: 28, right: 16)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let totalW = max(320, collectionView.bounds.width - 32)
        let cols: CGFloat = totalW >= 640 ? 2 : 1
        let w = floor((totalW - (cols - 1) * 14) / cols)
        return CGSize(width: w, height: 224)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard articles.indices.contains(indexPath.item) else { return }
        let article = articles[indexPath.item]
        let reader = SpotlightArticleViewController(spotlight: article, messenger: messenger)
        reader.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
        reader.preferredTransition = .zoom(options: options) { [weak collectionView] _ in
            (collectionView?.cellForItem(at: indexPath) as? SpotlightListCardCell)?.transitionImageView
        }
        present(reader, animated: true)
    }
}

private final class SpotlightListCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightListCardCell"

    private let coverView = UIImageView()
    private let metaLabel = UILabel()
    private let titleLabel = UILabel()
    private var token: UUID?
    private var representedId: Int?

    var transitionImageView: UIImageView { coverView }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = .tertiarySystemFill
        coverView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverView)

        metaLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        metaLabel.textColor = .systemBlue
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            coverView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverView.heightAnchor.constraint(equalToConstant: 146),

            metaLabel.topAnchor.constraint(equalTo: coverView.bottomAnchor, constant: 10),
            metaLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            metaLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            titleLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 4),
            titleLabel.leadingAnchor.constraint(equalTo: metaLabel.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: metaLabel.trailingAnchor),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        representedId = nil
        coverView.image = nil
        coverView.alpha = 1
    }

    func configure(with item: SpotlightItem) {
        representedId = item.id
        let cat = item.subcategoryLabel ?? item.category ?? "PIXIVISION"
        let pub = item.publishDate ?? ""
        metaLabel.text = pub.isEmpty ? cat : "\(cat)  ·  \(pub)"
        titleLabel.text = item.pureTitle ?? item.title

        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: item.thumbnailPath, url: item.thumbnailUrl) {
            coverView.setArtworkImage(cached, animated: false)
        } else {
            coverView.image = nil
            coverView.alpha = 0
            token = NativeArtworkImageLoader.shared.loadImage(path: item.thumbnailPath, url: item.thumbnailUrl) { [weak self] img in
                guard let self, self.representedId == item.id, let img else { return }
                self.coverView.setArtworkImage(img, animated: true)
            }
        }
    }
}

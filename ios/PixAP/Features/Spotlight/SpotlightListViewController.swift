import PixAPCore
import UIKit

// MARK: - Native Pixivision Issue List ("更多" from Home Spotlight)

final class SpotlightListViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout {

    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()

    private var articles: [SpotlightItem] = []
    private var nextUrl: String?
    private var isRefreshing = false
    private var isLoadingMore = false
    private var fetchGeneration = 0
    private var lastSafeAreaInsets: UIEdgeInsets = .zero
    private var lastBoundsWidth: CGFloat = 0

    init(initialArticles: [SpotlightItem]) {
        self.articles = initialArticles
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = PixAPL10n.text("spotlight", language: PixAPRuntime.shared.settings.language, fallback: "亮点特辑")
        view.backgroundColor = .pixapGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "xmark"),
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
        )
        navigationController?.enableSystemEdgeSwipeBack()

        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        flowLayout.minimumLineSpacing = spacing
        flowLayout.minimumInteritemSpacing = spacing

        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .pixapGroupedBackground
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

        buildStatusViews()
        reloadList()
    }

    private func buildStatusViews() {
        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: safe.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        invalidateLayoutIfGeometryChanged()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        invalidateLayoutIfGeometryChanged()
    }

    private func invalidateLayoutIfGeometryChanged() {
        let safe = view.safeAreaInsets
        let width = view.bounds.width
        if lastSafeAreaInsets != safe || abs(lastBoundsWidth - width) > 0.5 {
            lastSafeAreaInsets = safe
            lastBoundsWidth = width
            let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: width)
            flowLayout.minimumLineSpacing = spacing
            flowLayout.minimumInteritemSpacing = spacing
            flowLayout.invalidateLayout()
        }
    }

    private func updateStatusViews(errorMessage: String? = nil) {
        if isRefreshing && articles.isEmpty {
            loadingIndicator.startAnimating()
            emptyLabel.isHidden = true
            errorStateView.hide()
            return
        }
        loadingIndicator.stopAnimating()
        if articles.isEmpty {
            if let errorMessage, !errorMessage.isEmpty {
                emptyLabel.isHidden = true
                errorStateView.show(message: errorMessage) { [weak self] in
                    self?.reloadList()
                }
            } else {
                errorStateView.hide()
                let lang = PixAPRuntime.shared.settings.language
                emptyLabel.text = PixAPL10n.text("profile_empty_section_meow", language: lang, fallback: "这里什么也没有喵")
                emptyLabel.isHidden = false
            }
        } else {
            errorStateView.hide()
            emptyLabel.isHidden = true
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.enableSystemEdgeSwipeBack()
    }

    @objc private func reloadList() {
        fetchGeneration &+= 1
        let generation = fetchGeneration
        isRefreshing = true
        isLoadingMore = false
        updateStatusViews()
        Task { @MainActor [weak self] in
            let snapshot = await NativeCoreService.shared.fetchSpotlightList(nextUrl: nil)
            guard let self, self.fetchGeneration == generation else { return }
            self.isRefreshing = false
            self.refreshControl.endRefreshing()
            guard let snapshot else {
                let lang = PixAPRuntime.shared.settings.language
                let msg = PixAPL10n.text("network_error_hint", language: lang, fallback: "请检查网络连接后重试")
                if self.articles.isEmpty {
                    self.updateStatusViews(errorMessage: msg)
                } else {
                    NativeHUD.showError(PixAPL10n.text("loading_failed_retry_message", language: lang, fallback: "加载失败"))
                    self.updateStatusViews()
                }
                return
            }
            var seen = Set<Int>()
            let deduped = snapshot.articles.filter { seen.insert($0.id).inserted }
            self.nextUrl = snapshot.nextUrl
            self.articles = deduped
            self.collectionView.reloadData()
            self.updateStatusViews()
        }
    }

    private func loadMoreIfNeeded() {
        guard !isRefreshing, !isLoadingMore, let next = nextUrl, !next.isEmpty else { return }
        isLoadingMore = true
        let generation = fetchGeneration
        Task { @MainActor [weak self] in
            let snapshot = await NativeCoreService.shared.fetchSpotlightList(nextUrl: next)
            guard let self, self.fetchGeneration == generation else { return }
            self.isLoadingMore = false
            guard let snapshot else {
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("loading_failed_retry_message", language: lang, fallback: "加载失败"))
                return
            }
            self.nextUrl = snapshot.nextUrl
            if !snapshot.articles.isEmpty {
                var existing = Set(self.articles.map(\.id))
                let appended = snapshot.articles.filter { existing.insert($0.id).inserted }
                if !appended.isEmpty {
                    self.articles.append(contentsOf: appended)
                    self.collectionView.reloadData()
                }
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
        let containerWidth = collectionView.bounds.width > 0 ? collectionView.bounds.width : view.bounds.width
        let hPad: CGFloat = PixAPLayoutTokens.pageSideInset(isPadLayout: containerWidth >= 600)
        let safe = view.safeAreaInsets
        let adjusted = collectionView.adjustedContentInset
        return UIEdgeInsets(
            top: 12,
            left: hPad + max(0, safe.left - adjusted.left),
            bottom: 28,
            right: hPad + max(0, safe.right - adjusted.right)
        )
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let containerWidth = collectionView.bounds.width > 0 ? collectionView.bounds.width : view.bounds.width
        let isWide = containerWidth >= 600
        let gap: CGFloat = PixAPLayoutTokens.gridSpacing(containerWidth: containerWidth)
        // Adapt to narrow iPad Slide Over / Split View (< 380pt) by falling back to 1 column.
        let cols: CGFloat = containerWidth < 380 ? 1 : 2
        let adjusted = collectionView.adjustedContentInset
        let sectionInset = self.collectionView(
            collectionView,
            layout: collectionViewLayout,
            insetForSectionAt: indexPath.section
        )
        let totalW = max(
            200,
            collectionView.bounds.width
                - adjusted.left
                - adjusted.right
                - sectionInset.left
                - sectionInset.right
        )
        let w = floor((totalW - (cols - 1) * gap) / cols)
        let coverH = round(w * 0.56)
        let textAreaH: CGFloat = isWide ? 92 : 96
        return CGSize(width: w, height: coverH + textAreaH)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard articles.indices.contains(indexPath.item) else { return }
        let article = articles[indexPath.item]
        let reader = SpotlightArticleViewController(spotlight: article)
        reader.modalPresentationStyle = .fullScreen
        let options = reader.makeZoomOptions()
        reader.preferredTransition = .zoom(options: options) { [weak collectionView] _ in
            (collectionView?.cellForItem(at: indexPath) as? SpotlightListCardCell)?.transitionImageView
        }
        present(reader, animated: true)
    }
}

private final class SpotlightListCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightListCardCell"

    private let coverView = UIImageView()
    private let categoryBadge = UILabel()
    private let metaLabel = UILabel()
    private let headlineLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var coverHeightConstraint: NSLayoutConstraint!
    private var token: UUID?
    private var representedId: Int?
    private var borderAccentColor: UIColor?

    var transitionImageView: UIImageView { coverView }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = PixAPLayoutTokens.spotlightCardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.clipsToBounds = true
        updateBorderColor()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorderColor()
        }

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = .tertiarySystemFill
        coverView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverView)

        categoryBadge.font = .systemFont(ofSize: 10.5, weight: .bold)
        categoryBadge.textColor = .white
        categoryBadge.backgroundColor = .tintColor
        categoryBadge.layer.cornerRadius = 9
        categoryBadge.layer.cornerCurve = .continuous
        categoryBadge.clipsToBounds = true
        categoryBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(categoryBadge)

        metaLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        metaLabel.textColor = .tintColor
        metaLabel.numberOfLines = 1
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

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

        coverHeightConstraint = coverView.heightAnchor.constraint(equalToConstant: 120)
        NSLayoutConstraint.activate([
            coverView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverHeightConstraint,

            categoryBadge.topAnchor.constraint(equalTo: coverView.topAnchor, constant: PixAPLayoutTokens.spotlightCardBadgeInset),
            categoryBadge.leadingAnchor.constraint(equalTo: coverView.leadingAnchor, constant: PixAPLayoutTokens.spotlightCardBadgeInset),
            categoryBadge.heightAnchor.constraint(equalToConstant: 20),

            metaLabel.topAnchor.constraint(equalTo: coverView.bottomAnchor, constant: 8),
            metaLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: PixAPLayoutTokens.spotlightCardTextInset),
            metaLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -PixAPLayoutTokens.spotlightCardTextInset),

            headlineLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 3),
            headlineLabel.leadingAnchor.constraint(equalTo: metaLabel.leadingAnchor),
            headlineLabel.trailingAnchor.constraint(equalTo: metaLabel.trailingAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: headlineLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: metaLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: metaLabel.trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = round(contentView.bounds.width * 0.56)
        if abs(coverHeightConstraint.constant - h) > 0.5 {
            coverHeightConstraint.constant = h
        }
    }

    private var headlineTranslationHandle: TranslationHandle?
    private var subtitleTranslationHandle: TranslationHandle?

    private func updateBorderColor() {
        let color = borderAccentColor?.withAlphaComponent(0.26)
            ?? UIColor.separator.withAlphaComponent(0.18)
        contentView.layer.borderColor = color.resolvedColor(with: traitCollection).cgColor
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: headlineLabel)
        TranslationRevealAnimator.cancelAnimations(on: subtitleLabel)
        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        representedId = nil
        borderAccentColor = nil
        updateBorderColor()
        coverView.image = nil
        coverView.alpha = 1
        headlineLabel.text = nil
        subtitleLabel.text = nil
        subtitleLabel.isHidden = true
    }

    func configure(with item: SpotlightItem) {
        representedId = item.id
        let style = SpotlightCategoryStyle.resolve(for: item)
        categoryBadge.text = "  \(style.displayLabel)  "
        categoryBadge.backgroundColor = style.accentColor.withAlphaComponent(0.92)
        metaLabel.textColor = style.accentColor
        borderAccentColor = style.accentColor
        updateBorderColor()

        let pub = item.publishDate ?? ""
        metaLabel.text = pub.isEmpty ? style.displayLabel : "\(style.displayLabel) · \(pub)"

        // Requirement #1: Cleanly split headline (`小心大灰狼！`) and subtitle (`小红帽插画特辑`),
        // free of connecting `-` or spaces!
        let parsed = item.parsedTitles
        headlineLabel.text = parsed.headline
        if let sub = parsed.subtitle, !sub.isEmpty {
            subtitleLabel.text = sub
            subtitleLabel.isHidden = false
            headlineLabel.numberOfLines = 2
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
            headlineLabel.numberOfLines = 2
        }

        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        if TranslationService.shared.canTranslate {
            let expectedID = item.id
            if !parsed.headline.isEmpty {
                var completedSync = false
                let handle = TranslationService.shared.translate(
                    text: parsed.headline,
                    priority: .high,
                    debounceMs: 180
                ) { [weak self] result in
                    completedSync = true
                    guard let self, self.representedId == expectedID else { return }
                    self.headlineTranslationHandle = nil
                    if case .translated(let out, let fromCache) = result, out != parsed.headline {
                        TranslationRevealAnimator.applyMagicSweep(to: self.headlineLabel, newText: out, animated: !fromCache)
                    }
                }
                if !completedSync {
                    headlineTranslationHandle = handle
                }
            }
            if let sub = parsed.subtitle, !sub.isEmpty {
                var completedSync = false
                let handle = TranslationService.shared.translate(
                    text: sub,
                    priority: .high,
                    debounceMs: 180
                ) { [weak self] result in
                    completedSync = true
                    guard let self, self.representedId == expectedID else { return }
                    self.subtitleTranslationHandle = nil
                    if case .translated(let out, let fromCache) = result, out != sub {
                        TranslationRevealAnimator.applyMagicSweep(to: self.subtitleLabel, newText: out, animated: !fromCache)
                    }
                }
                if !completedSync {
                    subtitleTranslationHandle = handle
                }
            }
        }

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

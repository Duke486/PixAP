import PixAPCore
import UIKit

// MARK: - Native Pixivision Issue List ("更多" from Home Spotlight)

final class SpotlightListViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout {

    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    private let refreshControl = UIRefreshControl()

    private var articles: [SpotlightItem] = []
    private var nextUrl: String?
    private var isLoadingMore = false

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
        title = "亮点特辑"
        view.backgroundColor = .pixapGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "xmark"),
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
        )
        navigationController?.enableSystemEdgeSwipeBack()

        let isPad = UIDevice.current.isPadOrMac
        flowLayout.minimumLineSpacing = isPad ? 14 : 12
        flowLayout.minimumInteritemSpacing = isPad ? 14 : 10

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

        reloadList()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.enableSystemEdgeSwipeBack()
    }

    @objc private func reloadList() {
        Task { @MainActor [weak self] in
            let snapshot = await NativeCoreService.shared.fetchSpotlightList(nextUrl: nil)
            guard let self else { return }
            self.refreshControl.endRefreshing()
            guard let snapshot else { return }
            self.nextUrl = snapshot.nextUrl
            if !snapshot.articles.isEmpty {
                self.articles = snapshot.articles
                self.collectionView.reloadData()
            }
        }
    }

    private func loadMoreIfNeeded() {
        guard !isLoadingMore, let next = nextUrl, !next.isEmpty else { return }
        isLoadingMore = true
        Task { @MainActor [weak self] in
            let snapshot = await NativeCoreService.shared.fetchSpotlightList(nextUrl: next)
            guard let self else { return }
            self.isLoadingMore = false
            guard let snapshot else { return }
            self.nextUrl = snapshot.nextUrl
            if !snapshot.articles.isEmpty {
                self.articles.append(contentsOf: snapshot.articles)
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
        let hPad: CGFloat = UIDevice.current.isPadOrMac ? 16 : 12
        return UIEdgeInsets(top: 12, left: hPad, bottom: 28, right: hPad)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let isPad = UIDevice.current.isPadOrMac
        let hPad: CGFloat = isPad ? 16 : 12
        let gap: CGFloat = isPad ? 14 : 10
        // Requirement #6: This popup ALWAYS displays 2 columns!
        let cols: CGFloat = 2
        let totalW = max(260, collectionView.bounds.width - hPad * 2)
        let w = floor((totalW - (cols - 1) * gap) / cols)
        let coverH = round(w * 0.56)
        let textAreaH: CGFloat = isPad ? 92 : 96
        return CGSize(width: w, height: coverH + textAreaH)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard articles.indices.contains(indexPath.item) else { return }
        let article = articles[indexPath.item]
        let reader = SpotlightArticleViewController(spotlight: article)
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
    private let categoryBadge = UILabel()
    private let metaLabel = UILabel()
    private let headlineLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var coverHeightConstraint: NSLayoutConstraint!
    private var token: UUID?
    private var representedId: Int?

    var transitionImageView: UIImageView { coverView }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.8
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor
        contentView.clipsToBounds = true

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = .tertiarySystemFill
        coverView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverView)

        categoryBadge.font = .systemFont(ofSize: 10.5, weight: .bold)
        categoryBadge.textColor = .white
        categoryBadge.backgroundColor = .systemBlue
        categoryBadge.layer.cornerRadius = 9
        categoryBadge.layer.cornerCurve = .continuous
        categoryBadge.clipsToBounds = true
        categoryBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(categoryBadge)

        metaLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        metaLabel.textColor = .systemBlue
        metaLabel.numberOfLines = 1
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        headlineLabel.font = .systemFont(ofSize: 14.5, weight: .bold)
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

            categoryBadge.topAnchor.constraint(equalTo: coverView.topAnchor, constant: 8),
            categoryBadge.leadingAnchor.constraint(equalTo: coverView.leadingAnchor, constant: 8),
            categoryBadge.heightAnchor.constraint(equalToConstant: 20),

            metaLabel.topAnchor.constraint(equalTo: coverView.bottomAnchor, constant: 8),
            metaLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 11),
            metaLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -11),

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
        contentView.layer.borderColor = style.accentColor.withAlphaComponent(0.26).cgColor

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
                headlineTranslationHandle = TranslationService.shared.translate(
                    text: parsed.headline,
                    priority: .high,
                    debounceMs: 180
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
                    debounceMs: 180
                ) { [weak self] result in
                    guard let self, self.representedId == expectedID else { return }
                    if case .translated(let out, let fromCache) = result, out != sub {
                        TranslationRevealAnimator.applyMagicSweep(to: self.subtitleLabel, newText: out, animated: !fromCache)
                    }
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

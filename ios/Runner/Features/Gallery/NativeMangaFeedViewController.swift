import Flutter
import UIKit

/// Pure UIKit Recommended Manga feed replacing Flutter `RecomMangaPage`.
///
/// Reuses `WaterfallLayout`, `ArtworkGridCell`, `NsfwStarMaskView`, AI translation,
/// and full native iOS Zoom Transitions (`ArtworkZoomSourceProviding`) to/from
/// `ArtworkPagerViewController`.
final class NativeMangaFeedViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    private struct MangaFeedResponse: Decodable {
        let artworks: [ArtworkCardItem]
        let nextUrl: String?
        let config: FeedDisplayConfig?
        let error: String?
    }

    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private var artworks: [ArtworkCardItem] = []
    private var nextUrl: String?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var isLoading = false
    private weak var activePager: ArtworkPagerViewController?

    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let titleGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let titleLabel = UILabel()

    private let waterfall = WaterfallLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(messenger:)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        waterfall.delegate = self
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

        buildTopBar()
        buildStatusViews()

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        applyLayoutMetrics()
        syncNsfwModeFromDefaults()
        fetch(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        syncNsfwModeFromDefaults()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyLayoutMetrics()
    }

    private func buildTopBar() {
        topBar.backgroundColor = .clear
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        var backCfg = UIButton.Configuration.glass()
        backCfg.cornerStyle = .capsule
        backCfg.image = UIImage(
            systemName: "chevron.backward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        backCfg.baseForegroundColor = .label
        backCfg.contentInsets = .zero
        backButton.configuration = backCfg
        backButton.accessibilityLabel = "返回"
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)
        topBar.addSubview(backButton)

        titleGlass.cornerConfiguration = .capsule()
        titleGlass.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "漫画"
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleGlass.contentView.addSubview(titleLabel)
        topBar.addSubview(titleGlass)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 40),
            backButton.heightAnchor.constraint(equalToConstant: 40),

            titleGlass.centerXAnchor.constraint(equalTo: topBar.centerXAnchor),
            titleGlass.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            titleGlass.heightAnchor.constraint(equalToConstant: 38),

            titleLabel.leadingAnchor.constraint(equalTo: titleGlass.contentView.leadingAnchor, constant: 18),
            titleLabel.trailingAnchor.constraint(equalTo: titleGlass.contentView.trailingAnchor, constant: -18),
            titleLabel.centerYAnchor.constraint(equalTo: titleGlass.contentView.centerYAnchor),
        ])
    }

    private func buildStatusViews() {
        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.text = "暂无推荐漫画"
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private func applyLayoutMetrics() {
        let pad = UIDevice.current.userInterfaceIdiom == .pad && view.bounds.width >= 600
        let side: CGFloat = pad ? 16 : 12
        waterfall.columnSpacing = pad ? 14 : 10
        waterfall.rowSpacing = pad ? 14 : 10
        waterfall.sectionInsets = UIEdgeInsets(top: 10, left: side, bottom: 20, right: side)
        let topInset: CGFloat = 56
        if abs(collectionView.contentInset.top - topInset) > 0.5 {
            collectionView.contentInset.top = topInset
            collectionView.verticalScrollIndicatorInsets.top = topInset
        }
    }

    private func syncNsfwModeFromDefaults() {
        guard let saved = UserDefaults.standard.string(forKey: "flutter.nsfw_display_mode"),
              ["show", "mask", "replace"].contains(saved),
              saved != config.effectiveNsfwMode else { return }
        config = FeedDisplayConfig(
            columns: config.columns,
            pureImageMode: config.pureImageMode,
            showAIBadge: config.showAIBadge,
            nsfwMode: saved
        )
        collectionView.reloadData()
    }

    @objc private func handleClose() {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleRefresh() {
        fetch(reset: true)
    }

    private func fetch(reset: Bool) {
        if !reset && (isLoading || nextUrl == nil) { return }
        isLoading = true
        if reset && artworks.isEmpty {
            loadingIndicator.startAnimating()
            emptyLabel.isHidden = true
        }
        var args: [String: Any] = [:]
        if !reset, let nextUrl { args["nextUrl"] = nextUrl }
        channel.invokeMethod("fetchRecommendedManga", arguments: args) { [weak self] raw in
            guard let self else { return }
            self.isLoading = false
            self.loadingIndicator.stopAnimating()
            self.refreshControl.endRefreshing()
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(MangaFeedResponse.self, from: data) else {
                self.emptyLabel.isHidden = !self.artworks.isEmpty
                return
            }
            if let cfg = decoded.config {
                let liveNsfw = UserDefaults.standard.string(forKey: "flutter.nsfw_display_mode")
                let resolvedNsfw = (liveNsfw != nil && ["show", "mask", "replace"].contains(liveNsfw!))
                    ? liveNsfw
                    : cfg.nsfwMode
                self.config = FeedDisplayConfig(
                    columns: cfg.columns,
                    pureImageMode: cfg.pureImageMode,
                    showAIBadge: cfg.showAIBadge,
                    nsfwMode: resolvedNsfw
                )
            }
            self.nextUrl = decoded.nextUrl
            if reset {
                self.artworks = decoded.artworks
            } else {
                let seen = Set(self.artworks.map(\.id))
                self.artworks.append(contentsOf: decoded.artworks.filter { !seen.contains($0.id) })
            }
            self.emptyLabel.isHidden = !self.artworks.isEmpty
            self.collectionView.reloadData()
            self.waterfall.invalidateLayout()
            self.activePager?.updateItems(self.artworks)
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        artworks.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
            for: indexPath
        )
        if let artworkCell = cell as? ArtworkGridCell, artworks.indices.contains(indexPath.item) {
            let item = artworks[indexPath.item]
            artworkCell.configure(with: item, config: config) { [weak self] in
                self?.toggleBookmark(at: indexPath.item)
            }
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard artworks.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: artworks,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
            messenger: messenger,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        if remaining < 600 { fetch(reset: false) }
    }

    private func toggleBookmark(at index: Int) {
        guard artworks.indices.contains(index) else { return }
        let current = artworks[index]
        let updated = ArtworkCardItem(
            id: current.id,
            title: current.title,
            authorName: current.authorName,
            authorId: current.authorId,
            imagePath: current.imagePath,
            imageUrl: current.imageUrl,
            width: current.width,
            height: current.height,
            pageCount: current.pageCount,
            isBookmarked: !current.isBookmarked,
            isAI: current.isAI,
            isUgoira: current.isUgoira,
            isMuted: current.isMuted,
            isNsfw: current.isNsfw,
            tags: current.tags
        )
        artworks[index] = updated
        if let cell = collectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? ArtworkGridCell {
            cell.configure(with: updated, config: config) { [weak self] in
                self?.toggleBookmark(at: index)
            }
        }
        channel.invokeMethod("bookmark", arguments: ["id": current.id, "private": false])
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard artworks.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        max(1, config.columns)
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = artworks.firstIndex(where: { $0.id == id }) else { return nil }
        let path = IndexPath(item: idx, section: 0)
        if let cell = collectionView.cellForItem(at: path) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: path) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        fetch(reset: false)
    }
}

import Flutter
import UIKit

/// Native ranking feed.
///
/// The Dart side owns the ranking data, while this controller renders it with
/// the shared waterfall layout and glass header. All user intents are forwarded
/// back over `pixez/rankingFeed`:
///
/// - inbound `update`: full snapshot (`titles`, `selectedIndex`,
///   `dateMenuTitle`, `editModesMenuTitle`, `artworks`, `config`)
/// - inbound `scrollToTop`: animated return to the first card
/// - outbound `refresh`, `loadMore`, `selectMode`, `pickDate`, `editModes`,
///   `openArtwork`, `toggleBookmark`, `save`, `bookmark`, `muteWork`,
///   `muteAuthor`, `muteTag`
final class RankingViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding {

    // MARK: - Channel payload

    private struct FeedPayload: Decodable {
        let titles: [String]
        let selectedIndex: Int
        let dateMenuTitle: String
        let editModesMenuTitle: String
        let artworks: [ArtworkCardItem]
        let config: FeedDisplayConfig
    }

    // MARK: - State

    private let messenger: FlutterBinaryMessenger
    let channel: FlutterMethodChannel
    private weak var activePager: ArtworkPagerViewController?

    private let headerBar = RankingHeaderBar()
    private let waterfallLayout = WaterfallLayout()
    private let refreshControl = UIRefreshControl()
    private lazy var collectionView = UICollectionView(
        frame: .zero,
        collectionViewLayout: waterfallLayout
    )

    private var items: [ArtworkCardItem] = []
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var loadMoreArmed = true
    private(set) var hasContent = false
    var onContentReady: (() -> Void)?

    /// Extra leading space reserved by the floating iPad navigation rail.
    ///
    /// The header bar is pinned to the safe-area guide, which already absorbs
    /// this inset, so `leadingContentInset` is deliberately kept at zero: adding
    /// the rail again would double-indent the capsule on iPad.
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            additionalSafeAreaInsets.left = railInset
            headerBar.leadingContentInset = 0
            applyRailLayoutInsets()
        }
    }

    private func applyRailLayoutInsets() {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let side: CGFloat = pad ? 16 : 12
        waterfallLayout.columnSpacing = pad ? 14 : 10
        waterfallLayout.rowSpacing = pad ? 14 : 10
        waterfallLayout.sectionInsets = UIEdgeInsets(top: 10, left: side + railInset, bottom: 16, right: side)
        waterfallLayout.invalidateLayout()
    }

    // MARK: - Init

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        channel = FlutterMethodChannel(name: "pixez/rankingFeed", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else {
                result(FlutterMethodNotImplemented)
                return
            }
            handle(call, result: result)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(messenger:)")
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        view.accessibilityIdentifier = "ranking-feed"
        buildCollectionView()
        buildHeaderBar()
    }

    private func buildCollectionView() {
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = max(1, config.columns)
        applyRailLayoutInsets()

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .automatic
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            ArtworkGridCell.self,
            forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier
        )
        // Leave room for the floating header while letting cards slide beneath it.
        collectionView.contentInset.top = RankingHeaderBar.preferredHeight + 4

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        collectionView.topEdgeEffect.style = .soft
        collectionView.bottomEdgeEffect.style = .soft
        setContentScrollView(collectionView, for: .all)

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func buildHeaderBar() {
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.accessibilityIdentifier = "ranking-header"
        headerBar.onSelectIndex = { [weak self] index in
            self?.channel.invokeMethod("selectMode", arguments: index)
        }
        headerBar.onPickDate = { [weak self] in
            self?.channel.invokeMethod("pickDate", arguments: nil)
        }
        headerBar.onEditModes = { [weak self] in
            self?.channel.invokeMethod("editModes", arguments: nil)
        }

        view.addSubview(headerBar)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: safe.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            headerBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            headerBar.heightAnchor.constraint(equalToConstant: RankingHeaderBar.preferredHeight)
        ])
    }

    // MARK: - Channel

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "update":
            guard let arguments = call.arguments as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: arguments),
                  let payload = try? JSONDecoder().decode(FeedPayload.self, from: data) else {
                result(FlutterError(
                    code: "invalid_ranking_feed",
                    message: "Expected titles, selectedIndex, menus, artworks and config",
                    details: nil
                ))
                return
            }
            apply(payload)
            result(nil)
        case "scrollToTop":
            scrollToTop()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func apply(_ payload: FeedPayload) {
        items = payload.artworks
        config = payload.config
        loadMoreArmed = true

        headerBar.configure(
            titles: payload.titles,
            selectedIndex: payload.selectedIndex,
            dateMenuTitle: payload.dateMenuTitle,
            editModesMenuTitle: payload.editModesMenuTitle
        )

        waterfallLayout.defaultColumns = max(1, payload.config.columns)
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.reloadData()
        refreshControl.endRefreshing()
        if !hasContent {
            hasContent = true
            onContentReady?()
        }
        activePager?.updateItems(items)
    }

    private func scrollToTop() {
        let top = CGPoint(x: 0, y: -collectionView.adjustedContentInset.top)
        collectionView.setContentOffset(top, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    @objc private func handleRefresh() {
        loadMoreArmed = true
        channel.invokeMethod("refresh", arguments: nil)
    }

    // MARK: - UICollectionViewDataSource

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
            for: indexPath
        )
        guard let artworkCell = cell as? ArtworkGridCell, items.indices.contains(indexPath.item) else {
            return cell
        }
        let item = items[indexPath.item]
        artworkCell.configure(with: item, config: config) { [weak self] in
            self?.channel.invokeMethod("toggleBookmark", arguments: item.id)
        }
        return artworkCell
    }

    // MARK: - UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard items.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: items,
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

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let itemIndex = items.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: itemIndex, section: 0)
        if let cell = collectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        guard loadMoreArmed, !items.isEmpty else { return }
        loadMoreArmed = false
        channel.invokeMethod("loadMore", arguments: nil)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard items.indices.contains(indexPath.item) else { return nil }
        let item = items[indexPath.item]
        return ArtworkGridCell.contextMenuConfiguration(
            for: item,
            onSave: { [weak self] in
                self?.channel.invokeMethod("save", arguments: item.id)
            },
            onBookmark: { [weak self] privateBookmark in
                self?.channel.invokeMethod(
                    "bookmark",
                    arguments: ["id": item.id, "private": privateBookmark]
                )
            },
            onMuteWork: { [weak self] in
                self?.channel.invokeMethod("muteWork", arguments: item.id)
            },
            onMuteAuthor: { [weak self] in
                self?.channel.invokeMethod("muteAuthor", arguments: item.authorId)
            },
            onMuteTag: { [weak self] tag in
                self?.channel.invokeMethod("muteTag", arguments: tag)
            }
        )
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, loadMoreArmed, !items.isEmpty else { return }
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        guard remaining < 600 else { return }
        loadMoreArmed = false
        channel.invokeMethod("loadMore", arguments: nil)
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(
        _ layout: WaterfallLayout,
        heightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat {
        guard items.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(
            for: items[indexPath.item],
            width: width,
            pureImageMode: config.pureImageMode
        )
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        max(1, config.columns)
    }
}

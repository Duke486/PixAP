import Foundation
import PixAPCore
import UIKit

/// Native home feed powered directly by `PixAPCore` (`NativeCoreService.shared`):
/// spotlight carousel + recommended artists strip + masonry artwork waterfall.
/// ZERO `Flutter` dependency.
final class HomeFeedViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding {

    // MARK: - Models

    private enum FeedSection: Int, CaseIterable {
        case highlights
        case artworks
    }

    private struct UpdatePayload: Codable {
        let spotlights: [SpotlightItem]?
        let users: [RecommendedUserItem]?
        let artworks: [ArtworkCardItem]?
        let config: FeedDisplayConfig?
        let spotlightTitle: String?
        let moreTitle: String?
        let recommendTitle: String?
    }

    private static let baseSectionInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
    private static let loadMoreThreshold = 6

    // MARK: - Stored properties

    private let waterfallLayout: WaterfallLayout
    private let collectionView: UICollectionView
    private let refreshControl = UIRefreshControl()
    private weak var activePager: ArtworkPagerViewController?

    private var spotlights: [SpotlightItem] = []
    private var users: [RecommendedUserItem] = []
    private var artworks: [ArtworkCardItem] = []
    private var nextUrl: String?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var spotlightTitle = "亮点"
    private var moreTitle = "更多"
    private var recommendTitle = "为你推荐"
    private var isWaitingForLoadMore = false
    private var isFetching = false
    private var didApplyInitialOffset = false

    /// Extra leading inset used by the iPad floating glass rail. The content
    /// avoids it while the grouped background still reaches the screen edge.
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue, isViewLoaded else { return }
            additionalSafeAreaInsets.left = railInset
            applyContentInsets()
        }
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private(set) var hasContent = false
    var onContentReady: (() -> Void)?

    // MARK: - Lifecycle

    init() {
        let layout = WaterfallLayout()
        waterfallLayout = layout
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(nibName: nil, bundle: nil)
        restoreSnapshotIfAvailable()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        additionalSafeAreaInsets.left = railInset
        configureCollectionView()
        applyContentInsets()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange), name: .pixapMuteDidChange, object: nil)
        fetchFeed(reset: true)
    }

    @objc private func handleCoreStateDidChange() {
        fetchFeed(reset: true)
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            collectionView.reloadData()
        } else {
            pendingTranslationReload = true
        }
    }

    private var pendingTranslationReload = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if pendingTranslationReload {
            pendingTranslationReload = false
            collectionView.reloadData()
        }
        // Keep navigation/tab bars observing this scroll view so the native
        // iPhone tab bar minimizes and re-expands in sync with the feed.
        setContentScrollView(collectionView, for: .all)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyContentInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyContentInsets()

        // With `.never` adjustment the scroll view keeps a zero offset until it
        // is told otherwise, so place the first row below the top safe area.
        guard !didApplyInitialOffset else { return }
        let insets = collectionView.adjustedContentInset
        guard insets.top > 0 || insets.bottom > 0 else { return }
        didApplyInitialOffset = true
        collectionView.contentOffset = CGPoint(x: -insets.left, y: -insets.top)
    }

    // MARK: - Setup

    private func configureCollectionView() {
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = max(1, config.columns)
        waterfallLayout.columnSpacing = isPad ? 14 : 10
        waterfallLayout.rowSpacing = isPad ? 14 : 10
        waterfallLayout.sectionInsets = Self.baseSectionInsets

        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.alwaysBounceHorizontal = false
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        collectionView.topEdgeEffect.isHidden = true
        collectionView.bottomEdgeEffect.style = .soft

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        collectionView.register(
            ArtworkGridCell.self,
            forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier
        )
        collectionView.register(
            SpotlightCarouselCell.self,
            forCellWithReuseIdentifier: SpotlightCarouselCell.reuseIdentifier
        )
        collectionView.register(
            RecommendedUserStripCell.self,
            forCellWithReuseIdentifier: RecommendedUserStripCell.reuseIdentifier
        )

        view.addSubview(collectionView)

        // Bars observe the feed on every edge, so the iPhone tab bar can
        // minimize while the waterfall scrolls.
        setContentScrollView(collectionView, for: .all)
    }

    /// Applies the current safe area (which already includes `railInset`) to
    /// the scroll view's content inset and to the waterfall's horizontal
    /// padding. The collection view itself stays full-bleed so the grouped
    /// background runs edge to edge.
    private func applyContentInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        let contentInsets = UIEdgeInsets(top: safe.top, left: 0, bottom: safe.bottom, right: 0)
        if collectionView.contentInset != contentInsets {
            collectionView.contentInset = contentInsets
        }
        let systemRight = max(0, safe.right - additional.right)
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(
            top: safe.top,
            left: 0,
            bottom: safe.bottom,
            right: systemRight
        )

        // `railInset` is measured from the physical screen edge, so it already
        // includes the system safe area. Avoid double-counting it.
        let systemLeft = max(0, safe.left - additional.left)
        var sectionInsets = Self.baseSectionInsets
        sectionInsets.left += max(systemLeft, additional.left)
        sectionInsets.right += systemRight
        if waterfallLayout.sectionInsets != sectionInsets {
            waterfallLayout.sectionInsets = sectionInsets
            waterfallLayout.invalidateLayout()
            for cell in collectionView.visibleCells {
                if let spot = cell as? SpotlightCarouselCell {
                    spot.updateHorizontalMargins(leading: sectionInsets.left, trailing: sectionInsets.right)
                } else if let strip = cell as? RecommendedUserStripCell {
                    strip.updateHorizontalMargins(leading: sectionInsets.left, trailing: sectionInsets.right)
                }
            }
        }
    }

    // MARK: - Data Fetching (Pure Swift `PixAPCore`)

    func fetchFeed(reset: Bool) {
        if reset {
            isFetching = true
            isWaitingForLoadMore = false
        } else {
            guard !isFetching, !isWaitingForLoadMore, let cursor = nextUrl, !cursor.isEmpty else { return }
            isWaitingForLoadMore = true
            isFetching = true
        }
        let cursor = reset ? nil : nextUrl
        Task { [weak self] in
            guard let self else { return }
            do {
                let snap = try await NativeCoreService.shared.fetchHomeFeed(nextURL: cursor)
                await MainActor.run {
                    self.isFetching = false
                    self.refreshControl.endRefreshing()
                    self.nextUrl = snap.nextUrl
                    let mergedArtworks: [ArtworkCardItem]
                    if reset {
                        mergedArtworks = snap.artworks
                    } else {
                        let existing = Set(self.artworks.map(\.id))
                        mergedArtworks = self.artworks + snap.artworks.filter { !existing.contains($0.id) }
                    }
                    let payload = UpdatePayload(
                        spotlights: reset ? snap.spotlights : self.spotlights,
                        users: reset ? snap.users : self.users,
                        artworks: mergedArtworks,
                        config: snap.config,
                        spotlightTitle: snap.spotlightTitle,
                        moreTitle: snap.moreTitle,
                        recommendTitle: snap.recommendTitle
                    )
                    if reset, !mergedArtworks.isEmpty, let encoded = try? JSONEncoder().encode(payload),
                       let obj = try? JSONSerialization.jsonObject(with: encoded) {
                        NativeFeedDiskCache.saveJSONObject(obj, slot: "home")
                    }
                    self.applyDecodedPayload(payload, fromCache: false)
                }
            } catch {
                await MainActor.run {
                    self.isFetching = false
                    self.isWaitingForLoadMore = false
                    self.refreshControl.endRefreshing()
                }
            }
        }
    }

    private func restoreSnapshotIfAvailable() {
        guard let data = NativeFeedDiskCache.loadData(slot: "home"),
              let payload = try? JSONDecoder().decode(UpdatePayload.self, from: data),
              !(payload.artworks ?? []).isEmpty else {
            return
        }
        applyDecodedPayload(payload, fromCache: true)
    }

    private func applyDecodedPayload(_ payload: UpdatePayload, fromCache: Bool) {
        let oldArtworkIDs = artworks.map(\.id)
        let hadPreviousItems = !oldArtworkIDs.isEmpty

        spotlights = payload.spotlights ?? []
        users = payload.users ?? []
        artworks = payload.artworks ?? []
        if let newConfig = payload.config {
            config = newConfig
        }
        spotlightTitle = payload.spotlightTitle ?? "亮点"
        moreTitle = payload.moreTitle ?? "更多"
        recommendTitle = payload.recommendTitle ?? "为你推荐"

        waterfallLayout.defaultColumns = max(1, config.columns)
        waterfallLayout.columnSpacing = isPad ? 14 : 10
        waterfallLayout.rowSpacing = isPad ? 14 : 10

        isWaitingForLoadMore = false
        let newArtworkIDs = artworks.map(\.id)
        let isPaginationAppend = hadPreviousItems
            && newArtworkIDs.count > oldArtworkIDs.count
            && Array(newArtworkIDs.prefix(oldArtworkIDs.count)) == oldArtworkIDs

        if isViewLoaded {
            waterfallLayout.invalidateLayout()
            if !fromCache && hadPreviousItems && !isPaginationAppend && newArtworkIDs != oldArtworkIDs && collectionView.window != nil && !UIAccessibility.isReduceMotionEnabled {
                UIView.transition(
                    with: collectionView,
                    duration: 0.26,
                    options: [.transitionCrossDissolve, .allowUserInteraction]
                ) {
                    self.collectionView.reloadData()
                }
            } else {
                collectionView.reloadData()
            }
            applyContentInsets()
        }

        activePager?.updateItems(artworks)
        if !hasContent && !artworks.isEmpty {
            hasContent = true
            onContentReady?()
        }
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        let insets = collectionView.adjustedContentInset
        let offset = CGPoint(x: -insets.left, y: -insets.top)
        collectionView.setContentOffset(offset, animated: true)
    }

    @objc private func handleRefresh() {
        fetchFeed(reset: true)
    }

    private func toggleBookmark(id: Int, isPrivate: Bool) {
        if let idx = artworks.firstIndex(where: { $0.id == id }) {
            let old = artworks[idx]
            let nextState = isPrivate ? true : !old.isBookmarked
            artworks[idx] = ArtworkCardItem(
                id: old.id, title: old.title, authorName: old.authorName, authorId: old.authorId,
                imagePath: old.imagePath, imageUrl: old.imageUrl, width: old.width, height: old.height,
                pageCount: old.pageCount, isBookmarked: nextState, isAI: old.isAI, isUgoira: old.isUgoira,
                isMuted: old.isMuted, isNsfw: old.isNsfw, tags: old.tags
            )
            collectionView.reloadItems(at: [IndexPath(item: idx, section: FeedSection.artworks.rawValue)])
        }
        NativeCoreService.shared.invokeMethod("bookmark", arguments: ["id": id, "private": isPrivate])
    }

    // MARK: - UICollectionViewDataSource

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        FeedSection.allCases.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        guard let feedSection = FeedSection(rawValue: section) else { return 0 }
        switch feedSection {
        case .highlights:
            return (spotlights.isEmpty ? 0 : 1) + (users.isEmpty ? 0 : 1)
        case .artworks:
            return artworks.count
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let feedSection = FeedSection(rawValue: indexPath.section) else {
            return UICollectionViewCell()
        }
        switch feedSection {
        case .highlights:
            return makeHighlightCell(at: indexPath)
        case .artworks:
            guard artworks.indices.contains(indexPath.item) else {
                return UICollectionViewCell()
            }
            let item = artworks[indexPath.item]
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
                for: indexPath
            ) as! ArtworkGridCell
            cell.configure(with: item, config: config) { [weak self] in
                self?.toggleBookmark(id: item.id, isPrivate: false)
            }
            return cell
        }
    }

    private func makeHighlightCell(at indexPath: IndexPath) -> UICollectionViewCell {
        let leadPad = waterfallLayout.sectionInsets.left
        let trailPad = waterfallLayout.sectionInsets.right
        if !spotlights.isEmpty, indexPath.item == 0 {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SpotlightCarouselCell.reuseIdentifier,
                for: indexPath
            ) as! SpotlightCarouselCell
            cell.updateHorizontalMargins(leading: leadPad, trailing: trailPad)
            cell.configure(spotlights: spotlights, title: spotlightTitle, moreTitle: moreTitle)
            cell.onOpenMore = { [weak self] in
                guard let self else { return }
                let listVC = SpotlightListViewController(initialArticles: self.spotlights)
                let nav = UINavigationController(rootViewController: listVC)
                if self.isPad {
                    // Requirement #6: Slightly narrower iPad Spotlight "更多" modal sheet, always 2 columns.
                    nav.modalPresentationStyle = .formSheet
                    nav.preferredContentSize = CGSize(width: 620, height: 700)
                } else {
                    nav.modalPresentationStyle = .pageSheet
                }
                self.present(nav, animated: true)
            }
            cell.onSelectSpotlight = { [weak self] spotlight, sourceView in
                guard let self else { return }
                let reader = SpotlightArticleViewController(spotlight: spotlight)
                reader.modalPresentationStyle = .fullScreen
                if let sourceView {
                    let options = UIViewController.Transition.ZoomOptions()
                    reader.preferredTransition = .zoom(options: options) { [weak sourceView] _ in
                        sourceView
                    }
                }
                self.present(reader, animated: true)
            }
            return cell
        }

        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: RecommendedUserStripCell.reuseIdentifier,
            for: indexPath
        ) as! RecommendedUserStripCell
        cell.updateHorizontalMargins(leading: leadPad, trailing: trailPad)
        cell.configure(users: users, title: recommendTitle)
        cell.onSelectUser = { [weak self] user in
            guard let self else { return }
            let profileVC = UserProfileViewController(
                userId: user.id,
                initialName: user.name,
                initialAvatarPath: user.avatarPath,
                initialAvatarUrl: user.avatarUrl
            )
            let nav = UINavigationController(rootViewController: profileVC)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .overFullScreen
            nav.modalPresentationCapturesStatusBarAppearance = true
            self.present(nav, animated: true)
        }
        return cell
    }

    // MARK: - UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard FeedSection(rawValue: indexPath.section) == .artworks,
              artworks.indices.contains(indexPath.item) else {
            return
        }
        let pager = ArtworkPagerViewController(
            items: artworks,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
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
        guard let itemIndex = artworks.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: itemIndex, section: FeedSection.artworks.rawValue)
        if let cell = collectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        fetchFeed(reset: false)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard FeedSection(rawValue: indexPath.section) == .artworks,
              artworks.indices.contains(indexPath.item) else {
            return nil
        }
        let item = artworks[indexPath.item]
        return ArtworkGridCell.contextMenuConfiguration(
            for: item,
            onSave: {
                NativeCoreService.shared.invokeMethod("save", arguments: ["id": item.id, "page": 0])
            },
            onBookmark: { [weak self] isPrivate in
                self?.toggleBookmark(id: item.id, isPrivate: isPrivate)
            },
            onMuteWork: { [weak self] in
                NativeCoreService.shared.invokeMethod("muteWork", arguments: item.id) { _ in
                    self?.artworks.removeAll { $0.id == item.id }
                    self?.collectionView.reloadData()
                }
            },
            onMuteAuthor: { [weak self] in
                NativeCoreService.shared.invokeMethod("muteAuthor", arguments: item.authorId) { _ in
                    self?.artworks.removeAll { $0.authorId == item.authorId }
                    self?.collectionView.reloadData()
                }
            },
            onMuteTag: { tag in
                NativeCoreService.shared.invokeMethod("muteTag", arguments: tag)
            }
        )
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        guard FeedSection(rawValue: indexPath.section) == .artworks,
              !isWaitingForLoadMore,
              !artworks.isEmpty else {
            return
        }
        let threshold = max(artworks.count - Self.loadMoreThreshold, 0)
        guard indexPath.item >= threshold else { return }
        fetchFeed(reset: false)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(
        _ layout: WaterfallLayout,
        heightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat {
        guard let feedSection = FeedSection(rawValue: indexPath.section) else {
            return max(1, width * 1.25)
        }
        switch feedSection {
        case .highlights:
            if !spotlights.isEmpty, indexPath.item == 0 {
                return SpotlightCarouselCell.preferredHeight(isPad: isPad)
            }
            return RecommendedUserStripCell.preferredHeight
        case .artworks:
            guard artworks.indices.contains(indexPath.item) else {
                return max(1, width * 1.25)
            }
            return ArtworkGridCell.preferredHeight(
                for: artworks[indexPath.item],
                width: width,
                pureImageMode: config.pureImageMode
            )
        }
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        guard let feedSection = FeedSection(rawValue: section) else { return 0 }
        return feedSection == .highlights ? 1 : 0
    }

    func waterfallLayout(_ layout: WaterfallLayout, spansFullWidthInSection section: Int) -> Bool {
        FeedSection(rawValue: section) == .highlights
    }
}

// MARK: - Spotlight header

/// Compact horizontal spotlight carousel with a title / "more" bar.
private final class SpotlightCarouselCell: UICollectionViewCell,
    UICollectionViewDataSource,
    UICollectionViewDelegate {

    static let reuseIdentifier = "SpotlightCarouselCell"

    private static let topInset: CGFloat = 2
    private static let titleHeight: CGFloat = 32
    private static let gap: CGFloat = 6
    private static let bottomInset: CGFloat = 2

    static func preferredHeight(isPad: Bool) -> CGFloat {
        topInset + titleHeight + gap + cardHeight(isPad: isPad) + bottomInset
    }

    private static func cardHeight(isPad: Bool) -> CGFloat {
        isPad ? 168 : 144
    }

    private static func cardWidth(isPad: Bool) -> CGFloat {
        isPad ? 276 : 236
    }

    var onOpenMore: (() -> Void)?
    var onSelectSpotlight: ((SpotlightItem, UIView?) -> Void)?

    private let titleLabel = UILabel()
    private let moreButton = UIButton(type: .system)
    private let carouselLayout = UICollectionViewFlowLayout()
    private lazy var carousel = UICollectionView(frame: .zero, collectionViewLayout: carouselLayout)
    private var spotlights: [SpotlightItem] = []
    private var titleLeadingConstraint: NSLayoutConstraint?
    private var moreTrailingConstraint: NSLayoutConstraint?

    func updateHorizontalMargins(leading: CGFloat, trailing: CGFloat) {
        titleLeadingConstraint?.constant = leading
        moreTrailingConstraint?.constant = -trailing
        let targetInset = UIEdgeInsets(top: 0, left: leading, bottom: 0, right: trailing)
        if carouselLayout.sectionInset != targetInset {
            carouselLayout.sectionInset = targetInset
            carouselLayout.invalidateLayout()
        }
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
        onOpenMore = nil
        onSelectSpotlight = nil
        spotlights = []
        carousel.reloadData()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        carouselLayout.minimumLineSpacing = pad ? 14 : 10
        let headerHeight = Self.topInset + Self.titleHeight + Self.gap + Self.bottomInset
        let cardHeight = max(1, contentView.bounds.height - headerHeight)
        let size = CGSize(width: Self.cardWidth(isPad: pad), height: cardHeight)
        if carouselLayout.itemSize != size {
            carouselLayout.itemSize = size
        }
    }

    func configure(spotlights: [SpotlightItem], title: String, moreTitle: String) {
        self.spotlights = spotlights
        titleLabel.text = title
        var configuration = moreButton.configuration
        configuration?.title = moreTitle
        moreButton.configuration = configuration
        carousel.reloadData()
        carousel.setContentOffset(.zero, animated: false)
    }

    private func buildView() {
        contentView.backgroundColor = .clear

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFontMetrics(forTextStyle: .title2)
            .scaledFont(for: .systemFont(ofSize: 24, weight: .bold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        var moreConfiguration = UIButton.Configuration.filled()
        moreConfiguration.cornerStyle = .capsule
        moreConfiguration.baseBackgroundColor = .tertiarySystemFill
        moreConfiguration.baseForegroundColor = .secondaryLabel
        moreConfiguration.image = UIImage(
            systemName: "chevron.forward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        )
        moreConfiguration.imagePlacement = .trailing
        moreConfiguration.imagePadding = 3
        moreConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 9)
        moreConfiguration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 13, weight: .medium)
            return outgoing
        }
        moreButton.configuration = moreConfiguration
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        moreButton.addTarget(self, action: #selector(handleMore), for: .touchUpInside)

        carouselLayout.scrollDirection = .horizontal
        carouselLayout.minimumLineSpacing = 10
        carouselLayout.minimumInteritemSpacing = 0
        carouselLayout.sectionInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 4)

        carousel.translatesAutoresizingMaskIntoConstraints = false
        carousel.backgroundColor = .clear
        carousel.showsHorizontalScrollIndicator = false
        carousel.alwaysBounceHorizontal = true
        carousel.contentInsetAdjustmentBehavior = .never
        carousel.dataSource = self
        carousel.delegate = self
        carousel.register(
            SpotlightCardCell.self,
            forCellWithReuseIdentifier: SpotlightCardCell.reuseIdentifier
        )

        contentView.addSubview(titleLabel)
        contentView.addSubview(moreButton)
        contentView.addSubview(carousel)

        let titleLead = titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12)
        let moreTrail = moreButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12)
        titleLeadingConstraint = titleLead
        moreTrailingConstraint = moreTrail

        NSLayoutConstraint.activate([
            titleLead,
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.topInset),
            titleLabel.heightAnchor.constraint(equalToConstant: Self.titleHeight),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: moreButton.leadingAnchor, constant: -8),

            moreTrail,
            moreButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            carousel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            carousel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            carousel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: Self.gap),
            carousel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.bottomInset)
        ])
    }

    @objc private func handleMore() {
        onOpenMore?()
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        spotlights.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: SpotlightCardCell.reuseIdentifier,
            for: indexPath
        ) as! SpotlightCardCell
        cell.configure(with: spotlights[indexPath.item])
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard spotlights.indices.contains(indexPath.item) else { return }
        let sourceView = collectionView.cellForItem(at: indexPath)?.contentView
        onSelectSpotlight?(spotlights[indexPath.item], sourceView)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? SpotlightCardCell)?.cancelTranslation()
    }
}

/// Rounded spotlight card showing the thumbnail with a legible title overlay.
private final class SpotlightCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightCardCell"

    private let imageView = UIImageView()
    private let captionGradientView = UIImageView()
    private let textStack = UIStackView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var imageToken: UUID?
    private var headlineTranslationHandle: TranslationHandle?
    private var subtitleTranslationHandle: TranslationHandle?
    private var representedItem: SpotlightItem?

    /// Static, softly fading scrim rendered once into a bitmap. Preferring a
    /// rendered gradient over a live blur keeps the caption crisp and avoids
    /// the hard cut-off line a backdrop blur leaves behind.
    private static let captionGradientImage: UIImage = {
        let size = CGSize(width: 1, height: 148)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cgContext = context.cgContext
            let colors = [
                UIColor.black.withAlphaComponent(0).cgColor,
                UIColor.black.withAlphaComponent(0.32).cgColor,
                UIColor.black.withAlphaComponent(0.80).cgColor
            ] as CFArray
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0.0, 0.42, 1.0]
            ) else { return }
            cgContext.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: size.height),
                options: []
            )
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
        cancelTranslation()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        representedItem = nil
        imageView.image = nil
        titleLabel.text = nil
        subtitleLabel.text = nil
        subtitleLabel.isHidden = true
    }

    func cancelTranslation() {
        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: titleLabel)
        TranslationRevealAnimator.cancelAnimations(on: subtitleLabel)
    }

    func configure(with item: SpotlightItem) {
        representedItem = item
        let parsed = item.parsedTitles
        titleLabel.text = parsed.headline
        if let sub = parsed.subtitle, !sub.isEmpty {
            subtitleLabel.text = sub
            subtitleLabel.isHidden = false
            accessibilityLabel = "\(parsed.headline)，\(sub)"
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
            accessibilityLabel = parsed.headline
        }

        cancelTranslation()
        if TranslationService.shared.canTranslate {
            if !parsed.headline.isEmpty {
                headlineTranslationHandle = TranslationService.shared.translate(
                    text: parsed.headline,
                    priority: .high,
                    debounceMs: 180
                ) { [weak self] result in
                    guard let self, self.representedItem == item else { return }
                    if case .translated(let out, let fromCache) = result, out != parsed.headline {
                        TranslationRevealAnimator.applyMagicSweep(to: self.titleLabel, newText: out, animated: !fromCache)
                    }
                }
            }
            if let sub = parsed.subtitle, !sub.isEmpty {
                subtitleTranslationHandle = TranslationService.shared.translate(
                    text: sub,
                    priority: .high,
                    debounceMs: 180
                ) { [weak self] result in
                    guard let self, self.representedItem == item else { return }
                    if case .translated(let out, let fromCache) = result, out != sub {
                        TranslationRevealAnimator.applyMagicSweep(to: self.subtitleLabel, newText: out, animated: !fromCache)
                    }
                }
            }
        }

        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: item.thumbnailPath, url: item.thumbnailUrl) {
            imageView.setArtworkImage(cached, animated: false)
            return
        }
        imageView.image = nil
        imageView.alpha = 0
        imageToken = NativeArtworkImageLoader.shared.loadImage(
            path: item.thumbnailPath,
            url: item.thumbnailUrl
        ) { [weak self] image in
            guard let self, self.representedItem == item, let image else { return }
            self.imageView.setArtworkImage(image, animated: true)
        }
    }

    private func buildView() {
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.clipsToBounds = true
        contentView.layer.cornerRadius = UIDevice.current.userInterfaceIdiom == .pad ? 18 : 16
        contentView.layer.cornerCurve = .continuous

        isAccessibilityElement = true
        accessibilityTraits = .button

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFill
        imageView.backgroundColor = .tertiarySystemFill
        contentView.addSubview(imageView)

        captionGradientView.translatesAutoresizingMaskIntoConstraints = false
        captionGradientView.image = Self.captionGradientImage
        captionGradientView.contentMode = .scaleToFill
        captionGradientView.isUserInteractionEnabled = false
        contentView.addSubview(captionGradientView)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        subtitleLabel.textColor = UIColor.white.withAlphaComponent(0.86)
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleLabel)
        contentView.addSubview(textStack)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            captionGradientView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            captionGradientView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            captionGradientView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            captionGradientView.heightAnchor.constraint(equalTo: contentView.heightAnchor, multiplier: 0.68),

            textStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            textStack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 12)
        ])
    }
}

// MARK: - Recommended author strip

/// Compact row with the recommendation title on the leading edge and a
/// horizontally scrolling list of circular author avatars.
private final class RecommendedUserStripCell: UICollectionViewCell {
    static let reuseIdentifier = "RecommendedUserStripCell"
    static let preferredHeight: CGFloat = 56

    var onSelectUser: ((RecommendedUserItem) -> Void)?

    private let titleLabel = UILabel()
    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
    private var users: [RecommendedUserItem] = []
    private var avatarTokens: [UUID] = []
    private var titleLeadingConstraint: NSLayoutConstraint?

    func updateHorizontalMargins(leading: CGFloat, trailing: CGFloat) {
        titleLeadingConstraint?.constant = leading
        let targetInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: trailing)
        if scrollView.contentInset != targetInset {
            scrollView.contentInset = targetInset
        }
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
        onSelectUser = nil
        users = []
        titleLabel.text = nil
        rebuildUsers()
    }

    func configure(users: [RecommendedUserItem], title: String) {
        self.users = users
        titleLabel.text = title
        rebuildUsers()
    }

    private func buildView() {
        contentView.backgroundColor = .clear

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFontMetrics(forTextStyle: .title2)
            .scaledFont(for: .systemFont(ofSize: 22, weight: .bold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInsetAdjustmentBehavior = .never

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .fill
        stackView.distribution = .fill
        stackView.spacing = 8

        scrollView.addSubview(stackView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(scrollView)

        let titleLead = titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12)
        titleLeadingConstraint = titleLead

        NSLayoutConstraint.activate([
            titleLead,
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 104),

            scrollView.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: 38),

            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
    }

    private func rebuildUsers() {
        avatarTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        avatarTokens.removeAll()

        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for (index, user) in users.enumerated() {
            stackView.addArrangedSubview(makeUserItem(user, index: index))
        }
        scrollView.setContentOffset(.zero, animated: false)
    }

    private func makeUserItem(_ user: RecommendedUserItem, index: Int) -> UIView {
        let container = UIControl()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.tag = index
        container.isAccessibilityElement = true
        container.accessibilityLabel = user.name
        container.accessibilityTraits = .button
        container.addTarget(self, action: #selector(handleUserTap(_:)), for: .touchUpInside)

        let avatarView = UIImageView()
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .center
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.image = UIImage(systemName: "person.fill")
        avatarView.layer.cornerRadius = 19
        avatarView.layer.cornerCurve = .continuous
        avatarView.clipsToBounds = true

        container.addSubview(avatarView)

        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 38),

            avatarView.widthAnchor.constraint(equalToConstant: 38),
            avatarView.heightAnchor.constraint(equalToConstant: 38),
            avatarView.topAnchor.constraint(equalTo: container.topAnchor),
            avatarView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            avatarView.centerXAnchor.constraint(equalTo: container.centerXAnchor)
        ])

        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: user.avatarPath, url: user.avatarUrl) {
            avatarView.image = cached
            avatarView.tintColor = nil
            avatarView.contentMode = .scaleAspectFill
        } else if let token = NativeArtworkImageLoader.shared.loadImage(
            path: user.avatarPath,
            url: user.avatarUrl,
            completion: { [weak avatarView] image in
                guard let avatarView, let image else { return }
                UIView.transition(
                    with: avatarView,
                    duration: 0.22,
                    options: [.transitionCrossDissolve, .allowUserInteraction],
                    animations: {
                        avatarView.image = image
                        avatarView.tintColor = nil
                        avatarView.contentMode = .scaleAspectFill
                    },
                    completion: nil
                )
            }
        ) {
            avatarTokens.append(token)
        }

        return container
    }

    @objc private func handleUserTap(_ sender: UIControl) {
        guard users.indices.contains(sender.tag) else { return }
        onSelectUser?(users[sender.tag])
    }
}

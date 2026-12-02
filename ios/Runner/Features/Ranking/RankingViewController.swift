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
        let allModeKeys: [String]?
        let allModeTitles: [String]?
        let activeModeKeys: [String]?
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
    private var allModeKeys: [String] = []
    private var allModeTitles: [String] = []
    private var activeModeKeys: [String] = []
    private var editModesTitle = "重选榜单"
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
        restoreSnapshotIfAvailable()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(messenger:)")
    }

    // MARK: - Lifecycle

    private var pendingTranslationReload = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        view.accessibilityIdentifier = "ranking-feed"
        buildCollectionView()
        buildHeaderBar()
        if let pending = cachedInitialPayload {
            cachedInitialPayload = nil
            apply(pending, fromCache: true)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationStateDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationCacheDidClear,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if pendingTranslationReload {
            pendingTranslationReload = false
            collectionView.reloadData()
        }
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            collectionView.reloadData()
        } else {
            pendingTranslationReload = true
        }
    }

    private var cachedInitialPayload: FeedPayload?

    private func restoreSnapshotIfAvailable() {
        guard let data = NativeFeedDiskCache.loadData(slot: "ranking"),
              let payload = try? JSONDecoder().decode(FeedPayload.self, from: data),
              !payload.artworks.isEmpty else {
            return
        }
        items = payload.artworks
        config = payload.config
        hasContent = true
        cachedInitialPayload = payload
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
            self?.presentModeEditor()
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
            if !payload.artworks.isEmpty {
                NativeFeedDiskCache.saveJSONObject(arguments, slot: "ranking")
            }
            apply(payload, fromCache: false)
            result(nil)
        case "scrollToTop":
            scrollToTop()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func apply(_ payload: FeedPayload, fromCache: Bool) {
        let oldIDs = items.map(\.id)
        let hadPrevious = !oldIDs.isEmpty

        items = payload.artworks
        config = payload.config
        if let keys = payload.allModeKeys, let labels = payload.allModeTitles, keys.count == labels.count {
            allModeKeys = keys
            allModeTitles = labels
        }
        if let active = payload.activeModeKeys {
            activeModeKeys = active
        }
        editModesTitle = payload.editModesMenuTitle
        loadMoreArmed = true

        guard isViewLoaded else {
            cachedInitialPayload = payload
            if !hasContent && !items.isEmpty {
                hasContent = true
                onContentReady?()
            }
            return
        }

        headerBar.configure(
            titles: payload.titles,
            selectedIndex: payload.selectedIndex,
            dateMenuTitle: payload.dateMenuTitle,
            editModesMenuTitle: payload.editModesMenuTitle
        )

        let newIDs = items.map(\.id)
        let isAppend = hadPrevious && newIDs.count > oldIDs.count && Array(newIDs.prefix(oldIDs.count)) == oldIDs

        waterfallLayout.defaultColumns = max(1, payload.config.columns)
        collectionView.collectionViewLayout.invalidateLayout()
        if !fromCache && hadPrevious && !isAppend && newIDs != oldIDs && collectionView.window != nil && !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(
                with: collectionView,
                duration: 0.25,
                options: [.transitionCrossDissolve, .allowUserInteraction]
            ) {
                self.collectionView.reloadData()
            }
        } else {
            collectionView.reloadData()
        }
        refreshControl.endRefreshing()
        if !hasContent && !items.isEmpty {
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

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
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

    private func presentWhenMenuCleared(_ vc: UIViewController, attemptsLeft: Int = 18) {
        var presenter: UIViewController = self
        while let p = presenter.presentedViewController {
            let typeName = String(describing: type(of: p))
            if p.isBeingDismissed || typeName.hasPrefix("_UIContextMenu") || typeName.contains("ContextMenu") {
                if attemptsLeft > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                        self?.presentWhenMenuCleared(vc, attemptsLeft: attemptsLeft - 1)
                    }
                }
                return
            }
            presenter = p
        }
        presenter.present(vc, animated: true)
    }

    private func presentModeEditor() {
        guard !allModeKeys.isEmpty, allModeKeys.count == allModeTitles.count else {
            channel.invokeMethod("editModes", arguments: nil)
            return
        }
        // Requirement #16: Present as a rock-solid native formSheet/pageSheet modal
        // once `UIMenu` finishes dismissing so it never collides with context-menu dismissal!
        let editor = RankModeSelectionController(
            title: editModesTitle,
            modeKeys: allModeKeys,
            modeTitles: allModeTitles,
            selectedKeys: Set(activeModeKeys)
        ) { [weak self] chosen in
            guard let self, !chosen.isEmpty else { return }
            self.activeModeKeys = chosen
            self.channel.invokeMethod("saveModes", arguments: chosen)
        }
        editor.configureSheetIfNeeded()
        presentWhenMenuCleared(editor)
    }
}

// MARK: - Native Sheet Ranking Mode Reselection

private final class RankModeSelectionController: UIViewController {
    private let headerTitle: String
    private let modeKeys: [String]
    private let modeTitles: [String]
    private var selected: Set<String>
    private let onSave: ([String]) -> Void

    private var pillButtons: [UIButton] = []

    init(
        title: String,
        modeKeys: [String],
        modeTitles: [String],
        selectedKeys: Set<String>,
        onSave: @escaping ([String]) -> Void
    ) {
        self.headerTitle = title.isEmpty ? "选择排行分类" : title
        self.modeKeys = modeKeys
        self.modeTitles = modeTitles
        self.selected = selectedKeys
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
        let rowCount = max(1, (modeKeys.count + 2) / 3)
        let targetH = CGFloat(92 + rowCount * 52)
        if UIDevice.current.userInterfaceIdiom == .pad {
            modalPresentationStyle = .formSheet
            preferredContentSize = CGSize(width: 460, height: targetH)
        } else {
            modalPresentationStyle = .pageSheet
            preferredContentSize = CGSize(width: 392, height: targetH + 16)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configureSheetIfNeeded() {
        let rowCount = max(1, (modeKeys.count + 2) / 3)
        let targetH = CGFloat(108 + rowCount * 52)
        if let sheet = sheetPresentationController {
            sheet.detents = [
                .custom(identifier: .init("rankModesDetent")) { _ in targetH }
            ]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 28
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        buildContent(in: view, inset: 20)
    }

    private func buildContent(in host: UIView, inset: CGFloat) {
        let topRow = UIView()
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let cancelBtn = UIButton(type: .system)
        cancelBtn.setTitle("取消", for: .normal)
        cancelBtn.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        cancelBtn.setTitleColor(.secondaryLabel, for: .normal)
        cancelBtn.addTarget(self, action: #selector(handleCancel), for: .touchUpInside)
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = UILabel()
        titleLbl.text = headerTitle
        titleLbl.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLbl.textColor = .label
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        let saveBtn = UIButton(type: .system)
        var saveCfg = UIButton.Configuration.prominentGlass()
        saveCfg.cornerStyle = .capsule
        saveCfg.baseBackgroundColor = .systemBlue
        saveCfg.baseForegroundColor = .white
        saveCfg.title = "完成"
        saveCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
        saveBtn.configuration = saveCfg
        saveBtn.addTarget(self, action: #selector(handleSave), for: .touchUpInside)
        saveBtn.translatesAutoresizingMaskIntoConstraints = false

        topRow.addSubview(cancelBtn)
        topRow.addSubview(titleLbl)
        topRow.addSubview(saveBtn)

        let gridStack = UIStackView()
        gridStack.axis = .vertical
        gridStack.spacing = 10
        gridStack.translatesAutoresizingMaskIntoConstraints = false

        let cols = 3
        var idx = 0
        while idx < modeKeys.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 10
            row.translatesAutoresizingMaskIntoConstraints = false
            row.heightAnchor.constraint(equalToConstant: 42).isActive = true

            for offset in 0..<cols {
                let i = idx + offset
                if i < modeKeys.count {
                    let btn = UIButton(type: .system)
                    btn.tag = i
                    btn.addTarget(self, action: #selector(toggleMode(_:)), for: .touchUpInside)
                    pillButtons.append(btn)
                    row.addArrangedSubview(btn)
                } else {
                    row.addArrangedSubview(UIView())
                }
            }
            gridStack.addArrangedSubview(row)
            idx += cols
        }
        refreshPillStyles()

        host.addSubview(topRow)
        host.addSubview(gridStack)

        let safe = host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topRow.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
            topRow.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: inset),
            topRow.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -inset),
            topRow.heightAnchor.constraint(equalToConstant: 38),

            cancelBtn.leadingAnchor.constraint(equalTo: topRow.leadingAnchor),
            cancelBtn.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            titleLbl.centerXAnchor.constraint(equalTo: topRow.centerXAnchor),
            titleLbl.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            saveBtn.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            saveBtn.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),

            gridStack.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 18),
            gridStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: inset),
            gridStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -inset),
            gridStack.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor, constant: -inset),
        ])
    }

    private func refreshPillStyles() {
        for btn in pillButtons {
            let key = modeKeys[btn.tag]
            let isOn = selected.contains(key)
            var cfg = UIButton.Configuration.filled()
            cfg.cornerStyle = .capsule
            cfg.baseBackgroundColor = isOn ? .systemBlue : UIColor.secondarySystemFill.withAlphaComponent(0.85)
            cfg.baseForegroundColor = isOn ? .white : .label
            cfg.title = modeTitles[btn.tag]
            cfg.titleLineBreakMode = .byTruncatingTail
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 14, weight: isOn ? .semibold : .medium)
                return out
            }
            btn.configuration = cfg
        }
    }

    @objc private func toggleMode(_ sender: UIButton) {
        let key = modeKeys[sender.tag]
        if selected.contains(key) {
            guard selected.count > 1 else { return }
            selected.remove(key)
        } else {
            selected.insert(key)
        }
        UISelectionFeedbackGenerator().selectionChanged()
        refreshPillStyles()
    }

    @objc private func handleCancel() {
        dismissAnimated(completion: nil)
    }

    @objc private func handleSave() {
        let ordered = modeKeys.filter { selected.contains($0) }
        dismissAnimated { [onSave] in
            onSave(ordered)
        }
    }

    private func dismissAnimated(completion: (() -> Void)?) {
        dismiss(animated: true, completion: completion)
    }
}

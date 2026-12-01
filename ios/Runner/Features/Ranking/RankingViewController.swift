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
        if let keys = payload.allModeKeys, let labels = payload.allModeTitles, keys.count == labels.count {
            allModeKeys = keys
            allModeTitles = labels
        }
        if let active = payload.activeModeKeys {
            activeModeKeys = active
        }
        editModesTitle = payload.editModesMenuTitle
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

    private func presentModeEditor() {
        guard !allModeKeys.isEmpty, allModeKeys.count == allModeTitles.count else {
            channel.invokeMethod("editModes", arguments: nil)
            return
        }
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let usePopover = isPad && headerBar.menuAnchorView.window != nil
        let editor = RankModeSelectionController(
            title: editModesTitle,
            modeKeys: allModeKeys,
            modeTitles: allModeTitles,
            selectedKeys: Set(activeModeKeys),
            isPopover: usePopover
        ) { [weak self] chosen in
            guard let self, !chosen.isEmpty else { return }
            self.activeModeKeys = chosen
            self.channel.invokeMethod("saveModes", arguments: chosen)
        }
        if usePopover, let pop = editor.popoverPresentationController {
            pop.sourceView = headerBar.menuAnchorView
            pop.sourceRect = headerBar.menuAnchorView.bounds
            pop.permittedArrowDirections = [.up, .any]
        }
        present(editor, animated: true)
    }
}

// MARK: - Liquid Glass Ranking Mode Reselection Sheet

private final class RankModeSelectionController: UIViewController {
    private let headerTitle: String
    private let modeKeys: [String]
    private let modeTitles: [String]
    private var selected: Set<String>
    private let isPopoverMode: Bool
    private let onSave: ([String]) -> Void

    private let backdropView = UIView()
    private let glassCard = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private var pillButtons: [UIButton] = []

    init(
        title: String,
        modeKeys: [String],
        modeTitles: [String],
        selectedKeys: Set<String>,
        isPopover: Bool,
        onSave: @escaping ([String]) -> Void
    ) {
        self.headerTitle = title.isEmpty ? "选择排行分类" : title
        self.modeKeys = modeKeys
        self.modeTitles = modeTitles
        self.selected = selectedKeys
        self.isPopoverMode = isPopover
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
        if isPopover {
            modalPresentationStyle = .popover
            preferredContentSize = CGSize(width: 360, height: 340)
        } else {
            modalPresentationStyle = .overFullScreen
            modalTransitionStyle = .crossDissolve
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        if isPopoverMode {
            buildContent(in: view, inset: 16)
            return
        }

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.24)
        backdropView.alpha = 0
        backdropView.frame = view.bounds
        backdropView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdropView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleCancel)))
        view.addSubview(backdropView)

        glassCard.cornerConfiguration = .corners(radius: 28)
        glassCard.layer.shadowColor = UIColor.black.cgColor
        glassCard.layer.shadowOpacity = 0.22
        glassCard.layer.shadowRadius = 26
        glassCard.layer.shadowOffset = CGSize(width: 0, height: 10)
        glassCard.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(glassCard)

        buildContent(in: glassCard.contentView, inset: 18)

        let safe = view.safeAreaLayoutGuide
        if UIDevice.current.userInterfaceIdiom == .pad {
            NSLayoutConstraint.activate([
                glassCard.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                glassCard.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
                glassCard.widthAnchor.constraint(equalToConstant: 380),
            ])
            glassCard.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            glassCard.alpha = 0
        } else {
            NSLayoutConstraint.activate([
                glassCard.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
                glassCard.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
                glassCard.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -10),
            ])
            glassCard.transform = CGAffineTransform(translationX: 0, y: 80)
            glassCard.alpha = 0
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !isPopoverMode else { return }
        UIView.animate(springDuration: 0.34, bounce: 0.14) {
            self.backdropView.alpha = 1
            self.glassCard.alpha = 1
            self.glassCard.transform = .identity
        }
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
        titleLbl.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLbl.textColor = .label
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        let saveBtn = UIButton(type: .system)
        var saveCfg = UIButton.Configuration.prominentGlass()
        saveCfg.cornerStyle = .capsule
        saveCfg.baseBackgroundColor = .systemBlue
        saveCfg.baseForegroundColor = .white
        saveCfg.title = "完成"
        saveCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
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
            row.spacing = 8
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

        NSLayoutConstraint.activate([
            topRow.topAnchor.constraint(equalTo: host.topAnchor, constant: inset),
            topRow.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: inset),
            topRow.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -inset),
            topRow.heightAnchor.constraint(equalToConstant: 36),

            cancelBtn.leadingAnchor.constraint(equalTo: topRow.leadingAnchor),
            cancelBtn.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            titleLbl.centerXAnchor.constraint(equalTo: topRow.centerXAnchor),
            titleLbl.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            saveBtn.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            saveBtn.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),

            gridStack.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 16),
            gridStack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: inset),
            gridStack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -inset),
            gridStack.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -inset),
        ])
    }

    private func refreshPillStyles() {
        for btn in pillButtons {
            let key = modeKeys[btn.tag]
            let isOn = selected.contains(key)
            var cfg = UIButton.Configuration.filled()
            cfg.cornerStyle = .capsule
            cfg.baseBackgroundColor = isOn ? .systemBlue : .secondarySystemFill
            cfg.baseForegroundColor = isOn ? .white : .label
            cfg.title = modeTitles[btn.tag]
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 6, bottom: 10, trailing: 6)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 13.5, weight: isOn ? .semibold : .medium)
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
        if isPopoverMode {
            dismiss(animated: true, completion: completion)
        } else {
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            UIView.animate(springDuration: 0.24, bounce: 0) {
                self.backdropView.alpha = 0
                self.glassCard.alpha = 0
                self.glassCard.transform = isPad
                    ? CGAffineTransform(scaleX: 0.94, y: 0.94)
                    : CGAffineTransform(translationX: 0, y: 80)
            } completion: { _ in
                self.dismiss(animated: false, completion: completion)
            }
        }
    }
}

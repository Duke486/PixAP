import Foundation
import PixAPCore
import UIKit

/// Pure-Swift native search screen powered directly by `PixAPCore` (`NativeCoreService.shared`).
/// ZERO `Flutter` dependency.
///
/// - Requirement #11: Proper pull-to-refresh with smooth minimum spinner duration
///   so pulling down at the top reliably triggers trending-tag refresh instead of
///   snapping back immediately.
/// - Requirement #12: Camera button opens the completely rewritten native
///   `ReverseImageSearchViewController` (with responsive iPhone & iPad split UI).
/// - Requirement #18: On iPhone, hides the empty 44pt collapsed `UINavigationBar`
///   slot and uses a native Liquid Glass search capsule that glides cleanly to
///   `safeArea.top + 4pt` (flush near the top edge of the screen) as you scroll down.
final class SearchViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    UITableViewDataSource,
    UITableViewDelegate,
    UITextFieldDelegate
{
    init() {
        super.init(nibName: nil, bundle: nil)
        restoreSnapshotIfAvailable()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init()")
    }

    deinit {
        autocompleteTask?.cancel()
        refreshTimeout?.cancel()
        endRefreshWorkItem?.cancel()
        suggestionTranslationHandles.values.forEach { $0.cancel() }
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Snapshot & Suggestion Models

    private struct SearchUpdate: Codable {
        let title: String?
        let placeholder: String?
        let trendTags: [TrendTagItem]?
        let history: [String]?
        let suggestions: [SearchSuggestionItem]?
        let historyTitle: String?
        let clearHistoryTitle: String?
        let idArtworkLabel: String?
        let idArtistLabel: String?
        let idPixivisionLabel: String?
        let photosTitle: String?
        let filesTitle: String?
    }

    struct SearchSuggestionItem: Codable, Hashable {
        let tag: String
        let translatedName: String?

        init(tag: String, translatedName: String?) {
            self.tag = tag
            self.translatedName = translatedName
        }

        private enum CodingKeys: String, CodingKey {
            case tag
            case translatedName
        }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(),
               let legacyTag = try? single.decode(String.self) {
                self.tag = legacyTag
                self.translatedName = nil
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.tag = try container.decode(String.self, forKey: .tag)
            self.translatedName = try container.decodeIfPresent(String.self, forKey: .translatedName)
        }
    }

    private var autocompleteTask: Task<Void, Never>?

    private enum SearchSection: Equatable {
        case directLink
        case idEntries
        case history
        case suggestions
    }

    private enum DirectLinkEntry: Equatable {
        case target(PixivLinkTarget, candidateURL: String)
        case shortLink(String)
    }

    private var pageTitle = "搜索"
    private var placeholderText = "搜索"
    private var trendTags: [TrendTagItem] = []
    private var history: [String] = []
    private var suggestions: [SearchSuggestionItem] = []
    private var suggestionCache: [String: [SearchSuggestionItem]] = [:]
    private var aiTranslatedSuggestions: [String: String] = [:]
    private var suggestionTranslationHandles: [String: TranslationHandle] = [:]
    private var historyTitle = "搜索历史"
    private var clearHistoryTitle = "清除"
    private var idArtworkLabel = "作品 ID"
    private var idArtistLabel = "画师 ID"
    private var idNovelLabel = "小说 ID"
    private var idPixivisionLabel = "Pixivision ID"
    private var photosTitle = "相册"
    private var filesTitle = "文件"

    private var sections: [SearchSection] = []
    private var currentQuery = ""
    private var lastNotifiedQuery: String?
    // 用户决策：搜索栏粘贴 Pixiv 链接后自动识别并立即跳转至对应页面；手打输入时不中途劫持，改为回车直达并在联想顶部显示直达链接行。
    private var lastAutoNavigatedURL: String?
    private var lastAutoNavigatedAt: CFTimeInterval = 0
    private var pendingLinkPasteAutoJump = false
    private var refreshStartedAt: CFTimeInterval = 0
    private var refreshTimeout: DispatchWorkItem?
    private var endRefreshWorkItem: DispatchWorkItem?
    private var didApplyInitialOffset = false
    private var isSearching = false
    private(set) var hasContent = false
    var onContentReady: (() -> Void)?

    // MARK: - Views

    private let waterfall = WaterfallLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)
    private let refreshControl = UIRefreshControl()
    private let errorStateView = NativeErrorStateView()
    private lazy var tableView = UITableView(frame: .zero, style: isPad ? .plain : .insetGrouped)

    // Unified Liquid Glass search bar (iPhone top-gliding capsule & iPad centered floating capsule)
    private let phoneTitleLabel = UILabel()
    private let searchRowContainer = UIView()
    private let searchCapsule = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let searchField = PasteDetectingTextField()
    private let cameraButton = UIButton(type: .system)
    private let phoneCancelButton = UIButton(type: .system)

    // Constraints animated on scroll & search focus (iPhone)
    private var phoneTitleTopConstraint: NSLayoutConstraint?
    private var searchRowTopConstraint: NSLayoutConstraint?
    private var phoneCancelWidthConstraint: NSLayoutConstraint?
    private var phoneCancelLeadingConstraint: NSLayoutConstraint?

    // iPad popover backdrop & dropdown card
    private let padDismissBackdrop = UIControl()
    private let padPopoverCard = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private var padTableHeightConstraint: NSLayoutConstraint?
    private var padPopoverVisible = false

    private var isPad: Bool {
        UIDevice.current.isPadOrMac
    }

    // iPhone scroll collapse geometry
    private static let phoneTitleExpandedTop: CGFloat = 6
    private static let phoneCapsuleExpandedTop: CGFloat = 50
    private static let phoneCapsuleCollapsedTop: CGFloat = 4
    private static let phoneHeaderTotalHeight: CGFloat = 104
    private static let padHeaderTotalHeight: CGFloat = 68

    /// iPad shell sets this so content clears the floating glass navigation rail.
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: railInset, bottom: 0, right: 0)
            applyContentInsets()
        }
    }

    // MARK: - Lifecycle

    private var pendingTranslationReload = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        idNovelLabel = PixAPL10n.text("novel_id", language: PixAPRuntime.shared.settings.language, fallback: "小说 ID")
        buildSearchChrome()
        buildViews()
        applyContentInsets()
        if let cached = cachedInitialUpdate {
            cachedInitialUpdate = nil
            apply(cached, fromCache: true)
        }
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationStateDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationCacheDidClear,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleCoreStateDidChange(_:)),
            name: .pixapSettingsDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleCoreStateDidChange(_:)),
            name: .pixapAccountDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleCoreStateDidChange(_:)),
            name: .pixapMuteDidChange,
            object: nil
        )
        fetchLanding()
    }

    private var pendingCoreRefetch = false

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if notification.name == .pixapAccountDidChange {
            clearAutocompleteCaches()
        } else if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.contains(.language) {
                clearAutocompleteCaches()
            }
            if category.requiresLayoutRefresh && !category.requiresFeedRefetch {
                if isPixAPActivelyVisible {
                    collectionView.reloadData()
                } else {
                    pendingTranslationReload = true
                }
                return
            }
            guard category.requiresFeedRefetch else { return }
        }
        if isPixAPActivelyVisible {
            pendingCoreRefetch = false
            fetchLanding()
        } else {
            pendingCoreRefetch = true
        }
    }

    private func clearAutocompleteCaches() {
        autocompleteTask?.cancel()
        autocompleteTask = nil
        suggestionCache.removeAll()
        aiTranslatedSuggestions.removeAll()
        cancelAllSuggestionTranslations()
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if !TranslationService.shared.canTranslate {
            suggestionTranslationHandles.values.forEach { $0.cancel() }
            suggestionTranslationHandles.removeAll()
            aiTranslatedSuggestions.removeAll()
        }
        if view.window != nil {
            reloadForTranslationChange()
        } else {
            pendingTranslationReload = true
        }
    }

    private func reloadForTranslationChange() {
        collectionView.reloadData()
        tableView.reloadData()
    }

    private var cachedInitialUpdate: SearchUpdate?

    private func restoreSnapshotIfAvailable() {
        guard let decoded = NativeFeedDiskCache.load(SearchUpdate.self, slot: "search"),
              !(decoded.trendTags ?? []).isEmpty else {
            return
        }
        trendTags = decoded.trendTags ?? []
        history = decoded.history ?? []
        hasContent = true
        cachedInitialUpdate = decoded
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Always hide UINavigationBar so neither iPhone nor iPad wastes 44pt
        // on an empty bar above the search capsule (Requirement #18).
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
        if pendingCoreRefetch {
            pendingCoreRefetch = false
            pendingTranslationReload = false
            fetchLanding()
        } else if pendingTranslationReload {
            pendingTranslationReload = false
            reloadForTranslationChange()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setContentScrollView(collectionView, for: .all)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyContentInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyContentInsets()
        if !didApplyInitialOffset {
            let topInset = collectionView.contentInset.top
            if topInset > 0 {
                didApplyInitialOffset = true
                collectionView.contentOffset = CGPoint(x: 0, y: -topInset)
            }
        }
        if !isPad {
            updatePhoneChromePosition()
            updatePhoneTableInsets()
        }
    }

    // MARK: - Search Chrome Setup

    private func buildSearchChrome() {
        if !isPad {
            phoneTitleLabel.text = pageTitle
            phoneTitleLabel.font = .systemFont(ofSize: 32, weight: .bold)
            phoneTitleLabel.textColor = .label
            phoneTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        }

        searchRowContainer.translatesAutoresizingMaskIntoConstraints = false
        searchRowContainer.backgroundColor = .clear

        searchCapsule.translatesAutoresizingMaskIntoConstraints = false
        searchCapsule.cornerConfiguration = .capsule()

        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        icon.tintColor = .secondaryLabel
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholder = placeholderText
        searchField.font = .preferredFont(forTextStyle: .body)
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.autocorrectionType = .no
        searchField.spellCheckingType = .no
        searchField.delegate = self
        searchField.addTarget(self, action: #selector(handleQueryChanged), for: .editingChanged)
        searchField.addTarget(self, action: #selector(handleEditingDidBegin), for: .editingDidBegin)

        configureCameraButton(cameraButton)
        cameraButton.translatesAutoresizingMaskIntoConstraints = false

        searchCapsule.contentView.addSubview(icon)
        searchCapsule.contentView.addSubview(searchField)
        searchCapsule.contentView.addSubview(cameraButton)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: searchCapsule.contentView.leadingAnchor, constant: 15),
            icon.centerYAnchor.constraint(equalTo: searchCapsule.contentView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),

            searchField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 9),
            searchField.trailingAnchor.constraint(equalTo: cameraButton.leadingAnchor, constant: -4),
            searchField.topAnchor.constraint(equalTo: searchCapsule.contentView.topAnchor),
            searchField.bottomAnchor.constraint(equalTo: searchCapsule.contentView.bottomAnchor),

            cameraButton.trailingAnchor.constraint(equalTo: searchCapsule.contentView.trailingAnchor, constant: -8),
            cameraButton.centerYAnchor.constraint(equalTo: searchCapsule.contentView.centerYAnchor),
            cameraButton.widthAnchor.constraint(equalToConstant: 36),
            cameraButton.heightAnchor.constraint(equalToConstant: 36),
        ])

        searchRowContainer.addSubview(searchCapsule)

        if !isPad {
            var cancelCfg = UIButton.Configuration.glass()
            cancelCfg.cornerStyle = .capsule
            cancelCfg.title = "取消"
            cancelCfg.baseForegroundColor = .label
            cancelCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            cancelCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 15, weight: .medium)
                return out
            }
            phoneCancelButton.configuration = cancelCfg
            phoneCancelButton.translatesAutoresizingMaskIntoConstraints = false
            phoneCancelButton.alpha = 0
            phoneCancelButton.isHidden = true
            phoneCancelButton.addTarget(self, action: #selector(dismissSearch), for: .touchUpInside)
            searchRowContainer.addSubview(phoneCancelButton)

            let cancelWidth = phoneCancelButton.widthAnchor.constraint(equalToConstant: 0)
            let cancelLead = phoneCancelButton.leadingAnchor.constraint(equalTo: searchCapsule.trailingAnchor, constant: 0)
            phoneCancelWidthConstraint = cancelWidth
            phoneCancelLeadingConstraint = cancelLead

            NSLayoutConstraint.activate([
                searchCapsule.leadingAnchor.constraint(equalTo: searchRowContainer.leadingAnchor),
                searchCapsule.topAnchor.constraint(equalTo: searchRowContainer.topAnchor),
                searchCapsule.bottomAnchor.constraint(equalTo: searchRowContainer.bottomAnchor),

                cancelLead,
                phoneCancelButton.trailingAnchor.constraint(equalTo: searchRowContainer.trailingAnchor),
                phoneCancelButton.centerYAnchor.constraint(equalTo: searchRowContainer.centerYAnchor),
                phoneCancelButton.heightAnchor.constraint(equalToConstant: 42),
                cancelWidth,
            ])
        } else {
            NSLayoutConstraint.activate([
                searchCapsule.leadingAnchor.constraint(equalTo: searchRowContainer.leadingAnchor),
                searchCapsule.trailingAnchor.constraint(equalTo: searchRowContainer.trailingAnchor),
                searchCapsule.topAnchor.constraint(equalTo: searchRowContainer.topAnchor),
                searchCapsule.bottomAnchor.constraint(equalTo: searchRowContainer.bottomAnchor),
            ])

            padDismissBackdrop.translatesAutoresizingMaskIntoConstraints = false
            padDismissBackdrop.backgroundColor = UIColor.black.withAlphaComponent(0.10)
            padDismissBackdrop.alpha = 0
            padDismissBackdrop.isHidden = true
            padDismissBackdrop.addTarget(self, action: #selector(dismissSearch), for: .touchUpInside)

            padPopoverCard.translatesAutoresizingMaskIntoConstraints = false
            padPopoverCard.cornerConfiguration = .corners(radius: 22)
            padPopoverCard.contentView.clipsToBounds = true
            padPopoverCard.contentView.layer.cornerRadius = 22
            padPopoverCard.contentView.layer.cornerCurve = .continuous
            padPopoverCard.alpha = 0
            padPopoverCard.isHidden = true
        }
    }

    private func configureCameraButton(_ button: UIButton) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: "camera.viewfinder",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        )
        config.baseForegroundColor = .secondaryLabel
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        button.configuration = config
        button.showsMenuAsPrimaryAction = true
        button.menu = makeImageSearchMenu()
        button.accessibilityLabel = "以图搜图"
        button.accessibilityIdentifier = "search-image-search"
    }

    private func makeImageSearchMenu() -> UIMenu {
        let photos = UIAction(
            title: photosTitle,
            image: UIImage(systemName: "photo.on.rectangle")
        ) { [weak self] _ in
            self?.presentReverseImageSearch(initialSource: .photos)
        }
        let files = UIAction(
            title: filesTitle,
            image: UIImage(systemName: "folder")
        ) { [weak self] _ in
            self?.presentReverseImageSearch(initialSource: .files)
        }
        let paste = UIAction(
            title: "从剪贴板粘贴",
            image: UIImage(systemName: "doc.on.clipboard")
        ) { [weak self] _ in
            self?.presentReverseImageSearch(initialSource: .pasteboard)
        }
        return UIMenu(title: "以图搜图", children: [photos, files, paste])
    }

    func presentReverseImageSearch(initialSource: ReverseImageSearchViewController.InitialSource) {
        PixAPHaptics.impact(.light)
        if isSearching {
            dismissSearch()
        }
        let vc = ReverseImageSearchViewController(initialSource: initialSource)
        let nav = UINavigationController(rootViewController: vc)
        nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
        if isPad {
            nav.modalPresentationStyle = .formSheet
            nav.preferredContentSize = CGSize(width: 860, height: 680)
        } else {
            nav.modalPresentationStyle = .pageSheet
            if let sheet = nav.sheetPresentationController {
                sheet.detents = [.large()]
                sheet.prefersGrabberVisible = true
            }
        }
        present(nav, animated: true)
    }

    private func buildViews() {
        waterfall.delegate = self
        let spacing: CGFloat = isPad ? 12 : 8
        waterfall.columnSpacing = spacing
        waterfall.rowSpacing = spacing
        waterfall.sectionInsets = UIEdgeInsets(top: 6, left: isPad ? 14 : 12, bottom: 20, right: isPad ? 14 : 12)

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.keyboardDismissMode = .onDrag
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.topEdgeEffect.isHidden = true
        collectionView.bottomEdgeEffect.style = .soft
        collectionView.register(
            TrendTagCell.self,
            forCellWithReuseIdentifier: TrendTagCell.reuseIdentifier
        )

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = isPad ? .clear : .pixapGroupedBackground
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = isPad ? 46 : UITableView.automaticDimension
        tableView.estimatedRowHeight = 46
        tableView.sectionHeaderTopPadding = 0
        tableView.keyboardDismissMode = .onDrag
        tableView.contentInsetAdjustmentBehavior = .never

        view.addSubview(collectionView)
        view.addSubview(errorStateView)
        setContentScrollView(collectionView, for: .all)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: isPad ? Self.padHeaderTotalHeight : Self.phoneHeaderTotalHeight),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
        if isPad {
            tableView.separatorInset = UIEdgeInsets(top: 0, left: 50, bottom: 0, right: 16)
            padPopoverCard.contentView.addSubview(tableView)
            view.addSubview(padDismissBackdrop)
            view.addSubview(padPopoverCard)
            view.addSubview(searchRowContainer)

            let preferredWidth = searchRowContainer.widthAnchor.constraint(equalToConstant: 520)
            preferredWidth.priority = .defaultHigh
            let dynamicTableHeight = tableView.heightAnchor.constraint(equalToConstant: 0)
            dynamicTableHeight.priority = .defaultHigh
            padTableHeightConstraint = dynamicTableHeight

            NSLayoutConstraint.activate([
                collectionView.topAnchor.constraint(equalTo: view.topAnchor),
                collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                searchRowContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
                searchRowContainer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                searchRowContainer.heightAnchor.constraint(equalToConstant: 48),
                preferredWidth,
                searchRowContainer.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),

                padDismissBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
                padDismissBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                padDismissBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                padDismissBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                padPopoverCard.topAnchor.constraint(equalTo: searchRowContainer.bottomAnchor, constant: 10),
                padPopoverCard.centerXAnchor.constraint(equalTo: searchRowContainer.centerXAnchor),
                padPopoverCard.widthAnchor.constraint(equalTo: searchRowContainer.widthAnchor),
                padPopoverCard.heightAnchor.constraint(lessThanOrEqualToConstant: 420),
                padPopoverCard.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -16),

                tableView.topAnchor.constraint(equalTo: padPopoverCard.contentView.topAnchor, constant: 6),
                tableView.leadingAnchor.constraint(equalTo: padPopoverCard.contentView.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: padPopoverCard.contentView.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: padPopoverCard.contentView.bottomAnchor, constant: -6),
                dynamicTableHeight,
            ])
        } else {
            tableView.isHidden = true
            tableView.alpha = 0
            view.addSubview(tableView)
            view.addSubview(phoneTitleLabel)
            view.addSubview(searchRowContainer)

            let titleTop = phoneTitleLabel.topAnchor.constraint(equalTo: safe.topAnchor, constant: Self.phoneTitleExpandedTop)
            let rowTop = searchRowContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: Self.phoneCapsuleExpandedTop)
            phoneTitleTopConstraint = titleTop
            searchRowTopConstraint = rowTop

            NSLayoutConstraint.activate([
                collectionView.topAnchor.constraint(equalTo: view.topAnchor),
                collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                tableView.topAnchor.constraint(equalTo: view.topAnchor),
                tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

                titleTop,
                phoneTitleLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
                phoneTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -16),

                rowTop,
                searchRowContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
                searchRowContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
                searchRowContainer.heightAnchor.constraint(equalToConstant: 44),
            ])
        }
    }

    private func applyContentInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        let headerH = isPad ? Self.padHeaderTotalHeight : Self.phoneHeaderTotalHeight
        let targetInset = UIEdgeInsets(top: safe.top + headerH, left: 0, bottom: safe.bottom + 12, right: 0)
        if collectionView.contentInset != targetInset {
            let wasAtTop = abs(collectionView.contentOffset.y + collectionView.contentInset.top) < 4
            collectionView.contentInset = targetInset
            if wasAtTop {
                collectionView.contentOffset = CGPoint(x: 0, y: -targetInset.top)
            }
        }
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(
            top: safe.top + (isPad ? Self.padHeaderTotalHeight : 54),
            left: 0,
            bottom: safe.bottom,
            right: 0
        )

        let systemLeft = max(0, safe.left - additional.left)
        let systemRight = max(0, safe.right - additional.right)
        let baseSide: CGFloat = isPad ? 14 : 12
        let sectionInsets = UIEdgeInsets(
            top: 6,
            left: baseSide + max(systemLeft, additional.left),
            bottom: 20,
            right: baseSide + systemRight
        )
        if waterfall.sectionInsets != sectionInsets {
            waterfall.sectionInsets = sectionInsets
            waterfall.invalidateLayout()
        }
    }

    /// Requirement #18: Glides the iPhone search capsule cleanly up to `safe.top + 4pt`
    /// as the user scrolls down, fading out the large "搜索" title with zero leftover gap.
    private func updatePhoneChromePosition() {
        guard !isPad else { return }
        if isSearching {
            phoneTitleLabel.alpha = 0
            phoneTitleTopConstraint?.constant = Self.phoneTitleExpandedTop - 44
            searchRowTopConstraint?.constant = Self.phoneCapsuleCollapsedTop
            return
        }
        let scrolled = collectionView.contentOffset.y + collectionView.contentInset.top
        let travel = Self.phoneCapsuleExpandedTop - Self.phoneCapsuleCollapsedTop // 46pt
        if scrolled <= 0 {
            // Pulling down for refresh: keep header moving naturally with the pull-down
            // so the refresh control appears cleanly above the grid.
            let pull = min(max(-scrolled, 0), 70)
            phoneTitleTopConstraint?.constant = Self.phoneTitleExpandedTop + pull * 0.45
            phoneTitleLabel.alpha = 1
            searchRowTopConstraint?.constant = Self.phoneCapsuleExpandedTop + pull * 0.45
        } else {
            let clamped = min(scrolled, travel)
            let progress = clamped / travel
            phoneTitleTopConstraint?.constant = Self.phoneTitleExpandedTop - clamped
            phoneTitleLabel.alpha = max(0, 1 - progress * 1.45)
            searchRowTopConstraint?.constant = Self.phoneCapsuleExpandedTop - clamped
        }
    }

    private func updatePhoneTableInsets() {
        guard !isPad else { return }
        let top = view.safeAreaInsets.top + Self.phoneCapsuleCollapsedTop + 44 + 8
        let target = UIEdgeInsets(top: top, left: 0, bottom: view.safeAreaInsets.bottom, right: 0)
        if tableView.contentInset != target {
            tableView.contentInset = target
            tableView.scrollIndicatorInsets = target
        }
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === collectionView && !isPad {
            updatePhoneChromePosition()
        }
    }

    // MARK: - Pure-Swift Data Fetching

    func fetchLanding() {
        Task { [weak self] in
            guard let self else { return }
            let runtime = PixAPRuntime.shared
            let lang = runtime.settings.language
            let historyList = ((try? runtime.tagHistoryStore.all(type: 0)) ?? []).map(\.name)
            let novelLabel = PixAPL10n.text("novel_id", language: lang, fallback: "小说 ID")

            do {
                let trends = try await NativeCoreService.shared.fetchSearchTrendTags()
                guard runtime === PixAPRuntime.shared else { return }
                let update = SearchUpdate(
                    title: PixAPL10n.text("search", language: lang, fallback: "搜索"),
                    placeholder: PixAPL10n.text("search_word_or_paste_link", language: lang, fallback: "搜索"),
                    trendTags: trends,
                    history: historyList,
                    suggestions: nil,
                    historyTitle: PixAPL10n.text("history", language: lang, fallback: "搜索历史"),
                    clearHistoryTitle: PixAPL10n.text("clear_search_tag_history", language: lang, fallback: "清除"),
                    idArtworkLabel: PixAPL10n.text("illust_id", language: lang, fallback: "作品 ID"),
                    idArtistLabel: PixAPL10n.text("painter_id", language: lang, fallback: "画师 ID"),
                    idPixivisionLabel: PixAPL10n.text("pixivision", language: lang, fallback: "Pixivision ID"),
                    photosTitle: PixAPL10n.text("photos", language: lang, fallback: "相册"),
                    filesTitle: PixAPL10n.text("files", language: lang, fallback: "文件")
                )
                await MainActor.run {
                    self.idNovelLabel = novelLabel
                    self.errorStateView.hide()
                    if !trends.isEmpty {
                        NativeFeedDiskCache.save(update, slot: "search")
                    }
                    self.apply(update, fromCache: false)
                }
            } catch {
                let update = SearchUpdate(
                    title: PixAPL10n.text("search", language: lang, fallback: "搜索"),
                    placeholder: PixAPL10n.text("search_word_or_paste_link", language: lang, fallback: "搜索"),
                    trendTags: nil,
                    history: historyList,
                    suggestions: nil,
                    historyTitle: PixAPL10n.text("history", language: lang, fallback: "搜索历史"),
                    clearHistoryTitle: PixAPL10n.text("clear_search_tag_history", language: lang, fallback: "清除"),
                    idArtworkLabel: PixAPL10n.text("illust_id", language: lang, fallback: "作品 ID"),
                    idArtistLabel: PixAPL10n.text("painter_id", language: lang, fallback: "画师 ID"),
                    idPixivisionLabel: PixAPL10n.text("pixivision", language: lang, fallback: "Pixivision ID"),
                    photosTitle: PixAPL10n.text("photos", language: lang, fallback: "相册"),
                    filesTitle: PixAPL10n.text("files", language: lang, fallback: "文件")
                )
                await MainActor.run {
                    self.idNovelLabel = novelLabel
                    let wasManualRefresh = self.refreshControl.isRefreshing
                    self.apply(update, fromCache: false)
                    if self.trendTags.isEmpty {
                        self.errorStateView.show(message: error.localizedDescription) { [weak self] in
                            self?.fetchLanding()
                        }
                    } else if wasManualRefresh {
                        NativeHUD.showError(error.localizedDescription)
                    }
                }
            }
        }
    }

    func reloadHistoryFromStore() {
        history = ((try? PixAPRuntime.shared.tagHistoryStore.all(type: 0)) ?? []).map(\.name)
        if isSearching {
            rebuildSections()
        }
    }

    func selectTagForDemo(_ tag: String) {
        submitQuery(tag)
    }

    func triggerEditingForDemo() {
        handleEditingDidBegin()
    }

    private func apply(_ update: SearchUpdate, fromCache: Bool) {
        guard isViewLoaded else {
            cachedInitialUpdate = update
            if let trendTags = update.trendTags { self.trendTags = trendTags }
            if let history = update.history { self.history = history }
            if !hasContent && !self.trendTags.isEmpty {
                hasContent = true
                onContentReady?()
            }
            return
        }
        let lang = PixAPRuntime.shared.settings.language
        pageTitle = fromCache
            ? PixAPL10n.text("search", language: lang, fallback: "搜索")
            : (update.title?.isEmpty == false ? update.title! : PixAPL10n.text("search", language: lang, fallback: "搜索"))
        phoneTitleLabel.text = pageTitle

        placeholderText = fromCache
            ? PixAPL10n.text("search_word_or_paste_link", language: lang, fallback: "搜索")
            : (update.placeholder ?? PixAPL10n.text("search_word_or_paste_link", language: lang, fallback: "搜索"))
        searchField.placeholder = placeholderText

        let previousTags = self.trendTags
        if let trendTags = update.trendTags { self.trendTags = trendTags }
        if let history = update.history { self.history = history }
        if !isSearching, let suggestions = update.suggestions { self.suggestions = suggestions }
        historyTitle = fromCache
            ? PixAPL10n.text("history", language: lang, fallback: "搜索历史")
            : (update.historyTitle ?? historyTitle)
        clearHistoryTitle = fromCache
            ? PixAPL10n.text("clear_search_tag_history", language: lang, fallback: "清除")
            : (update.clearHistoryTitle ?? clearHistoryTitle)
        idArtworkLabel = fromCache
            ? PixAPL10n.text("illust_id", language: lang, fallback: "作品 ID")
            : (update.idArtworkLabel ?? idArtworkLabel)
        idArtistLabel = fromCache
            ? PixAPL10n.text("painter_id", language: lang, fallback: "画师 ID")
            : (update.idArtistLabel ?? idArtistLabel)
        idNovelLabel = PixAPL10n.text("novel_id", language: lang, fallback: "小说 ID")
        idPixivisionLabel = fromCache
            ? PixAPL10n.text("pixivision", language: lang, fallback: "Pixivision ID")
            : (update.idPixivisionLabel ?? idPixivisionLabel)
        var menuNeedsUpdate = false
        let resolvedPhotos = fromCache
            ? PixAPL10n.text("photos", language: lang, fallback: "相册")
            : (update.photosTitle ?? photosTitle)
        if resolvedPhotos != photosTitle {
            photosTitle = resolvedPhotos
            menuNeedsUpdate = true
        }
        let resolvedFiles = fromCache
            ? PixAPL10n.text("files", language: lang, fallback: "文件")
            : (update.filesTitle ?? filesTitle)
        if resolvedFiles != filesTitle {
            filesTitle = resolvedFiles
            menuNeedsUpdate = true
        }
        if menuNeedsUpdate {
            cameraButton.menu = makeImageSearchMenu()
        }

        if fromCache || previousTags != self.trendTags {
            if !fromCache && !previousTags.isEmpty && previousTags.count == self.trendTags.count {
                for indexPath in collectionView.indexPathsForVisibleItems {
                    guard self.trendTags.indices.contains(indexPath.item),
                          let cell = collectionView.cellForItem(at: indexPath) as? TrendTagCell else { continue }
                    cell.configure(with: self.trendTags[indexPath.item], crossfadeInPlace: true)
                }
            } else if !fromCache && !previousTags.isEmpty && collectionView.window != nil && !UIAccessibility.isReduceMotionEnabled {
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
        }
        if isSearching {
            rebuildSections()
        }

        finishRefreshSmoothly()
        if !hasContent {
            hasContent = true
            onContentReady?()
        }
    }

    /// Requirement #11: Keeps the native refresh spinner visible for at least 0.45s
    /// so pull-to-refresh feels genuine and never snaps back instantaneously.
    private func finishRefreshSmoothly() {
        refreshTimeout?.cancel()
        refreshTimeout = nil
        guard refreshControl.isRefreshing else { return }
        let elapsed = CACurrentMediaTime() - refreshStartedAt
        let remaining = max(0, 0.45 - elapsed)
        endRefreshWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.refreshControl.endRefreshing()
        }
        endRefreshWorkItem = item
        if remaining > 0.02 {
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: item)
        } else {
            item.perform()
        }
    }

    // MARK: - Search state

    @objc private func handleEditingDidBegin() {
        setSearching(true)
        rebuildSections()
    }

    @objc private func handleQueryChanged() {
        let isPasteAction = searchField.consumePendingPasteFlag() || pendingLinkPasteAutoJump
        pendingLinkPasteAutoJump = false
        let allowAutoJump = isPasteAction && searchField.markedTextRange == nil
        handleQueryChange(searchField.text ?? "", allowAutoLinkJump: allowAutoJump)
    }

    @objc private func handleSubmit() {
        submitQuery(searchField.text ?? "")
        dismissSearch()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        handleSubmit()
        return true
    }

    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        if string.count >= 8 && Self.containsPixivLinkHint(string) {
            pendingLinkPasteAutoJump = true
        }
        return true
    }

    private static func containsPixivLinkHint(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("pixiv")
            || lower.contains("pximg")
            || lower.contains("pixivision")
            || lower.contains("pixez://")
    }

    @objc private func dismissSearch() {
        searchField.resignFirstResponder()
        setSearching(false)
        lastNotifiedQuery = nil
    }

    func focusSearch() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.setSearching(true)
            self.rebuildSections()
            self.searchField.becomeFirstResponder()
        }
    }

    /// Activates the native Liquid Glass search bar pre-filled with `prefill` (used when
    /// tapping the query pill on Search Results instead of pushing legacy Material SearchSuggestionPage).
    func activateSearch(prefill: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.searchField.text = prefill
            self.handleQueryChange(prefill, allowAutoLinkJump: false)
            self.searchField.becomeFirstResponder()
            self.searchField.selectAll(nil)
        }
    }

    private func resolvedSuggestionDisplayText(for item: SearchSuggestionItem?) -> String {
        guard let item else { return "" }
        let rawTag = item.tag
        guard TranslationService.shared.isFeatureAvailable else { return rawTag }
        let official = (item.translatedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !official.isEmpty { return official }
        let ai = (aiTranslatedSuggestions[rawTag] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !ai.isEmpty { return ai }
        return rawTag
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        if isSearching {
            tableView.setContentOffset(
                CGPoint(x: 0, y: -tableView.contentInset.top),
                animated: true
            )
        } else {
            collectionView.setContentOffset(
                CGPoint(x: 0, y: -collectionView.contentInset.top),
                animated: true
            )
        }
    }

    private func setSearching(_ searching: Bool) {
        guard searching != isSearching else { return }
        isSearching = searching
        if !searching {
            cancelAllSuggestionTranslations()
        }
        guard isViewLoaded else { return }
        if isPad {
            if searching {
                padDismissBackdrop.isHidden = false
            }
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.padDismissBackdrop.alpha = searching ? 1 : 0
            } completion: { _ in
                if !self.isSearching {
                    self.padDismissBackdrop.isHidden = true
                }
            }
            if !searching {
                updatePadPopoverVisibility(show: false, animated: true)
            }
            return
        }

        // iPhone focus transition: glide search capsule flush to top + reveal glass Cancel button.
        if searching {
            tableView.isHidden = false
            phoneCancelButton.isHidden = false
            updatePhoneTableInsets()
        } else {
            collectionView.isHidden = false
        }
        phoneCancelWidthConstraint?.constant = searching ? 62 : 0
        phoneCancelLeadingConstraint?.constant = searching ? 8 : 0
        updatePhoneChromePosition()

        UIView.animate(springDuration: 0.30, bounce: 0.08, initialSpringVelocity: 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.view.layoutIfNeeded()
            self.phoneCancelButton.alpha = searching ? 1 : 0
            self.tableView.alpha = searching ? 1 : 0
            self.collectionView.alpha = searching ? 0 : 1
        } completion: { _ in
            self.tableView.isHidden = !self.isSearching
            self.collectionView.isHidden = self.isSearching
            if !self.isSearching {
                self.phoneCancelButton.isHidden = true
            }
        }
    }

    private func cancelAllSuggestionTranslations() {
        for handle in suggestionTranslationHandles.values {
            handle.cancel()
        }
        suggestionTranslationHandles.removeAll()
    }

    private var parsedID: Int? {
        let trimmed = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(trimmed),
              value > 0 else {
            return nil
        }
        return value
    }

    private var detectedDirectLink: DirectLinkEntry? {
        let trimmed = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let target = PixivLinkParser.parse(trimmed) {
            let candidate = PixivLinkParser.extractCandidateURLString(from: trimmed) ?? trimmed
            return .target(target, candidateURL: candidate)
        }
        if let candidate = PixivLinkParser.extractCandidateURLString(from: trimmed),
           let url = URL(string: candidate),
           let host = url.host?.lowercased(),
           host == "pixiv.me" || host == "www.pixiv.me" {
            return .shortLink(candidate)
        }
        return nil
    }

    private func tryAutoJumpForPastedPixivLink(_ text: String, ignoreCooldown: Bool = false) -> Bool {
        // 用户决策：搜索栏粘贴 Pixiv 链接后自动识别并立即跳转至对应页面；手动逐字输入时不中途劫持。
        let normalizedKey = PixivLinkParser.extractCandidateURLString(from: text)
            ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let target = PixivLinkParser.parse(text) {
            let now = CACurrentMediaTime()
            if !ignoreCooldown,
               lastAutoNavigatedURL == normalizedKey,
               now - lastAutoNavigatedAt < 1.2 {
                return true
            }
            lastAutoNavigatedURL = normalizedKey
            lastAutoNavigatedAt = now

            autocompleteTask?.cancel()
            autocompleteTask = nil
            currentQuery = ""
            lastNotifiedQuery = nil
            searchField.text = ""
            searchField.resignFirstResponder()
            setSearching(false)

            PixAPHaptics.impact(.light)
            NativeHUD.showInfo(DeepLinkRouter.openingHUDMessage(for: target))
            DeepLinkRouter.route(target)
            return true
        }
        if let candidate = PixivLinkParser.extractCandidateURLString(from: text),
           let url = URL(string: candidate),
           let host = url.host?.lowercased(),
           host == "pixiv.me" || host == "www.pixiv.me" {
            let now = CACurrentMediaTime()
            if !ignoreCooldown,
               lastAutoNavigatedURL == candidate,
               now - lastAutoNavigatedAt < 1.2 {
                return true
            }
            if DeepLinkRouter.handle(urlString: candidate) {
                lastAutoNavigatedURL = candidate
                lastAutoNavigatedAt = now
                autocompleteTask?.cancel()
                autocompleteTask = nil
                currentQuery = ""
                lastNotifiedQuery = nil
                searchField.text = ""
                searchField.resignFirstResponder()
                setSearching(false)
                PixAPHaptics.impact(.light)
                return true
            }
        }
        return false
    }

    private func handleQueryChange(_ text: String, allowAutoLinkJump: Bool = false) {
        if allowAutoLinkJump, tryAutoJumpForPastedPixivLink(text) {
            return
        }
        currentQuery = text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty || parsedID != nil {
            cancelAllSuggestionTranslations()
            suggestions = []
        } else if let cached = suggestionCache[trimmed] {
            suggestions = cached
        } else {
            // Keep matching suggestions from the previous query to avoid popover collapse/reopen
            // flicker while the fresh network response arrives in ~70-150ms.
            let needle = trimmed.lowercased()
            suggestions = suggestions.filter { item in
                item.tag.lowercased().contains(needle)
                    || (item.translatedName?.lowercased().contains(needle) ?? false)
                    || (aiTranslatedSuggestions[item.tag]?.lowercased().contains(needle) ?? false)
            }
        }

        if text != lastNotifiedQuery {
            lastNotifiedQuery = text
            autocompleteTask?.cancel()
            if trimmed.isEmpty {
                autocompleteTask = nil
            } else if parsedID == nil && suggestionCache[trimmed] == nil {
                autocompleteTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 110_000_000)
                    guard !Task.isCancelled else { return }
                    let rt = PixAPRuntime.shared
                    do {
                        let rawTags = try await rt.api.getSearchAutocomplete(word: trimmed)
                        guard !Task.isCancelled, rt === PixAPRuntime.shared else { return }
                        let decoded = rawTags.map { SearchSuggestionItem(tag: $0.name, translatedName: $0.translatedName) }
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.suggestionCache[trimmed] = decoded
                            if self.suggestionCache.count > 80 {
                                self.suggestionCache.removeAll(keepingCapacity: true)
                                self.suggestionCache[trimmed] = decoded
                            }
                            if self.isSearching && self.currentQuery.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
                                if self.suggestions != decoded {
                                    self.suggestions = decoded
                                    self.rebuildSections()
                                }
                            }
                        }
                    } catch {
                        // Do not negative-cache network/timeout errors as empty autocomplete results.
                    }
                }
            }
        }
        setSearching(true)
        rebuildSections()
    }

    private func computePadPopoverContentHeight() -> CGFloat {
        guard !sections.isEmpty else { return 0 }
        var total: CGFloat = 0
        for (idx, sec) in sections.enumerated() {
            if sec == .history {
                total += 34
            }
            let rows = tableView(tableView, numberOfRowsInSection: idx)
            let rowHeight: CGFloat = (sec == .directLink) ? 54 : 46
            total += CGFloat(rows) * rowHeight
        }
        return min(384, max(0, ceil(total)))
    }

    private func updatePadPopoverVisibility(show: Bool, animated: Bool) {
        guard isPad else { return }
        if show == padPopoverVisible {
            if !show && !padPopoverCard.isHidden {
                padPopoverCard.alpha = 0
                padPopoverCard.isHidden = true
            }
            return
        }
        padPopoverVisible = show
        padPopoverCard.layer.removeAllAnimations()

        if show {
            padPopoverCard.isHidden = false
            if animated {
                padPopoverCard.alpha = 0
                padPopoverCard.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.985, y: 0.985)
                UIView.animate(
                    springDuration: 0.24,
                    bounce: 0.08,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction]
                ) {
                    self.padPopoverCard.alpha = 1
                    self.padPopoverCard.transform = .identity
                }
            } else {
                padPopoverCard.alpha = 1
                padPopoverCard.transform = .identity
            }
        } else {
            if animated {
                UIView.animate(
                    withDuration: 0.16,
                    delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction]
                ) {
                    self.padPopoverCard.alpha = 0
                    self.padPopoverCard.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.985, y: 0.985)
                } completion: { _ in
                    if !self.padPopoverVisible {
                        self.padPopoverCard.isHidden = true
                    }
                }
            } else {
                padPopoverCard.alpha = 0
                padPopoverCard.isHidden = true
            }
        }
    }

    private func rebuildSections() {
        guard isViewLoaded else { return }
        let trimmed = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var next: [SearchSection] = []

        if isSearching {
            if parsedID != nil {
                next = [.idEntries]
            } else if trimmed.isEmpty {
                if !history.isEmpty { next = [.history] }
            } else {
                if detectedDirectLink != nil {
                    next.append(.directLink)
                }
                if !suggestions.isEmpty {
                    next.append(.suggestions)
                }
            }
        }

        sections = next
        if isPad {
            let contentH = computePadPopoverContentHeight()
            let showCard = isSearching && contentH > 1
            // Apply table reload and height resize atomically without implicit animations so
            // transparent cells over Liquid Glass never render duplicate crossfade layers.
            UIView.performWithoutAnimation {
                self.tableView.reloadData()
                if self.padTableHeightConstraint?.constant != contentH {
                    self.padTableHeightConstraint?.constant = contentH
                }
                self.padPopoverCard.superview?.layoutIfNeeded()
                self.tableView.layoutIfNeeded()
            }
            updatePadPopoverVisibility(show: showCard, animated: !padPopoverVisible || !showCard)
        } else {
            UIView.performWithoutAnimation {
                self.tableView.reloadData()
            }
        }
    }

    private func submitQuery(_ text: String, translatedName: String = "") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if tryAutoJumpForPastedPixivLink(trimmed, ignoreCooldown: true) {
            return
        }
        // Fallback for short links (`pixiv.me/...`) or OAuth callbacks pasted and submitted explicitly
        if DeepLinkRouter.handle(urlString: trimmed) {
            searchField.text = ""
            searchField.resignFirstResponder()
            setSearching(false)
            currentQuery = ""
            lastNotifiedQuery = nil
            return
        }
        if searchField.text != trimmed { searchField.text = trimmed }
        searchField.resignFirstResponder()
        setSearching(false)
        currentQuery = trimmed
        lastNotifiedQuery = trimmed
        _ = try? PixAPRuntime.shared.tagHistoryStore.insert(name: trimmed, translatedName: translatedName, type: 0)
        reloadHistoryFromStore()
        PixAPNavigationBus.navigate(.searchResult(word: trimmed))
    }

    // MARK: - Actions

    @objc private func handleRefresh() {
        refreshStartedAt = CACurrentMediaTime()
        fetchLanding()
        refreshTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            self?.refreshControl.endRefreshing()
        }
        refreshTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
    }

    @objc private func clearAllHistory() {
        history.removeAll()
        try? PixAPRuntime.shared.tagHistoryStore.deleteAll(type: 0)
        rebuildSections()
    }

    // MARK: - UICollectionViewDataSource

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        trendTags.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: TrendTagCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? TrendTagCell, trendTags.indices.contains(indexPath.item) {
            cell.configure(with: trendTags[indexPath.item])
        }
        return cell
    }

    // MARK: - UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard trendTags.indices.contains(indexPath.item) else { return }
        PixAPHaptics.selection()
        let item = trendTags[indexPath.item]
        submitQuery(item.tag, translatedName: item.translatedName ?? "")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? TrendTagCell)?.ensureTranslationIfNeeded()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? TrendTagCell)?.cancelTranslation()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard trendTags.indices.contains(indexPath.item) else { return nil }
        let item = trendTags[indexPath.item]

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let copy = UIAction(
                title: "复制标签",
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                UIPasteboard.general.string = item.tag
                PixAPHaptics.notification(.success)
            }
            let mute = UIAction(
                title: "屏蔽标签",
                image: UIImage(systemName: "eye.slash"),
                attributes: .destructive
            ) { _ in
                NativeCoreService.shared.muteTag(name: item.tag)
            }
            return UIMenu(title: "", children: [copy, mute])
        }
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(
        _ layout: WaterfallLayout,
        heightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat {
        let ratio: CGFloat = isPad ? 1.04 : 1.15
        return min(max(round(width * ratio), 140), 280)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        preferredColumnCount()
    }

    private func preferredColumnCount() -> Int {
        let availableWidth = max(280, view.bounds.width - waterfall.sectionInsets.left - waterfall.sectionInsets.right)
        if isPad {
            if availableWidth >= 980 { return 5 }
            if availableWidth >= 660 { return 4 }
            return 3
        }
        return availableWidth >= 560 ? 4 : 3
    }

    // MARK: - UITableViewDataSource

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard sections.indices.contains(section) else { return 0 }
        switch sections[section] {
        case .directLink:
            return detectedDirectLink == nil ? 0 : 1
        case .idEntries:
            return 4
        case .history:
            return history.count
        case .suggestions:
            return suggestions.count
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let identifier = "SearchResultCell"
        let cell = tableView.dequeueReusableCell(withIdentifier: identifier)
            ?? UITableViewCell(style: .default, reuseIdentifier: identifier)
        configureTableCell(cell, at: indexPath, scheduleTranslations: true)
        return cell
    }

    private func configureTableCell(
        _ cell: UITableViewCell,
        at indexPath: IndexPath,
        scheduleTranslations: Bool
    ) {
        cell.backgroundColor = isPad ? .clear : .pixapCardBackground
        cell.accessoryType = .none
        cell.accessoryView = nil

        guard sections.indices.contains(indexPath.section) else {
            cell.contentConfiguration = nil
            return
        }

        var content: UIListContentConfiguration
        var symbol: String
        var iconTint: UIColor = .secondaryLabel

        switch sections[indexPath.section] {
        case .directLink:
            content = .subtitleCell()
            let lang = PixAPRuntime.shared.settings.language
            let title = PixAPL10n.text("search_direct_link", language: lang, fallback: "直达链接")
            content.text = title
            iconTint = view.tintColor
            cell.accessoryType = .disclosureIndicator
            if let entry = detectedDirectLink {
                switch entry {
                case .target(let target, let candidateURL):
                    let info = directLinkPresentation(for: target, candidateURL: candidateURL)
                    content.secondaryText = info.subtitle
                    symbol = info.symbol
                case .shortLink(let candidateURL):
                    content.secondaryText = candidateURL
                    symbol = "link"
                }
            } else {
                symbol = "link"
            }

        case .idEntries:
            let entry = idEntry(at: indexPath.row)
            content = .valueCell()
            content.text = entry.label
            content.secondaryText = parsedID.map { String($0) }
            symbol = entry.symbol
            cell.accessoryType = .disclosureIndicator

        case .history:
            content = .cell()
            let term = history.indices.contains(indexPath.row) ? history[indexPath.row] : nil
            content.text = term
            symbol = "clock.arrow.circlepath"
            if let term {
                cell.accessoryView = makeHistoryDeleteButton(for: term)
            }

        case .suggestions:
            content = .cell()
            let item = suggestions.indices.contains(indexPath.row) ? suggestions[indexPath.row] : nil
            let rawTag = item?.tag ?? ""
            let displayText = resolvedSuggestionDisplayText(for: item)

            // Disambiguate colliding translations: if 2+ suggestions map to the same translated label,
            // show the original foreign tag right behind it in smaller secondary gray text.
            let isDuplicateDisplay: Bool = {
                guard TranslationService.shared.isFeatureAvailable,
                      !displayText.isEmpty,
                      displayText != rawTag else { return false }
                let targetKey = displayText.lowercased()
                var matches = 0
                for other in suggestions {
                    if resolvedSuggestionDisplayText(for: other).lowercased() == targetKey {
                        matches += 1
                        if matches > 1 { return true }
                    }
                }
                return false
            }()

            if isDuplicateDisplay {
                let attributed = NSMutableAttributedString(
                    string: displayText,
                    attributes: [
                        .font: UIFont.preferredFont(forTextStyle: .body),
                        .foregroundColor: UIColor.label,
                    ]
                )
                attributed.append(NSAttributedString(
                    string: "  \(rawTag)",
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 12.5, weight: .regular),
                        .foregroundColor: UIColor.secondaryLabel,
                    ]
                ))
                content.attributedText = attributed
            } else {
                content.text = displayText.isEmpty ? rawTag : displayText
            }

            if scheduleTranslations {
                let official = (item?.translatedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let ai = (aiTranslatedSuggestions[rawTag] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawTag.isEmpty,
                   official.isEmpty,
                   ai.isEmpty,
                   TranslationService.shared.canTranslate,
                   suggestionTranslationHandles[rawTag] == nil {
                    suggestionTranslationHandles[rawTag] = TranslationService.shared.translate(
                        text: rawTag,
                        priority: .high,
                        debounceMs: 80
                    ) { [weak self] result in
                        guard let self else { return }
                        self.suggestionTranslationHandles.removeValue(forKey: rawTag)
                        guard case .translated(let out, _) = result, !out.isEmpty, out != rawTag else { return }
                        self.aiTranslatedSuggestions[rawTag] = out
                        guard let secIdx = self.sections.firstIndex(of: .suggestions) else { return }
                        // Update visible cells in place without reloadRows() so UITableView never
                        // spawns a temporary overlapping duplicate cell over the translucent glass card.
                        UIView.performWithoutAnimation {
                            for visiblePath in self.tableView.indexPathsForVisibleRows ?? []
                                where visiblePath.section == secIdx {
                                if let visibleCell = self.tableView.cellForRow(at: visiblePath) {
                                    self.configureTableCell(visibleCell, at: visiblePath, scheduleTranslations: false)
                                }
                            }
                        }
                    }
                }
            }
            symbol = "magnifyingglass"
        }

        content.image = UIImage(systemName: symbol)
        content.imageProperties.tintColor = iconTint
        content.imageProperties.maximumSize = CGSize(width: 20, height: 20)
        content.imageToTextPadding = 12
        if isPad {
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18)
            content.textProperties.numberOfLines = 1
        }
        content.textProperties.color = .label
        content.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = content
    }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard sections.indices.contains(indexPath.section) else { return }

        switch sections[indexPath.section] {
        case .directLink:
            _ = tryAutoJumpForPastedPixivLink(currentQuery, ignoreCooldown: true)

        case .idEntries:
            guard let id = parsedID else { return }
            let entry = idEntry(at: indexPath.row)
            dismissSearch()
            switch entry.kind {
            case "artwork":
                PixAPNavigationBus.navigate(.artwork(id: id))
            case "artist":
                PixAPNavigationBus.navigate(.userProfile(id: id))
            case "novel":
                PixAPNavigationBus.navigate(.novel(url: "https://www.pixiv.net/novel/show.php?id=\(id)"))
            default:
                let seg = PixAPRuntime.shared.settings.language.pixivisionPathSegment
                let spot = SpotlightItem(
                    id: id,
                    title: "Pixivision #\(id)",
                    pureTitle: nil,
                    publishDate: nil,
                    category: "spotlight",
                    subcategoryLabel: nil,
                    thumbnailPath: nil,
                    thumbnailUrl: nil,
                    articleUrl: "https://www.pixivision.net/\(seg)/a/\(id)"
                )
                PixAPNavigationBus.navigate(.spotlight(spot))
            }

        case .history:
            guard history.indices.contains(indexPath.row) else { return }
            submitQuery(history[indexPath.row])

        case .suggestions:
            guard suggestions.indices.contains(indexPath.row) else { return }
            let item = suggestions[indexPath.row]
            submitQuery(item.tag, translatedName: item.translatedName ?? "")
        }
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section] == .history,
              history.indices.contains(indexPath.row) else {
            return nil
        }
        let item = history[indexPath.row]
        let deleteTitle = PixAPL10n.text("delete", language: PixAPRuntime.shared.settings.language, fallback: "删除")
        let delete = UIContextualAction(style: .destructive, title: deleteTitle) { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }
            self.deleteHistoryItem(item)
            completion(true)
        }
        delete.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [delete])
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section] == .history,
              history.indices.contains(indexPath.row) else {
            return nil
        }
        let item = history[indexPath.row]
        let lang = PixAPRuntime.shared.settings.language
        let deleteTitle = PixAPL10n.text("delete", language: lang, fallback: "删除")
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let deleteAction = UIAction(
                title: deleteTitle,
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                self?.deleteHistoryItem(item)
            }
            return UIMenu(title: item, children: [deleteAction])
        }
    }

    private func deleteHistoryItem(_ item: String) {
        PixAPHaptics.impact(.light)
        if let index = history.firstIndex(of: item) {
            history.remove(at: index)
        }
        try? PixAPRuntime.shared.tagHistoryStore.delete(name: item, type: 0)
        DispatchQueue.main.async { [weak self] in
            self?.rebuildSections()
        }
    }

    private func makeHistoryDeleteButton(for term: String) -> UIButton {
        let button = UIButton(type: .system)
        let config = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        button.setImage(UIImage(systemName: "xmark", withConfiguration: config), for: .normal)
        button.tintColor = .tertiaryLabel
        button.frame = CGRect(x: 0, y: 0, width: 32, height: 32)
        button.accessibilityLabel = PixAPL10n.text("delete", language: PixAPRuntime.shared.settings.language, fallback: "删除")
        button.addAction(UIAction { [weak self] _ in
            self?.deleteHistoryItem(term)
        }, for: .touchUpInside)
        return button
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard sections.indices.contains(section), sections[section] == .history else {
            return nil
        }
        return makeHistoryHeader()
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard sections.indices.contains(section), sections[section] == .history else {
            return 0
        }
        return 34
    }

    // MARK: - Helpers

    private func directLinkPresentation(
        for target: PixivLinkTarget,
        candidateURL: String
    ) -> (subtitle: String, symbol: String) {
        switch target {
        case .artwork(let id):
            return ("\(idArtworkLabel) #\(id)", "photo")
        case .user(let id):
            return ("\(idArtistLabel) #\(id)", "person.crop.circle")
        case .novel(let id, _):
            return ("\(idNovelLabel) #\(id)", "book.closed")
        case .novelSeries(let id, _):
            return ("\(idNovelLabel) · #\(id)", "books.vertical")
        case .illustSeries(_, let seriesId):
            return ("#\(seriesId)", "square.stack.3d.up")
        case .spotlight(let articleId, _):
            return ("\(idPixivisionLabel) #\(articleId)", "newspaper")
        case .tag(let name):
            return ("#\(name)", "tag")
        }
    }

    private func idEntry(at row: Int) -> (label: String, kind: String, symbol: String) {
        switch row {
        case 0:
            return (idArtworkLabel, "artwork", "photo")
        case 1:
            return (idArtistLabel, "artist", "person.crop.circle")
        case 2:
            return (idNovelLabel, "novel", "book.closed")
        default:
            return (idPixivisionLabel, "pixivision", "newspaper")
        }
    }

    private func makeHistoryHeader() -> UIView {
        let container = UIView()
        container.backgroundColor = .clear

        let titleLabel = UILabel()
        titleLabel.text = historyTitle
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .secondaryLabel
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(titleLabel)

        let clearButton = UIButton(type: .system)
        clearButton.setTitle(clearHistoryTitle, for: .normal)
        clearButton.setTitleColor(.systemBlue, for: .normal)
        clearButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        clearButton.isHidden = clearHistoryTitle.isEmpty
        clearButton.accessibilityIdentifier = "search-clear-history"
        clearButton.addTarget(self, action: #selector(clearAllHistory), for: .touchUpInside)
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(clearButton)

        let hInset: CGFloat = isPad ? 18 : 20
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: hInset),
            titleLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -hInset),
            clearButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            clearButton.leadingAnchor.constraint(
                greaterThanOrEqualTo: titleLabel.trailingAnchor,
                constant: 8
            ),
            clearButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
        ])
        return container
    }
}

// MARK: - Trend tag card

private final class TrendTagCell: UICollectionViewCell {
    static let reuseIdentifier = "TrendTagCell"

    private let artworkView = UIImageView()
    private let scrimView = UIImageView()
    private let textStack = UIStackView()
    private let tagLabel = UILabel()
    private let translatedLabel = UILabel()

    private static let scrimImage: UIImage = {
        let size = CGSize(width: 16, height: 240)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cgContext = context.cgContext
            let colors = [
                UIColor(white: 0, alpha: 0).cgColor,
                UIColor(white: 0, alpha: 0.72).cgColor,
            ] as CFArray
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0, 1]
            ) else { return }
            cgContext.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: size.height),
                options: []
            )
        }
    }()

    private var imageToken: UUID?
    private var tagTranslationHandle: TranslationHandle?
    private var pendingTagToTranslate: String?
    private var hasResolvedTagTranslation = false
    private var loadGeneration = 0
    private var representedTag: String?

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
        loadGeneration += 1
        pendingTagToTranslate = nil
        hasResolvedTagTranslation = false
        cancelTranslation()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        representedTag = nil
        artworkView.image = nil
        artworkView.alpha = 1
        tagLabel.text = nil
        translatedLabel.text = nil
        translatedLabel.isHidden = false
    }

    func cancelTranslation() {
        tagTranslationHandle?.cancel()
        tagTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: tagLabel)
    }

    func ensureTranslationIfNeeded() {
        guard !hasResolvedTagTranslation,
              tagTranslationHandle == nil,
              let expectedTag = pendingTagToTranslate,
              representedTag == expectedTag,
              TranslationService.shared.canTranslate else {
            return
        }
        var completedSync = false
        let h = TranslationService.shared.translate(
            text: expectedTag,
            priority: .normal,
            debounceMs: 180
        ) { [weak self] result in
            completedSync = true
            guard let self, self.representedTag == expectedTag else { return }
            self.tagTranslationHandle = nil
            switch result {
            case .translated(let out, let fromCache):
                self.hasResolvedTagTranslation = true
                if !out.isEmpty, out != expectedTag {
                    TranslationRevealAnimator.applyMagicSweep(
                        to: self.tagLabel,
                        newText: "#" + out,
                        animated: !fromCache
                    )
                }
            case .skipped:
                self.hasResolvedTagTranslation = true
            case .fallbackOriginal:
                break
            }
        }
        if !completedSync { tagTranslationHandle = h }
    }

    func configure(with item: TrendTagItem, crossfadeInPlace: Bool = false) {
        let sameTag = representedTag == item.tag
        representedTag = item.tag
        let officialTranslated = item.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let useTranslatedOnly = TranslationService.shared.isFeatureAvailable
        accessibilityLabel = officialTranslated.isEmpty
            ? "#" + item.tag
            : "#" + item.tag + "，" + officialTranslated
        accessibilityIdentifier = "trend-tag-" + item.tag
        isAccessibilityElement = true

        let updateLabels = {
            if useTranslatedOnly && !officialTranslated.isEmpty {
                self.tagLabel.text = "#" + officialTranslated
                self.translatedLabel.text = nil
                self.translatedLabel.isHidden = true
            } else {
                self.tagLabel.text = "#" + item.tag
                self.translatedLabel.text = nil
                self.translatedLabel.isHidden = true
            }
        }
        if crossfadeInPlace && !sameTag {
            UIView.transition(
                with: textStack,
                duration: 0.24,
                options: [.transitionCrossDissolve, .allowUserInteraction],
                animations: updateLabels,
                completion: nil
            )
        } else {
            updateLabels()
        }

        cancelTranslation()
        hasResolvedTagTranslation = false
        pendingTagToTranslate = (useTranslatedOnly && officialTranslated.isEmpty) ? item.tag : nil
        ensureTranslationIfNeeded()

        loadGeneration += 1
        let generation = loadGeneration
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil

        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: item.imagePath, url: item.imageUrl) {
            if crossfadeInPlace && artworkView.image !== cached {
                artworkView.alpha = 1
                UIView.transition(
                    with: artworkView,
                    duration: 0.26,
                    options: [.transitionCrossDissolve, .allowUserInteraction],
                    animations: {
                        self.artworkView.image = cached
                        self.artworkView.alpha = 1
                    },
                    completion: nil
                )
            } else {
                artworkView.setArtworkImage(cached, animated: false)
            }
            return
        }

        if !crossfadeInPlace {
            artworkView.image = nil
            artworkView.alpha = 0
        }

        imageToken = NativeArtworkImageLoader.shared.loadImage(
            path: item.imagePath,
            url: item.imageUrl
        ) { [weak self] image in
            guard let self,
                  self.loadGeneration == generation,
                  self.representedTag == item.tag,
                  let image else {
                return
            }
            self.artworkView.setArtworkImage(image, animated: true, duration: 0.24)
        }
    }

    private func buildView() {
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = UIDevice.current.isPadOrMac ? 18 : 14
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.backgroundColor = .tertiarySystemFill
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkView)

        scrimView.image = Self.scrimImage
        scrimView.contentMode = .scaleToFill
        scrimView.isUserInteractionEnabled = false
        scrimView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(scrimView)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        tagLabel.font = .preferredFont(forTextStyle: .headline)
        tagLabel.adjustsFontForContentSizeCategory = true
        tagLabel.textColor = .white
        tagLabel.numberOfLines = 1
        tagLabel.lineBreakMode = .byTruncatingTail
        tagLabel.minimumScaleFactor = 0.8
        tagLabel.adjustsFontSizeToFitWidth = true

        translatedLabel.font = .preferredFont(forTextStyle: .caption1)
        translatedLabel.adjustsFontForContentSizeCategory = true
        translatedLabel.textColor = UIColor.white.withAlphaComponent(0.82)
        translatedLabel.numberOfLines = 1
        translatedLabel.lineBreakMode = .byTruncatingTail

        textStack.addArrangedSubview(tagLabel)
        textStack.addArrangedSubview(translatedLabel)
        contentView.addSubview(textStack)

        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            scrimView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrimView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            scrimView.heightAnchor.constraint(equalTo: contentView.heightAnchor, multiplier: 0.6),

            textStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }
}

private final class PasteDetectingTextField: UITextField {
    private var pendingPasteCommand = false

    override func paste(_ sender: Any?) {
        pendingPasteCommand = true
        super.paste(sender)
    }

    func consumePendingPasteFlag() -> Bool {
        let value = pendingPasteCommand
        pendingPasteCommand = false
        return value
    }
}

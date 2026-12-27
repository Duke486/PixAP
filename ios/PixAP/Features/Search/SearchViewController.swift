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

    private struct SearchUpdate: Codable, Sendable {
        let title: String?
        let placeholder: String?
        let trendTags: [TrendTagItem]?
        let trendTagIllustIds: [String: Int]?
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

    struct SearchSuggestionItem: Codable, Hashable, Sendable {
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

    private var pageTitle = ""
    private var placeholderText = ""
    private var trendTags: [TrendTagItem] = []
    private var trendTagIllustIds: [String: Int] = [:]
    private var history: [String] = []
    private var historyMutationEpoch: UInt64 = 0
    private var landingFetchGeneration: UInt64 = 0
    private var suggestions: [SearchSuggestionItem] = []
    private var suggestionCache: [String: [SearchSuggestionItem]] = [:]
    private var aiTranslatedSuggestions: [String: String] = [:]
    private var suggestionTranslationHandles: [String: TranslationHandle] = [:]
    private var historyTitle = ""
    private var clearHistoryTitle = ""
    private var idArtworkLabel = ""
    private var idArtistLabel = ""
    private var idNovelLabel = ""
    private var idPixivisionLabel = ""
    private var photosTitle = ""
    private var filesTitle = ""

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
    var isSearching = false
    private var pendingFocusOnAppear = false
    private(set) var hasContent = false
    var onContentReady: (() -> Void)?

    // MARK: - Views

    let waterfall = WaterfallLayout()
    lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)
    private let refreshControl = UIRefreshControl()
    private let errorStateView = NativeErrorStateView()
    var tableView: UITableView = UITableView(frame: .zero, style: .insetGrouped)

    // Unified Liquid Glass search bar (iPhone top-gliding capsule & iPad centered floating capsule)
    let phoneTitleLabel = UILabel()
    let searchRowContainer = UIView()
    let searchCapsule = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let searchField = PasteDetectingTextField()
    let cameraButton = UIButton(type: .system)
    let phoneCancelButton = UIButton(type: .system)

    // Constraints animated on scroll & search focus (iPhone)
    var phoneTitleTopConstraint: NSLayoutConstraint?
    var searchRowTopConstraint: NSLayoutConstraint?
    var phoneCancelWidthConstraint: NSLayoutConstraint?
    var phoneCancelLeadingConstraint: NSLayoutConstraint?

    // iPad popover backdrop & dropdown card
    let padDismissBackdrop = UIControl()
    let padPopoverCard = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    var padTableHeightConstraint: NSLayoutConstraint?
    var padPopoverVisible = false

    // Dynamic phone/pad chrome switching (supports iPhone Duo fold/unfold without view rebuild).
    var appliedPadLayout = false
    private var didBuildChrome = false
    private var lastLayoutBoundsWidth: CGFloat = 0
    var errorStateTopConstraint: NSLayoutConstraint?
    var searchRowModeConstraints: [NSLayoutConstraint] = []
    var modeLayoutConstraints: [NSLayoutConstraint] = []

    private var resolvedPadLayout: Bool {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size
            : (view.window?.bounds.size ?? .zero)
        return UIDevice.current.isPadOrMac(for: size)
    }

    private var isPad: Bool {
        didBuildChrome ? appliedPadLayout : resolvedPadLayout
    }

    // iPhone scroll collapse geometry
    static let phoneTitleExpandedTop: CGFloat = 6
    static let phoneCapsuleExpandedTop: CGFloat = 50
    private static let phoneCapsuleCollapsedTop: CGFloat = 4
    static let phoneHeaderTotalHeight: CGFloat = 98
    static let phoneHeaderFocusedHeight: CGFloat = 54
    static let padHeaderTotalHeight: CGFloat = 68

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

    override var keyCommands: [UIKeyCommand]? {
        guard isSearching else { return nil }
        let esc = UIKeyCommand(
            input: UIKeyCommand.inputEscape,
            modifierFlags: [],
            action: #selector(dismissSearch)
        )
        esc.wantsPriorityOverSystemBehavior = true
        return [esc]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        refreshLocalizedStrings(language: PixAPRuntime.shared.settings.language)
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
                refreshLocalizedStrings(language: PixAPRuntime.shared.settings.language)
                applyLocalizedChromeToViews()
            }
            if category.contains(.appearance) {
                refreshLandingDomainButton()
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
        trendTagIllustIds = decoded.trendTagIllustIds ?? [:]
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
        refreshLandingDomainButton()
        setContentScrollView(collectionView, for: .all)
        if pendingFocusOnAppear {
            pendingFocusOnAppear = false
            performFocusSearchNow()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyContentInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let desiredPad = resolvedPadLayout
        if didBuildChrome && desiredPad != appliedPadLayout {
            switchLayoutMode(to: desiredPad)
        }
        let width = view.bounds.width
        if width > 1 && abs(width - lastLayoutBoundsWidth) > 0.5 {
            lastLayoutBoundsWidth = width
            waterfall.invalidateLayout()
        }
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
        appliedPadLayout = resolvedPadLayout
        didBuildChrome = true

        phoneTitleLabel.text = pageTitle
        phoneTitleLabel.font = .systemFont(ofSize: 32, weight: .bold)
        phoneTitleLabel.textColor = .label
        phoneTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        searchRowContainer.translatesAutoresizingMaskIntoConstraints = false
        searchRowContainer.backgroundColor = .clear

        searchCapsule.translatesAutoresizingMaskIntoConstraints = false
        searchCapsule.cornerConfiguration = .capsule()

        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        icon.tintColor = .secondaryLabel
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.borderStyle = .none
        searchField.placeholder = placeholderText
        refreshLandingDomainButton()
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
        configureLandingDomainControl()

        searchCapsule.contentView.addSubview(icon)
        searchCapsule.contentView.addSubview(searchField)
        searchCapsule.contentView.addSubview(landingDomainDivider)
        searchCapsule.contentView.addSubview(landingDomainButton)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: searchCapsule.contentView.leadingAnchor, constant: 15),
            icon.centerYAnchor.constraint(equalTo: searchCapsule.contentView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),

            searchField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 9),
            searchField.trailingAnchor.constraint(equalTo: landingDomainDivider.leadingAnchor, constant: -4),
            searchField.topAnchor.constraint(equalTo: searchCapsule.contentView.topAnchor),
            searchField.bottomAnchor.constraint(equalTo: searchCapsule.contentView.bottomAnchor),

            landingDomainDivider.trailingAnchor.constraint(equalTo: landingDomainButton.leadingAnchor, constant: -2),
            landingDomainDivider.centerYAnchor.constraint(equalTo: searchCapsule.contentView.centerYAnchor),
            landingDomainDivider.widthAnchor.constraint(equalToConstant: 0.75),
            landingDomainDivider.heightAnchor.constraint(equalToConstant: 18),

            landingDomainButton.trailingAnchor.constraint(equalTo: searchCapsule.contentView.trailingAnchor, constant: -10),
            landingDomainButton.centerYAnchor.constraint(equalTo: searchCapsule.contentView.centerYAnchor),
            landingDomainButton.heightAnchor.constraint(equalToConstant: 34),
        ])

        searchRowContainer.addSubview(searchCapsule)
        searchRowContainer.addSubview(cameraButton)

        let lang = PixAPRuntime.shared.settings.language
        var cancelCfg = UIButton.Configuration.glass()
        cancelCfg.cornerStyle = .capsule
        cancelCfg.title = PixAPL10n.text("cancel", language: lang, fallback: "取消")
        cancelCfg.titleLineBreakMode = .byClipping
        cancelCfg.baseForegroundColor = .label
        cancelCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        cancelCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 15, weight: .medium)
            return out
        }
        phoneCancelButton.configuration = cancelCfg
        phoneCancelButton.translatesAutoresizingMaskIntoConstraints = false
        phoneCancelButton.setContentHuggingPriority(.required, for: .horizontal)
        phoneCancelButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        phoneCancelButton.alpha = 0
        phoneCancelButton.isHidden = true
        phoneCancelButton.addTarget(self, action: #selector(dismissSearch), for: .touchUpInside)

        padDismissBackdrop.translatesAutoresizingMaskIntoConstraints = false
        padDismissBackdrop.backgroundColor = UIColor.black.withAlphaComponent(0.10)
        padDismissBackdrop.alpha = 0
        padDismissBackdrop.isHidden = true
        padDismissBackdrop.addTarget(self, action: #selector(dismissSearch), for: .touchDown)
        padDismissBackdrop.addTarget(self, action: #selector(dismissSearch), for: .touchUpInside)

        padPopoverCard.translatesAutoresizingMaskIntoConstraints = false
        padPopoverCard.cornerConfiguration = .corners(radius: 22)
        padPopoverCard.contentView.clipsToBounds = true
        padPopoverCard.contentView.layer.cornerRadius = 22
        padPopoverCard.contentView.layer.cornerCurve = .continuous
        padPopoverCard.alpha = 0
        padPopoverCard.isHidden = true
    }

    // 用户决策：3.0 搜索页将识别图片（以图搜图）按钮置于搜索框外右侧作为独立液态玻璃圆形按钮，搜索模式下拉选择器保留框内右侧并采用主题色。
    private func configureCameraButton(_ button: UIButton) {
        let lang = PixAPRuntime.shared.settings.language
        var config = UIButton.Configuration.glass()
        config.cornerStyle = .capsule
        config.image = UIImage(
            systemName: "camera.viewfinder",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        )
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        button.configuration = config
        button.showsMenuAsPrimaryAction = true
        button.menu = makeImageSearchMenu()
        button.accessibilityLabel = PixAPL10n.text("reverse_image_search", language: lang, fallback: "以图搜图")
        button.accessibilityIdentifier = "search-image-search"
    }

    private func makeImageSearchMenu() -> UIMenu {
        let lang = PixAPRuntime.shared.settings.language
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
            title: PixAPL10n.text("reverse_search_from_clipboard", language: lang, fallback: "从剪贴板粘贴"),
            image: UIImage(systemName: "doc.on.clipboard")
        ) { [weak self] _ in
            self?.presentReverseImageSearch(initialSource: .pasteboard)
        }
        return UIMenu(
            title: PixAPL10n.text("reverse_image_search", language: lang, fallback: "以图搜图"),
            children: [photos, files, paste]
        )
    }

    private func refreshLocalizedStrings(language lang: AppLanguage) {
        pageTitle = PixAPL10n.text("search", language: lang, fallback: "搜索")
        placeholderText = PixAPL10n.text("search_word_or_paste_link", language: lang, fallback: "搜索")
        historyTitle = PixAPL10n.text("search_history", language: lang, fallback: "搜索历史")
        clearHistoryTitle = PixAPL10n.text("clear_search_tag_history", language: lang, fallback: "清除")
        idArtworkLabel = PixAPL10n.text("illust_id", language: lang, fallback: "作品 ID")
        idArtistLabel = PixAPL10n.text("painter_id", language: lang, fallback: "画师 ID")
        idNovelLabel = PixAPL10n.text("novel_id", language: lang, fallback: "小说 ID")
        idPixivisionLabel = PixAPL10n.text("pixivision", language: lang, fallback: "Pixivision ID")
        photosTitle = PixAPL10n.text("photos", language: lang, fallback: "相册")
        filesTitle = PixAPL10n.text("files", language: lang, fallback: "文件")
    }

    func applyLocalizedChromeToViews() {
        let lang = PixAPRuntime.shared.settings.language
        phoneTitleLabel.text = pageTitle
        searchField.placeholder = placeholderText
        refreshLandingDomainButton()
        cameraButton.accessibilityLabel = PixAPL10n.text("reverse_image_search", language: lang, fallback: "以图搜图")
        cameraButton.menu = makeImageSearchMenu()
        if !isPad {
            var cancelCfg = phoneCancelButton.configuration ?? UIButton.Configuration.glass()
            cancelCfg.title = PixAPL10n.text("cancel", language: lang, fallback: "取消")
            phoneCancelButton.configuration = cancelCfg
            if isSearching {
                phoneCancelWidthConstraint?.constant = resolvedPhoneCancelButtonWidth()
            }
        }
    }

    // 用户决策：搜索栏取消按钮按实际多语言文本固有宽度自适应，避免日语「キャンセル」或英语「Cancel」被固定宽度截断。
    private func resolvedPhoneCancelButtonWidth() -> CGFloat {
        phoneCancelButton.sizeToFit()
        let intrinsic = ceil(phoneCancelButton.intrinsicContentSize.width)
        let fitted = ceil(phoneCancelButton.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width)
        return max(56, max(intrinsic, fitted))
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
            SearchTrendingHeaderCell.self,
            forCellWithReuseIdentifier: SearchTrendingHeaderCell.reuseID
        )
        collectionView.register(
            TrendTagCell.self,
            forCellWithReuseIdentifier: TrendTagCell.reuseIdentifier
        )

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        view.addSubview(collectionView)
        view.addSubview(errorStateView)
        setContentScrollView(collectionView, for: .all)

        let safe = view.safeAreaLayoutGuide
        let errTop = errorStateView.topAnchor.constraint(
            equalTo: safe.topAnchor,
            constant: isPad ? Self.padHeaderTotalHeight : Self.phoneHeaderTotalHeight
        )
        errorStateTopConstraint = errTop
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            errTop,
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])

        installModeHierarchy(isPad: appliedPadLayout)
    }

    func applyContentInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        let headerH = isPad ? Self.padHeaderTotalHeight : (isSearching ? Self.phoneHeaderFocusedHeight : Self.phoneHeaderTotalHeight)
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
        let baseSide = PixAPLayoutTokens.pageSideInset(isPadLayout: isPad)
        let sectionInsets = UIEdgeInsets(
            top: 4,
            left: baseSide + max(systemLeft, additional.left),
            bottom: 8,
            right: baseSide + systemRight
        )
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        if waterfall.sectionInsets != sectionInsets
            || waterfall.columnSpacing != spacing || waterfall.rowSpacing != spacing {
            waterfall.columnSpacing = spacing
            waterfall.rowSpacing = spacing
            waterfall.sectionInsets = sectionInsets
            waterfall.invalidateLayout()
        }
    }

    /// Requirement #18: Glides the iPhone search capsule cleanly up to `safe.top + 4pt`
    /// as the user scrolls down, fading out the large "搜索" title with zero leftover gap.
    private func updatePhoneChromePosition() {
        guard !isPad else { return }
        let targetTitleTop: CGFloat
        let targetSearchTop: CGFloat
        let targetTitleAlpha: CGFloat
        if isSearching {
            targetTitleAlpha = 0
            targetTitleTop = Self.phoneTitleExpandedTop - 44
            targetSearchTop = Self.phoneCapsuleCollapsedTop
        } else {
            let scrolled = collectionView.contentOffset.y + collectionView.contentInset.top
            let travel = Self.phoneCapsuleExpandedTop - Self.phoneCapsuleCollapsedTop // 46pt
            if scrolled <= 0 {
                // Pulling down for refresh: keep header moving naturally with the pull-down
                // so the refresh control appears cleanly above the grid.
                let pull = min(max(-scrolled, 0), 70)
                targetTitleTop = Self.phoneTitleExpandedTop + pull * 0.45
                targetTitleAlpha = 1
                targetSearchTop = Self.phoneCapsuleExpandedTop + pull * 0.45
            } else {
                let clamped = min(scrolled, travel)
                let progress = clamped / travel
                targetTitleTop = Self.phoneTitleExpandedTop - clamped
                targetTitleAlpha = max(0, 1 - progress * 1.45)
                targetSearchTop = Self.phoneCapsuleExpandedTop - clamped
            }
        }
        // Guard against redundant Auto Layout constraint writes at 120Hz once clamped past travel.
        if let c = phoneTitleTopConstraint, abs(c.constant - targetTitleTop) > 0.25 {
            c.constant = targetTitleTop
        }
        if let c = searchRowTopConstraint, abs(c.constant - targetSearchTop) > 0.25 {
            c.constant = targetSearchTop
        }
        if abs(phoneTitleLabel.alpha - targetTitleAlpha) > 0.005 {
            phoneTitleLabel.alpha = targetTitleAlpha
        }
    }

    private func updatePhoneTableInsets() {
        // The suggestion/history table lives inside the floating Liquid Glass popover card
        // positioned directly below the search bar, so it must NOT add top safe-area insets.
        if tableView.contentInset != .zero {
            tableView.contentInset = .zero
            tableView.scrollIndicatorInsets = .zero
        }
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === collectionView && !isPad {
            updatePhoneChromePosition()
        }
    }

    // MARK: - Pure-Swift Data Fetching

    private func makeSearchUpdate(trendTags: [TrendTagItem]?, trendTagIllustIds: [String: Int]?, history: [String], language lang: AppLanguage) -> SearchUpdate {
        SearchUpdate(
            title: PixAPL10n.text("search", language: lang, fallback: "搜索"),
            placeholder: PixAPL10n.text("search_word_or_paste_link", language: lang, fallback: "搜索"),
            trendTags: trendTags, trendTagIllustIds: trendTagIllustIds, history: history, suggestions: nil,
            historyTitle: PixAPL10n.text("search_history", language: lang, fallback: "搜索历史"),
            clearHistoryTitle: PixAPL10n.text("clear_search_tag_history", language: lang, fallback: "清除"),
            idArtworkLabel: PixAPL10n.text("illust_id", language: lang, fallback: "作品 ID"),
            idArtistLabel: PixAPL10n.text("painter_id", language: lang, fallback: "画师 ID"),
            idPixivisionLabel: PixAPL10n.text("pixivision", language: lang, fallback: "Pixivision ID"),
            photosTitle: PixAPL10n.text("photos", language: lang, fallback: "相册"),
            filesTitle: PixAPL10n.text("files", language: lang, fallback: "文件")
        )
    }

    private func syncHistoryToDiskCache() {
        guard !trendTags.isEmpty else { return }
        NativeFeedDiskCache.save(makeSearchUpdate(trendTags: trendTags, trendTagIllustIds: trendTagIllustIds, history: history, language: PixAPRuntime.shared.settings.language), slot: "search")
    }

    func fetchLanding() {
        landingFetchGeneration &+= 1
        let generation = landingFetchGeneration
        let capturedEpoch = historyMutationEpoch
        Task { [weak self] in
            guard let self else { return }
            let runtime = PixAPRuntime.shared
            let lang = runtime.settings.language
            let historyList = ((try? runtime.tagHistoryStore.all(type: 0)) ?? []).map(\.name)
            do {
                let rawTags = try await runtime.api.getIllustTrendTags()
                guard runtime === PixAPRuntime.shared else { return }
                let muteSnap = await runtime.makeMuteFilterSnapshot()
                let quality = runtime.settings.feedPreviewQuality
                var illustIds: [String: Int] = [:]
                let trends: [TrendTagItem] = rawTags.compactMap { t in
                    if muteSnap.isTagMuted(name: t.tag, translatedName: t.translatedName) { return nil }
                    if let ill = t.illust, muteSnap.isUserMuted(userId: ill.user.id) || muteSnap.isMuted(ill) { return nil }
                    if let id = t.illust?.id, id > 0 { illustIds[t.tag] = id }
                    let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(t.illust?.cardPreviewURL(feedPreviewQuality: quality))
                    return TrendTagItem(tag: t.tag, translatedName: t.translatedName, imagePath: p, imageUrl: u)
                }
                await MainActor.run {
                    guard self.landingFetchGeneration == generation else { return }
                    let effectiveHistory = (self.historyMutationEpoch == capturedEpoch) ? historyList : self.history
                    let update = self.makeSearchUpdate(trendTags: trends, trendTagIllustIds: illustIds, history: effectiveHistory, language: lang)
                    self.errorStateView.hide()
                    self.cacheIllustTrendsForLandingSwitch(tags: trends, illustIds: illustIds)
                    if !trends.isEmpty { NativeFeedDiskCache.save(update, slot: "search") }
                    if self.selectedLandingDomain == .novel {
                        self.fetchNovelTrendsForLanding()
                    } else {
                        self.apply(update, fromCache: false)
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.landingFetchGeneration == generation else { return }
                    let effectiveHistory = (self.historyMutationEpoch == capturedEpoch) ? historyList : self.history
                    let update = self.makeSearchUpdate(trendTags: nil, trendTagIllustIds: nil, history: effectiveHistory, language: lang)
                    let wasManualRefresh = self.refreshControl.isRefreshing
                    self.apply(update, fromCache: false)
                    if self.trendTags.isEmpty {
                        self.errorStateView.show(message: error.localizedDescription) { [weak self] in self?.fetchLanding() }
                    } else if wasManualRefresh {
                        NativeHUD.showError(error.localizedDescription)
                    }
                }
            }
        }
    }

    func applyLandingTrendTags(_ tags: [TrendTagItem], illustIds: [String: Int]) {
        trendTags = tags
        trendTagIllustIds = illustIds
        waterfall.invalidateLayout()
        collectionView.reloadData()
    }

    func reloadHistoryFromStore() {
        historyMutationEpoch &+= 1
        history = ((try? PixAPRuntime.shared.tagHistoryStore.all(type: 0)) ?? []).map(\.name)
        syncHistoryToDiskCache()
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
            if let illustIds = update.trendTagIllustIds { self.trendTagIllustIds = illustIds }
            if let history = update.history { self.history = history }
            if !hasContent && !self.trendTags.isEmpty {
                hasContent = true
                onContentReady?()
            }
            return
        }
        let lang = PixAPRuntime.shared.settings.language
        refreshLocalizedStrings(language: lang)
        applyLocalizedChromeToViews()

        let previousTags = self.trendTags
        if let trendTags = update.trendTags { self.trendTags = trendTags }
        if let illustIds = update.trendTagIllustIds { self.trendTagIllustIds = illustIds }
        if let history = update.history { self.history = history }
        if !isSearching, let suggestions = update.suggestions { self.suggestions = suggestions }

        if fromCache || previousTags != self.trendTags {
            if !fromCache && !previousTags.isEmpty && previousTags.count == self.trendTags.count {
                for indexPath in collectionView.indexPathsForVisibleItems where indexPath.section == 1 {
                    guard self.trendTags.indices.contains(indexPath.item),
                          let cell = collectionView.cellForItem(at: indexPath) as? TrendTagCell else { continue }
                    let item = self.trendTags[indexPath.item]
                    cell.configure(with: item, illustId: self.resolvedCoverIllustId(for: item), crossfadeInPlace: true)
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
        let isComposingIME = searchField.markedTextRange != nil
        let allowAutoJump = isPasteAction && !isComposingIME
        handleQueryChange(searchField.text ?? "", allowAutoLinkJump: allowAutoJump, skipRemoteAutocomplete: isComposingIME)
    }

    @objc private func handleSubmit() {
        submitQuery(searchField.text ?? "")
        dismissSearch()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        handleSubmit()
        return true
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        if isSearching {
            setSearching(false)
            lastNotifiedQuery = nil
        }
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

    private func performFocusSearchNow() {
        setSearching(true)
        rebuildSections()
        if !searchField.isFirstResponder {
            searchField.becomeFirstResponder()
        }
    }

    func focusSearch() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.isViewLoaded, self.view.window != nil else {
                self.pendingFocusOnAppear = true
                self.loadViewIfNeeded()
                return
            }
            self.pendingFocusOnAppear = false
            self.performFocusSearchNow()
        }
    }

    // 用户决策：双击或再次点击底部/侧栏「搜索」Tab 时直接聚焦搜索输入框并唤起键盘（类似 Apple 原生 App 交互）；
    // 若已处于搜索输入态且键盘已展开，则滚动历史/联想列表回顶。
    func handleSearchTabReselect() {
        if isSearching {
            if !searchField.isFirstResponder {
                searchField.becomeFirstResponder()
            } else {
                scrollToTop()
            }
        } else {
            focusSearch()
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

    func endSearchEditing() { searchField.resignFirstResponder() }

    func setSearching(_ searching: Bool) {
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

        // 用户决策：iPhone 搜索输入态不再用白底遮挡热搜卡，而是保留底层热搜可见并以悬浮液态玻璃卡承载历史与联想。
        if searching {
            padDismissBackdrop.isHidden = false
            phoneCancelButton.isHidden = false
        }
        phoneCancelWidthConstraint?.constant = searching ? resolvedPhoneCancelButtonWidth() : 0
        phoneCancelLeadingConstraint?.constant = searching ? 8 : 0
        updatePhoneChromePosition()

        UIView.animate(springDuration: 0.30, bounce: 0.08, initialSpringVelocity: 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.applyContentInsets()
            self.view.layoutIfNeeded()
            self.phoneCancelButton.alpha = searching ? 1 : 0
            self.padDismissBackdrop.alpha = searching ? 1 : 0
        } completion: { _ in
            if !self.isSearching {
                self.padDismissBackdrop.isHidden = true
                self.phoneCancelButton.isHidden = true
            }
        }
        if !searching {
            updatePadPopoverVisibility(show: false, animated: true)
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

    private func handleQueryChange(_ text: String, allowAutoLinkJump: Bool = false, skipRemoteAutocomplete: Bool = false) {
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

        if skipRemoteAutocomplete {
            autocompleteTask?.cancel()
            autocompleteTask = nil
        } else if text != lastNotifiedQuery {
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
        let contentH = computePadPopoverContentHeight()
        let showCard = isSearching && contentH > 1
        UIView.performWithoutAnimation {
            self.tableView.reloadData()
            if self.padTableHeightConstraint?.constant != contentH {
                self.padTableHeightConstraint?.constant = contentH
            }
            self.padPopoverCard.superview?.layoutIfNeeded()
            self.tableView.layoutIfNeeded()
        }
        updatePadPopoverVisibility(show: showCard, animated: !padPopoverVisible || !showCard)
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
        PixAPNavigationBus.navigate(.searchResult(word: trimmed, initialDomainIndex: selectedLandingDomain.rawValue))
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
        do {
            try PixAPRuntime.shared.tagHistoryStore.deleteAll(type: 0)
            historyMutationEpoch &+= 1
            history.removeAll()
            syncHistoryToDiskCache()
            rebuildSections()
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    // MARK: - UICollectionViewDataSource

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        trendTags.isEmpty ? 0 : 2
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        section == 0 ? 1 : trendTags.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        if indexPath.section == 0 {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SearchTrendingHeaderCell.reuseID,
                for: indexPath
            ) as! SearchTrendingHeaderCell
            let lang = PixAPRuntime.shared.settings.language
            let title = displayedTrendsDomain == .novel
                ? PixAPL10n.text("search_trending_novel_tags", language: lang, fallback: "热门小说 Tag")
                : PixAPL10n.text("search_trending_illust_tags", language: lang, fallback: "热门插画 Tag")
            cell.configure(title: title)
            return cell
        }
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: TrendTagCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? TrendTagCell, trendTags.indices.contains(indexPath.item) {
            let item = trendTags[indexPath.item]
            cell.configure(with: item, illustId: resolvedCoverIllustId(for: item))
        }
        return cell
    }

    // MARK: - UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard indexPath.section == 1, trendTags.indices.contains(indexPath.item) else { return }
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

    private func resolvedCoverIllustId(for item: TrendTagItem) -> Int? {
        if let id = trendTagIllustIds[item.tag], id > 0 {
            return id
        }
        if let rawURL = item.imageUrl,
           let match = rawURL.range(of: #"/(\d+)_p\d+"#, options: .regularExpression) {
            let slice = rawURL[match].dropFirst()
            if let underscore = slice.firstIndex(of: "_"),
               let parsed = Int(slice[..<underscore]),
               parsed > 0 {
                return parsed
            }
        }
        return nil
    }

    private func makeTrendTagPreviewController(
        for item: TrendTagItem,
        cachedImage: UIImage?
    ) -> UIViewController {
        let previewVC = UIViewController()
        previewVC.view.backgroundColor = .secondarySystemBackground
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        previewVC.view.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: previewVC.view.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: previewVC.view.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: previewVC.view.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: previewVC.view.bottomAnchor),
        ])

        let targetW: CGFloat = isPad ? 340 : 300
        let preferredSize: (UIImage) -> CGSize = { image in
            let w = max(1, image.size.width)
            let h = max(1, image.size.height)
            let ratio = min(max(h / w, 0.55), 1.65)
            return CGSize(width: targetW, height: round(targetW * ratio))
        }

        if let image = cachedImage ?? NativeArtworkImageLoader.shared.cachedImage(path: item.imagePath, url: item.imageUrl) {
            imageView.image = image
            previewVC.preferredContentSize = preferredSize(image)
        } else {
            previewVC.preferredContentSize = CGSize(width: targetW, height: round(targetW * 1.15))
            _ = NativeArtworkImageLoader.shared.loadImage(
                path: item.imagePath,
                url: item.imageUrl,
                priority: true
            ) { [weak previewVC, weak imageView] image in
                guard let previewVC, let imageView, let image else { return }
                imageView.setArtworkImage(image, animated: true, duration: 0.2)
                previewVC.preferredContentSize = preferredSize(image)
            }
        }
        return previewVC
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard indexPath.section == 1, trendTags.indices.contains(indexPath.item) else { return nil }
        let item = trendTags[indexPath.item]
        let lang = PixAPRuntime.shared.settings.language
        let coverIllustId = resolvedCoverIllustId(for: item)
        let cachedCover = (collectionView.cellForItem(at: indexPath) as? TrendTagCell)?.currentArtworkImage
        let identifier: NSCopying? = coverIllustId.map { NSNumber(value: $0) }
        let previewProvider: UIContextMenuContentPreviewProvider? = coverIllustId == nil
            ? nil
            : { [weak self] in
                self?.makeTrendTagPreviewController(for: item, cachedImage: cachedCover)
            }

        return UIContextMenuConfiguration(identifier: identifier, previewProvider: previewProvider) { _ in
            var actions: [UIMenuElement] = []
            if let illustId = coverIllustId {
                actions.append(UIAction(
                    title: PixAPL10n.text("trend_tag_view_cover_artwork", language: lang, fallback: "查看封面作品"),
                    image: UIImage(systemName: "photo")
                ) { _ in
                    PixAPHaptics.selection()
                    PixAPNavigationBus.navigate(.artwork(id: illustId))
                })
            }
            actions.append(UIAction(
                title: PixAPL10n.text("copy_tag", language: lang, fallback: "复制标签"),
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                UIPasteboard.general.string = item.tag
                PixAPHaptics.notification(.success)
            })
            actions.append(UIAction(
                title: PixAPL10n.text("mute_tag", language: lang, fallback: "屏蔽标签"),
                image: UIImage(systemName: "eye.slash"),
                attributes: .destructive
            ) { _ in
                NativeCoreService.shared.muteTag(name: item.tag)
            })
            return UIMenu(title: "", children: actions)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionCommitAnimating
    ) {
        guard let idNumber = configuration.identifier as? NSNumber else { return }
        let illustId = idNumber.intValue
        guard illustId > 0 else { return }
        animator.preferredCommitStyle = .pop
        animator.addCompletion {
            PixAPHaptics.selection()
            PixAPNavigationBus.navigate(.artwork(id: illustId))
        }
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(
        _ layout: WaterfallLayout,
        heightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat {
        if indexPath.section == 0 { return SearchTrendingHeaderCell.preferredHeight }
        let ratio: CGFloat = isPad ? 1.04 : 1.15
        return min(max(round(width * ratio), 140), 280)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        section == 0 ? 1 : preferredColumnCount()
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
        cell.backgroundColor = .clear
        cell.backgroundConfiguration = .clear()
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
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: 10, leading: isPad ? 18 : 16, bottom: 10, trailing: isPad ? 18 : 16
        )
        content.textProperties.numberOfLines = 1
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
        do {
            try PixAPRuntime.shared.tagHistoryStore.delete(name: item, type: 0)
            historyMutationEpoch &+= 1
            if let index = history.firstIndex(of: item) { history.remove(at: index) }
            syncHistoryToDiskCache()
            DispatchQueue.main.async { [weak self] in self?.rebuildSections() }
        } catch {
            NativeHUD.showError(error.localizedDescription)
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
        clearButton.setTitleColor(.tintColor, for: .normal)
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

extension SearchViewController {
    func makeSuggestionTableView(isPad pad: Bool) -> UITableView {
        // 用户决策：搜索页输入态在 iPhone 与 iPad 均采用悬浮液态玻璃卡片承载搜索历史与联想，保留底层热搜可见。
        let tv = UITableView(frame: .zero, style: .plain)
        tv.translatesAutoresizingMaskIntoConstraints = false
        tv.backgroundColor = .clear
        tv.dataSource = self
        tv.delegate = self
        tv.rowHeight = UITableView.automaticDimension
        tv.estimatedRowHeight = 46
        tv.sectionHeaderTopPadding = 0
        tv.keyboardDismissMode = .none
        tv.contentInsetAdjustmentBehavior = .never
        tv.contentInset = .zero
        tv.scrollIndicatorInsets = .zero
        tv.separatorColor = UIColor.separator.withAlphaComponent(0.32)
        tv.separatorInset = UIEdgeInsets(top: 0, left: 48, bottom: 0, right: 16)
        return tv
    }

    func installModeHierarchy(isPad pad: Bool) {
        NSLayoutConstraint.deactivate(modeLayoutConstraints)
        NSLayoutConstraint.deactivate(searchRowModeConstraints)
        modeLayoutConstraints.removeAll()
        searchRowModeConstraints.removeAll()

        phoneTitleTopConstraint = nil
        searchRowTopConstraint = nil
        phoneCancelWidthConstraint = nil
        phoneCancelLeadingConstraint = nil
        padTableHeightConstraint = nil
        padPopoverVisible = false

        tableView.removeFromSuperview()
        phoneTitleLabel.removeFromSuperview()
        phoneCancelButton.removeFromSuperview()
        padDismissBackdrop.removeFromSuperview()
        padPopoverCard.removeFromSuperview()
        searchRowContainer.removeFromSuperview()

        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        waterfall.columnSpacing = spacing
        waterfall.rowSpacing = spacing
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: pad)
        waterfall.sectionInsets = UIEdgeInsets(top: 4, left: side, bottom: 8, right: side)
        errorStateTopConstraint?.constant = pad ? Self.padHeaderTotalHeight : Self.phoneHeaderTotalHeight

        tableView = makeSuggestionTableView(isPad: pad)
        let safe = view.safeAreaLayoutGuide

        if pad {
            padDismissBackdrop.alpha = 0
            padDismissBackdrop.isHidden = true
            padPopoverCard.alpha = 0
            padPopoverCard.isHidden = true
            collectionView.isHidden = false
            collectionView.alpha = 1

            searchRowModeConstraints = [
                searchCapsule.leadingAnchor.constraint(equalTo: searchRowContainer.leadingAnchor),
                searchCapsule.trailingAnchor.constraint(equalTo: cameraButton.leadingAnchor, constant: -10),
                searchCapsule.topAnchor.constraint(equalTo: searchRowContainer.topAnchor),
                searchCapsule.bottomAnchor.constraint(equalTo: searchRowContainer.bottomAnchor),

                cameraButton.trailingAnchor.constraint(equalTo: searchRowContainer.trailingAnchor),
                cameraButton.centerYAnchor.constraint(equalTo: searchRowContainer.centerYAnchor),
                cameraButton.widthAnchor.constraint(equalToConstant: 48),
                cameraButton.heightAnchor.constraint(equalToConstant: 48),
            ]
            NSLayoutConstraint.activate(searchRowModeConstraints)

            padPopoverCard.contentView.addSubview(tableView)
            view.addSubview(padDismissBackdrop)
            view.addSubview(padPopoverCard)
            view.addSubview(searchRowContainer)

            let preferredWidth = searchRowContainer.widthAnchor.constraint(equalToConstant: 520)
            preferredWidth.priority = .defaultHigh
            let dynamicTableHeight = tableView.heightAnchor.constraint(equalToConstant: 0)
            dynamicTableHeight.priority = .defaultHigh
            padTableHeightConstraint = dynamicTableHeight

            modeLayoutConstraints = [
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
            ]
            NSLayoutConstraint.activate(modeLayoutConstraints)
        } else {
            phoneCancelButton.alpha = 0
            phoneCancelButton.isHidden = true
            searchRowContainer.addSubview(phoneCancelButton)

            let cancelWidth = phoneCancelButton.widthAnchor.constraint(equalToConstant: 0)
            let cancelLead = phoneCancelButton.leadingAnchor.constraint(equalTo: cameraButton.trailingAnchor, constant: 0)
            phoneCancelWidthConstraint = cancelWidth
            phoneCancelLeadingConstraint = cancelLead

            searchRowModeConstraints = [
                searchCapsule.leadingAnchor.constraint(equalTo: searchRowContainer.leadingAnchor),
                searchCapsule.trailingAnchor.constraint(equalTo: cameraButton.leadingAnchor, constant: -8),
                searchCapsule.topAnchor.constraint(equalTo: searchRowContainer.topAnchor),
                searchCapsule.bottomAnchor.constraint(equalTo: searchRowContainer.bottomAnchor),

                cameraButton.centerYAnchor.constraint(equalTo: searchRowContainer.centerYAnchor),
                cameraButton.widthAnchor.constraint(equalToConstant: 44),
                cameraButton.heightAnchor.constraint(equalToConstant: 44),

                cancelLead,
                phoneCancelButton.trailingAnchor.constraint(equalTo: searchRowContainer.trailingAnchor),
                phoneCancelButton.centerYAnchor.constraint(equalTo: searchRowContainer.centerYAnchor),
                phoneCancelButton.heightAnchor.constraint(equalToConstant: 42),
                cancelWidth,
            ]
            NSLayoutConstraint.activate(searchRowModeConstraints)

            padDismissBackdrop.alpha = 0
            padDismissBackdrop.isHidden = true
            padPopoverCard.alpha = 0
            padPopoverCard.isHidden = true
            collectionView.isHidden = false
            collectionView.alpha = 1
            phoneTitleLabel.alpha = 1
            padPopoverCard.contentView.addSubview(tableView)
            view.addSubview(padDismissBackdrop)
            view.addSubview(padPopoverCard)
            view.addSubview(phoneTitleLabel)
            view.addSubview(searchRowContainer)

            let titleTop = phoneTitleLabel.topAnchor.constraint(equalTo: safe.topAnchor, constant: Self.phoneTitleExpandedTop)
            let rowTop = searchRowContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: Self.phoneCapsuleExpandedTop)
            let dynamicTableHeight = tableView.heightAnchor.constraint(equalToConstant: 0)
            dynamicTableHeight.priority = .defaultHigh
            phoneTitleTopConstraint = titleTop
            searchRowTopConstraint = rowTop
            padTableHeightConstraint = dynamicTableHeight

            modeLayoutConstraints = [
                padDismissBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
                padDismissBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                padDismissBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                padDismissBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                padPopoverCard.topAnchor.constraint(equalTo: searchRowContainer.bottomAnchor, constant: 8),
                padPopoverCard.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: PixAPLayoutTokens.pageSideInsetPhone),
                padPopoverCard.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPhone),
                padPopoverCard.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -10),

                tableView.topAnchor.constraint(equalTo: padPopoverCard.contentView.topAnchor, constant: 6),
                tableView.leadingAnchor.constraint(equalTo: padPopoverCard.contentView.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: padPopoverCard.contentView.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: padPopoverCard.contentView.bottomAnchor, constant: -6),
                dynamicTableHeight,

                titleTop,
                phoneTitleLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: PixAPLayoutTokens.pageSideInsetPhone),
                phoneTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPhone),

                rowTop,
                searchRowContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: PixAPLayoutTokens.pageSideInsetPhone),
                searchRowContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPhone),
                searchRowContainer.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.searchCapsuleHeight(isPadLayout: false)),
            ]
            NSLayoutConstraint.activate(modeLayoutConstraints)
        }
    }

    func switchLayoutMode(to nextPad: Bool) {
        if isSearching {
            endSearchEditing()
            setSearching(false)
        }
        appliedPadLayout = nextPad
        installModeHierarchy(isPad: nextPad)
        applyLocalizedChromeToViews()
        applyContentInsets()
        waterfall.invalidateLayout()
        collectionView.reloadData()
    }
}

/// 3.0 Search landing domain selector (`插画 / 漫画 / 小说 / 画师`), placed inside the
/// right edge of the main search capsule and synced directly into `SearchResultViewController`.
// 用户决策：3.0 搜索页将作品类型下拉选择器外移至搜索框内右侧；切为「小说」时底层热搜卡立即切换为小说热搜，输入态历史/联想采用悬浮液态玻璃卡而非白底遮挡。
enum PixAPSearchLandingDomain: Int, CaseIterable {
    case illust = 0
    case manga = 1
    case novel = 2
    case artist = 3

    func title(language: AppLanguage) -> String {
        switch self {
        case .illust: return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .manga: return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel: return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .artist: return PixAPL10n.text("home_tab_artists", language: language, fallback: "画师")
        }
    }

    var symbolName: String {
        switch self {
        case .illust: return "photo"
        case .manga: return "book.pages"
        case .novel: return "text.book.closed"
        case .artist: return "person.crop.circle"
        }
    }
}

private final class SearchLandingDomainState {
    var selectedDomain: PixAPSearchLandingDomain = .illust
    var displayedTrendsDomain: PixAPSearchLandingDomain = .illust
    var cachedIllustTrends: [TrendTagItem] = []
    var cachedIllustTagIds: [String: Int] = [:]
    var cachedNovelTrends: [TrendTagItem] = []
    var novelTrendTask: Task<Void, Never>?
    let domainDivider = UIView()
    let domainButton = UIButton(type: .system)
}

private var searchLandingDomainStateKey: UInt8 = 0

extension SearchViewController {
    private var landingDomainState: SearchLandingDomainState {
        if let existing = objc_getAssociatedObject(self, &searchLandingDomainStateKey) as? SearchLandingDomainState {
            return existing
        }
        let fresh = SearchLandingDomainState()
        objc_setAssociatedObject(self, &searchLandingDomainStateKey, fresh, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return fresh
    }

    var selectedLandingDomain: PixAPSearchLandingDomain {
        landingDomainState.selectedDomain
    }

    var displayedTrendsDomain: PixAPSearchLandingDomain {
        landingDomainState.displayedTrendsDomain
    }

    var landingDomainButton: UIButton { landingDomainState.domainButton }
    var landingDomainDivider: UIView { landingDomainState.domainDivider }

    func configureLandingDomainControl() {
        let state = landingDomainState
        state.domainDivider.backgroundColor = UIColor.separator.withAlphaComponent(0.35)
        state.domainDivider.isUserInteractionEnabled = false
        state.domainDivider.translatesAutoresizingMaskIntoConstraints = false

        state.domainButton.showsMenuAsPrimaryAction = true
        state.domainButton.translatesAutoresizingMaskIntoConstraints = false
        state.domainButton.setContentHuggingPriority(.required, for: .horizontal)
        state.domainButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        state.domainButton.accessibilityIdentifier = "search-landing-domain-dropdown"
        refreshLandingDomainButton()
    }

    func refreshLandingDomainButton() {
        let state = landingDomainState
        let lang = PixAPRuntime.shared.settings.language
        let current = state.selectedDomain

        var cfg = UIButton.Configuration.plain()
        cfg.title = current.title(language: lang)
        cfg.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        )
        cfg.imagePlacement = .trailing
        cfg.imagePadding = 3
        // 用户决策：3.0 搜索模式下拉选择器采用主题强调色。
        let accent = view.window?.tintColor ?? view.tintColor ?? AppleThemeTokens.pixivBlue
        cfg.baseForegroundColor = accent
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 7, bottom: 4, trailing: 4)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13.5, weight: .semibold)
            return out
        }
        state.domainButton.configuration = cfg

        let actions = PixAPSearchLandingDomain.allCases.map { domain in
            UIAction(
                title: domain.title(language: lang),
                image: UIImage(systemName: domain.symbolName),
                state: domain == current ? .on : .off
            ) { [weak self] _ in
                self?.selectLandingDomain(domain)
            }
        }
        state.domainButton.menu = UIMenu(children: actions)
    }

    func cacheIllustTrendsForLandingSwitch(tags: [TrendTagItem], illustIds: [String: Int]) {
        guard !tags.isEmpty else { return }
        landingDomainState.cachedIllustTrends = tags
        landingDomainState.cachedIllustTagIds = illustIds
        if landingDomainState.selectedDomain != .novel {
            landingDomainState.displayedTrendsDomain = .illust
        }
    }

    func selectDemoDomain(_ index: Int) {
        if let domain = PixAPSearchLandingDomain(rawValue: index) {
            selectLandingDomain(domain)
        }
    }

    func selectLandingDomain(_ domain: PixAPSearchLandingDomain) {
        let state = landingDomainState
        guard state.selectedDomain != domain else { return }
        if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
        state.selectedDomain = domain
        refreshLandingDomainButton()

        if domain == .novel {
            if !state.cachedNovelTrends.isEmpty {
                state.displayedTrendsDomain = .novel
                applyLandingTrendTags(state.cachedNovelTrends, illustIds: [:])
            } else {
                fetchNovelTrendsForLanding()
            }
        } else if !state.cachedIllustTrends.isEmpty {
            state.displayedTrendsDomain = .illust
            applyLandingTrendTags(state.cachedIllustTrends, illustIds: state.cachedIllustTagIds)
        }
    }

    func fetchNovelTrendsForLanding() {
        let state = landingDomainState
        state.novelTrendTask?.cancel()
        state.novelTrendTask = Task { [weak self] in
            guard let self else { return }
            do {
                let raw = try await PixAPRuntime.shared.api.getNovelTrendTags()
                guard !Task.isCancelled else { return }
                let core = NativeCoreService.shared
                let mapped: [TrendTagItem] = raw.map { item in
                    let (p, u) = core.resolveLocalOrRemote(item.coverURL)
                    return TrendTagItem(
                        tag: item.tag,
                        translatedName: item.translatedName,
                        imagePath: p,
                        imageUrl: u
                    )
                }
                await MainActor.run {
                    self.landingDomainState.cachedNovelTrends = mapped
                    if self.landingDomainState.selectedDomain == .novel {
                        self.landingDomainState.displayedTrendsDomain = .novel
                        self.applyLandingTrendTags(mapped, illustIds: [:])
                    }
                }
            } catch {
                // Keep existing background cards intact if novel trends fail transiently.
            }
        }
    }
}

/// Clean section header displayed above the Search landing trending tag grid
/// (`热门插画 Tag` / `热门小说 Tag`).
final class SearchTrendingHeaderCell: UICollectionViewCell {
    static let reuseID = "SearchTrendingHeaderCell"
    static let preferredHeight: CGFloat = 30

    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        titleLabel.font = .systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configure(title: String) {
        titleLabel.text = title
    }
}

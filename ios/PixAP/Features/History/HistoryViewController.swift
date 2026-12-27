import LocalAuthentication
import PixAPCore
import SwiftUI
import UIKit

/// Redesigned modern native Apple browsing history screen (Requirement #14).
///
/// - Clean search bar filtering by title, artist, or artwork ID.
/// - Chronological grouping (今天 / 昨天 / 更早) with modern luminous cards,
///   smooth `0.22s` image fade-in, context-menu delete & author jump, and a
///   navigation-bar Clear All confirmation action (zero floating trash FAB!).
/// - Tapping any history item opens Native `ArtworkPagerViewController` with
///   physics-driven `UIViewController.Transition.zoom` ("一镜到底").
final class HistoryViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UITextFieldDelegate,
    ArtworkZoomSourceProviding {

    enum HistoryCategory: Int {
        case illust = 0
        case novel = 1
    }

    struct HistoryGroup {
        let title: String
        let items: [HistoryEntry]
        let cards: [ArtworkCardItem]
    }

    var collectionView: UICollectionView!
    var directDownloadLongPressHandler: ArtworkCardDirectDownloadLongPressHandler?
    var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?
    let novelListModel = HistoryNovelListModel()
    var novelHostingController: UIHostingController<HistoryNovelListView>!
    private let searchCapsule = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let searchField = UITextField()
    // 用户决策：历史记录搜索框下方提供「插画 / 小说」单层液态玻璃小胶囊，统一承载插画与小说浏览历史；下滑内容时隐藏，上滑或回顶立即浮现。
    let categorySegmented = LiquidGlassSegmentedControl(items: [])
    // 用户决策：历史记录锁定界面移除背景卡片，极简呈现图标、单行提示与液态玻璃解锁按钮。
    private let lockStack = UIStackView()
    private var didApplyInitialOffset = false
    private var lastSafeAreaInsets: UIEdgeInsets = .zero
    private var lastCollectionWidth: CGFloat = 0
    private var privacyOverlayView: UIView?
    var isCategoryCapsuleHidden = false
    var isSearchBarVisible = false
    private var categoryTopToSearchConstraint: NSLayoutConstraint?
    private var categoryTopToSafeConstraint: NSLayoutConstraint?
    private var searchCapsuleLeadingConstraint: NSLayoutConstraint?
    private var searchCapsuleTrailingConstraint: NSLayoutConstraint?
    private var searchCapsuleHeightConstraint: NSLayoutConstraint?
    var scrollTrackingY: CGFloat = 0
    var scrollDirectionAnchorY: CGFloat = 0

    var selectedCategory: HistoryCategory = .illust
    var lastHistoryItems: [HistoryEntry] = []
    var allNovelHistoryRecords: [NovelHistoryRecord] = []
    private var hasAnyIllustHistory: Bool = false
    var hasAnyNovelHistory: Bool = false
    var groups: [HistoryGroup] = []
    var flatCards: [ArtworkCardItem] = []
    var bookmarkedOverrides: [Int: Bool] = [:]
    var pendingBookmarkTokens: [Int: UUID] = [:]
    var confirmedBookmarkEvents: [Int: (isBookmarked: Bool, seq: UInt64)] = [:]
    var lastLoadedAccountScope: AuthSessionManager.ActiveAccountScopeSnapshot?
    var bookmarkBackfillListenerId: UUID?
    private var skipNextViewDidAppearReload = false
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    var searchQuery: String = ""
    private var searchDebounce: DispatchWorkItem?
    private var fetchGeneration: Int = 0
    // Requirement #13: ALWAYS start locked (fail-closed) until Face ID / biometric auth succeeds!
    var isUnlocked: Bool = false
    private var isAuthenticating: Bool = false
    private var isShowingAuthFailedHint: Bool = false
    private var isShowingAuthUnavailableHint: Bool = false
    private let lockHintLabel = UILabel()
    private let unlockButton = UIButton(type: .system)

    struct ToolbarState: Equatable {
        let isUnlocked: Bool
        let hasIllustHistory: Bool
        let hasNovelHistory: Bool
        var canClearHistory: Bool { isUnlocked && (hasIllustHistory || hasNovelHistory) }
    }

    var onCanClearChanged: ((Bool) -> Void)?
    var onToolbarStateChanged: ((ToolbarState) -> Void)?
    var toolbarState: ToolbarState {
        ToolbarState(
            isUnlocked: isUnlocked,
            hasIllustHistory: hasAnyIllustHistory,
            hasNovelHistory: hasAnyNovelHistory
        )
    }
    var canClearHistory: Bool {
        toolbarState.canClearHistory
    }

    func notifyCanClearChanged() {
        let state = toolbarState
        onCanClearChanged?(state.canClearHistory)
        onToolbarStateChanged?(state)
    }

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        searchDebounce?.cancel()
        if let listenerId = bookmarkBackfillListenerId {
            Task { await HistoryBookmarkBackfillCoordinator.shared.removeListener(id: listenerId) }
        }
        if let overlay = privacyOverlayView {
            DispatchQueue.main.async {
                overlay.removeFromSuperview()
            }
        }
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        buildCollectionView()
        buildNovelHistoryList()
        buildSearchHeader()
        buildBiometricLockCard()
        applyLocalizedChrome()
        if isHistoryLockRequired {
            lockHistory(clearData: true)
        } else {
            skipNextViewDidAppearReload = true
            unlockAndLoad()
        }

        NotificationCenter.default.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSettingsDidChange), name: .pixapSettingsDidChange, object: nil)
        registerBookmarkAndAccountObservers()
        installHistoryGestures()

        // 用户决策：历史记录隐私防线与统计页对齐，退后台立即重锁并关闭顶层模态页；失活期间仅叠加临时防窥模糊，避免拉通知中心误锁。
        NotificationCenter.default.addObserver(self, selector: #selector(handleAppDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAppWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAppDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    func l10n(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    private var isHistoryLockRequired: Bool {
        let rt = PixAPRuntime.shared
        #if targetEnvironment(simulator)
        if rt.isDemoMode, ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] == "history_locked" {
            return true
        }
        #endif
        if rt.isDemoMode { return false }
        return rt.settings.historyStatsLockEnabled
    }

    @objc private func handleSettingsDidChange() {
        guard isViewLoaded else { return }
        config = NativeCoreService.shared.currentDisplayConfig(containerSize: view.bounds.size)
        applyLocalizedChrome()
        if !isHistoryLockRequired && !isUnlocked {
            unlockAndLoad()
            return
        }
        if isUnlocked {
            rebuildGroups(from: lastHistoryItems)
            updateEmptyState()
            collectionView.reloadData()
            notifyCanClearChanged()
        }
    }

    private func applyLocalizedChrome() {
        let lang = PixAPRuntime.shared.settings.language
        novelListModel.language = lang
        searchField.placeholder = l10n("history_search_placeholder", fallback: "搜索标题、画师或作品")
        let titles = [
            l10n("tab_illust", fallback: "插画"),
            l10n("novel", fallback: "小说"),
        ]
        if categorySegmented.titles != titles {
            categorySegmented.configure(titles: titles, selectedIndex: selectedCategory.rawValue)
        } else {
            categorySegmented.setSelectedIndex(selectedCategory.rawValue, animated: false)
        }
        if isShowingAuthUnavailableHint {
            lockHintLabel.text = l10n("lock_minimal_unavailable", fallback: "设备未开启面容 ID 或锁屏密码，无法解锁查看")
        } else if isShowingAuthFailedHint {
            lockHintLabel.text = l10n("lock_minimal_failed", fallback: "验证未通过，请重试")
        } else {
            lockHintLabel.text = l10n("lock_minimal_hint", fallback: "使用屏锁即可查看")
        }
        if var cfg = unlockButton.configuration {
            cfg.title = l10n("lock_minimal_unlock", fallback: "解锁")
            unlockButton.configuration = cfg
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyLocalizedChrome()
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        collectionView.reloadData()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyScrollInsets()
        if lastSafeAreaInsets != view.safeAreaInsets {
            lastSafeAreaInsets = view.safeAreaInsets
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyScrollInsets()
        let isPad = UIDevice.current.isPadOrMac(for: view.bounds.size)
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: isPad)
        if searchCapsuleLeadingConstraint?.constant != side {
            searchCapsuleLeadingConstraint?.constant = side
            searchCapsuleTrailingConstraint?.constant = -side
            searchCapsuleHeightConstraint?.constant = PixAPLayoutTokens.searchCapsuleHeight(isPadLayout: isPad)
        }
        let currentWidth = collectionView.bounds.width
        if lastSafeAreaInsets != view.safeAreaInsets || abs(currentWidth - lastCollectionWidth) > 1 {
            lastSafeAreaInsets = view.safeAreaInsets
            lastCollectionWidth = currentWidth
            collectionView.collectionViewLayout.invalidateLayout()
        }
        if !didApplyInitialOffset && collectionView.contentInset.top > 0 {
            didApplyInitialOffset = true
            collectionView.contentOffset = CGPoint(x: 0, y: -collectionView.contentInset.top)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setContentScrollView(collectionView, for: .all)
        if !isHistoryLockRequired {
            if isUnlocked {
                if skipNextViewDidAppearReload { skipNextViewDidAppearReload = false } else { fetchHistory(word: searchQuery) }
            } else {
                unlockAndLoad()
            }
        } else if isUnlocked {
            fetchHistory(word: searchQuery)
        } else {
            authenticateBiometrics()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Re-lock whenever the user navigates away from History (but keep unlocked
        // while presenting an artwork detail modal on top of History or when lock is disabled).
        if isHistoryLockRequired && presentedViewController == nil {
            removeTemporaryPrivacyBlur()
            lockHistory(clearData: true)
        }
    }

    @objc private func handleAppWillResignActive() {
        guard isHistoryLockRequired, isUnlocked, !isAuthenticating else { return }
        installTemporaryPrivacyBlur()
    }

    @objc private func handleAppDidBecomeActive() {
        removeTemporaryPrivacyBlur()
    }

    @objc private func handleAppDidEnterBackground() {
        removeTemporaryPrivacyBlur()
        guard isHistoryLockRequired else { return }
        // Dismiss the entire presented modal chain (e.g. pager -> artist -> profile)
        // immediately so returning from background can never resume unlocked history.
        if let presented = presentedViewController {
            (presented.presentingViewController ?? self).dismiss(animated: false)
        }
        lockHistory(clearData: true)
    }

    private func installTemporaryPrivacyBlur() {
        guard privacyOverlayView == nil, let host = view.window ?? view else { return }
        let cover = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        cover.frame = host.bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let veil = UIView(frame: cover.bounds)
        veil.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        veil.backgroundColor = UIColor.pixapGroupedBackground.withAlphaComponent(0.72)
        cover.contentView.addSubview(veil)
        host.addSubview(cover)
        privacyOverlayView = cover
    }

    private func removeTemporaryPrivacyBlur() {
        privacyOverlayView?.removeFromSuperview()
        privacyOverlayView = nil
    }

    private func applyScrollInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let headerBelowSafe: CGFloat = isSearchBarVisible ? 98 : 48
        let target = UIEdgeInsets(top: safe.top + headerBelowSafe, left: 0, bottom: safe.bottom + 18, right: 0)
        if collectionView.contentInset != target {
            let wasAtTop = abs(collectionView.contentOffset.y + collectionView.contentInset.top) < 4
            collectionView.contentInset = target
            if wasAtTop { collectionView.contentOffset = CGPoint(x: 0, y: -target.top) }
        }
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(top: safe.top + headerBelowSafe - 4, left: 0, bottom: safe.bottom, right: 0)
        if abs(novelListModel.topInset - headerBelowSafe) > 0.5 { novelListModel.topInset = headerBelowSafe }
    }

    // 用户决策：历史记录搜索按钮移至右上角圆形图标键，点击展开/收起搜索栏，默认隐藏保持界面简洁。
    func toggleSearchBar() {
        guard isViewLoaded, isUnlocked else { return }
        isSearchBarVisible.toggle()
        searchCapsule.isHidden = !isSearchBarVisible
        categoryTopToSearchConstraint?.isActive = isSearchBarVisible
        categoryTopToSafeConstraint?.isActive = !isSearchBarVisible
        if isSearchBarVisible {
            searchField.becomeFirstResponder()
        } else {
            searchField.resignFirstResponder()
            if !(searchField.text?.isEmpty ?? true) {
                searchField.text = ""
                handleSearchTextChanged()
            }
        }
        UIView.animate(springDuration: 0.24, bounce: 0.04) {
            self.view.layoutIfNeeded()
            self.applyScrollInsets()
        }
    }

    private func buildNovelHistoryList() {
        let host = UIHostingController(
            rootView: HistoryNovelListView(
                model: novelListModel,
                onOpenNovel: { [weak self] novelId in
                    self?.openNovelHistoryItem(novelId: novelId)
                },
                onDeleteNovel: { [weak self] novelId in
                    self?.deleteNovelHistoryItem(novelId: novelId)
                },
                onScrollOffsetChanged: { [weak self] y in
                    self?.handleContentScroll(normalizedY: y)
                }
            )
        )
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        host.view.isHidden = true
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        novelHostingController = host
    }

    private func buildSearchHeader() {
        searchCapsule.translatesAutoresizingMaskIntoConstraints = false
        searchCapsule.cornerConfiguration = .capsule()

        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        icon.tintColor = .secondaryLabel
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.borderStyle = .none
        searchField.placeholder = l10n("history_search_placeholder", fallback: "搜索标题、画师或作品")
        searchField.font = .preferredFont(forTextStyle: .body)
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.autocorrectionType = .no
        searchField.spellCheckingType = .no
        searchField.delegate = self
        searchField.addTarget(self, action: #selector(handleSearchTextChanged), for: .editingChanged)

        searchCapsule.isHidden = true
        searchCapsule.contentView.addSubview(icon)
        searchCapsule.contentView.addSubview(searchField)
        view.addSubview(searchCapsule)

        categorySegmented.translatesAutoresizingMaskIntoConstraints = false
        categorySegmented.preferredControlHeight = PixAPLayoutTokens.segmentHeightPage
        categorySegmented.horizontalItemPadding = 16
        categorySegmented.apportionsSegmentWidthsByContent = true
        categorySegmented.titleFont = .systemFont(ofSize: 13.5, weight: .medium)
        categorySegmented.selectedTitleFont = .systemFont(ofSize: 13.5, weight: .semibold)
        categorySegmented.accessibilityIdentifier = "history-category-segmented"
        categorySegmented.addTarget(self, action: #selector(handleCategoryChanged), for: .valueChanged)
        view.addSubview(categorySegmented)

        let topToSearch = categorySegmented.topAnchor.constraint(equalTo: searchCapsule.bottomAnchor, constant: 8)
        let topToSafe = categorySegmented.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6)
        categoryTopToSearchConstraint = topToSearch
        categoryTopToSafeConstraint = topToSafe
        topToSearch.isActive = false

        let capsuleSide = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac)
        let capsuleLeading = searchCapsule.leadingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: capsuleSide
        )
        let capsuleTrailing = searchCapsule.trailingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -capsuleSide
        )
        let capsuleHeight = searchCapsule.heightAnchor.constraint(
            equalToConstant: PixAPLayoutTokens.searchCapsuleHeight(isPadLayout: UIDevice.current.isPadOrMac)
        )
        searchCapsuleLeadingConstraint = capsuleLeading
        searchCapsuleTrailingConstraint = capsuleTrailing
        searchCapsuleHeightConstraint = capsuleHeight
        NSLayoutConstraint.activate([
            searchCapsule.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            capsuleLeading,
            capsuleTrailing,
            capsuleHeight,
            icon.leadingAnchor.constraint(equalTo: searchCapsule.contentView.leadingAnchor, constant: 15),
            icon.centerYAnchor.constraint(equalTo: searchCapsule.contentView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18), icon.heightAnchor.constraint(equalToConstant: 18),
            searchField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 9),
            searchField.trailingAnchor.constraint(equalTo: searchCapsule.contentView.trailingAnchor, constant: -12),
            searchField.topAnchor.constraint(equalTo: searchCapsule.contentView.topAnchor),
            searchField.bottomAnchor.constraint(equalTo: searchCapsule.contentView.bottomAnchor),
            topToSafe,
            categorySegmented.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            categorySegmented.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),
        ])
    }

    private func buildCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] _, env in
            // Collection view is pinned horizontally to `safeAreaLayoutGuide`, so `effectiveContentSize.width`
            // already equals the exact detail-column width on iPad SplitView without double-counting `safe.left`.
            let width = env.container.effectiveContentSize.width
            let isPad = UIDevice.current.isPadOrMac
            let horizontalInset = PixAPLayoutTokens.pageSideInset(isPadLayout: isPad)
            let usableWidth = max(120, width - horizontalInset * 2)
            let cols: Int
            if usableWidth >= 820 {
                cols = 4
            } else if usableWidth >= 520 {
                cols = 3
            } else {
                cols = 2
            }
            let spacing: CGFloat = PixAPLayoutTokens.gridSpacing(containerWidth: width)
            let available = max(120, usableWidth - CGFloat(cols - 1) * spacing)
            let cardW = floor(available / CGFloat(cols))
            let footerReserve = ArtworkGridCell.footerHeight(for: "", cardWidth: 100_000, pureImageMode: false)
            let cardH = floor(cardW * 1.06 + footerReserve)

            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(cols)),
                heightDimension: .absolute(cardH)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)

            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .absolute(cardH)
            )
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: cols)
            group.interItemSpacing = .fixed(spacing)

            let section = NSCollectionLayoutSection(group: group)
            section.contentInsetsReference = .none
            section.interGroupSpacing = spacing
            section.contentInsets = NSDirectionalEdgeInsets(
                top: 6,
                leading: horizontalInset,
                bottom: 18,
                trailing: horizontalInset
            )

            let headerSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(34)
            )
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            if (self?.groups.count ?? 0) > 0 {
                section.boundarySupplementaryItems = [header]
            }
            return section
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.keyboardDismissMode = .onDrag
        collectionView.topEdgeEffect.style = .soft
        collectionView.bottomEdgeEffect.style = .soft
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            ArtworkGridCell.self,
            forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier
        )
        collectionView.register(
            HistorySectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: HistorySectionHeaderView.reuseIdentifier
        )
        view.addSubview(collectionView)
        setContentScrollView(collectionView, for: .all)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildBiometricLockCard() {
        lockStack.axis = .vertical
        lockStack.alignment = .center
        lockStack.spacing = 14
        lockStack.isHidden = false
        lockStack.translatesAutoresizingMaskIntoConstraints = false

        let icon = UIImageView(image: UIImage(systemName: "lock.fill"))
        icon.tintColor = .secondaryLabel
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 36, weight: .medium)

        lockHintLabel.text = l10n("lock_minimal_hint", fallback: "使用屏锁即可查看")
        lockHintLabel.font = .systemFont(ofSize: 15, weight: .medium)
        lockHintLabel.textColor = .secondaryLabel
        lockHintLabel.textAlignment = .center
        lockHintLabel.numberOfLines = 0

        var cfg = UIButton.Configuration.prominentGlass()
        cfg.cornerStyle = .capsule
        cfg.title = l10n("lock_minimal_unlock", fallback: "解锁")
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 28, bottom: 10, trailing: 28)
        unlockButton.configuration = cfg
        unlockButton.addTarget(self, action: #selector(authenticateBiometrics), for: .touchUpInside)

        [icon, lockHintLabel, unlockButton].forEach { lockStack.addArrangedSubview($0) }
        lockStack.setCustomSpacing(18, after: lockHintLabel)
        view.addSubview(lockStack)

        NSLayoutConstraint.activate([
            lockStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            lockStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            lockStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            lockStack.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
        ])
    }

    private func lockHistory(clearData: Bool) {
        removeTemporaryPrivacyBlur()
        fetchGeneration &+= 1
        searchDebounce?.cancel()
        isUnlocked = false
        skipNextViewDidAppearReload = false
        isShowingAuthFailedHint = false
        isShowingAuthUnavailableHint = false
        collectionView.isHidden = true
        novelHostingController?.view.isHidden = true
        searchCapsule.isHidden = true
        categorySegmented.isHidden = true
        searchField.resignFirstResponder()
        applyLocalizedChrome()
        lockStack.isHidden = false
        contentUnavailableConfiguration = nil
        novelListModel.isUnlocked = false
        if clearData {
            lastHistoryItems = []
            allNovelHistoryRecords = []
            hasAnyIllustHistory = false
            hasAnyNovelHistory = false
            groups = []
            flatCards = []
            novelListModel.records = []
            bookmarkedOverrides.removeAll()
            pendingBookmarkTokens.removeAll()
            confirmedBookmarkEvents.removeAll()
            if let id = bookmarkBackfillListenerId {
                Task { await HistoryBookmarkBackfillCoordinator.shared.removeListener(id: id) }
            }
            collectionView.reloadData()
        }
        notifyCanClearChanged()
    }

    @objc private func authenticateBiometrics() {
        guard !isUnlocked, !isAuthenticating else { return }
        #if targetEnvironment(simulator)
        if PixAPRuntime.shared.isDemoMode,
           ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] == "history_locked" {
            return
        }
        #endif
        isAuthenticating = true

        let ctx = LAContext()
        var ownerError: NSError?
        let lang = PixAPRuntime.shared.settings.language
        let reason = PixAPL10n.text("lock_minimal_hint", language: lang, fallback: "使用屏锁即可查看")
        let failHint = PixAPL10n.text("lock_minimal_failed", language: lang, fallback: "验证未通过，请重试")
        let unavailableHint = PixAPL10n.text("lock_minimal_unavailable", language: lang, fallback: "设备未开启面容 ID 或锁屏密码，无法解锁查看")

        // 用户决策：历史记录统一使用 `.deviceOwnerAuthentication`（自动优先 Face ID / Touch ID 并支持回退设备锁屏密码），不可用时严格 fail-closed。
        if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &ownerError) {
            ctx.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: reason
            ) { [weak self] ok, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isAuthenticating = false
                    if ok {
                        self.isShowingAuthFailedHint = false
                        self.isShowingAuthUnavailableHint = false
                        self.unlockAndLoad()
                    } else {
                        self.isShowingAuthFailedHint = true
                        self.isShowingAuthUnavailableHint = false
                        self.lockHintLabel.text = failHint
                    }
                }
            }
        } else {
            // Fail closed: never expose browsing history when Face ID / device auth is unavailable!
            isAuthenticating = false
            #if targetEnvironment(simulator)
            if PixAPRuntime.shared.isDemoMode {
                isShowingAuthFailedHint = false
                isShowingAuthUnavailableHint = false
                unlockAndLoad()
                return
            }
            #endif
            isShowingAuthFailedHint = false
            isShowingAuthUnavailableHint = true
            lockHintLabel.text = unavailableHint
        }
    }

    private func unlockAndLoad() {
        removeTemporaryPrivacyBlur()
        isUnlocked = true
        lockStack.isHidden = true
        searchCapsule.isHidden = !isSearchBarVisible
        categorySegmented.isHidden = false
        resetCategoryCapsuleVisibility()
        novelListModel.isUnlocked = true
        syncActiveCategorySurfaceVisibility()
        notifyCanClearChanged()
        fetchHistory(word: searchQuery)
    }

    private func syncActiveCategorySurfaceVisibility() {
        guard isUnlocked else {
            collectionView.isHidden = true
            novelHostingController?.view.isHidden = true
            return
        }
        let showIllust = (selectedCategory == .illust)
        collectionView.isHidden = !showIllust
        novelHostingController?.view.isHidden = showIllust
        updateEmptyState()
    }

    @objc private func handleCategoryChanged() {
        guard let next = HistoryCategory(rawValue: categorySegmented.selectedSegmentIndex),
              next != selectedCategory else { return }
        selectedCategory = next
        PixAPHaptics.selection()
        resetCategoryCapsuleVisibility()
        syncActiveCategorySurfaceVisibility()
        if isUnlocked {
            fetchHistory(word: searchQuery)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, isUnlocked, selectedCategory == .illust else { return }
        handleContentScroll(normalizedY: scrollView.contentOffset.y + scrollView.contentInset.top)
    }

    func fetchHistory(word: String) {
        guard isUnlocked else { return }
        fetchGeneration &+= 1
        let generation = fetchGeneration
        Task { @MainActor [weak self] in
            guard let self, self.isUnlocked else { return }
            async let illustSnapshotTask = NativeCoreService.shared.fetchHistory(query: word)
            async let novelFilteredTask = self.loadFilteredNovelHistory(word: word)
            let snapshot = await illustSnapshotTask
            let novelResult = await novelFilteredTask
            let anyIllust = (try? PixAPRuntime.shared.historyStore.hasAnyData()) ?? !snapshot.items.isEmpty
            guard self.isUnlocked, self.fetchGeneration == generation,
                  PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(snapshot.scope) else { return }
            let mergedItems = self.mergeConfirmedBookmarkEvents(into: snapshot.items, capturedBookmarkSeq: snapshot.capturedBookmarkSeq)
            self.allNovelHistoryRecords = novelResult.allRecords
            self.hasAnyNovelHistory = !novelResult.allRecords.isEmpty
            self.novelListModel.searchQuery = word
            self.novelListModel.records = novelResult.filteredRecords
            self.config = snapshot.config
            self.lastLoadedAccountScope = snapshot.scope
            self.lastHistoryItems = mergedItems
            self.bookmarkedOverrides = self.bookmarkedOverrides.filter { self.pendingBookmarkTokens[$0.key] != nil }
            self.hasAnyIllustHistory = anyIllust
            self.rebuildGroups(from: mergedItems)
            self.updateEmptyState()
            self.collectionView.reloadData()
            self.notifyCanClearChanged()
            self.triggerBookmarkBackfillIfNeeded(items: mergedItems, scope: snapshot.scope)
        }
    }

    func invalidateDisplayedIllustHistoryForAccountSwitch() {
        fetchGeneration &+= 1; lastLoadedAccountScope = nil
        if let id = bookmarkBackfillListenerId { Task { await HistoryBookmarkBackfillCoordinator.shared.removeListener(id: id) } }
        lastHistoryItems = []; groups = []; flatCards = []
        bookmarkedOverrides.removeAll(); pendingBookmarkTokens.removeAll(); confirmedBookmarkEvents.removeAll()
        collectionView.reloadData()
    }

    private func rebuildGroups(from items: [HistoryEntry]) {
        guard !items.isEmpty else {
            groups = []
            flatCards = []
            return
        }
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let yesterdayStart = cal.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart.addingTimeInterval(-86_400)
        let todayStartMs = Int64(todayStart.timeIntervalSince1970 * 1000.0)
        let yesterdayStartMs = Int64(yesterdayStart.timeIntervalSince1970 * 1000.0)

        var todayItems: [HistoryEntry] = []
        var todayCards: [ArtworkCardItem] = []
        var yesterdayItems: [HistoryEntry] = []
        var yesterdayCards: [ArtworkCardItem] = []
        var earlierItems: [HistoryEntry] = []
        var earlierCards: [ArtworkCardItem] = []

        let settings = PixAPRuntime.shared.settings
        let shouldFilter = settings.filterHistoryEnabled

        for item in items {
            let maskMode: String
            if shouldFilter {
                let decision = settings.evaluateContentFilter(
                    isR18: item.xRestrict >= 1,
                    isR18G: item.xRestrict >= 2,
                    isSpoiler: HistoryEntry.hasSpoilerKeyword(item.title),
                    isAI: item.illustAIType == 2
                )
                switch decision {
                case .hide:
                    continue
                case .replace:
                    maskMode = "replace"
                case .mask:
                    maskMode = "mask"
                case .show:
                    maskMode = "show"
                }
            } else {
                maskMode = "show"
            }
            let visitedMs = Int64(item.visitedAtMs)
            let card = item.asCardItem(isBookmarked: bookmarkedOverrides[item.id] ?? item.isBookmarked, maskMode: maskMode)
            if visitedMs >= todayStartMs {
                todayItems.append(item)
                todayCards.append(card)
            } else if visitedMs >= yesterdayStartMs {
                yesterdayItems.append(item)
                yesterdayCards.append(card)
            } else {
                earlierItems.append(item)
                earlierCards.append(card)
            }
        }

        let todayLabel = l10n("history_group_today", fallback: "今天")
        let yesterdayLabel = l10n("history_group_yesterday", fallback: "昨天")
        let earlierLabel = l10n("history_group_earlier", fallback: "更早")
        var built: [HistoryGroup] = []
        var orderedCards: [ArtworkCardItem] = []
        orderedCards.reserveCapacity(items.count)
        if !todayItems.isEmpty {
            built.append(HistoryGroup(title: "\(todayLabel) · \(todayItems.count)", items: todayItems, cards: todayCards))
            orderedCards.append(contentsOf: todayCards)
        }
        if !yesterdayItems.isEmpty {
            built.append(HistoryGroup(title: "\(yesterdayLabel) · \(yesterdayItems.count)", items: yesterdayItems, cards: yesterdayCards))
            orderedCards.append(contentsOf: yesterdayCards)
        }
        if !earlierItems.isEmpty {
            built.append(HistoryGroup(title: "\(earlierLabel) · \(earlierItems.count)", items: earlierItems, cards: earlierCards))
            orderedCards.append(contentsOf: earlierCards)
        }
        groups = built
        flatCards = orderedCards
    }

    func applyBookmarkedState(artworkId: Int, isBookmarked: Bool, commitToEntries: Bool = true) {
        if commitToEntries {
            bookmarkedOverrides.removeValue(forKey: artworkId)
            for idx in lastHistoryItems.indices where lastHistoryItems[idx].id == artworkId {
                lastHistoryItems[idx] = lastHistoryItems[idx].withBookmarked(isBookmarked)
            }
        } else {
            bookmarkedOverrides[artworkId] = isBookmarked
        }
        var updatedIndexPaths: [IndexPath] = []
        for secIdx in groups.indices {
            var cards = groups[secIdx].cards
            var changed = false
            for itemIdx in cards.indices where cards[itemIdx].id == artworkId {
                cards[itemIdx] = cards[itemIdx].withBookmarked(isBookmarked)
                updatedIndexPaths.append(IndexPath(item: itemIdx, section: secIdx))
                changed = true
            }
            if changed {
                groups[secIdx] = HistoryGroup(
                    title: groups[secIdx].title,
                    items: groups[secIdx].items,
                    cards: cards
                )
            }
        }
        for idx in flatCards.indices where flatCards[idx].id == artworkId {
            flatCards[idx] = flatCards[idx].withBookmarked(isBookmarked)
        }
        for ip in updatedIndexPaths {
            if let cell = collectionView.cellForItem(at: ip) as? ArtworkGridCell {
                cell.updateBookmarked(isBookmarked, animated: false)
            }
        }
    }

    private func updateEmptyState() {
        if selectedCategory == .illust && groups.isEmpty && isUnlocked {
            var empty = UIContentUnavailableConfiguration.empty()
            empty.image = UIImage(systemName: searchQuery.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass")
            empty.text = searchQuery.isEmpty
                ? l10n("history_empty_title", fallback: "暂无浏览记录")
                : l10n("history_search_empty_title", fallback: "未找到匹配的历史记录")
            empty.secondaryText = searchQuery.isEmpty
                ? l10n("history_empty_subtitle", fallback: "浏览过的插画与漫画会自动保存在这里")
                : l10n("history_search_empty_subtitle", fallback: "请尝试更换关键词搜索")
            contentUnavailableConfiguration = empty
        } else {
            contentUnavailableConfiguration = nil
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        groups.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        groups[section].items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let card = groups[indexPath.section].cards[indexPath.item]
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
            for: indexPath
        ) as! ArtworkGridCell
        // 用户决策：默认不对历史记录卡片叠加遮罩；仅当开启「内容分级与过滤 → 过滤历史记录」时应用上述过滤与遮罩规则。
        let cellNsfwMode = PixAPRuntime.shared.settings.filterHistoryEnabled ? config.effectiveNsfwMode : "show"
        cell.configure(with: card, pureImageMode: false, showAIBadge: config.showAIBadge, nsfwMode: cellNsfwMode, translationPriority: .high, translationDebounceMs: 25, onToggleBookmark: { [weak self] in
            self?.handleToggleBookmark(artworkId: card.id)
        }, onPrivateBookmark: { [weak self] in
            self?.handlePrivateBookmark(artworkId: card.id)
        })
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: HistorySectionHeaderView.reuseIdentifier,
            for: indexPath
        ) as! HistorySectionHeaderView
        header.configure(title: groups[indexPath.section].title)
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let raw = groups[indexPath.section].items[indexPath.item]
        guard let flatIdx = flatCards.firstIndex(where: { $0.id == raw.id }) else { return }

        let pager = ArtworkPagerViewController(
            items: flatCards,
            initialIndex: flatIdx,
            nsfwMode: PixAPRuntime.shared.settings.filterHistoryEnabled ? config.effectiveNsfwMode : "show",
            zoomSource: self
        )
        pager.onBookmarkChanged = { [weak self] id, bookmarked in
            self?.applyBookmarkedState(artworkId: id, isBookmarked: bookmarked, commitToEntries: false)
        }
        pager.modalPresentationStyle = .fullScreen
        let options = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        present(pager, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        if PixAPRuntime.shared.settings.longPressDirectDownload { return nil }
        let raw = groups[indexPath.section].items[indexPath.item]
        let authorActionTitle = l10n("history_view_artist_profile", fallback: "查看画师主页")
        let deleteActionTitle = l10n("history_remove_item", fallback: "从历史记录移除")
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            var actions: [UIAction] = []
            if raw.authorId > 0 {
                let authorAction = UIAction(
                    title: authorActionTitle,
                    image: UIImage(systemName: "person.crop.circle")
                ) { _ in
                    guard let self else { return }
                    let vc = UserProfileViewController(
                        userId: raw.authorId,
                        initialName: raw.authorName,
                        entrySourceMode: .illust
                    )
                    let nav = UINavigationController(rootViewController: vc)
                    nav.setNavigationBarHidden(true, animated: false)
                    nav.modalPresentationStyle = .overFullScreen
                    nav.modalPresentationCapturesStatusBarAppearance = true
                    nav.enableSystemEdgeSwipeBack()
                    self.present(nav, animated: true)
                }
                actions.append(authorAction)
            }
            let deleteAction = UIAction(
                title: deleteActionTitle,
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                guard let self else { return }
                if NativeCoreService.shared.deleteHistoryItem(illustId: raw.id) {
                    PixAPHaptics.notification(.success)
                    self.fetchHistory(word: self.searchQuery)
                } else {
                    NativeHUD.showError(self.l10n("failed", fallback: "操作失败"))
                }
            }
            actions.append(deleteAction)
            return UIMenu(title: "", children: actions)
        }
    }

    @objc private func handleSearchTextChanged() {
        searchDebounce?.cancel()
        let trimmed = (searchField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        searchQuery = trimmed
        let work = DispatchWorkItem { [weak self] in
            self?.fetchHistory(word: trimmed)
        }
        searchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        for (secIdx, group) in groups.enumerated() {
            if let itemIdx = group.items.firstIndex(where: { $0.id == id }) {
                let ip = IndexPath(item: itemIdx, section: secIdx)
                if let cell = collectionView.cellForItem(at: ip) as? ArtworkGridCell {
                    return cell.transitionImageView
                }
                collectionView.scrollToItem(at: ip, at: .centeredVertically, animated: false)
                collectionView.layoutIfNeeded()
                return (collectionView.cellForItem(at: ip) as? ArtworkGridCell)?.transitionImageView
            }
        }
        return nil
    }

    func requestMoreArtworksForPager() {}
}

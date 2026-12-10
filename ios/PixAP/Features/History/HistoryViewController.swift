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

    private struct HistoryGroup {
        let title: String
        let items: [HistoryEntry]
        let cards: [ArtworkCardItem]
    }

    private var collectionView: UICollectionView!
    private let searchCapsule = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let searchField = UITextField()
    // 用户决策：历史记录锁定界面移除背景卡片，极简呈现图标、单行提示与液态玻璃解锁按钮。
    private let lockStack = UIStackView()
    private var didApplyInitialOffset = false
    private var lastSafeAreaInsets: UIEdgeInsets = .zero
    private var privacyOverlayView: UIView?

    private var lastHistoryItems: [HistoryEntry] = []
    private var groups: [HistoryGroup] = []
    private var flatCards: [ArtworkCardItem] = []
    private var bookmarkedOverrides: [Int: Bool] = [:]
    private var pendingBookmarkIds: Set<Int> = []
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var searchQuery: String = ""
    private var searchDebounce: DispatchWorkItem?
    private var fetchGeneration: Int = 0
    // Requirement #13: ALWAYS start locked (fail-closed) until Face ID / biometric auth succeeds!
    private var isUnlocked: Bool = false
    private var isAuthenticating: Bool = false
    private var isShowingAuthFailedHint: Bool = false
    private let lockHintLabel = UILabel()
    private let unlockButton = UIButton(type: .system)

    var onCanClearChanged: ((Bool) -> Void)?
    var canClearHistory: Bool {
        isUnlocked && !flatCards.isEmpty
    }

    private func notifyCanClearChanged() {
        onCanClearChanged?(canClearHistory)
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
        buildSearchHeader()
        buildBiometricLockCard()
        applyLocalizedChrome()
        lockHistory(clearData: true)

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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsDidChange),
            name: .pixapSettingsDidChange,
            object: nil
        )

        // 用户决策：历史记录隐私防线与统计页对齐，退后台立即重锁并关闭顶层模态页；失活期间仅叠加临时防窥模糊，避免拉通知中心误锁。
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    private func l10n(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    @objc private func handleSettingsDidChange() {
        guard isViewLoaded else { return }
        config = NativeCoreService.shared.currentDisplayConfig(containerSize: view.bounds.size)
        applyLocalizedChrome()
        if isUnlocked {
            rebuildGroups(from: lastHistoryItems)
            updateEmptyState()
            collectionView.reloadData()
            notifyCanClearChanged()
        }
    }

    private func applyLocalizedChrome() {
        searchField.placeholder = l10n("history_search_placeholder", fallback: "搜索标题、画师或作品")
        lockHintLabel.text = isShowingAuthFailedHint
            ? l10n("lock_minimal_failed", fallback: "验证未通过，请重试")
            : l10n("lock_minimal_hint", fallback: "使用屏锁即可查看")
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
        if lastSafeAreaInsets != view.safeAreaInsets {
            lastSafeAreaInsets = view.safeAreaInsets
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
        if isUnlocked {
            fetchHistory(word: searchQuery)
        } else {
            authenticateBiometrics()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Re-lock whenever the user navigates away from History (but keep unlocked
        // while presenting an artwork detail modal on top of History).
        if presentedViewController == nil {
            removeTemporaryPrivacyBlur()
            lockHistory(clearData: true)
        }
    }

    @objc private func handleAppWillResignActive() {
        guard isUnlocked, !isAuthenticating else { return }
        installTemporaryPrivacyBlur()
    }

    @objc private func handleAppDidBecomeActive() {
        removeTemporaryPrivacyBlur()
    }

    @objc private func handleAppDidEnterBackground() {
        removeTemporaryPrivacyBlur()
        // Dismiss any presented artwork pager / artist profile immediately so
        // returning from background can never resume browsing unlocked history.
        if let presented = presentedViewController {
            presented.dismiss(animated: false)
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
        let target = UIEdgeInsets(top: safe.top + 58, left: 0, bottom: safe.bottom + 18, right: 0)
        if collectionView.contentInset != target {
            let wasAtTop = abs(collectionView.contentOffset.y + collectionView.contentInset.top) < 4
            collectionView.contentInset = target
            if wasAtTop {
                collectionView.contentOffset = CGPoint(x: 0, y: -target.top)
            }
        }
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(
            top: safe.top + 54,
            left: safe.left,
            bottom: safe.bottom,
            right: safe.right
        )
    }

    private func buildSearchHeader() {
        searchCapsule.translatesAutoresizingMaskIntoConstraints = false
        searchCapsule.cornerConfiguration = .capsule()

        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        icon.tintColor = .secondaryLabel
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholder = l10n("history_search_placeholder", fallback: "搜索标题、画师或作品")
        searchField.font = .preferredFont(forTextStyle: .body)
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.autocorrectionType = .no
        searchField.spellCheckingType = .no
        searchField.delegate = self
        searchField.addTarget(self, action: #selector(handleSearchTextChanged), for: .editingChanged)

        searchCapsule.contentView.addSubview(icon)
        searchCapsule.contentView.addSubview(searchField)
        view.addSubview(searchCapsule)

        NSLayoutConstraint.activate([
            searchCapsule.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            searchCapsule.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            searchCapsule.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            searchCapsule.heightAnchor.constraint(equalToConstant: 42),

            icon.leadingAnchor.constraint(equalTo: searchCapsule.contentView.leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: searchCapsule.contentView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 17),
            icon.heightAnchor.constraint(equalToConstant: 17),

            searchField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: searchCapsule.contentView.trailingAnchor, constant: -12),
            searchField.topAnchor.constraint(equalTo: searchCapsule.contentView.topAnchor),
            searchField.bottomAnchor.constraint(equalTo: searchCapsule.contentView.bottomAnchor),
        ])
    }

    private func buildCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] _, env in
            let width = env.container.effectiveContentSize.width
            let safe = self?.view.safeAreaInsets ?? .zero
            let isPad = UIDevice.current.isPadOrMac
            let baseHorizontalInset: CGFloat = 14
            let leadingInset = baseHorizontalInset + safe.left
            let trailingInset = baseHorizontalInset + safe.right
            let usableWidth = max(120, width - leadingInset - trailingInset)
            let cols: Int
            if usableWidth >= 852 {
                cols = 4
            } else if usableWidth >= 552 {
                cols = 3
            } else {
                cols = isPad ? 3 : 2
            }
            let spacing: CGFloat = isPad ? 14 : 10
            let available = max(120, usableWidth - CGFloat(cols - 1) * spacing)
            let cardW = floor(available / CGFloat(cols))
            let cardH = floor(cardW * 1.06 + 54)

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
            section.interGroupSpacing = spacing
            section.contentInsets = NSDirectionalEdgeInsets(
                top: 6,
                leading: leadingInset,
                bottom: 18,
                trailing: trailingInset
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
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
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
        unlockButton.applyLiquidGlassButtonStyle()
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
        isShowingAuthFailedHint = false
        collectionView.isHidden = true
        searchCapsule.isHidden = true
        searchField.resignFirstResponder()
        applyLocalizedChrome()
        lockStack.isHidden = false
        contentUnavailableConfiguration = nil
        if clearData {
            lastHistoryItems = []
            groups = []
            flatCards = []
            bookmarkedOverrides.removeAll()
            pendingBookmarkIds.removeAll()
            collectionView.reloadData()
        }
        notifyCanClearChanged()
    }

    @objc private func authenticateBiometrics() {
        guard !isUnlocked, !isAuthenticating else { return }
        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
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
                        self.unlockAndLoad()
                    } else {
                        self.isShowingAuthFailedHint = true
                        self.lockHintLabel.text = failHint
                    }
                }
            }
        } else {
            // Fail closed: never expose browsing history when Face ID / device auth is unavailable!
            isAuthenticating = false
            #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
            if PixAPRuntime.shared.isDemoMode {
                isShowingAuthFailedHint = false
                unlockAndLoad()
                return
            }
            #endif
            isShowingAuthFailedHint = false
            lockHintLabel.text = reason
        }
    }

    private func unlockAndLoad() {
        removeTemporaryPrivacyBlur()
        isUnlocked = true
        lockStack.isHidden = true
        searchCapsule.isHidden = false
        collectionView.isHidden = false
        notifyCanClearChanged()
        fetchHistory(word: searchQuery)
    }

    func confirmClearAll() {
        guard isUnlocked, !flatCards.isEmpty else { return }
        let sheet = UIAlertController(
            title: l10n("history_clear_title", fallback: "清空历史记录"),
            message: l10n("history_clear_message", fallback: "确定要删除本地保存的全部浏览记录吗？此操作无法撤销。"),
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: l10n("history_clear_confirm", fallback: "清空全部记录"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            NativeCoreService.shared.clearHistory()
            PixAPHaptics.notification(.success)
            self.fetchHistory(word: self.searchQuery)
        })
        sheet.addAction(UIAlertAction(title: l10n("cancel", fallback: "取消"), style: .cancel))
        if let pop = sheet.popoverPresentationController {
            let navBarInWindow = navigationController?.navigationBar.window != nil
            if navBarInWindow,
               let trailingBarItem = parent?.navigationItem.rightBarButtonItems?.first
                   ?? navigationItem.rightBarButtonItems?.first {
                pop.barButtonItem = trailingBarItem
            } else {
                pop.sourceView = view
                let navBarMaxY = navigationController?.navigationBar.frame.maxY ?? view.safeAreaInsets.top
                let anchorY = max(16, min(navBarMaxY, max(view.safeAreaInsets.top, 44)))
                let anchorX = max(16, view.bounds.width - view.safeAreaInsets.right - 32)
                pop.sourceRect = CGRect(x: anchorX, y: anchorY, width: 1, height: 1)
                pop.permittedArrowDirections = [.up]
            }
        }
        present(sheet, animated: true)
    }

    private func fetchHistory(word: String) {
        guard isUnlocked else { return }
        fetchGeneration &+= 1
        let generation = fetchGeneration
        Task { @MainActor [weak self] in
            guard let self, self.isUnlocked else { return }
            let snapshot = await NativeCoreService.shared.fetchHistory(query: word)
            guard self.isUnlocked, self.fetchGeneration == generation else { return }
            self.config = snapshot.config
            self.lastHistoryItems = snapshot.items
            self.rebuildGroups(from: snapshot.items)
            self.updateEmptyState()
            self.collectionView.reloadData()
            self.notifyCanClearChanged()
        }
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

        for item in items {
            let visitedMs = Int64(item.visitedAtMs)
            let card = item.asCardItem(isBookmarked: bookmarkedOverrides[item.id] ?? false)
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

    private func handleToggleBookmark(artworkId: Int) {
        guard !pendingBookmarkIds.contains(artworkId) else { return }
        pendingBookmarkIds.insert(artworkId)
        let previous = bookmarkedOverrides[artworkId] ?? false
        let optimistic = !previous
        applyBookmarkedState(artworkId: artworkId, isBookmarked: optimistic)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.pendingBookmarkIds.remove(artworkId) }
            let result = await NativeCoreService.shared.toggleArtworkBookmark(
                id: artworkId,
                currentlyBookmarked: previous
            )
            if let actual = result {
                self.applyBookmarkedState(artworkId: artworkId, isBookmarked: actual)
                PixAPHaptics.impact(.light)
            } else {
                self.applyBookmarkedState(artworkId: artworkId, isBookmarked: previous)
                NativeHUD.showError(self.l10n("failed", fallback: "操作失败"))
            }
        }
    }

    private func applyBookmarkedState(artworkId: Int, isBookmarked: Bool) {
        bookmarkedOverrides[artworkId] = isBookmarked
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
                let card = groups[ip.section].cards[ip.item]
                // 用户决策：历史记录页本身已受面容 ID / 屏锁保护，解锁进入后直接展示全部历史作品，不再叠加 NSFW / AI 模糊或替换遮罩。
                cell.configure(
                    with: card,
                    pureImageMode: false,
                    showAIBadge: config.showAIBadge,
                    nsfwMode: "show",
                    translationPriority: .high,
                    translationDebounceMs: 25
                ) { [weak self] in
                    self?.handleToggleBookmark(artworkId: card.id)
                }
            }
        }
    }

    private func updateEmptyState() {
        if groups.isEmpty && isUnlocked {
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
        // 用户决策：历史记录页本身已受面容 ID / 屏锁保护，解锁进入后直接展示全部历史作品，不再叠加 NSFW / AI 模糊或替换遮罩。
        cell.configure(
            with: card,
            pureImageMode: false,
            showAIBadge: config.showAIBadge,
            nsfwMode: "show",
            translationPriority: .high,
            translationDebounceMs: 25
        ) { [weak self] in
            self?.handleToggleBookmark(artworkId: card.id)
        }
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
            nsfwMode: "show",
            zoomSource: self
        )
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
                        initialName: raw.authorName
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
                _ = NativeCoreService.shared.deleteHistoryItem(illustId: raw.id)
                PixAPHaptics.notification(.success)
                self.fetchHistory(word: self.searchQuery)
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

private extension HistoryEntry {
    var asCardItem: ArtworkCardItem {
        asCardItem(isBookmarked: false)
    }

    func asCardItem(isBookmarked: Bool) -> ArtworkCardItem {
        let isNsfw = xRestrict > 0
        let isR18G = xRestrict >= 2
        let isAI = illustAIType == 2
        // 用户决策：历史记录页本身已受面容 ID / 屏锁保护，解锁进入后直接展示历史作品，不再叠加 NSFW / AI 模糊或替换遮罩。
        return ArtworkCardItem(
            id: id,
            title: title.isEmpty ? "#\(id)" : title,
            authorName: authorName,
            authorId: authorId,
            imagePath: imagePath,
            imageUrl: imageUrl.isEmpty ? nil : imageUrl,
            width: 1000,
            height: 1080,
            pageCount: 1,
            isBookmarked: isBookmarked,
            isAI: isAI,
            isUgoira: false,
            isMuted: false,
            isNsfw: isNsfw,
            tags: [],
            maskMode: "show",
            isR18G: isR18G
        )
    }
}

private final class HistorySectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "HistorySectionHeaderView"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String) {
        label.text = title
    }
}

/// SwiftUI wrapper so `HistoryViewController` mounts natively inside
/// `MoreRootView`'s `NavigationStack` (on iPhone) and `NavigationSplitView`
/// secondary column (on iPad) with a clean toolbar Clear button.
struct NativeHistoryContainerView: View {
    let title: String
    @State private var controllerRef = WeakBox<HistoryViewController>()
    @State private var language: AppLanguage = PixAPRuntime.shared.settings.language
    @State private var canClearHistory: Bool = false

    var body: some View {
        HistoryControllerRepresentable(box: controllerRef, canClearHistory: $canClearHistory)
            .ignoresSafeArea()
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        controllerRef.value?.confirmClearAll()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(!canClearHistory)
                    .accessibilityLabel(
                        PixAPL10n.text("history_clear_title", language: language, fallback: "清空历史记录")
                    )
                }
            }
            .onAppear {
                language = PixAPRuntime.shared.settings.language
                canClearHistory = controllerRef.value?.canClearHistory ?? false
            }
            .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { _ in
                language = PixAPRuntime.shared.settings.language
            }
            .environment(\.locale, Locale(identifier: language.localeIdentifier))
    }
}

private final class WeakBox<T: AnyObject> {
    weak var value: T?
}

private struct HistoryControllerRepresentable: UIViewControllerRepresentable {
    let box: WeakBox<HistoryViewController>
    @Binding var canClearHistory: Bool

    func makeUIViewController(context: Context) -> HistoryViewController {
        let vc = HistoryViewController()
        box.value = vc
        vc.onCanClearChanged = { canClear in
            DispatchQueue.main.async {
                if canClearHistory != canClear {
                    canClearHistory = canClear
                }
            }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: HistoryViewController, context: Context) {
        box.value = uiViewController
        uiViewController.onCanClearChanged = { canClear in
            DispatchQueue.main.async {
                if canClearHistory != canClear {
                    canClearHistory = canClear
                }
            }
        }
    }
}

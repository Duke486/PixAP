import AppKit
import PixAPCore
import SwiftUI

// MARK: - Supplementary Views (Header & Loading Footer)

private final class MacWaterfallHeaderSupplementaryView: NSView, NSCollectionViewElement {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("MacWaterfallHeaderSupplementaryView")

    private weak var embeddedView: NSView?

    func embed(_ hostingView: NSView) {
        if embeddedView === hostingView, hostingView.superview === self {
            return
        }
        embeddedView?.removeFromSuperview()
        if hostingView.superview != nil {
            hostingView.removeFromSuperview()
        }
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        embeddedView = hostingView
    }
}

private final class MacWaterfallFooterSupplementaryView: NSView, NSCollectionViewElement {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("MacWaterfallFooterSupplementaryView")

    private let spinner = NSProgressIndicator()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setLoading(_ loading: Bool) {
        if loading {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
    }
}

// MARK: - MacWaterfallCollectionView

/// Pure AppKit `NSScrollView` + `NSCollectionView` + `MacWaterfallLayout` bridge for macOS 26+.
/// Delivers OLED `#000000` dark canvas, smart bookmark/tail-append diffing, dynamic SwiftUI
/// supplementary header sizing, infinite scroll, and bounded thumbnail prefetching.
struct MacWaterfallCollectionView: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme

    let illusts: [PixivIllust]
    let rankOffset: Int?
    let isLoadingMore: Bool
    let showLoadingFooter: Bool
    let allowAI: Bool
    let enableAIFilter: Bool
    let headerView: AnyView?
    let onReachEnd: (() -> Void)?
    let onVisibleMaxIllustIDChanged: ((Int) -> Void)?
    let onAction: (MacArtworkCardAction) -> Void

    init(
        illusts: [PixivIllust],
        rankOffset: Int? = nil,
        isLoadingMore: Bool = false,
        showLoadingFooter: Bool = true,
        allowAI: Bool = false,
        enableAIFilter: Bool = true,
        headerView: AnyView? = nil,
        onReachEnd: (() -> Void)? = nil,
        onVisibleMaxIllustIDChanged: ((Int) -> Void)? = nil,
        onAction: @escaping (MacArtworkCardAction) -> Void
    ) {
        self.illusts = illusts
        self.rankOffset = rankOffset
        self.isLoadingMore = isLoadingMore
        self.showLoadingFooter = showLoadingFooter
        self.allowAI = allowAI
        self.enableAIFilter = enableAIFilter
        self.headerView = headerView
        self.onReachEnd = onReachEnd
        self.onVisibleMaxIllustIDChanged = onVisibleMaxIllustIDChanged
        self.onAction = onAction
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.borderType = .noBorder
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.postsFrameChangedNotifications = true

        let layout = MacWaterfallLayout()
        layout.delegate = context.coordinator

        let collectionView = NSCollectionView()
        collectionView.collectionViewLayout = layout
        collectionView.isSelectable = false
        collectionView.allowsMultipleSelection = false
        collectionView.backgroundColors = [resolvedCanvasColor(for: colorScheme)]
        collectionView.dataSource = context.coordinator
        collectionView.delegate = context.coordinator
        collectionView.register(
            MacArtworkCollectionItem.self,
            forItemWithIdentifier: MacArtworkCollectionItem.reuseIdentifier
        )
        collectionView.register(
            MacWaterfallHeaderSupplementaryView.self,
            forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
            withIdentifier: MacWaterfallHeaderSupplementaryView.reuseIdentifier
        )
        collectionView.register(
            MacWaterfallFooterSupplementaryView.self,
            forSupplementaryViewOfKind: NSCollectionView.elementKindSectionFooter,
            withIdentifier: MacWaterfallFooterSupplementaryView.reuseIdentifier
        )

        scrollView.documentView = collectionView
        scrollView.backgroundColor = resolvedCanvasColor(for: colorScheme)

        context.coordinator.attach(
            scrollView: scrollView,
            collectionView: collectionView,
            layout: layout
        )
        context.coordinator.applyUpdate(
            illusts: illusts,
            rankOffset: rankOffset,
            isLoadingMore: isLoadingMore,
            showLoadingFooter: showLoadingFooter,
            allowAI: allowAI,
            enableAIFilter: enableAIFilter,
            headerView: headerView,
            colorScheme: colorScheme,
            onReachEnd: onReachEnd,
            onVisibleMaxIllustIDChanged: onVisibleMaxIllustIDChanged,
            onAction: onAction
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.applyUpdate(
            illusts: illusts,
            rankOffset: rankOffset,
            isLoadingMore: isLoadingMore,
            showLoadingFooter: showLoadingFooter,
            allowAI: allowAI,
            enableAIFilter: enableAIFilter,
            headerView: headerView,
            colorScheme: colorScheme,
            onReachEnd: onReachEnd,
            onVisibleMaxIllustIDChanged: onVisibleMaxIllustIDChanged,
            onAction: onAction
        )
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000），不做独立的 AMOLED 开关。
    fileprivate static func resolvedCanvasColor(for colorScheme: ColorScheme) -> NSColor {
        colorScheme == .dark ? .black : .windowBackgroundColor
    }

    private func resolvedCanvasColor(for colorScheme: ColorScheme) -> NSColor {
        Self.resolvedCanvasColor(for: colorScheme)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, MacWaterfallLayoutDelegate {
        private struct VisibleEntry {
            let illust: PixivIllust
            let rank: Int?
            let decision: ContentFilterDecision
        }

        private weak var scrollView: NSScrollView?
        private weak var collectionView: NSCollectionView?
        private weak var layout: MacWaterfallLayout?

        private var rawIllusts: [PixivIllust] = []
        private var entries: [VisibleEntry] = []
        private var aiBlockedIDs: Set<Int> = []
        private var aiSubmittedIDs: Set<Int> = []
        private var aiFilterGeneration: UInt64 = 0
        private var aiFilterTasks: [UUID: Task<Void, Never>] = [:]
        private var isAnimatingAIRemoval: Bool = false
        private var userScrolledDuringAIRemoval: Bool = false
        private var rankOffset: Int?
        private var isLoadingMore: Bool = false
        private var showLoadingFooter: Bool = true
        private var allowAI: Bool = false
        private var enableAIFilter: Bool = true
        private var hasHeader: Bool = false
        private var headerHostingView: NSHostingView<AnyView>?
        private var lastMeasuredHeaderWidth: CGFloat = -1
        private var lastReachEndTriggeredCount: Int = -1
        private var lastLoadMoreZeroGrowthAt: Date = .distantPast
        private var viewportShortfallFillRemaining: Int = 3
        private var lastPrefetchedRange: Range<Int>?

        private var onReachEnd: (() -> Void)?
        private var onVisibleMaxIllustIDChanged: ((Int) -> Void)?
        private var onAction: ((MacArtworkCardAction) -> Void)?
        private var notificationObservers: [NSObjectProtocol] = []

        deinit {
            for obs in notificationObservers {
                NotificationCenter.default.removeObserver(obs)
            }
            for (_, task) in aiFilterTasks {
                task.cancel()
            }
            Task { @MainActor in
                MacImageLoaderCache.shared.cancelPrefetch()
            }
        }

        func attach(
            scrollView: NSScrollView,
            collectionView: NSCollectionView,
            layout: MacWaterfallLayout
        ) {
            self.scrollView = scrollView
            self.collectionView = collectionView
            self.layout = layout

            syncColumnSettingsFromRuntime()

            let center = NotificationCenter.default
            let boundsObs = center.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleScrollBoundsChanged()
                }
            }
            notificationObservers.append(boundsObs)

            let frameObs = center.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: scrollView,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleScrollViewResized()
                }
            }
            notificationObservers.append(frameObs)

            let settingsObs = center.addObserver(
                forName: .pixapSettingsDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSettingsOrAccountDidChange()
                }
            }
            notificationObservers.append(settingsObs)

            let accountObs = center.addObserver(
                forName: .pixapAccountDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    MacImageLoaderCache.shared.cancelPrefetch()
                    self?.handleSettingsOrAccountDidChange()
                }
            }
            notificationObservers.append(accountObs)

            let muteObs = center.addObserver(
                forName: .pixapMuteDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleSettingsOrAccountDidChange()
                }
            }
            notificationObservers.append(muteObs)

            let translationObs = center.addObserver(
                forName: .pixapTranslationStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleTranslationStateDidChange()
                }
            }
            notificationObservers.append(translationObs)
        }

        private func handleTranslationStateDidChange() {
            collectionView?.visibleItems().forEach { item in
                (item as? MacArtworkCollectionItem)?.refreshTitleTranslation()
            }
        }

        func applyUpdate(
            illusts: [PixivIllust],
            rankOffset: Int?,
            isLoadingMore: Bool,
            showLoadingFooter: Bool,
            allowAI: Bool,
            enableAIFilter: Bool,
            headerView: AnyView?,
            colorScheme: ColorScheme,
            onReachEnd: (() -> Void)?,
            onVisibleMaxIllustIDChanged: ((Int) -> Void)?,
            onAction: @escaping (MacArtworkCardAction) -> Void
        ) {
            let loadingFinished = self.isLoadingMore && !isLoadingMore
            let previousCount = self.entries.count
            let headChanged = self.entries.first?.illust.id != illusts.first?.id
            self.rawIllusts = illusts
            self.rankOffset = rankOffset
            self.isLoadingMore = isLoadingMore
            self.showLoadingFooter = showLoadingFooter
            self.allowAI = allowAI
            self.enableAIFilter = enableAIFilter
            self.onReachEnd = onReachEnd
            self.onVisibleMaxIllustIDChanged = onVisibleMaxIllustIDChanged
            self.onAction = onAction

            if headChanged || illusts.isEmpty {
                viewportShortfallFillRemaining = 3
                lastLoadMoreZeroGrowthAt = .distantPast
            }

            let bg = MacWaterfallCollectionView.resolvedCanvasColor(for: colorScheme)
            scrollView?.backgroundColor = bg
            collectionView?.backgroundColors = [bg]

            syncColumnSettingsFromRuntime()
            updateHeaderView(headerView)
            updateFooterState(isLoadingMore: isLoadingMore && showLoadingFooter)

            let newEntries = buildVisibleEntries(from: illusts, rankOffset: rankOffset, allowAI: allowAI)
            applySmartDiff(to: newEntries)
            scheduleAIFilterForEntries(newEntries)

            if loadingFinished {
                if entries.count <= previousCount {
                    lastLoadMoreZeroGrowthAt = Date()
                }
                // Bounded shortfall fill if filters left less than one viewport (no scrollbar yet);
                // never loops infinitely because `viewportShortfallFillRemaining` is capped at 3.
                if let scrollView, let collectionView, !entries.isEmpty, viewportShortfallFillRemaining > 0 {
                    let visibleHeight = scrollView.contentView.bounds.height
                    let contentHeight = collectionView.collectionViewLayout?.collectionViewContentSize.height ?? 0
                    if visibleHeight > 0, contentHeight > 0, contentHeight < visibleHeight + 80 {
                        viewportShortfallFillRemaining -= 1
                        lastReachEndTriggeredCount = entries.count
                        Task { @MainActor [weak self] in
                            guard let self, !self.isLoadingMore else { return }
                            self.onReachEnd?()
                        }
                    }
                }
            }
        }

        // MARK: - Smart Diffing

        private func buildVisibleEntries(
            from illusts: [PixivIllust],
            rankOffset: Int?,
            allowAI: Bool
        ) -> [VisibleEntry] {
            let runtime = PixAPRuntime.shared
            var result: [VisibleEntry] = []
            result.reserveCapacity(illusts.count)
            for (index, illust) in illusts.enumerated() {
                guard !aiBlockedIDs.contains(illust.id) else { continue }
                let decision = runtime.evaluateContentFilter(for: illust, allowAI: allowAI)
                guard decision != .hide else { continue }
                let rank = rankOffset.map { $0 + index }
                result.append(VisibleEntry(illust: illust, rank: rank, decision: decision))
            }
            return result
        }

        private func scheduleAIFilterForEntries(_ visibleEntries: [VisibleEntry]) {
            guard enableAIFilter else { return }
            let settings = PixAPRuntime.shared.settings
            guard settings.filterJunkContentEnabled else { return }
            let transSnap = TranslationSettingsStore.shared.snapshot
            guard settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: transSnap) else { return }

            let fresh = visibleEntries.filter { !aiSubmittedIDs.contains($0.illust.id) && !aiBlockedIDs.contains($0.illust.id) }
            guard !fresh.isEmpty else { return }
            for entry in fresh { aiSubmittedIDs.insert(entry.illust.id) }

            let candidates = fresh.map { AIFilterWorkCandidate(illust: $0.illust) }
            let wantTitleTrans = TranslationService.shared.canTranslate
            let gen = aiFilterGeneration
            let taskId = UUID()

            let task = Task { [weak self] in
                defer {
                    Task { @MainActor [weak self] in
                        self?.aiFilterTasks.removeValue(forKey: taskId)
                    }
                }
                let outcome = await AIContentFilterEngine.shared.evaluateWorks(
                    candidates,
                    wantTitleTranslation: wantTitleTrans,
                    config: transSnap
                )
                guard !Task.isCancelled else { return }
                let blocked = outcome.blockedIDs
                guard !blocked.isEmpty else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.aiFilterGeneration == gen else { return }
                    self.applyViewportSafeAIRemoval(blockedIDs: blocked)
                }
            }
            aiFilterTasks[taskId] = task
        }

        /// Enforces 3-zone viewport-safe removal on macOS `NSCollectionView`:
        /// 1. Already scrolled past above viewport (`frame.maxY <= visibleRect.minY`) -> NEVER remove.
        /// 2. Inside viewport -> smooth `animator().performBatchUpdates` refill with anchored scroll origin.
        /// 3. Below viewport -> silent direct `performBatchUpdates` local relayout.
        private func applyViewportSafeAIRemoval(blockedIDs: Set<Int>) {
            guard let collectionView, let layout, !entries.isEmpty else { return }
            let visibleRect = scrollView?.contentView.bounds ?? collectionView.visibleRect

            var visibleIndices: [Int] = []
            var belowIndices: [Int] = []

            for (idx, entry) in entries.enumerated() where blockedIDs.contains(entry.illust.id) {
                let ip = IndexPath(item: idx, section: 0)
                if let attrs = layout.layoutAttributesForItem(at: ip) {
                    let frame = attrs.frame
                    if frame.maxY <= visibleRect.minY + 1.0 {
                        // Already scrolled past above top edge -> do not kill.
                        continue
                    } else if frame.minY < visibleRect.maxY {
                        visibleIndices.append(idx)
                    } else {
                        belowIndices.append(idx)
                    }
                } else {
                    belowIndices.append(idx)
                }
            }

            let allToDelete = (visibleIndices + belowIndices).sorted()
            guard !allToDelete.isEmpty else { return }

            for idx in allToDelete {
                aiBlockedIDs.insert(entries[idx].illust.id)
            }
            let deletePaths = Set(allToDelete.map { IndexPath(item: $0, section: 0) })
            let savedOrigin = scrollView?.contentView.bounds.origin ?? .zero
            let hasVisible = !visibleIndices.isEmpty

            for idx in allToDelete.reversed() {
                entries.remove(at: idx)
            }
            lastReachEndTriggeredCount = -1
            lastPrefetchedRange = nil
            layout.invalidateFullLayout()

            let restoreScrollOrigin: () -> Void = { [weak self] in
                guard let self else { return }
                let userScrolled = self.userScrolledDuringAIRemoval
                self.isAnimatingAIRemoval = false
                self.userScrolledDuringAIRemoval = false
                guard !userScrolled,
                      let clipView = self.scrollView?.contentView,
                      let docView = self.scrollView?.documentView else { return }
                let maxY = max(0, docView.frame.height - clipView.bounds.height)
                let clampedY = min(max(0, savedOrigin.y), maxY)
                if abs(clipView.bounds.origin.y - clampedY) > 1.0 {
                    clipView.scroll(to: NSPoint(x: savedOrigin.x, y: clampedY))
                    self.scrollView?.reflectScrolledClipView(clipView)
                }
            }

            isAnimatingAIRemoval = true
            userScrolledDuringAIRemoval = false
            if hasVisible {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.25
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    collectionView.animator().performBatchUpdates({
                        collectionView.deleteItems(at: deletePaths)
                    }, completionHandler: { _ in
                        restoreScrollOrigin()
                    })
                })
            } else {
                collectionView.performBatchUpdates({
                    collectionView.deleteItems(at: deletePaths)
                }, completionHandler: { _ in
                    restoreScrollOrigin()
                })
            }
            schedulePrefetchForVisibleWindow()
        }

        private func applySmartDiff(to newEntries: [VisibleEntry]) {
            guard let collectionView, let layout else {
                entries = newEntries
                return
            }

            let oldEntries = entries

            // Fast Path 1: Identical structure; update changed bookmark states in-place with zero reload flicker.
            if oldEntries.count == newEntries.count && !oldEntries.isEmpty {
                var structureMatches = true
                var bookmarkChangedIndices: [Int] = []
                for idx in 0..<oldEntries.count {
                    let lhs = oldEntries[idx]
                    let rhs = newEntries[idx]
                    if lhs.illust.id != rhs.illust.id
                        || lhs.illust.width != rhs.illust.width
                        || lhs.illust.height != rhs.illust.height
                        || lhs.rank != rhs.rank
                        || lhs.decision != rhs.decision {
                        structureMatches = false
                        break
                    }
                    if lhs.illust.isBookmarked != rhs.illust.isBookmarked {
                        bookmarkChangedIndices.append(idx)
                    }
                }
                if structureMatches {
                    entries = newEntries
                    for idx in bookmarkChangedIndices {
                        let ip = IndexPath(item: idx, section: 0)
                        if let item = collectionView.item(at: ip) as? MacArtworkCollectionItem {
                            item.updateBookmarkState(newEntries[idx].illust.isBookmarked, animated: false)
                        }
                    }
                    return
                }
            }

            // Fast Path 2: Verified pure tail append -> O(ΔN) layout + `insertItems(at:)`.
            if !oldEntries.isEmpty, newEntries.count > oldEntries.count {
                var prefixIdentical = true
                for idx in 0..<oldEntries.count {
                    let lhs = oldEntries[idx]
                    let rhs = newEntries[idx]
                    if lhs.illust.id != rhs.illust.id
                        || lhs.illust.width != rhs.illust.width
                        || lhs.illust.height != rhs.illust.height
                        || lhs.illust.isBookmarked != rhs.illust.isBookmarked
                        || lhs.rank != rhs.rank
                        || lhs.decision != rhs.decision {
                        prefixIdentical = false
                        break
                    }
                }
                if prefixIdentical {
                    let startIndex = oldEntries.count
                    entries = newEntries
                    lastReachEndTriggeredCount = -1
                    let insertedPaths = Set((startIndex..<newEntries.count).map { IndexPath(item: $0, section: 0) })
                    layout.markNextUpdateAsPureTailAppend()
                    collectionView.insertItems(at: insertedPaths)
                    schedulePrefetchForVisibleWindow()
                    return
                }
            }

            // Fast Path 3: Locked visible prefix + remixed unlocked tail (SubscriptionFeedEngine).
            // Preserves visible locked cells untouched (zero flicker) while replacing only items >= firstDiff.
            if !oldEntries.isEmpty && !newEntries.isEmpty {
                let minLen = min(oldEntries.count, newEntries.count)
                var firstDiff = 0
                while firstDiff < minLen {
                    let lhs = oldEntries[firstDiff]
                    let rhs = newEntries[firstDiff]
                    if lhs.illust.id != rhs.illust.id
                        || lhs.illust.width != rhs.illust.width
                        || lhs.illust.height != rhs.illust.height
                        || lhs.rank != rhs.rank
                        || lhs.decision != rhs.decision {
                        break
                    }
                    firstDiff += 1
                }
                if firstDiff > 0 && firstDiff < max(oldEntries.count, newEntries.count) {
                    let bookmarkChangedPrefix: [Int] = (0..<firstDiff).filter {
                        oldEntries[$0].illust.isBookmarked != newEntries[$0].illust.isBookmarked
                    }
                    let oldCount = oldEntries.count
                    let newCount = newEntries.count
                    entries = newEntries
                    lastReachEndTriggeredCount = -1
                    lastPrefetchedRange = nil
                    layout.invalidateFullLayout()
                    let deleted = Set((firstDiff..<oldCount).map { IndexPath(item: $0, section: 0) })
                    let inserted = Set((firstDiff..<newCount).map { IndexPath(item: $0, section: 0) })
                    collectionView.performBatchUpdates({
                        if !deleted.isEmpty { collectionView.deleteItems(at: deleted) }
                        if !inserted.isEmpty { collectionView.insertItems(at: inserted) }
                    }, completionHandler: nil)
                    for idx in bookmarkChangedPrefix {
                        let ip = IndexPath(item: idx, section: 0)
                        if let item = collectionView.item(at: ip) as? MacArtworkCollectionItem {
                            item.updateBookmarkState(newEntries[idx].illust.isBookmarked, animated: false)
                        }
                    }
                    schedulePrefetchForVisibleWindow()
                    return
                }
            }

            // Full Reload Path
            entries = newEntries
            lastReachEndTriggeredCount = -1
            lastPrefetchedRange = nil
            MacImageLoaderCache.shared.cancelPrefetch()
            layout.invalidateFullLayout()
            collectionView.reloadData()
            schedulePrefetchForVisibleWindow()
        }

        // MARK: - Header & Footer Management

        private final class AutoMeasuringHeaderHostingView: NSHostingView<AnyView> {
            var onIntrinsicContentSizeChanged: (() -> Void)?

            override func invalidateIntrinsicContentSize() {
                super.invalidateIntrinsicContentSize()
                onIntrinsicContentSizeChanged?()
            }
        }

        private var headerHeightRemeasureScheduled = false

        private func scheduleHeaderHeightRemeasure() {
            guard hasHeader, !headerHeightRemeasureScheduled else { return }
            headerHeightRemeasureScheduled = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.headerHeightRemeasureScheduled = false
                self.measureAndApplyHeaderHeight(force: true)
            }
        }

        private func updateHeaderView(_ headerView: AnyView?) {
            guard let layout else { return }
            if let headerView {
                hasHeader = true
                if let hosting = headerHostingView {
                    hosting.rootView = headerView
                } else {
                    let hosting = AutoMeasuringHeaderHostingView(rootView: headerView)
                    hosting.onIntrinsicContentSizeChanged = { [weak self] in
                        self?.scheduleHeaderHeightRemeasure()
                    }
                    headerHostingView = hosting
                }
                measureAndApplyHeaderHeight(force: true)
            } else {
                hasHeader = false
                headerHostingView = nil
                lastMeasuredHeaderWidth = -1
                if layout.headerHeight != 0 {
                    layout.headerHeight = 0
                }
            }
        }

        private func measureAndApplyHeaderHeight(force: Bool) {
            guard hasHeader, let hosting = headerHostingView, let layout else { return }
            let containerWidth = max(320, scrollView?.contentView.bounds.width ?? collectionView?.bounds.width ?? 800)
            if !force && abs(containerWidth - lastMeasuredHeaderWidth) <= 0.5 {
                return
            }
            lastMeasuredHeaderWidth = containerWidth

            hosting.frame = NSRect(x: 0, y: 0, width: containerWidth, height: max(1, hosting.frame.height))
            hosting.layoutSubtreeIfNeeded()
            let measured = max(1, ceil(hosting.fittingSize.height))
            if abs(layout.headerHeight - measured) > 0.5 {
                layout.headerHeight = measured
            }
        }

        private func updateFooterState(isLoadingMore: Bool) {
            guard let layout else { return }
            let targetHeight: CGFloat = isLoadingMore ? 48 : 0
            if abs(layout.footerHeight - targetHeight) > 0.5 {
                layout.footerHeight = targetHeight
            }
            if let footer = collectionView?.supplementaryView(
                forElementKind: NSCollectionView.elementKindSectionFooter,
                at: IndexPath(item: 0, section: 0)
            ) as? MacWaterfallFooterSupplementaryView {
                footer.setLoading(isLoadingMore)
            }
        }

        // MARK: - Scroll, Resize, Settings & Prefetch

        private func syncColumnSettingsFromRuntime() {
            guard let layout else { return }
            let settings = PixAPRuntime.shared.settings
            let nextAdapt = settings.hCrossAdapt
            let nextFixed = settings.resolvedHCrossCount(preferPadDefaults: true)
            if layout.adaptColumns != nextAdapt || layout.fixedColumnCount != nextFixed {
                layout.adaptColumns = nextAdapt
                layout.fixedColumnCount = nextFixed
                layout.invalidateFullLayout()
            }
        }

        private func handleScrollViewResized() {
            measureAndApplyHeaderHeight(force: false)
            if let collectionView, let scrollView {
                let targetWidth = scrollView.contentView.bounds.width
                if abs(collectionView.frame.width - targetWidth) > 0.5 {
                    collectionView.frame.size.width = targetWidth
                    layout?.invalidateLayout()
                }
            }
        }

        private func handleSettingsOrAccountDidChange() {
            syncColumnSettingsFromRuntime()
            aiFilterGeneration &+= 1
            for (_, task) in aiFilterTasks { task.cancel() }
            aiFilterTasks.removeAll()
            aiBlockedIDs.removeAll()
            aiSubmittedIDs.removeAll()
            let refreshed = buildVisibleEntries(from: rawIllusts, rankOffset: rankOffset, allowAI: allowAI)
            applySmartDiff(to: refreshed)
            scheduleAIFilterForEntries(refreshed)
            collectionView?.visibleItems().forEach { item in
                guard let card = item as? MacArtworkCollectionItem,
                      let ip = collectionView?.indexPath(for: item),
                      entries.indices.contains(ip.item),
                      let onAction else { return }
                let entry = entries[ip.item]
                card.configure(
                    illust: entry.illust,
                    rank: entry.rank,
                    decision: entry.decision,
                    runtime: PixAPRuntime.shared,
                    onAction: onAction
                )
            }
        }

        private func handleScrollBoundsChanged() {
            if isAnimatingAIRemoval,
               let eventType = NSApp.currentEvent?.type,
               eventType == .scrollWheel || eventType == .leftMouseDragged || eventType == .keyDown {
                userScrolledDuringAIRemoval = true
            }
            guard let scrollView, let collectionView else { return }
            let visibleRect = scrollView.contentView.bounds
            let contentHeight = collectionView.collectionViewLayout?.collectionViewContentSize.height ?? 0
            let distanceToBottom = contentHeight - visibleRect.maxY

            // Reset reach-end latch when scrolled away from bottom so a prior 429/zero-growth wave never deadlocks.
            if distanceToBottom > 700 {
                lastReachEndTriggeredCount = -1
                viewportShortfallFillRemaining = 3
            }

            let canRetryAfterZeroGrowth = lastLoadMoreZeroGrowthAt != .distantPast
                && Date().timeIntervalSince(lastLoadMoreZeroGrowthAt) >= 1.5
            if !isLoadingMore,
               !entries.isEmpty,
               contentHeight > 0,
               distanceToBottom <= 600,
               (lastReachEndTriggeredCount != entries.count || canRetryAfterZeroGrowth) {
                lastReachEndTriggeredCount = entries.count
                lastLoadMoreZeroGrowthAt = .distantPast
                onReachEnd?()
            }

            schedulePrefetchForVisibleWindow()
        }

        private func schedulePrefetchForVisibleWindow() {
            guard let collectionView, !entries.isEmpty else { return }
            let visibleRect = collectionView.visibleRect
            let allVisibleIndexPaths = collectionView.indexPathsForVisibleItems()
            let intersectingIndexPaths = allVisibleIndexPaths.filter { ip in
                guard let attrs = collectionView.layoutAttributesForItem(at: ip) else { return false }
                return attrs.frame.intersects(visibleRect)
            }
            let maxVisibleIndex = intersectingIndexPaths.map(\.item).max() ?? -1
            if entries.indices.contains(maxVisibleIndex) {
                onVisibleMaxIllustIDChanged?(entries[maxVisibleIndex].illust.id)
            }
            let prefetchAnchorIndex = maxVisibleIndex >= 0 ? maxVisibleIndex : (allVisibleIndexPaths.map(\.item).max() ?? -1)
            let start = max(0, prefetchAnchorIndex + 1)
            let end = min(entries.count, start + 12)
            guard start < end else { return }

            let nextRange = start..<end
            if lastPrefetchedRange == nextRange {
                return
            }
            lastPrefetchedRange = nextRange

            let runtime = PixAPRuntime.shared
            let quality = runtime.settings.feedPreviewQuality
            let urls: [String] = entries[nextRange].compactMap { entry in
                guard entry.decision != .replace && entry.decision != .hide else { return nil }
                return entry.illust.cardPreviewURL(feedPreviewQuality: quality)
            }
            guard !urls.isEmpty else { return }
            MacImageLoaderCache.shared.prefetch(urls: urls, maxPixelSize: 720, runtime: runtime)
        }

        // MARK: - MacWaterfallLayoutDelegate

        func waterfallLayout(_ layout: MacWaterfallLayout, aspectRatioForItemAt indexPath: IndexPath) -> CGFloat {
            guard entries.indices.contains(indexPath.item) else { return 0.8 }
            let illust = entries[indexPath.item].illust
            guard illust.width > 0, illust.height > 0 else { return 0.8 }
            return CGFloat(illust.width) / CGFloat(illust.height)
        }

        // MARK: - NSCollectionViewDataSource

        func numberOfSections(in collectionView: NSCollectionView) -> Int {
            1
        }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            entries.count
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            itemForRepresentedObjectAt indexPath: IndexPath
        ) -> NSCollectionViewItem {
            let item = collectionView.makeItem(
                withIdentifier: MacArtworkCollectionItem.reuseIdentifier,
                for: indexPath
            )
            if let artworkItem = item as? MacArtworkCollectionItem,
               entries.indices.contains(indexPath.item),
               let onAction {
                let entry = entries[indexPath.item]
                artworkItem.configure(
                    illust: entry.illust,
                    rank: entry.rank,
                    decision: entry.decision,
                    runtime: PixAPRuntime.shared,
                    onAction: onAction
                )
            }
            return item
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
            at indexPath: IndexPath
        ) -> NSView {
            if kind == NSCollectionView.elementKindSectionHeader {
                let view = collectionView.makeSupplementaryView(
                    ofKind: kind,
                    withIdentifier: MacWaterfallHeaderSupplementaryView.reuseIdentifier,
                    for: indexPath
                )
                if let headerView = view as? MacWaterfallHeaderSupplementaryView,
                   let hosting = headerHostingView {
                    headerView.embed(hosting)
                }
                return view
            }

            let view = collectionView.makeSupplementaryView(
                ofKind: kind,
                withIdentifier: MacWaterfallFooterSupplementaryView.reuseIdentifier,
                for: indexPath
            )
            if let footerView = view as? MacWaterfallFooterSupplementaryView {
                footerView.setLoading(isLoadingMore && showLoadingFooter)
            }
            return view
        }
    }
}

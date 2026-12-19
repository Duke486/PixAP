import PixAPCore
import UIKit

// MARK: - Global Illustration Bookmark Sync Coordinator

extension Notification.Name {
    /// Posted when an optimistic bookmark mutation fails after its originating screen (e.g., ArtworkDetail)
    /// has already dismissed, ensuring upstream feeds roll back cleanly without retaining the dismissed VC.
    static let pixapIllustBookmarkDidRollback = Notification.Name("pixap.illust.bookmark.didRollback")
}

/// Parsed payload from `.pixapIllustBookmarkDidChange` already validated against the active account scope.
struct IllustBookmarkChangeEvent: Equatable, Sendable {
    let illustId: Int
    let isBookmarked: Bool
    let mutationSeq: UInt64
    let scopeEpoch: UInt64
}

/// Session-scoped main-actor registry tracking confirmed illustration bookmark changes across all
/// native feeds, detail screens, and disk snapshot hydrations.
@MainActor
final class IllustBookmarkSyncCoordinator {
    static let shared = IllustBookmarkSyncCoordinator()

    private struct Entry {
        let isBookmarked: Bool
        let seq: UInt64
        let updatedAt: TimeInterval
    }

    private let maxEntries = 4096
    private var activeEpoch: UInt64 = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
    private var confirmed: [Int: Entry] = [:]
    private var latestSeq: UInt64 = 0
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    private init() {
        let nc = NotificationCenter.default
        let bmObs = nc.addObserver(forName: .pixapIllustBookmarkDidChange, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                self?.recordFromNotification(note)
            }
        }
        let acctObs = nc.addObserver(forName: .pixapAccountDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncEpochIfChanged()
            }
        }
        let demoObs = nc.addObserver(forName: .pixapDemoModeRestartRequested, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.resetAll()
            }
        }
        observers = [bmObs, acctObs, demoObs]
    }

    /// Eagerly activates notification observation during app launch so the very first bookmark mutation
    /// in any screen is guaranteed to be recorded even before any feed hydrates a disk snapshot.
    func start() {}

    var currentSeq: UInt64 {
        syncEpochIfChanged()
        return max(latestSeq, PixAPRuntime.shared.historyStore.currentBookmarkMutationSequence())
    }

    /// Parses and validates `.pixapIllustBookmarkDidChange`, returning `nil` if the event belongs to a
    /// stale account session or carries malformed userInfo.
    static func parseEvent(from notification: Notification) -> IllustBookmarkChangeEvent? {
        guard let illustId = notification.userInfo?["illustId"] as? Int,
              let isBookmarked = notification.userInfo?["isBookmarked"] as? Bool else {
            return nil
        }
        let liveEpoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        let scopeEpoch = (notification.userInfo?["scopeEpoch"] as? UInt64) ?? liveEpoch
        guard scopeEpoch == liveEpoch else { return nil }
        let seq = (notification.userInfo?["mutationSeq"] as? UInt64)
            ?? PixAPRuntime.shared.historyStore.currentBookmarkMutationSequence()
        return IllustBookmarkChangeEvent(
            illustId: illustId,
            isBookmarked: isBookmarked,
            mutationSeq: seq,
            scopeEpoch: scopeEpoch
        )
    }

    private func syncEpochIfChanged() {
        let liveEpoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        if liveEpoch != activeEpoch {
            activeEpoch = liveEpoch
            confirmed.removeAll(keepingCapacity: false)
            latestSeq = 0
        }
    }

    private func resetAll() {
        activeEpoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        confirmed.removeAll(keepingCapacity: false)
        latestSeq = 0
    }

    private func recordFromNotification(_ notification: Notification) {
        syncEpochIfChanged()
        guard let event = Self.parseEvent(from: notification) else { return }
        if let existing = confirmed[event.illustId], existing.seq > event.mutationSeq {
            return
        }
        latestSeq = max(latestSeq, event.mutationSeq)
        confirmed[event.illustId] = Entry(
            isBookmarked: event.isBookmarked,
            seq: event.mutationSeq,
            updatedAt: Date().timeIntervalSince1970
        )
        if confirmed.count > maxEntries,
           let oldest = confirmed.min(by: { $0.value.updatedAt < $1.value.updatedAt })?.key {
            confirmed.removeValue(forKey: oldest)
        }
    }

    /// Broadcasts a rollback signal so upstream feeds recover if an originating detail screen dismissed
    /// before an optimistic bookmark mutation failed.
    func postRollback(illustId: Int, isBookmarked: Bool, scopeEpoch: UInt64) {
        syncEpochIfChanged()
        guard scopeEpoch == activeEpoch else { return }
        let authoritative = confirmed[illustId]?.isBookmarked ?? isBookmarked
        NotificationCenter.default.post(
            name: .pixapIllustBookmarkDidRollback,
            object: nil,
            userInfo: [
                "illustId": illustId,
                "isBookmarked": authoritative,
                "scopeEpoch": scopeEpoch,
            ]
        )
    }

    /// Applies confirmed session bookmark states onto a list of cards (e.g., when restoring a disk snapshot
    /// or committing a network response fetched before a concurrent mutation).
    func overlayConfirmedStates(on items: [ArtworkCardItem], sinceSeq: UInt64 = 0) -> [ArtworkCardItem] {
        syncEpochIfChanged()
        guard !confirmed.isEmpty, !items.isEmpty else { return items }
        var changed = false
        let mapped = items.map { item -> ArtworkCardItem in
            guard let entry = confirmed[item.id],
                  entry.seq > sinceSeq,
                  item.isBookmarked != entry.isBookmarked else {
                return item
            }
            changed = true
            return item.withBookmarked(entry.isBookmarked)
        }
        return changed ? mapped : items
    }

    func confirmedState(for illustId: Int) -> Bool? {
        syncEpochIfChanged()
        return confirmed[illustId]?.isBookmarked
    }

    func confirmedEntry(for illustId: Int) -> (isBookmarked: Bool, seq: UInt64)? {
        syncEpochIfChanged()
        guard let entry = confirmed[illustId] else { return nil }
        return (entry.isBookmarked, entry.seq)
    }
}

/// Shared delegate ensuring direct-download long-press recognizers on Detail, Zoom Viewer, and Related
/// cards never enter `.began` or compete with native `UIContextMenuInteraction` when the setting is OFF.
@MainActor
final class DirectDownloadLongPressGate: NSObject, UIGestureRecognizerDelegate {
    static let shared = DirectDownloadLongPressGate()
    private override init() { super.init() }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        PixAPRuntime.shared.settings.longPressDirectDownload
    }
}

// MARK: - Private Bookmark Bottom Tip Helper

@MainActor
enum PrivateBookmarkFeedback {
    // 用户决策：长按爱心即私密收藏，在屏幕底部轻提示「已私密收藏」。
    static func showPrivateBookmarkedTip() {
        let lang = PixAPRuntime.shared.settings.language
        let message = PixAPL10n.text("private_bookmarked_tip", language: lang, fallback: "已私密收藏")
        NativeHUD.showBottomTip(message, symbol: "lock.fill")
    }
}

// MARK: - Direct-Download Long-Press Handler for Artwork Cards

/// Installs a `UILongPressGestureRecognizer` on a feed `UICollectionView` that directly downloads all
/// pages of the long-pressed artwork card whenever `settings.longPressDirectDownload` is enabled,
/// while yielding touches inside `ArtworkGridCell.bookmarkHitTargetView` to long-press private bookmark.
@MainActor
final class ArtworkCardDirectDownloadLongPressHandler: NSObject, UIGestureRecognizerDelegate {
    private weak var collectionView: UICollectionView?
    private let itemProvider: (IndexPath) -> ArtworkCardItem?
    private lazy var longPress: UILongPressGestureRecognizer = {
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        lp.minimumPressDuration = 0.45
        lp.cancelsTouchesInView = true
        lp.delegate = self
        return lp
    }()

    init(collectionView: UICollectionView, itemProvider: @escaping (IndexPath) -> ArtworkCardItem?) {
        self.collectionView = collectionView
        self.itemProvider = itemProvider
        super.init()
        collectionView.addGestureRecognizer(longPress)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard PixAPRuntime.shared.settings.longPressDirectDownload,
              let cv = collectionView else {
            return false
        }
        let pt = gestureRecognizer.location(in: cv)
        guard let indexPath = cv.indexPathForItem(at: pt),
              itemProvider(indexPath) != nil else {
            return false
        }
        // Yield touches on a visible, interactive heart button so long-press heart private bookmark wins,
        // without creating dead zones when pure-image mode hides `infoContainer`.
        if let cell = cv.cellForItem(at: indexPath) as? ArtworkGridCell {
            let heart = cell.bookmarkHitTargetView
            if Self.isTargetVisible(heart, inside: cell) {
                let heartPt = gestureRecognizer.location(in: heart)
                if heart.bounds.contains(heartPt) {
                    return false
                }
            }
        }
        return true
    }

    private static func isTargetVisible(_ view: UIView, inside ancestor: UIView) -> Bool {
        guard view.isUserInteractionEnabled else { return false }
        var current: UIView? = view
        while let node = current {
            if node.isHidden || node.alpha <= 0.01 || node.bounds.width <= 1 || node.bounds.height <= 1 {
                return false
            }
            if node === ancestor { return true }
            current = node.superview
        }
        return false
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              PixAPRuntime.shared.settings.longPressDirectDownload,
              let cv = collectionView else {
            return
        }
        let pt = gesture.location(in: cv)
        guard let indexPath = cv.indexPathForItem(at: pt),
              let item = itemProvider(indexPath) else {
            return
        }
        Self.triggerDirectDownloadAllPages(for: item)
    }

    // 用户决策：开启「长按作品直接下载」后，长按作品卡片直接下载该作品的全部图片（动图导出 GIF）。
    static func triggerDirectDownloadAllPages(for item: ArtworkCardItem) {
        PixAPHaptics.impact(.medium)
        if item.isUgoira {
            Task {
                _ = await NativeCoreService.shared.exportUgoiraGIF(id: item.id)
            }
        } else if item.pageCount > 1 {
            Task {
                await NativeCoreService.shared.saveAllPages(id: item.id)
            }
        } else {
            Task {
                await NativeCoreService.shared.saveArtwork(id: item.id, page: 0)
            }
        }
    }
}

// MARK: - Shared Artwork Card Context Menu Factory

/// Shared artwork card context-menu factory used across native waterfall feeds
/// (`HomeFeedViewController`, `RankingViewController`, `QuickViewViewController`,
/// `SearchResultViewController`), preserving parity for titles, SF Symbols,
/// destructive attributes, bookmark tag editor, and inline tag muting submenus.
@MainActor
enum ArtworkContextMenuFactory {
    static func makeConfiguration(
        for item: ArtworkCardItem,
        onSave: (() -> Void)? = nil,
        onBookmark: ((_ isPrivate: Bool) -> Void)? = nil,
        onEditBookmark: (() -> Void)? = nil,
        onMuteWork: @escaping () -> Void,
        onMuteAuthor: @escaping () -> Void,
        onMuteTag: ((String) -> Void)? = nil,
        onSetBookmark: ((_ bookmarked: Bool, _ isPrivate: Bool?) -> Void)? = nil
    ) -> UIContextMenuConfiguration? {
        // 用户决策：开启「长按作品直接下载」后原有长按菜单失效，改由直接下载长按手势接管。
        if PixAPRuntime.shared.settings.longPressDirectDownload {
            return nil
        }

        let lang = PixAPRuntime.shared.settings.language
        func l10n(_ key: String, fallback: String) -> String {
            PixAPL10n.text(key, language: lang, fallback: fallback)
        }

        let saveHandler = onSave ?? {
            Task {
                await NativeCoreService.shared.saveArtwork(id: item.id, page: 0)
            }
        }
        let performPrivateBookmark: () -> Void = {
            if let onSetBookmark {
                onSetBookmark(true, true)
                return
            }
            if let onBookmark {
                onBookmark(true)
                return
            }
            let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
            Task { @MainActor in
                let loggedIn = await PixAPRuntime.shared.auth.isLoggedIn()
                guard loggedIn else {
                    PixAPNavigationBus.navigate(.login)
                    return
                }
                guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else { return }
                let ok = await NativeCoreService.shared.setArtworkBookmarked(
                    id: item.id,
                    bookmarked: true,
                    isPrivate: true,
                    expectedScope: requestScope
                )
                guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else { return }
                if ok {
                    PrivateBookmarkFeedback.showPrivateBookmarkedTip()
                } else {
                    let actionLabel = l10n("bookmark", fallback: "收藏")
                    let failedLabel = l10n("failed", fallback: "失败")
                    let separator = (lang == .enUS || lang == .ko) ? " " : ""
                    NativeHUD.showError("\(actionLabel)\(separator)\(failedLabel)")
                }
            }
        }
        let editBookmarkHandler = onEditBookmark ?? {
            guard let presenter = topMostViewController() else { return }
            BookmarkTagEditorController.present(
                from: presenter,
                illustId: item.id,
                initialTags: item.tags,
                initiallyBookmarked: item.isBookmarked
            )
        }
        let muteTagHandler = onMuteTag ?? { tag in
            NativeCoreService.shared.muteTag(name: tag)
        }

        let save = UIAction(
            title: l10n("save_original_image", fallback: "保存原图"),
            image: UIImage(systemName: "square.and.arrow.down")
        ) { _ in
            PixAPHaptics.impact(.medium)
            saveHandler()
        }
        // 用户决策：长按作品卡片菜单移除「收藏 / 取消收藏」选项，保留「私密收藏」「编辑收藏与标签」「屏蔽」。
        let privateBookmark = UIAction(
            title: l10n("private_bookmark", fallback: "私密收藏"),
            image: UIImage(systemName: "lock")
        ) { _ in
            performPrivateBookmark()
        }
        let editBookmark = UIAction(
            title: l10n("edit_bookmark_tags", fallback: "编辑收藏与标签"),
            image: UIImage(systemName: "tag")
        ) { _ in
            PixAPHaptics.selection()
            editBookmarkHandler()
        }

        var muteChildren: [UIMenuElement] = [
            UIAction(
                title: l10n("mute_work", fallback: "屏蔽作品"),
                image: UIImage(systemName: "eye.slash"),
                attributes: .destructive
            ) { _ in
                PixAPHaptics.impact(.light)
                onMuteWork()
            },
            UIAction(
                title: l10n("mute_author", fallback: "屏蔽画师"),
                image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                attributes: .destructive
            ) { _ in
                PixAPHaptics.impact(.light)
                onMuteAuthor()
            }
        ]
        if !item.tags.isEmpty {
            let tagActions = item.tags.map { tag in
                UIAction(title: tag, image: UIImage(systemName: "number"), attributes: .destructive) { _ in
                    PixAPHaptics.impact(.light)
                    muteTagHandler(tag)
                }
            }
            muteChildren.append(
                UIMenu(
                    title: l10n("mute_tag", fallback: "屏蔽标签"),
                    options: .displayInline,
                    children: tagActions
                )
            )
        }
        let mute = UIMenu(title: l10n("mute", fallback: "屏蔽"), children: muteChildren)
        let menu = UIMenu(title: "", children: [save, privateBookmark, editBookmark, mute])

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    static func makeConfiguration(
        for item: ArtworkCardItem,
        onSave: @escaping () -> Void,
        onPrivateBookmark: @escaping () -> Void,
        onMuteWork: @escaping () -> Void,
        onMuteAuthor: @escaping () -> Void,
        onMuteTag: @escaping (String) -> Void
    ) -> UIContextMenuConfiguration? {
        makeConfiguration(
            for: item,
            onSave: onSave,
            onMuteWork: onMuteWork,
            onMuteAuthor: onMuteAuthor,
            onMuteTag: onMuteTag,
            onSetBookmark: { _, isPrivate in
                if isPrivate == true {
                    onPrivateBookmark()
                }
            }
        )
    }

    private static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow && $0.windowLevel == .normal })
            ?? activeScene?.windows.first(where: \.isKeyWindow)
            ?? activeScene?.windows.first
            ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
        var current = keyWindow?.rootViewController
        while let presented = current?.presentedViewController, !presented.isBeingDismissed {
            current = presented
        }
        return current
    }
}

// MARK: - Download Image Metadata Wiring

extension NativeCoreService {
    func wireDownloadMetadataProvider(on rt: PixAPRuntime) async {
        await rt.downloads.setTranslatedTitleProvider { originalTitle in
            let trimmed = originalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let batch = await TranslationService.shared.lookupCachedTranslationsBatch(for: [trimmed])
            return batch[trimmed]
        }
    }

    func buildUgoiraMetadataDescription(id: Int, runtime rt: PixAPRuntime) async -> String? {
        guard rt.settings.saveImageEmbedMetadata else { return nil }
        let fields = rt.settings.orderedEnabledImageMetadataFields
        guard !fields.isEmpty else { return nil }
        guard let illust = try? await rt.api.getIllustDetail(id: id, preferCache: true) else { return nil }
        var translatedTitle: String?
        if fields.contains(.translatedTitle), !illust.title.isEmpty {
            let trimmed = illust.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let batch = await TranslationService.shared.lookupCachedTranslationsBatch(for: [trimmed])
                translatedTitle = batch[trimmed]
            }
        }
        let ctx = ImageMetadataContext(
            title: illust.title,
            translatedTitle: translatedTitle,
            illustId: illust.id,
            userId: illust.user.id,
            part: 0
        )
        return ImageMetadataEmbedder.renderDescription(orderedEnabledFields: fields, context: ctx)
    }
}

// MARK: - Shared Feed Bookmark Sync Tracker & Status Bar Soft Edge Helper

/// Per-feed bookmark synchronization state with pre-flight rollback baselines, in-flight external
/// event capture, request token ordering, and account-epoch isolation.
@MainActor
struct FeedBookmarkSyncTracker {
    struct RequestTicket {
        let id: Int
        let token: UInt64
        let epoch: UInt64
        let baseline: Bool
    }

    struct CompletionDecision {
        let shouldApply: Bool
        let targetState: Bool
        let showError: Bool
    }

    private var activeEpoch: UInt64 = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
    private var nextToken: UInt64 = 0
    private var inFlightCount: [Int: Int] = [:]
    private var latestToken: [Int: UInt64] = [:]
    private var rollbackBaseline: [Int: Bool] = [:]
    private var confirmedDuringFlight: [Int: Bool] = [:]
    private var lastSeqByID: [Int: UInt64] = [:]

    private mutating func syncEpochIfNeeded() {
        let liveEpoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        if liveEpoch != activeEpoch {
            reset()
        }
    }

    mutating func beginLocalRequest(id: Int, baseline: Bool) -> RequestTicket {
        syncEpochIfNeeded()
        if (inFlightCount[id] ?? 0) == 0 {
            rollbackBaseline[id] = baseline
            confirmedDuringFlight.removeValue(forKey: id)
        }
        inFlightCount[id] = (inFlightCount[id] ?? 0) + 1
        nextToken &+= 1
        let token = nextToken
        latestToken[id] = token
        return RequestTicket(
            id: id,
            token: token,
            epoch: activeEpoch,
            baseline: rollbackBaseline[id] ?? baseline
        )
    }

    mutating func finishLocalRequest(_ ticket: RequestTicket, confirmed: Bool?) -> CompletionDecision {
        syncEpochIfNeeded()
        guard ticket.epoch == activeEpoch else {
            return CompletionDecision(shouldApply: false, targetState: ticket.baseline, showError: false)
        }
        let remaining = max(0, (inFlightCount[ticket.id] ?? 1) - 1)
        let isLatest = latestToken[ticket.id] == ticket.token
        let externalConfirmed = confirmedDuringFlight[ticket.id]
        if remaining == 0 {
            inFlightCount.removeValue(forKey: ticket.id)
            rollbackBaseline.removeValue(forKey: ticket.id)
            confirmedDuringFlight.removeValue(forKey: ticket.id)
            latestToken.removeValue(forKey: ticket.id)
        } else {
            inFlightCount[ticket.id] = remaining
        }
        guard isLatest else {
            return CompletionDecision(shouldApply: false, targetState: ticket.baseline, showError: false)
        }
        if let confirmed {
            return CompletionDecision(shouldApply: true, targetState: confirmed, showError: false)
        }
        let resolvedFallback = externalConfirmed
            ?? IllustBookmarkSyncCoordinator.shared.confirmedState(for: ticket.id)
            ?? ticket.baseline
        return CompletionDecision(shouldApply: true, targetState: resolvedFallback, showError: true)
    }

    mutating func reset() {
        activeEpoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        inFlightCount.removeAll()
        latestToken.removeAll()
        rollbackBaseline.removeAll()
        confirmedDuringFlight.removeAll()
        lastSeqByID.removeAll()
    }

    static func observe(target: Any, selector: Selector) {
        let nc = NotificationCenter.default
        nc.addObserver(target, selector: selector, name: .pixapIllustBookmarkDidChange, object: nil)
        nc.addObserver(target, selector: selector, name: .pixapIllustBookmarkDidRollback, object: nil)
    }

    mutating func acceptExternalEvent(from notification: Notification) -> IllustBookmarkChangeEvent? {
        syncEpochIfNeeded()
        guard let event = IllustBookmarkSyncCoordinator.parseEvent(from: notification) else { return nil }
        if notification.name == .pixapIllustBookmarkDidRollback {
            guard (inFlightCount[event.illustId] ?? 0) == 0 else { return nil }
            return event
        }
        if let prev = lastSeqByID[event.illustId], prev > event.mutationSeq { return nil }
        lastSeqByID[event.illustId] = event.mutationSeq
        if (inFlightCount[event.illustId] ?? 0) > 0 {
            confirmedDuringFlight[event.illustId] = event.isBookmarked
            return nil
        }
        return event
    }

    @discardableResult
    static func patch(
        items: inout [ArtworkCardItem],
        id: Int,
        isBookmarked: Bool,
        collectionView: UICollectionView?,
        section: Int = 0,
        animated: Bool = false
    ) -> Bool {
        var changed = false
        for idx in items.indices where items[idx].id == id {
            if items[idx].isBookmarked != isBookmarked {
                items[idx] = items[idx].withBookmarked(isBookmarked)
                changed = true
                if let cell = collectionView?.cellForItem(at: IndexPath(item: idx, section: section)) as? ArtworkGridCell {
                    cell.updateBookmarked(isBookmarked, animated: animated)
                }
            }
        }
        return changed
    }

    static func patchArtistPreviews(_ users: inout [UserPreviewItem], id: Int, isBookmarked: Bool) {
        for uIdx in users.indices {
            var user = users[uIdx]
            var changed = false
            for aIdx in user.illusts.indices where user.illusts[aIdx].id == id {
                if user.illusts[aIdx].isBookmarked != isBookmarked {
                    user.illusts[aIdx] = user.illusts[aIdx].withBookmarked(isBookmarked)
                    changed = true
                }
            }
            if changed { users[uIdx] = user }
        }
    }

    static func commitMutation(
        id: Int,
        previousBookmarked: Bool,
        isPrivate: Bool?,
        showPrivateTip: Bool,
        requestScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        onFinish: @escaping @MainActor (_ confirmed: Bool?) -> Void
    ) {
        Task { @MainActor in
            let actual: Bool? = if let isPrivate {
                (await NativeCoreService.shared.setArtworkBookmarked(id: id, bookmarked: true, isPrivate: isPrivate, expectedScope: requestScope)) ? true : nil
            } else {
                await NativeCoreService.shared.toggleArtworkBookmark(id: id, currentlyBookmarked: previousBookmarked, expectedScope: requestScope)
            }
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else {
                onFinish(nil)
                return
            }
            if let actual, showPrivateTip && isPrivate == true && actual {
                PrivateBookmarkFeedback.showPrivateBookmarkedTip()
            }
            onFinish(actual)
        }
    }
}

/// Binds a non-interactive transparent top-safe-area container with `UIScrollEdgeElementContainerInteraction`
/// so full-bleed scroll views without a navigation bar render a native iOS 26 `.soft` progressive status bar blur.
@MainActor
final class StatusBarSoftEdgeHelper {
    private let container = UIView()
    private let interaction = UIScrollEdgeElementContainerInteraction()
    private var heightConstraint: NSLayoutConstraint?

    init(hostView: UIView, scrollView: UIScrollView) {
        scrollView.topEdgeEffect.isHidden = false
        scrollView.topEdgeEffect.style = .soft
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false
        interaction.edge = .top
        interaction.scrollView = scrollView
        container.addInteraction(interaction)
        hostView.addSubview(container)
        let h = container.heightAnchor.constraint(equalToConstant: 0)
        heightConstraint = h
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: hostView.topAnchor),
            container.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
            h,
        ])
    }

    func updateTopInset(_ topInset: CGFloat) {
        if let h = heightConstraint, abs(h.constant - topInset) > 0.5 {
            h.constant = topInset
        }
        container.isHidden = topInset <= 0.5
    }
}

// MARK: - Top Drop-Down Liquid Glass Loading Pill (Home Cold Start)

/// Compact circular Liquid Glass loading pill anchored just under the top safe area.
/// Drops smoothly down from the top when loading begins and shrinks away when finished.
@MainActor
final class TopDropLoadingIndicatorView: UIView {
    private let glassView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var isCurrentlyLoading = false
    private var animGen: UInt64 = 0

    var isAnimating: Bool { isCurrentlyLoading }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        alpha = 0
        translatesAutoresizingMaskIntoConstraints = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.12
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)

        glassView.translatesAutoresizingMaskIntoConstraints = false
        glassView.cornerConfiguration = .capsule()
        glassView.isUserInteractionEnabled = false
        addSubview(glassView)

        spinner.hidesWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        glassView.contentView.addSubview(spinner)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 38),
            heightAnchor.constraint(equalToConstant: 38),
            glassView.topAnchor.constraint(equalTo: topAnchor),
            glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
            spinner.centerXAnchor.constraint(equalTo: glassView.contentView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: glassView.contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func startAnimating() {
        guard !isCurrentlyLoading else { return }
        isCurrentlyLoading = true
        animGen &+= 1
        isHidden = false
        spinner.startAnimating()
        if UIAccessibility.isReduceMotionEnabled {
            transform = .identity
            alpha = 1
        } else {
            transform = CGAffineTransform(translationX: 0, y: -32).scaledBy(x: 0.72, y: 0.72)
            alpha = 0
            UIView.animate(
                springDuration: 0.34,
                bounce: 0.16,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.transform = .identity
                self.alpha = 1
            }
        }
    }

    func stopAnimating() {
        guard isCurrentlyLoading || !isHidden else { return }
        isCurrentlyLoading = false
        animGen &+= 1
        let gen = animGen
        if UIAccessibility.isReduceMotionEnabled {
            spinner.stopAnimating()
            alpha = 0
            isHidden = true
            transform = .identity
        } else {
            UIView.animate(
                springDuration: 0.24,
                bounce: 0.0,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.transform = CGAffineTransform(scaleX: 0.32, y: 0.32)
                self.alpha = 0
            } completion: { [weak self] _ in
                guard let self, self.animGen == gen else { return }
                self.spinner.stopAnimating()
                self.isHidden = true
                self.transform = .identity
            }
        }
    }
}

// MARK: - Lightweight Per-Tab Session Cache for Multi-Mode Feeds

@MainActor
struct FeedPageSessionCache {
    private var activeEpoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
    private(set) var currentContentEpoch: UInt64 = 0
    private var entries: [String: (items: [ArtworkCardItem], nextUrl: String?)] = [:]

    private mutating func syncEpochIfNeeded() {
        let liveEpoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        if liveEpoch != activeEpoch {
            activeEpoch = liveEpoch
            currentContentEpoch = 0
            entries.removeAll()
        }
    }

    mutating func markContentLoaded(epoch: UInt64) {
        syncEpochIfNeeded()
        if epoch == activeEpoch {
            currentContentEpoch = epoch
        }
    }

    mutating func store(key: String, items: [ArtworkCardItem], nextUrl: String?, sourceEpoch: UInt64) {
        syncEpochIfNeeded()
        guard sourceEpoch == activeEpoch, !items.isEmpty else { return }
        entries[key] = (items, nextUrl)
    }

    mutating func load(key: String, allowAI: Bool = false) -> (items: [ArtworkCardItem], nextUrl: String?)? {
        syncEpochIfNeeded()
        guard let entry = entries[key] else { return nil }
        let filtered = NativeFeedDiskCache.reapplyLiveContentFilter(to: entry.items, allowAI: allowAI)
        let overlaid = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: filtered)
        return (overlaid, entry.nextUrl)
    }

    mutating func clear() {
        activeEpoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        currentContentEpoch = 0
        entries.removeAll()
    }
}

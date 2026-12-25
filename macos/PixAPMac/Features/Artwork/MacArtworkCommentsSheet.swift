import AppKit
import PixAPCore
import SwiftUI

// MARK: - Shared Comments Store & Stamp Popover

enum MacCommentTarget: Equatable {
    case illust(id: Int, title: String, isSensitive: Bool = false)
    case novel(id: Int, title: String, isSensitive: Bool = false)

    var title: String {
        switch self {
        case let .illust(_, title, _), let .novel(_, title, _): return title
        }
    }

    var isSensitive: Bool {
        switch self {
        case let .illust(_, _, sensitive), let .novel(_, _, sensitive): return sensitive
        }
    }
}

struct MacCommentReplyTarget: Equatable {
    let commentId: Int
    let parentThreadId: Int
    let userName: String
}

/// Shared `@MainActor` comment pagination, threaded replies, inline AI translation,
/// comment blocking (commenter blacklist + keyword/regex), and text/stamp posting state machine
/// reused by both Artwork and Novel comments views.
@MainActor
final class MacCommentsStore: ObservableObject {
    var target: MacCommentTarget

    @Published var comments: [PixivComment] = []
    @Published var nextURL: String?
    @Published var totalComments: Int?
    @Published var isLoadingInitial = true
    @Published var isLoadingMore = false
    @Published var errorMessage: String?

    @Published var repliesByParent: [Int: [PixivComment]] = [:]
    @Published var repliesNextURLByParent: [Int: String] = [:]
    @Published var expandedParentIDs: Set<Int> = []
    @Published var loadingReplyParentIDs: Set<Int> = []

    @Published var translatedTextById: [Int: String] = [:]
    @Published var showingOriginalIDs: Set<Int> = []

    @Published var draftText = ""
    @Published var replyingTo: MacCommentReplyTarget?
    @Published var isSending = false

    private var translationHandles: [Int: TranslationHandle] = [:]
    private var aiFilterPendingIDs: Set<Int> = []
    private var aiFilterTasks: [Task<Void, Never>] = []
    let viewportTracker = VerticalViewportVisibilityTracker()
    private var fetchGeneration: UInt64 = 0
    /// Guards against server cursor cycles and runaway auto-paging when entire pages are filtered out.
    private var autoContinueCursors: Set<String> = []

    init(target: MacCommentTarget) {
        self.target = target
    }

    func loadComments(reset: Bool, force: Bool = false, appState: MacAppState) async {
        if reset {
            fetchGeneration &+= 1
            autoContinueCursors.removeAll()
            aiFilterTasks.forEach { $0.cancel() }
            aiFilterTasks.removeAll()
            aiFilterPendingIDs.removeAll()
            viewportTracker.reset()
            isLoadingInitial = true
            isLoadingMore = false
            errorMessage = nil
            cancelAllTranslations()
        } else {
            guard force || !isLoadingMore, let next = nextURL, !next.isEmpty else {
                isLoadingInitial = false
                isLoadingMore = false
                return
            }
            autoContinueCursors.insert(next)
            isLoadingMore = true
        }

        let expectedGen = fetchGeneration
        let cursor = reset ? nil : nextURL
        do {
            let resp: PixivCommentsResponse
            switch target {
            case let .illust(id, _, _):
                resp = try await appState.runtime.api.getIllustComments(illustId: id, nextURL: cursor)
            case let .novel(id, _, _):
                resp = try await appState.runtime.api.getNovelComments(novelId: id, nextURL: cursor)
            }
            guard !Task.isCancelled, expectedGen == fetchGeneration else { return }

            let blockSnap = appState.runtime.makeCommentBlockSnapshot(isSensitiveWork: target.isSensitive)
            let visible = blockSnap.filtering(resp.comments)
            let freshBatch: [PixivComment]
            let appendedCount: Int
            if reset {
                comments = visible
                freshBatch = visible
                appendedCount = visible.count
                repliesByParent.removeAll()
                repliesNextURLByParent.removeAll()
                expandedParentIDs.removeAll()
                loadingReplyParentIDs.removeAll()
                translatedTextById.removeAll()
                showingOriginalIDs.removeAll()
            } else {
                let seen = Set(comments.map(\.id))
                let fresh = visible.filter { !seen.contains($0.id) }
                freshBatch = fresh
                appendedCount = fresh.count
                comments.append(contentsOf: fresh)
            }
            nextURL = resp.nextUrl
            if let total = resp.totalComments { totalComments = total }
            errorMessage = nil
            if !freshBatch.isEmpty {
                scheduleAIFilterForComments(freshBatch, parentText: nil, generation: expectedGen, appState: appState)
            }
            if appendedCount == 0 {
                if autoContinuePagingIfNeeded(force: true, appState: appState) {
                    return
                }
            } else {
                autoContinueCursors.removeAll()
            }
        } catch is CancellationError {
            return
        } catch {
            guard expectedGen == fetchGeneration else { return }
            if reset { errorMessage = error.localizedDescription }
            else { appState.showToast(error.localizedDescription, isError: true) }
        }
        if expectedGen == fetchGeneration {
            isLoadingInitial = false
            isLoadingMore = false
        }
    }

    func toggleReplies(for parentId: Int, appState: MacAppState) {
        if expandedParentIDs.contains(parentId) {
            expandedParentIDs.remove(parentId)
            return
        }
        expandedParentIDs.insert(parentId)
        if repliesByParent[parentId] == nil {
            Task { await loadReplies(for: parentId, nextURL: nil, appState: appState) }
        }
    }

    func loadReplies(for parentId: Int, nextURL cursor: String?, appState: MacAppState) async {
        guard !loadingReplyParentIDs.contains(parentId) else { return }
        loadingReplyParentIDs.insert(parentId)
        let expectedGen = fetchGeneration
        defer { if expectedGen == fetchGeneration { loadingReplyParentIDs.remove(parentId) } }
        do {
            let resp: PixivCommentsResponse
            switch target {
            case .illust:
                resp = try await appState.runtime.api.getIllustCommentReplies(commentId: parentId, nextURL: cursor)
            case .novel:
                resp = try await appState.runtime.api.getNovelCommentReplies(commentId: parentId, nextURL: cursor)
            }
            guard !Task.isCancelled, expectedGen == fetchGeneration else { return }
            let visibleReplies = appState.runtime.makeCommentBlockSnapshot(isSensitiveWork: target.isSensitive)
                .filtering(resp.comments)
            let freshReplies: [PixivComment]
            if cursor == nil {
                freshReplies = visibleReplies
                repliesByParent[parentId] = visibleReplies
            } else {
                var existing = repliesByParent[parentId] ?? []
                let seen = Set(existing.map(\.id))
                freshReplies = visibleReplies.filter { !seen.contains($0.id) }
                existing.append(contentsOf: freshReplies)
                repliesByParent[parentId] = existing
            }
            if !freshReplies.isEmpty {
                let parentText = comments.first(where: { $0.id == parentId })?.comment
                scheduleAIFilterForComments(freshReplies, parentText: parentText, generation: expectedGen, appState: appState)
            }
            if let next = resp.nextUrl, !next.isEmpty { repliesNextURLByParent[parentId] = next }
            else { repliesNextURLByParent.removeValue(forKey: parentId) }
        } catch is CancellationError {
            return
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    func submitTextComment(appState: MacAppState) {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return }
        let replyTarget = replyingTo
        Task { await postComment(text: trimmed, stampId: nil, replyTarget: replyTarget, appState: appState) }
    }

    func submitStampComment(stampId: Int, appState: MacAppState) {
        guard !isSending else { return }
        let replyTarget = replyingTo
        Task { await postComment(text: "", stampId: stampId, replyTarget: replyTarget, appState: appState) }
    }

    func postComment(text: String, stampId: Int?, replyTarget: MacCommentReplyTarget?, appState: MacAppState) async {
        if !appState.isDemoMode && appState.activeAccount == nil {
            appState.showToast(appState.l10n("please_login_first", fallback: "请先登录 Pixiv 账号"), isError: true)
            return
        }
        isSending = true
        defer { isSending = false }
        do {
            switch target {
            case let .illust(id, _, _):
                try await appState.runtime.api.postIllustComment(
                    illustId: id,
                    comment: text,
                    parentCommentId: replyTarget?.parentThreadId,
                    stampId: stampId
                )
            case let .novel(id, _, _):
                try await appState.runtime.api.addNovelComment(
                    novelId: id,
                    comment: text,
                    parentCommentId: replyTarget?.parentThreadId,
                    stampId: stampId
                )
            }
            draftText = ""
            replyingTo = nil
            appState.showToast(appState.l10n("comment_posted", fallback: "评论已发送"))
            if let parentId = replyTarget?.parentThreadId {
                expandedParentIDs.insert(parentId)
                await loadReplies(for: parentId, nextURL: nil, appState: appState)
            } else {
                await loadComments(reset: true, appState: appState)
            }
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    func toggleShowingOriginal(for commentId: Int) {
        if showingOriginalIDs.contains(commentId) {
            showingOriginalIDs.remove(commentId)
        } else {
            showingOriginalIDs.insert(commentId)
        }
    }

    func requestTranslationIfNeeded(for comment: PixivComment, canTranslate: Bool) {
        guard canTranslate else { return }
        let trimmed = comment.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !aiFilterPendingIDs.contains(comment.id),
              translatedTextById[comment.id] == nil,
              translationHandles[comment.id] == nil else {
            return
        }
        let commentId = comment.id
        let expectedGen = fetchGeneration
        let handle = TranslationService.shared.translate(
            text: trimmed,
            priority: .high,
            context: TranslationContext(artworkTitle: target.title, isR18: target.isSensitive),
            debounceMs: 30
        ) { [weak self] result in
            guard let self, expectedGen == self.fetchGeneration else { return }
            self.translationHandles.removeValue(forKey: commentId)
            if case let .translated(text, _) = result {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty && cleaned != trimmed {
                    self.translatedTextById[commentId] = cleaned
                }
            }
        }
        if !handle.isCancelled { translationHandles[commentId] = handle }
    }

    func requestMissingTranslationsForAllLoaded(canTranslate: Bool) {
        comments.forEach { requestTranslationIfNeeded(for: $0, canTranslate: canTranslate) }
        repliesByParent.values.forEach { $0.forEach { requestTranslationIfNeeded(for: $0, canTranslate: canTranslate) } }
    }

    func cancelTranslationHandles() {
        translationHandles.values.forEach { $0.cancel() }
        translationHandles.removeAll()
    }

    func cancelAllTranslations() {
        aiFilterTasks.forEach { $0.cancel() }
        aiFilterTasks.removeAll()
        aiFilterPendingIDs.removeAll()
        translationHandles.values.forEach { $0.cancel() }
        translationHandles.removeAll()
    }

    // MARK: - Comment Blocking

    func isOwnComment(_ comment: PixivComment, appState: MacAppState) -> Bool {
        guard let selfId = appState.activeAccount?.userIdInt else { return false }
        return comment.user.id == selfId
    }

    func blockCommentUser(_ comment: PixivComment, appState: MacAppState) {
        do {
            _ = try appState.runtime.muteStore.addCommentBlockedUser(
                userId: comment.user.id,
                name: comment.user.name
            )
            pruneBlockedComments(appState: appState)
            appState.showToast(appState.l10n("comment_user_blocked", fallback: "已屏蔽此用户，其评论将不再显示"))
        } catch {
            appState.showToast(appState.l10n("comment_block_failed", fallback: "屏蔽失败，请重试"), isError: true)
        }
    }

    func addKeywordRule(pattern: String, isRegex: Bool, appState: MacAppState) -> CommentKeywordRuleValidation? {
        do {
            _ = try appState.runtime.muteStore.addCommentKeywordRule(pattern: pattern, isRegex: isRegex)
            pruneBlockedComments(appState: appState)
            appState.showToast(appState.l10n("comment_keyword_blocked", fallback: "已添加屏蔽规则，命中的评论将不再显示"))
            return nil
        } catch let error as CommentKeywordRuleError {
            return error.validation
        } catch {
            return .invalidRegex(message: error.localizedDescription)
        }
    }

    func pruneBlockedComments(appState: MacAppState) {
        let snap = appState.runtime.makeCommentBlockSnapshot(isSensitiveWork: target.isSensitive)
        guard !snap.isEmpty else { return }
        let removedParents = comments.filter { snap.isBlocked($0) }
        for parent in removedParents {
            repliesByParent.removeValue(forKey: parent.id)
            repliesNextURLByParent.removeValue(forKey: parent.id)
            expandedParentIDs.remove(parent.id)
            loadingReplyParentIDs.remove(parent.id)
            translationHandles.removeValue(forKey: parent.id)?.cancel()
            translatedTextById.removeValue(forKey: parent.id)
            showingOriginalIDs.remove(parent.id)
        }
        comments.removeAll { snap.isBlocked($0) }
        var removedReplyIds = Set<Int>()
        for key in Array(repliesByParent.keys) {
            let before = repliesByParent[key] ?? []
            let kept = before.filter { !snap.isBlocked($0) }
            if kept.count != before.count {
                for reply in before where snap.isBlocked(reply) { removedReplyIds.insert(reply.id) }
                repliesByParent[key] = kept
            }
        }
        for id in removedReplyIds {
            translationHandles.removeValue(forKey: id)?.cancel()
            translatedTextById.removeValue(forKey: id)
            showingOriginalIDs.remove(id)
        }
        if let replyingTo,
           removedReplyIds.contains(replyingTo.commentId)
            || !comments.contains(where: { $0.id == replyingTo.parentThreadId }) {
            self.replyingTo = nil
        }
        if comments.isEmpty {
            autoContinuePagingIfNeeded(force: false, appState: appState)
        }
    }

    @discardableResult
    private func autoContinuePagingIfNeeded(force: Bool, appState: MacAppState) -> Bool {
        guard force || (!isLoadingInitial && !isLoadingMore),
              let next = nextURL, !next.isEmpty,
              autoContinueCursors.count < 50,
              !autoContinueCursors.contains(next) else { return false }
        autoContinueCursors.insert(next)
        isLoadingInitial = comments.isEmpty
        isLoadingMore = true
        let generation = fetchGeneration
        Task { [weak self] in
            guard let self, generation == self.fetchGeneration else { return }
            await self.loadComments(reset: false, force: true, appState: appState)
        }
        return true
    }

    // MARK: - Fused AI Filter + Translation & 3-Zone Viewport-Safe Removal

    private func scheduleAIFilterForComments(
        _ items: [PixivComment],
        parentText: String?,
        generation: UInt64,
        appState: MacAppState
    ) {
        let settings = appState.runtime.settings
        let transSnap = TranslationSettingsStore.shared.snapshot
        let filterJunk = settings.filterJunkContentEnabled
        let filterOffensive = settings.filterOffensiveContentEnabled
        guard (filterJunk || filterOffensive),
              settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: transSnap) else {
            return
        }

        let candidates: [AIFilterCommentCandidate] = items.compactMap { c in
            let text = c.comment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !isOwnComment(c, appState: appState) else { return nil }
            return AIFilterCommentCandidate(
                id: c.id,
                userId: c.user.id,
                authorName: c.user.name,
                text: text,
                artworkTitle: target.title,
                parentText: parentText,
                isSensitive: target.isSensitive
            )
        }
        guard !candidates.isEmpty else { return }

        let candidateIDs = Set(candidates.map(\.id))
        aiFilterPendingIDs.formUnion(candidateIDs)
        let wantTranslation = TranslationService.shared.canTranslateComments

        let task = Task { [weak self] in
            let outcome = await AIContentFilterEngine.shared.evaluateComments(
                candidates,
                filterJunk: filterJunk,
                filterOffensive: filterOffensive,
                wantTranslation: wantTranslation,
                config: transSnap
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.fetchGeneration == generation else { return }
                self.aiFilterPendingIDs.subtract(candidateIDs)
                for (id, translated) in outcome.translationsByID {
                    self.translatedTextById[id] = translated
                    self.translationHandles.removeValue(forKey: id)?.cancel()
                }
                let blockedIDs = outcome.blockedIDs
                if !blockedIDs.isEmpty {
                    self.applyViewportSafeAIRemoval(blockedIDs: blockedIDs, appState: appState)
                }
                if wantTranslation {
                    self.requestMissingTranslationsForAllLoaded(canTranslate: true)
                }
            }
        }
        aiFilterTasks.append(task)
    }

    private func applyViewportSafeAIRemoval(blockedIDs: Set<Int>, appState: MacAppState) {
        let orderedParentIDs = comments.map(\.id)
        let parentPlan = viewportTracker.planRemoval(blockedIDs: blockedIDs, orderedIDs: orderedParentIDs)
        let removableParents = parentPlan.allRemovable

        var removableReplies: Set<Int> = []
        var anyVisibleReply = false
        for (_, replies) in repliesByParent {
            let plan = viewportTracker.planRemoval(blockedIDs: blockedIDs, orderedIDs: replies.map(\.id))
            removableReplies.formUnion(plan.allRemovable)
            if plan.shouldAnimate { anyVisibleReply = true }
        }
        guard !removableParents.isEmpty || !removableReplies.isEmpty else { return }

        let applyMutation = {
            for pid in removableParents {
                self.repliesByParent.removeValue(forKey: pid)
                self.repliesNextURLByParent.removeValue(forKey: pid)
                self.expandedParentIDs.remove(pid)
                self.loadingReplyParentIDs.remove(pid)
                self.translationHandles.removeValue(forKey: pid)?.cancel()
                self.translatedTextById.removeValue(forKey: pid)
                self.showingOriginalIDs.remove(pid)
            }
            if !removableParents.isEmpty {
                self.comments.removeAll { removableParents.contains($0.id) }
            }
            for key in Array(self.repliesByParent.keys) {
                self.repliesByParent[key]?.removeAll { removableReplies.contains($0.id) }
            }
            for rid in removableReplies {
                self.translationHandles.removeValue(forKey: rid)?.cancel()
                self.translatedTextById.removeValue(forKey: rid)
                self.showingOriginalIDs.remove(rid)
            }
            if let replyingTo = self.replyingTo,
               removableReplies.contains(replyingTo.commentId)
                || !self.comments.contains(where: { $0.id == replyingTo.parentThreadId }) {
                self.replyingTo = nil
            }
        }

        if parentPlan.shouldAnimate || anyVisibleReply {
            withAnimation(.easeInOut(duration: 0.24)) {
                applyMutation()
            }
        } else {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                applyMutation()
            }
        }

        if comments.isEmpty {
            autoContinuePagingIfNeeded(force: false, appState: appState)
        }
    }
}

struct MacCommentStampPopover: View {
    var title: String? = nil
    var cellSize: CGFloat = 44
    var minColumnWidth: CGFloat = 48
    var spacing: CGFloat = 8
    var emojiFont: Font = .system(size: 24)
    var contentPadding: CGFloat = 12
    var popoverSize: CGSize = CGSize(width: 268, height: 220)
    let onSelect: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: minColumnWidth), spacing: spacing)], spacing: spacing) {
                    ForEach(PixivOfficialStamp.catalog) { stamp in
                        Button {
                            onSelect(stamp.id)
                        } label: {
                            Text(stamp.label)
                                .font(emojiFont)
                                .frame(width: cellSize, height: cellSize)
                                .background(
                                    Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(contentPadding)
        .frame(width: popoverSize.width, height: popoverSize.height)
    }
}

// MARK: - Native macOS Artwork Comments Sheet

/// Native macOS sheet for viewing paginated artwork comments, threaded replies,
/// inline AI comment translation, and posting text/stamp comments.
struct MacArtworkCommentsSheet: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macWindowNavigator) private var windowNavigator
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared

    let illustId: Int
    let illustTitle: String
    var isSensitive: Bool = false

    @StateObject private var store: MacCommentsStore
    @State private var showStampPopover = false
    @State private var showBlockKeywordPrompt = false
    @FocusState private var isComposerFocused: Bool

    init(illustId: Int, illustTitle: String, isSensitive: Bool = false) {
        self.illustId = illustId
        self.illustTitle = illustTitle
        self.isSensitive = isSensitive
        _store = StateObject(wrappedValue: MacCommentsStore(target: .illust(id: illustId, title: illustTitle, isSensitive: isSensitive)))
    }

    private var canTranslateComments: Bool {
        translationSettings.isEnabled
            && translationSettings.translateComments
            && TranslationService.shared.canTranslateComments
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            contentArea
            Divider()
            composerArea
        }
        .frame(minWidth: 520, idealWidth: 580, minHeight: 500, idealHeight: 620)
        .task(id: "\(appState.runtime.runtimeInstanceID)-\(illustId)") {
            store.target = .illust(id: illustId, title: illustTitle, isSensitive: isSensitive)
            await store.loadComments(reset: true, appState: appState)
        }
        .onChange(of: canTranslateComments) { _, enabled in
            if enabled {
                store.requestMissingTranslationsForAllLoaded(canTranslate: true)
            } else {
                store.cancelTranslationHandles()
            }
        }
        .onDisappear { store.cancelAllTranslations() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            store.pruneBlockedComments(appState: appState)
        }
        .sheet(isPresented: $showBlockKeywordPrompt) {
            MacCommentBlockKeywordPrompt { pattern, isRegex in
                store.addKeywordRule(pattern: pattern, isRegex: isRegex, appState: appState)
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(appState.l10n("comments", fallback: "评论"))
                        .font(.headline)
                    if let total = store.totalComments, total > 0 {
                        Text("\(total)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                }
                if !illustTitle.isEmpty {
                    Text(illustTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button {
                Task { await store.loadComments(reset: true, appState: appState) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(store.isLoadingInitial)
            .help(appState.l10n("refresh", fallback: "刷新"))

            Button(appState.l10n("done", fallback: "完成")) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Comments List Content

    @ViewBuilder
    private var contentArea: some View {
        if store.isLoadingInitial && store.comments.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                Text(appState.l10n("loading", fallback: "正在加载评论…"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage = store.errorMessage, store.comments.isEmpty {
            ContentUnavailableView {
                Label(appState.l10n("load_failed", fallback: "加载失败"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            } actions: {
                Button(appState.l10n("retry", fallback: "重试")) {
                    Task { await store.loadComments(reset: true, appState: appState) }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.comments.isEmpty {
            ContentUnavailableView(
                appState.l10n("no_comments", fallback: "还没有评论"),
                systemImage: "bubble.left.and.bubble.right",
                description: Text(appState.l10n("be_first_to_comment", fallback: "成为第一个发表评论的人吧"))
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(store.comments) { comment in
                        commentThreadBlock(comment)
                            .onAppear { store.viewportTracker.didAppear(comment.id) }
                            .onDisappear { store.viewportTracker.didDisappear(comment.id) }
                        Divider().padding(.leading, 62)
                    }
                    if let next = store.nextURL, !next.isEmpty {
                        HStack {
                            Spacer()
                            if store.isLoadingMore {
                                ProgressView().controlSize(.small).padding(.vertical, 12)
                            } else {
                                Button(appState.l10n("load_more", fallback: "加载更多评论")) {
                                    Task { await store.loadComments(reset: false, appState: appState) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .padding(.vertical, 12)
                            }
                            Spacer()
                        }
                        .onAppear {
                            if !store.isLoadingMore {
                                Task { await store.loadComments(reset: false, appState: appState) }
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder
    private func commentThreadBlock(_ comment: PixivComment) -> some View {
        let isExpanded = store.expandedParentIDs.contains(comment.id)
        let isLoadingReplies = store.loadingReplyParentIDs.contains(comment.id)
        let replies = store.repliesByParent[comment.id] ?? []

        VStack(alignment: .leading, spacing: 0) {
            commentRow(comment: comment, isReply: false, parentThreadId: comment.id)

            if comment.hasReplies || !replies.isEmpty {
                Button { store.toggleReplies(for: comment.id, appState: appState) } label: {
                    HStack(spacing: 5) {
                        if isLoadingReplies && replies.isEmpty {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.semibold))
                        }
                        Text(
                            isExpanded
                                ? appState.l10n("hide_replies", fallback: "收起回复")
                                : (replies.isEmpty
                                    ? appState.l10n("view_replies", fallback: "查看回复")
                                    : "\(appState.l10n("view_replies", fallback: "查看回复")) (\(replies.count))")
                        )
                        .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(isLoadingReplies)
                .padding(.leading, 62)
                .padding(.bottom, isExpanded ? 4 : 10)
            }

            if isExpanded {
                ForEach(replies) { reply in
                    commentRow(comment: reply, isReply: true, parentThreadId: comment.id)
                        .onAppear { store.viewportTracker.didAppear(reply.id) }
                        .onDisappear { store.viewportTracker.didDisappear(reply.id) }
                }
                if let replyNext = store.repliesNextURLByParent[comment.id], !replyNext.isEmpty {
                    Button {
                        Task { await store.loadReplies(for: comment.id, nextURL: replyNext, appState: appState) }
                    } label: {
                        if isLoadingReplies {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text(appState.l10n("load_more_replies", fallback: "加载更多回复")).font(.caption)
                        }
                    }
                    .buttonStyle(.link)
                    .disabled(isLoadingReplies)
                    .padding(.leading, 96)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private func commentRow(comment: PixivComment, isReply: Bool, parentThreadId: Int) -> some View {
        let avatarSize: CGFloat = isReply ? 26 : 34
        let translated = store.translatedTextById[comment.id]
        let hasTranslation = translated != nil && TranslationService.shared.isFeatureAvailable
        let showingOriginal = store.showingOriginalIDs.contains(comment.id)
        let displayedText = (hasTranslation && !showingOriginal) ? (translated ?? comment.comment) : comment.comment

        return HStack(alignment: .top, spacing: 10) {
            if isReply {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 2)
                    .padding(.leading, 44)
                    .padding(.vertical, 4)
            }

            Button { openAuthor(comment.user) } label: {
                MacAsyncImageView(
                    urlString: comment.user.profileImageUrls.medium,
                    maxPixelSize: 120,
                    contentMode: .fill
                )
                .frame(width: avatarSize, height: avatarSize)
                .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help(comment.user.name)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button { openAuthor(comment.user) } label: {
                        Text(comment.user.name.isEmpty ? "User \(comment.user.id)" : comment.user.name)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)

                    Text(formattedTimestamp(comment.date, fallback: comment.shortDate))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Spacer()

                    if hasTranslation {
                        Button { store.toggleShowingOriginal(for: comment.id) } label: {
                            Label(
                                showingOriginal
                                    ? appState.l10n("show_translation", fallback: "译文")
                                    : appState.l10n("show_original", fallback: "原文"),
                                systemImage: "translate"
                            )
                            .font(.caption2.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }

                    Button(appState.l10n("reply_comment", fallback: "回复")) {
                        store.replyingTo = MacCommentReplyTarget(
                            commentId: comment.id,
                            parentThreadId: parentThreadId,
                            userName: comment.user.name
                        )
                        isComposerFocused = true
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                }

                if !displayedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(displayedText)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let stampURL = comment.stamp?.stampUrl, !stampURL.isEmpty {
                    stampPreviewView(stampURL: stampURL)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, isReply ? 7 : 10)
        .onAppear { store.requestTranslationIfNeeded(for: comment, canTranslate: canTranslateComments) }
        .contextMenu {
            Button(appState.l10n("reply_comment", fallback: "回复")) {
                store.replyingTo = MacCommentReplyTarget(
                    commentId: comment.id,
                    parentThreadId: parentThreadId,
                    userName: comment.user.name
                )
                isComposerFocused = true
            }
            if !comment.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(appState.l10n("copy_comment", fallback: "复制评论")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(comment.comment, forType: .string)
                    appState.showToast(appState.l10n("comment_copied", fallback: "已复制评论"))
                }
            }
            Divider()
            if comment.user.id > 0, !store.isOwnComment(comment, appState: appState) {
                Button(appState.l10n("block_comment_user", fallback: "屏蔽此用户"), role: .destructive) {
                    store.blockCommentUser(comment, appState: appState)
                }
            }
            Button(appState.l10n("block_comment_keyword", fallback: "屏蔽关键词")) {
                showBlockKeywordPrompt = true
            }
        }
    }

    @ViewBuilder
    private func stampPreviewView(stampURL: String) -> some View {
        let fallbackEmoji = PixivOfficialStamp.catalog.first { $0.urlString == stampURL }?.label ?? "✨"
        if appState.isDemoMode {
            Text(fallbackEmoji)
                .font(.system(size: 36))
                .frame(width: 56, height: 56)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            MacAsyncImageView(urlString: stampURL, maxPixelSize: 160, contentMode: .fit)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Bottom Composer

    private var composerArea: some View {
        VStack(spacing: 8) {
            if let replyingTo = store.replyingTo {
                HStack(spacing: 6) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                    Text("\(appState.l10n("replying_to", fallback: "回复")) @\(replyingTo.userName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button { store.replyingTo = nil } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(alignment: .bottom, spacing: 8) {
                Button { showStampPopover.toggle() } label: {
                    Image(systemName: "face.smiling").font(.system(size: 16))
                }
                .buttonStyle(.bordered)
                .disabled(store.isSending)
                .popover(isPresented: $showStampPopover, arrowEdge: .top) {
                    MacCommentStampPopover(
                        title: appState.l10n("comment_stamps", fallback: "表情贴纸")
                    ) { stampId in
                        showStampPopover = false
                        store.submitStampComment(stampId: stampId, appState: appState)
                    }
                }

                TextField(
                    store.replyingTo != nil
                        ? appState.l10n("write_reply_placeholder", fallback: "写下回复…")
                        : appState.l10n("write_comment_placeholder", fallback: "发表评论…"),
                    text: $store.draftText,
                    axis: .vertical
                )
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .focused($isComposerFocused)
                .onSubmit { store.submitTextComment(appState: appState) }

                Button { store.submitTextComment(appState: appState) } label: {
                    if store.isSending {
                        ProgressView().controlSize(.small).frame(width: 18, height: 18)
                    } else {
                        Text(appState.l10n("send", fallback: "发送"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isSending || store.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func openAuthor(_ user: PixivUser) {
        guard user.id > 0 else { return }
        dismiss()
        if let windowNavigator {
            windowNavigator(.artist(userId: user.id, name: user.name, sourceMode: .illust))
        } else {
            appState.openArtist(userId: user.id, name: user.name, sourceMode: .illust)
        }
    }

    private static let isoFormatterWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatterPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let displayDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    private func formattedTimestamp(_ raw: String, fallback: String) -> String {
        if let date = Self.isoFormatterWithFractional.date(from: raw) ?? Self.isoFormatterPlain.date(from: raw) {
            return Self.displayDateFormatter.string(from: date)
        }
        return fallback.isEmpty ? raw : fallback
    }
}

// MARK: - Shared Comment-Block Keyword Prompt

func macCommentRuleValidationMessage(
    _ validation: CommentKeywordRuleValidation,
    l10n: (String, String) -> String
) -> String {
    switch validation {
    case .valid:
        return ""
    case .empty:
        return l10n("comment_rule_empty", "规则不能为空")
    case .tooLong(let limit):
        return String(format: l10n("comment_rule_too_long_format", "规则过长，最多 %d 字"), limit)
    case .invalidRegex:
        return l10n("comment_rule_invalid_regex", "正则表达式不合法")
    case .riskyRegex:
        return l10n("comment_rule_risky_regex", "该正则可能导致卡死（嵌套量词、被量化的分支组、反向引用或过多的可变长片段组合），已被拒绝")
    case .duplicate:
        return l10n("comment_rule_duplicate", "已有相同规则")
    }
}

struct MacCommentBlockKeywordPrompt: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macWindowNavigator) private var windowNavigator

    let onSave: (String, Bool) -> CommentKeywordRuleValidation?

    @State private var pattern = ""
    @State private var isRegex = false
    @State private var errorMessage: String?

    private var validation: CommentKeywordRuleValidation {
        CommentKeywordRuleRecord.validate(pattern: pattern, isRegex: isRegex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(appState.l10n("block_comment_keyword", fallback: "屏蔽关键词"))
                .font(.headline)
            Text(appState.l10n(
                "block_comment_keyword_hint",
                fallback: "命中关键词或正则的评论将整条隐藏。可在「设置 → 内容过滤与屏蔽 → 评论屏蔽」中管理。"
            ))
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Picker("", selection: $isRegex) {
                Text(appState.l10n("comment_rule_kind_keyword", fallback: "关键词")).tag(false)
                Text(appState.l10n("comment_rule_kind_regex", fallback: "正则")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            TextField(
                "",
                text: $pattern,
                prompt: Text(isRegex
                    ? appState.l10n("comment_rule_regex_placeholder", fallback: "输入正则表达式")
                    : appState.l10n("comment_rule_keyword_placeholder", fallback: "输入关键词"))
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .onSubmit { save() }

            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
            } else if !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !validation.isValid {
                Text(macCommentRuleValidationMessage(validation) { key, fallback in
                    appState.l10n(key, fallback: fallback)
                })
                .font(.callout)
                .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(appState.l10n("cancel", fallback: "取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(appState.l10n("ok", fallback: "确定")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!validation.isValid)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func save() {
        guard validation.isValid else { return }
        if let failure = onSave(pattern, isRegex) {
            errorMessage = macCommentRuleValidationMessage(failure) { key, fallback in
                appState.l10n(key, fallback: fallback)
            }
        } else {
            dismiss()
        }
    }
}

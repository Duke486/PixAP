import AppKit
import PixAPCore
import SwiftUI

// MARK: - Inline Novel Comments Section

/// Compact inline novel comments view embedded inside `MacNovelInspectorView`.
/// Supports paginated comments, expandable threaded replies, AI comment translation,
/// and posting text or official stamp comments.
/// 评论屏蔽（2026-12-23 重做）：右键评论可屏蔽评论者或添加关键词/正则规则，
/// 命中的评论整条隐藏、不留占位；管理入口在 Settings → 过滤屏蔽 → 评论屏蔽。
struct MacNovelCommentsSection: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.macWindowNavigator) private var windowNavigator
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared

    let novelId: Int
    let novelTitle: String
    let cardBackground: Color

    private struct ReplyTarget: Equatable {
        let commentId: Int
        let parentThreadId: Int
        let userName: String
    }

    @State private var comments: [PixivComment] = []
    @State private var nextURL: String?
    @State private var isLoadingInitial = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    @State private var repliesByParent: [Int: [PixivComment]] = [:]
    @State private var expandedParentIDs: Set<Int> = []
    @State private var loadingReplyParentIDs: Set<Int> = []

    @State private var translatedTextById: [Int: String] = [:]
    @State private var showingOriginalIDs: Set<Int> = []
    @State private var translationHandles: [Int: TranslationHandle] = [:]

    @State private var draftText = ""
    @State private var replyingTo: ReplyTarget?
    @State private var isSending = false
    @State private var showStampPopover = false
    @State private var fetchGeneration: UInt64 = 0
    @State private var showBlockKeywordPrompt = false
    /// 整页被屏蔽自动续拉已用过的游标（防成环 + 连续续拉上限 50 页）。
    @State private var autoContinueCursors: Set<String> = []

    private var canTranslateComments: Bool {
        translationSettings.isEnabled
            && translationSettings.translateComments
            && TranslationService.shared.canTranslateComments
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(appState.l10n("comments", fallback: "评论"))
                    .font(.subheadline.weight(.semibold))
                if !comments.isEmpty {
                    Text("\(comments.count)\(nextURL != nil ? "+" : "")")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(cardBackground, in: Capsule())
                }
                Spacer()
                Button {
                    Task { await loadComments(reset: true) }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(isLoadingInitial)
            }

            composerBox

            if isLoadingInitial && comments.isEmpty {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small).padding(.vertical, 14)
                    Spacer()
                }
            } else if let errorMessage, comments.isEmpty {
                VStack(spacing: 6) {
                    Text(errorMessage).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(appState.l10n("retry", fallback: "重试")) {
                        Task { await loadComments(reset: true) }
                    }
                    .buttonStyle(.glass).controlSize(.small)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
            } else if comments.isEmpty {
                Text(appState.l10n("no_comments", fallback: "还没有评论"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(comments) { comment in
                        commentThread(comment)
                    }
                    if let next = nextURL, !next.isEmpty {
                        HStack {
                            Spacer()
                            if isLoadingMore {
                                ProgressView().controlSize(.small)
                            } else {
                                Button(appState.l10n("load_more", fallback: "加载更多")) {
                                    Task { await loadComments(reset: false) }
                                }
                                .buttonStyle(.glass).controlSize(.small)
                            }
                            Spacer()
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
        .task(id: "\(appState.runtime.runtimeInstanceID)-\(novelId)") {
            await loadComments(reset: true)
        }
        .onChange(of: canTranslateComments) { _, enabled in
            if enabled {
                comments.forEach { requestTranslationIfNeeded(for: $0) }
            } else {
                cancelAllTranslations()
            }
        }
        .onDisappear { cancelAllTranslations() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            pruneBlockedComments()
        }
        .sheet(isPresented: $showBlockKeywordPrompt) {
            MacCommentBlockKeywordPrompt { pattern, isRegex in
                addKeywordRule(pattern: pattern, isRegex: isRegex)
            }
        }
    }

    // MARK: - Composer

    private var composerBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let replyingTo {
                HStack(spacing: 4) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                    Text("\(appState.l10n("replying_to", fallback: "回复")) @\(replyingTo.userName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button { self.replyingTo = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.caption2).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            HStack(spacing: 6) {
                Button { showStampPopover.toggle() } label: {
                    Image(systemName: "face.smiling").font(.callout)
                }
                .buttonStyle(.bordered).controlSize(.small).disabled(isSending)
                .popover(isPresented: $showStampPopover, arrowEdge: .top) { stampPopover }

                TextField(
                    replyingTo != nil
                        ? appState.l10n("write_reply_placeholder", fallback: "写下回复…")
                        : appState.l10n("write_comment_placeholder", fallback: "发表评论…"),
                    text: $draftText
                )
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onSubmit { submitTextComment() }

                Button { submitTextComment() } label: {
                    if isSending {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "paperplane.fill").font(.caption)
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .disabled(isSending || draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var stampPopover: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 6)], spacing: 6) {
                ForEach(PixivOfficialStamp.catalog) { stamp in
                    Button {
                        showStampPopover = false
                        Task { await postComment(text: "", stampId: stamp.id, target: replyingTo) }
                    } label: {
                        Text(stamp.label)
                            .font(.title3)
                            .frame(width: 38, height: 38)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .frame(width: 240, height: 190)
    }

    // MARK: - Comment Thread & Row

    @ViewBuilder
    private func commentThread(_ comment: PixivComment) -> some View {
        let isExpanded = expandedParentIDs.contains(comment.id)
        let replies = repliesByParent[comment.id] ?? []
        let loadingReplies = loadingReplyParentIDs.contains(comment.id)

        VStack(alignment: .leading, spacing: 6) {
            commentRow(comment, isReply: false, parentThreadId: comment.id)

            if comment.hasReplies || !replies.isEmpty {
                Button { toggleReplies(for: comment.id) } label: {
                    HStack(spacing: 4) {
                        if loadingReplies {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold))
                        }
                        Text(isExpanded ? appState.l10n("hide_replies", fallback: "收起回复") : appState.l10n("view_replies", fallback: "查看回复"))
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.leading, 34)
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(replies) { reply in
                        commentRow(reply, isReply: true, parentThreadId: comment.id)
                    }
                }
                .padding(.leading, 22)
            }
        }
        .padding(8)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func commentRow(_ comment: PixivComment, isReply: Bool, parentThreadId: Int) -> some View {
        let translated = translatedTextById[comment.id]
        let hasTranslation = translated != nil && TranslationService.shared.isFeatureAvailable
        let showingOriginal = showingOriginalIDs.contains(comment.id)
        let displayedText = (hasTranslation && !showingOriginal) ? (translated ?? comment.comment) : comment.comment
        let avatarSize: CGFloat = isReply ? 22 : 26

        return HStack(alignment: .top, spacing: 8) {
            Button { openAuthor(comment.user) } label: {
                MacAsyncImageView(urlString: comment.user.profileImageUrls.medium, maxPixelSize: 96, contentMode: .fill)
                    .frame(width: avatarSize, height: avatarSize)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Button { openAuthor(comment.user) } label: {
                        Text(comment.user.name.isEmpty ? "#\(comment.user.id)" : comment.user.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)

                    Text(comment.shortDate)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    if hasTranslation {
                        Button {
                            if showingOriginal { showingOriginalIDs.remove(comment.id) }
                            else { showingOriginalIDs.insert(comment.id) }
                        } label: {
                            Image(systemName: "translate").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }

                    Button {
                        replyingTo = ReplyTarget(commentId: comment.id, parentThreadId: parentThreadId, userName: comment.user.name)
                    } label: {
                        Text(appState.l10n("reply_comment", fallback: "回复"))
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }

                if !displayedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(displayedText)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let stampURL = comment.stamp?.stampUrl, !stampURL.isEmpty {
                    if appState.isDemoMode {
                        Text(PixivOfficialStamp.catalog.first { $0.urlString == stampURL }?.label ?? "✨")
                            .font(.title2)
                    } else {
                        MacAsyncImageView(urlString: stampURL, maxPixelSize: 120, contentMode: .fit)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
        }
        .onAppear { requestTranslationIfNeeded(for: comment) }
        .contextMenu {
            Button(appState.l10n("reply_comment", fallback: "回复")) {
                replyingTo = ReplyTarget(commentId: comment.id, parentThreadId: parentThreadId, userName: comment.user.name)
            }
            if !comment.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(appState.l10n("copy_comment", fallback: "复制评论")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(comment.comment, forType: .string)
                    appState.showToast(appState.l10n("comment_copied", fallback: "已复制评论"))
                }
            }
            Divider()
            if comment.user.id > 0, !isOwnComment(comment) {
                Button(appState.l10n("block_comment_user", fallback: "屏蔽此用户"), role: .destructive) {
                    blockCommentUser(comment)
                }
            }
            Button(appState.l10n("block_comment_keyword", fallback: "屏蔽关键词")) {
                showBlockKeywordPrompt = true
            }
        }
    }

    // MARK: - Comment Blocking

    private func isOwnComment(_ comment: PixivComment) -> Bool {
        guard let selfId = appState.activeAccount?.userIdInt else { return false }
        return comment.user.id == selfId
    }

    private func blockCommentUser(_ comment: PixivComment) {
        do {
            _ = try appState.runtime.muteStore.addCommentBlockedUser(
                userId: comment.user.id,
                name: comment.user.name
            )
            pruneBlockedComments()
            appState.showToast(appState.l10n("comment_user_blocked", fallback: "已屏蔽此用户，其评论将不再显示"))
        } catch {
            appState.showToast(appState.l10n("comment_block_failed", fallback: "屏蔽失败，请重试"), isError: true)
        }
    }

    private func addKeywordRule(pattern: String, isRegex: Bool) -> CommentKeywordRuleValidation? {
        do {
            _ = try appState.runtime.muteStore.addCommentKeywordRule(pattern: pattern, isRegex: isRegex)
            pruneBlockedComments()
            appState.showToast(appState.l10n("comment_keyword_blocked", fallback: "已添加屏蔽规则，命中的评论将不再显示"))
            return nil
        } catch let error as CommentKeywordRuleError {
            return error.validation
        } catch {
            return .invalidRegex(message: error.localizedDescription)
        }
    }

    /// 按当前规则移除已加载的父评论与回复（整条消失、不留占位）。
    private func pruneBlockedComments() {
        let snap = appState.runtime.muteStore.commentBlockSnapshot()
        guard !snap.isEmpty else { return }
        for parent in comments where snap.isBlocked(parent) {
            repliesByParent.removeValue(forKey: parent.id)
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
        // 屏蔽后列表被清空但还有下一页：自动续拉，别卡在空状态。
        if comments.isEmpty {
            autoContinuePagingIfNeeded()
        }
    }

    /// 整页被屏蔽后的自动续拉：游标防环 + 连续上限 50 页。`force` 用于
    /// loadComments 内部（此时 loading 标志还没清）；prune 路径走默认检查。
    @discardableResult
    private func autoContinuePagingIfNeeded(force: Bool = false) -> Bool {
        guard force || (!isLoadingInitial && !isLoadingMore),
              let next = nextURL, !next.isEmpty,
              autoContinueCursors.count < 50,
              !autoContinueCursors.contains(next) else { return false }
        autoContinueCursors.insert(next)
        // 列表为空时保持「加载中」而不是闪现「还没有评论」；续拉任务会清标志。
        // isLoadingMore 同步置 true 占位，避免 Task 真正运行前的窗口期里
        // 手动滚动/通知 prune 再发起一次同游标请求（第二轮复查发现竞态）。
        isLoadingInitial = comments.isEmpty
        isLoadingMore = true
        let generation = fetchGeneration
        Task {
            guard generation == fetchGeneration else { return }
            await loadComments(reset: false, force: true)
        }
        return true
    }

    // MARK: - Networking

    /// `force` 供自动续拉用：调用方已同步占位 isLoadingMore，跳过重复检查。
    private func loadComments(reset: Bool, force: Bool = false) async {
        if reset {
            fetchGeneration &+= 1
            autoContinueCursors.removeAll()
            isLoadingInitial = true
            isLoadingMore = false
            errorMessage = nil
            cancelAllTranslations()
        } else {
            guard force || !isLoadingMore, let next = nextURL, !next.isEmpty else { return }
            autoContinueCursors.insert(next)
            isLoadingMore = true
        }

        let expectedGen = fetchGeneration
        do {
            let resp = try await appState.runtime.api.getNovelComments(
                novelId: novelId,
                nextURL: reset ? nil : nextURL
            )
            guard !Task.isCancelled, expectedGen == fetchGeneration else { return }
            let blockSnap = appState.runtime.muteStore.commentBlockSnapshot()
            let visible = blockSnap.filtering(resp.comments)
            var appendedCount = 0
            if reset {
                comments = visible
                appendedCount = visible.count
                repliesByParent.removeAll()
                expandedParentIDs.removeAll()
                translatedTextById.removeAll()
                showingOriginalIDs.removeAll()
            } else {
                let seen = Set(comments.map(\.id))
                let fresh = visible.filter { !seen.contains($0.id) }
                appendedCount = fresh.count
                comments.append(contentsOf: fresh)
            }
            nextURL = resp.nextUrl
            errorMessage = nil
            // 整页评论都被屏蔽（本页零可见新增）时自动续拉下一页，不论前面
            // 已有可见评论与否；游标防环/上限见 helper。
            if appendedCount == 0 {
                if autoContinuePagingIfNeeded(force: true) {
                    // 续拉已接管 loading 标志，别在函数尾部清掉。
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

    private func toggleReplies(for parentId: Int) {
        if expandedParentIDs.contains(parentId) {
            expandedParentIDs.remove(parentId)
            return
        }
        expandedParentIDs.insert(parentId)
        guard repliesByParent[parentId] == nil, !loadingReplyParentIDs.contains(parentId) else { return }
        loadingReplyParentIDs.insert(parentId)
        let expectedGen = fetchGeneration
        Task { @MainActor in
            defer { if expectedGen == fetchGeneration { loadingReplyParentIDs.remove(parentId) } }
            do {
                let resp = try await appState.runtime.api.getNovelCommentReplies(commentId: parentId)
                guard !Task.isCancelled, expectedGen == fetchGeneration else { return }
                repliesByParent[parentId] = appState.runtime.muteStore.commentBlockSnapshot().filtering(resp.comments)
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func submitTextComment() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return }
        let target = replyingTo
        Task { await postComment(text: trimmed, stampId: nil, target: target) }
    }

    private func postComment(text: String, stampId: Int?, target: ReplyTarget?) async {
        if !appState.isDemoMode && appState.activeAccount == nil {
            appState.showToast(appState.l10n("please_login_first", fallback: "请先登录 Pixiv 账号"), isError: true)
            return
        }
        isSending = true
        defer { isSending = false }
        do {
            try await appState.runtime.api.addNovelComment(
                novelId: novelId,
                comment: text,
                parentCommentId: target?.parentThreadId,
                stampId: stampId
            )
            draftText = ""
            replyingTo = nil
            appState.showToast(appState.l10n("comment_posted", fallback: "评论已发送"))
            if let parentId = target?.parentThreadId {
                expandedParentIDs.insert(parentId)
                let resp = try? await appState.runtime.api.getNovelCommentReplies(commentId: parentId)
                if let resp {
                    repliesByParent[parentId] = appState.runtime.muteStore.commentBlockSnapshot().filtering(resp.comments)
                }
            } else {
                await loadComments(reset: true)
            }
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func requestTranslationIfNeeded(for comment: PixivComment) {
        guard canTranslateComments else { return }
        let trimmed = comment.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, translatedTextById[comment.id] == nil, translationHandles[comment.id] == nil else {
            return
        }
        let commentId = comment.id
        let expectedGen = fetchGeneration
        let handle = TranslationService.shared.translate(
            text: trimmed,
            priority: .high,
            context: TranslationContext(artworkTitle: novelTitle),
            debounceMs: 30
        ) { result in
            guard expectedGen == fetchGeneration else { return }
            translationHandles.removeValue(forKey: commentId)
            if case let .translated(text, _) = result {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty && cleaned != trimmed {
                    translatedTextById[commentId] = cleaned
                }
            }
        }
        if !handle.isCancelled { translationHandles[commentId] = handle }
    }

    private func cancelAllTranslations() {
        translationHandles.values.forEach { $0.cancel() }
        translationHandles.removeAll()
    }

    private func openAuthor(_ user: PixivUser) {
        guard user.id > 0 else { return }
        if let windowNavigator {
            windowNavigator(.artist(userId: user.id, name: user.name))
        } else {
            appState.openArtist(userId: user.id, name: user.name)
        }
    }
}

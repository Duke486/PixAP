import AppKit
import PixAPCore
import SwiftUI

// MARK: - Native macOS Artwork Comments Sheet

/// Native macOS sheet for viewing paginated artwork comments, threaded replies,
/// inline AI comment translation, and posting text/stamp comments.
/// 评论屏蔽（2026-12-23 重做）：右键评论可屏蔽评论者或添加关键词/正则规则，
/// 命中的评论整条隐藏、不留占位；管理入口在 Settings → 过滤屏蔽 → 评论屏蔽。
struct MacArtworkCommentsSheet: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared

    let illustId: Int
    let illustTitle: String

    private struct ReplyTarget: Equatable {
        let commentId: Int
        let parentThreadId: Int
        let userName: String
    }

    @State private var comments: [PixivComment] = []
    @State private var nextURL: String?
    @State private var totalComments: Int?
    @State private var isLoadingInitial: Bool = true
    @State private var isLoadingMore: Bool = false
    @State private var errorMessage: String?

    @State private var repliesByParent: [Int: [PixivComment]] = [:]
    @State private var repliesNextURLByParent: [Int: String] = [:]
    @State private var expandedParentIDs: Set<Int> = []
    @State private var loadingReplyParentIDs: Set<Int> = []

    @State private var translatedTextById: [Int: String] = [:]
    @State private var showingOriginalIDs: Set<Int> = []
    @State private var translationHandles: [Int: TranslationHandle] = [:]

    @State private var draftText: String = ""
    @State private var replyingTo: ReplyTarget?
    @State private var isSending: Bool = false
    @State private var showStampPopover: Bool = false
    @State private var fetchGeneration: UInt64 = 0
    @State private var showBlockKeywordPrompt = false
    /// 整页被屏蔽自动续拉已用过的游标（防成环 + 连续续拉上限 50 页）。
    @State private var autoContinueCursors: Set<String> = []
    @FocusState private var isComposerFocused: Bool

    init(illustId: Int, illustTitle: String) {
        self.illustId = illustId
        self.illustTitle = illustTitle
    }

    private var canTranslateComments: Bool {
        translationSettings.isEnabled
            && translationSettings.translateComments
            && TranslationService.shared.canTranslateComments
    }

    private var translationContext: TranslationContext {
        TranslationContext(artworkTitle: illustTitle)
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
            await loadComments(reset: true)
        }
        .onChange(of: canTranslateComments) { _, enabled in
            if enabled {
                requestMissingTranslationsForAllLoaded()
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

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(appState.l10n("comments", fallback: "评论"))
                        .font(.headline)
                    if let total = totalComments, total > 0 {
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
                Task { await loadComments(reset: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(isLoadingInitial)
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
        if isLoadingInitial && comments.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                Text(appState.l10n("loading", fallback: "正在加载评论…"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, comments.isEmpty {
            ContentUnavailableView {
                Label(appState.l10n("load_failed", fallback: "加载失败"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            } actions: {
                Button(appState.l10n("retry", fallback: "重试")) {
                    Task { await loadComments(reset: true) }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if comments.isEmpty {
            ContentUnavailableView(
                appState.l10n("no_comments", fallback: "还没有评论"),
                systemImage: "bubble.left.and.bubble.right",
                description: Text(appState.l10n("be_first_to_comment", fallback: "成为第一个发表评论的人吧"))
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(comments) { comment in
                        commentThreadBlock(comment)
                        Divider().padding(.leading, 62)
                    }
                    if let next = nextURL, !next.isEmpty {
                        HStack {
                            Spacer()
                            if isLoadingMore {
                                ProgressView().controlSize(.small).padding(.vertical, MacLayoutTokens.loadMoreSpinnerVerticalPadding)
                            } else {
                                Button(appState.l10n("load_more", fallback: "加载更多评论")) {
                                    Task { await loadComments(reset: false) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .padding(.vertical, 12)
                            }
                            Spacer()
                        }
                        .onAppear {
                            if !isLoadingMore { Task { await loadComments(reset: false) } }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder
    private func commentThreadBlock(_ comment: PixivComment) -> some View {
        let isExpanded = expandedParentIDs.contains(comment.id)
        let isLoadingReplies = loadingReplyParentIDs.contains(comment.id)
        let replies = repliesByParent[comment.id] ?? []

        VStack(alignment: .leading, spacing: 0) {
            commentRow(comment: comment, isReply: false, parentThreadId: comment.id)

            if comment.hasReplies || !replies.isEmpty {
                Button { toggleReplies(for: comment.id) } label: {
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
                }
                if let replyNext = repliesNextURLByParent[comment.id], !replyNext.isEmpty {
                    Button {
                        Task { await loadReplies(for: comment.id, nextURL: replyNext) }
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
        let translated = translatedTextById[comment.id]
        let hasTranslation = translated != nil && TranslationService.shared.isFeatureAvailable
        let showingOriginal = showingOriginalIDs.contains(comment.id)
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
                        Button {
                            if showingOriginal { showingOriginalIDs.remove(comment.id) }
                            else { showingOriginalIDs.insert(comment.id) }
                        } label: {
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
                        replyingTo = ReplyTarget(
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
        .onAppear { requestTranslationIfNeeded(for: comment) }
        .contextMenu {
            Button(appState.l10n("reply_comment", fallback: "回复")) {
                replyingTo = ReplyTarget(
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
            if let replyingTo {
                HStack(spacing: 6) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                    Text("\(appState.l10n("replying_to", fallback: "回复")) @\(replyingTo.userName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button { self.replyingTo = nil } label: {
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
                .disabled(isSending)
                .popover(isPresented: $showStampPopover, arrowEdge: .top) { stampPickerPopover }

                TextField(
                    replyingTo != nil
                        ? appState.l10n("write_reply_placeholder", fallback: "写下回复…")
                        : appState.l10n("write_comment_placeholder", fallback: "发表评论…"),
                    text: $draftText,
                    axis: .vertical
                )
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .focused($isComposerFocused)
                .onSubmit { submitTextComment() }

                Button { submitTextComment() } label: {
                    if isSending {
                        ProgressView().controlSize(.small).frame(width: 18, height: 18)
                    } else {
                        Text(appState.l10n("send", fallback: "发送"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSending || draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var stampPickerPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(appState.l10n("comment_stamps", fallback: "表情贴纸"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 8) {
                    ForEach(PixivOfficialStamp.catalog) { stamp in
                        Button {
                            showStampPopover = false
                            submitStampComment(stampId: stamp.id)
                        } label: {
                            Text(stamp.label)
                                .font(.system(size: 24))
                                .frame(width: 44, height: 44)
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
        .padding(12)
        .frame(width: 268, height: 220)
    }

    // MARK: - Networking & Pagination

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
            let resp = try await appState.runtime.api.getIllustComments(
                illustId: illustId,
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
                repliesNextURLByParent.removeAll()
                expandedParentIDs.removeAll()
                loadingReplyParentIDs.removeAll()
                translatedTextById.removeAll()
                showingOriginalIDs.removeAll()
            } else {
                let seen = Set(comments.map(\.id))
                let fresh = visible.filter { !seen.contains($0.id) }
                appendedCount = fresh.count
                comments.append(contentsOf: fresh)
            }
            nextURL = resp.nextUrl
            if let total = resp.totalComments { totalComments = total }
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
        if repliesByParent[parentId] == nil {
            Task { await loadReplies(for: parentId, nextURL: nil) }
        }
    }

    private func loadReplies(for parentId: Int, nextURL cursor: String?) async {
        guard !loadingReplyParentIDs.contains(parentId) else { return }
        loadingReplyParentIDs.insert(parentId)
        let expectedGen = fetchGeneration
        defer { if expectedGen == fetchGeneration { loadingReplyParentIDs.remove(parentId) } }
        do {
            let resp = try await appState.runtime.api.getIllustCommentReplies(commentId: parentId, nextURL: cursor)
            guard !Task.isCancelled, expectedGen == fetchGeneration else { return }
            let visibleReplies = appState.runtime.muteStore.commentBlockSnapshot().filtering(resp.comments)
            if cursor == nil {
                repliesByParent[parentId] = visibleReplies
            } else {
                var existing = repliesByParent[parentId] ?? []
                let seen = Set(existing.map(\.id))
                existing.append(contentsOf: visibleReplies.filter { !seen.contains($0.id) })
                repliesByParent[parentId] = existing
            }
            if let next = resp.nextUrl, !next.isEmpty { repliesNextURLByParent[parentId] = next }
            else { repliesNextURLByParent.removeValue(forKey: parentId) }
        } catch is CancellationError {
            return
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Posting & Inline Translation

    private func submitTextComment() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return }
        let target = replyingTo
        Task { await postComment(text: trimmed, stampId: nil, target: target) }
    }

    private func submitStampComment(stampId: Int) {
        guard !isSending else { return }
        let target = replyingTo
        Task { await postComment(text: "", stampId: stampId, target: target) }
    }

    private func postComment(text: String, stampId: Int?, target: ReplyTarget?) async {
        if !appState.isDemoMode && appState.activeAccount == nil {
            appState.showToast(appState.l10n("please_login_first", fallback: "请先登录 Pixiv 账号"), isError: true)
            return
        }
        isSending = true
        defer { isSending = false }
        do {
            try await appState.runtime.api.postIllustComment(
                illustId: illustId,
                comment: text,
                parentCommentId: target?.parentThreadId,
                stampId: stampId
            )
            draftText = ""
            replyingTo = nil
            appState.showToast(appState.l10n("comment_posted", fallback: "评论已发送"))
            if let parentId = target?.parentThreadId {
                expandedParentIDs.insert(parentId)
                await loadReplies(for: parentId, nextURL: nil)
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
            context: translationContext,
            debounceMs: 30
        ) { result in
            guard expectedGen == fetchGeneration else { return }
            translationHandles.removeValue(forKey: commentId)
            if case .translated(let text, _) = result {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty && cleaned != trimmed {
                    translatedTextById[commentId] = cleaned
                }
            }
        }
        if !handle.isCancelled { translationHandles[commentId] = handle }
    }

    private func requestMissingTranslationsForAllLoaded() {
        comments.forEach { requestTranslationIfNeeded(for: $0) }
        repliesByParent.values.forEach { $0.forEach { requestTranslationIfNeeded(for: $0) } }
    }

    private func cancelAllTranslations() {
        translationHandles.values.forEach { $0.cancel() }
        translationHandles.removeAll()
    }

    private func openAuthor(_ user: PixivUser) {
        guard user.id > 0 else { return }
        dismiss()
        appState.openArtist(userId: user.id, name: user.name)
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

// MARK: - Shared Comment-Block Keyword Prompt（插画/小说评论区共用）

/// 校验结果的本地化文案（macOS 侧）。iOS 侧同名逻辑在 ArtworkCommentsSheetController。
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

/// 「屏蔽关键词」弹窗：输入 + 关键词/正则切换 + 实时校验，保存失败不关闭并展示原因。
struct MacCommentBlockKeywordPrompt: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss

    /// 返回 nil 表示保存成功；返回校验结果表示失败。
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
                fallback: "命中关键词或正则的评论将整条隐藏。可在「设置 → 过滤屏蔽 → 评论屏蔽」中管理。"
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

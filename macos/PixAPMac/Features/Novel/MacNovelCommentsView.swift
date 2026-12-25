import AppKit
import PixAPCore
import SwiftUI

// MARK: - Inline Novel Comments Section

/// Compact inline novel comments view embedded inside `MacNovelInspectorView`.
/// Supports paginated comments, expandable threaded replies, AI comment translation,
/// comment blocking, and posting text or official stamp comments.
struct MacNovelCommentsSection: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.macWindowNavigator) private var windowNavigator
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared

    let novelId: Int
    let novelTitle: String
    let cardBackground: Color
    var isSensitive: Bool = false

    @StateObject private var store: MacCommentsStore
    @State private var showStampPopover = false
    @State private var showBlockKeywordPrompt = false

    init(novelId: Int, novelTitle: String, cardBackground: Color, isSensitive: Bool = false) {
        self.novelId = novelId
        self.novelTitle = novelTitle
        self.cardBackground = cardBackground
        self.isSensitive = isSensitive
        _store = StateObject(wrappedValue: MacCommentsStore(target: .novel(id: novelId, title: novelTitle, isSensitive: isSensitive)))
    }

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
                if !store.comments.isEmpty {
                    Text("\(store.comments.count)\(store.nextURL != nil ? "+" : "")")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(cardBackground, in: Capsule())
                }
                Spacer()
                Button {
                    Task { await store.loadComments(reset: true, appState: appState) }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(store.isLoadingInitial)
            }

            composerBox

            if store.isLoadingInitial && store.comments.isEmpty {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small).padding(.vertical, 14)
                    Spacer()
                }
            } else if let errorMessage = store.errorMessage, store.comments.isEmpty {
                VStack(spacing: 6) {
                    Text(errorMessage).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(appState.l10n("retry", fallback: "重试")) {
                        Task { await store.loadComments(reset: true, appState: appState) }
                    }
                    .buttonStyle(.glass).controlSize(.small)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
            } else if store.comments.isEmpty {
                Text(appState.l10n("no_comments", fallback: "还没有评论"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(store.comments) { comment in
                        commentThread(comment)
                            .onAppear { store.viewportTracker.didAppear(comment.id) }
                            .onDisappear { store.viewportTracker.didDisappear(comment.id) }
                    }
                    if let next = store.nextURL, !next.isEmpty {
                        HStack {
                            Spacer()
                            if store.isLoadingMore {
                                ProgressView().controlSize(.small)
                            } else {
                                Button(appState.l10n("load_more", fallback: "加载更多")) {
                                    Task { await store.loadComments(reset: false, appState: appState) }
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
            store.target = .novel(id: novelId, title: novelTitle, isSensitive: isSensitive)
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

    // MARK: - Composer

    private var composerBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let replyingTo = store.replyingTo {
                HStack(spacing: 4) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.accentColor)
                    Text("\(appState.l10n("replying_to", fallback: "回复")) @\(replyingTo.userName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button { store.replyingTo = nil } label: {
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
                .buttonStyle(.bordered).controlSize(.small).disabled(store.isSending)
                .popover(isPresented: $showStampPopover, arrowEdge: .top) {
                    MacCommentStampPopover(
                        cellSize: 38,
                        minColumnWidth: 42,
                        spacing: 6,
                        emojiFont: .title3,
                        contentPadding: 10,
                        popoverSize: CGSize(width: 240, height: 190)
                    ) { stampId in
                        showStampPopover = false
                        store.submitStampComment(stampId: stampId, appState: appState)
                    }
                }

                TextField(
                    store.replyingTo != nil
                        ? appState.l10n("write_reply_placeholder", fallback: "写下回复…")
                        : appState.l10n("write_comment_placeholder", fallback: "发表评论…"),
                    text: $store.draftText
                )
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onSubmit { store.submitTextComment(appState: appState) }

                Button { store.submitTextComment(appState: appState) } label: {
                    if store.isSending {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "paperplane.fill").font(.caption)
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .disabled(store.isSending || store.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Comment Thread & Row

    @ViewBuilder
    private func commentThread(_ comment: PixivComment) -> some View {
        let isExpanded = store.expandedParentIDs.contains(comment.id)
        let replies = store.repliesByParent[comment.id] ?? []
        let loadingReplies = store.loadingReplyParentIDs.contains(comment.id)

        VStack(alignment: .leading, spacing: 6) {
            commentRow(comment, isReply: false, parentThreadId: comment.id)

            if comment.hasReplies || !replies.isEmpty {
                Button { store.toggleReplies(for: comment.id, appState: appState) } label: {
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
                            .onAppear { store.viewportTracker.didAppear(reply.id) }
                            .onDisappear { store.viewportTracker.didDisappear(reply.id) }
                    }
                    if let nextRepliesURL = store.repliesNextURLByParent[comment.id], !nextRepliesURL.isEmpty {
                        let loadingMore = store.loadingReplyParentIDs.contains(comment.id)
                        Button {
                            Task { await store.loadReplies(for: comment.id, nextURL: nextRepliesURL, appState: appState) }
                        } label: {
                            HStack(spacing: 4) {
                                if loadingMore {
                                    ProgressView().controlSize(.mini)
                                }
                                Text(appState.l10n("load_more_replies", fallback: "加载更多回复"))
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                        .disabled(loadingMore)
                    }
                }
                .padding(.leading, 22)
            }
        }
        .padding(8)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func commentRow(_ comment: PixivComment, isReply: Bool, parentThreadId: Int) -> some View {
        let translated = store.translatedTextById[comment.id]
        let hasTranslation = translated != nil && TranslationService.shared.isFeatureAvailable
        let showingOriginal = store.showingOriginalIDs.contains(comment.id)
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
                        Button { store.toggleShowingOriginal(for: comment.id) } label: {
                            Image(systemName: "translate").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }

                    Button {
                        store.replyingTo = MacCommentReplyTarget(
                            commentId: comment.id,
                            parentThreadId: parentThreadId,
                            userName: comment.user.name
                        )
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
        .onAppear { store.requestTranslationIfNeeded(for: comment, canTranslate: canTranslateComments) }
        .contextMenu {
            Button(appState.l10n("reply_comment", fallback: "回复")) {
                store.replyingTo = MacCommentReplyTarget(
                    commentId: comment.id,
                    parentThreadId: parentThreadId,
                    userName: comment.user.name
                )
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

    private func openAuthor(_ user: PixivUser) {
        guard user.id > 0 else { return }
        if let windowNavigator {
            windowNavigator(.artist(userId: user.id, name: user.name, sourceMode: .novel))
        } else {
            appState.openArtist(userId: user.id, name: user.name, sourceMode: .novel)
        }
    }
}

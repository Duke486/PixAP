import PixAPCore
import SwiftUI
import UIKit

/// 3.0 Me (我的) fused Hero User Card + 4-in-1 Quick Tiles (`收藏 / 历史 / 下载 / 统计`).
///
/// Confirmed user decisions:
/// - Removes legacy 2.x Manga / Novel portal cards (now top-level Home categories).
/// - Preserves full 2.x user identity richness (60pt avatar, display name, `@account`, masked/unmasked email
///   with eye toggle, plus blue clickable `我的关注 · N >` opening `UserFollowingListViewController`).
/// - Clean non-bleeding inset horizontal divider separating user info from four generous quick tiles.
/// - On iPad Split View, each tile opens directly in the right secondary detail pane.
// 用户决策：3.0「我的」页将完整用户信息卡（头像、昵称、账号/邮箱隐显切换、蓝色「我的关注 · N」）与放大版「收藏 / 历史 / 下载 / 统计」四入口以不出血横向分割线融为一体，iPad 在右侧二级页打开。
struct MeHeroCardAndTilesView: View {
    @ObservedObject var model: MoreSettingsModel
    let split: Bool
    let onOpenDestination: (SettingsDestination) -> Void

    var body: some View {
        let _ = model.settingsRevision
        VStack(spacing: 0) {
            if let account = model.account {
                signedInHeader(account: account)
            } else {
                guestHeader
            }

            Rectangle()
                .fill(Color(uiColor: .separator).opacity(0.45))
                .frame(height: 0.5)
                .padding(.horizontal, 16)

            // Equal outer and inter-tile spacing via 5 balanced spacers around 4 fixed-width columns
            HStack(spacing: 0) {
                Spacer(minLength: 4)
                tileButton(
                    destination: .bookmarks,
                    title: model.l10n("me_tile_bookmarks", fallback: "收藏"),
                    symbol: "heart.fill",
                    tint: Color(red: 0.96, green: 0.30, blue: 0.44),
                    id: "settings-me-bookmarks"
                )
                Spacer(minLength: 4)
                tileButton(
                    destination: .history,
                    title: model.l10n("me_tile_history", fallback: "历史"),
                    symbol: "clock.fill",
                    tint: Color(red: 0.96, green: 0.56, blue: 0.14),
                    id: "settings-more-history"
                )
                Spacer(minLength: 4)
                tileButton(
                    destination: .jobs,
                    title: model.l10n("me_tile_downloads", fallback: "下载"),
                    symbol: "arrow.down.circle.fill",
                    tint: Color(red: 0.16, green: 0.68, blue: 0.38),
                    id: "settings-more-jobs"
                )
                Spacer(minLength: 4)
                tileButton(
                    destination: .stats,
                    title: model.l10n("me_tile_stats", fallback: "统计"),
                    symbol: "chart.bar.fill",
                    tint: Color(red: 0.18, green: 0.54, blue: 0.98),
                    id: "settings-more-stats"
                )
                Spacer(minLength: 4)
            }
            .padding(.top, 14)
            .padding(.bottom, 16)
        }
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .task(id: model.account?.userId) {
            await loadFollowingCountIfNeeded()
        }
    }

    private func signedInHeader(account: AccountRecord) -> some View {
        let emailDetail: String? = account.mailAddress.isEmpty
            ? nil
            : (model.hideEmail ? MoreSettingsModel.maskedEmail(account.mailAddress) : account.mailAddress)
        let handleText: String = {
            if !account.account.isEmpty { return "@\(account.account)" }
            return "ID \(account.userId)"
        }()

        return HStack(alignment: .center, spacing: 14) {
            Button {
                model.openProfile()
            } label: {
                avatarView
                    .profileZoomSource(userId: Int(account.userId) ?? 0)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings-more-profile")

            VStack(alignment: .leading, spacing: 2.5) {
                Button {
                    model.openProfile()
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(account.name.isEmpty ? account.account : account.name)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        if !account.name.isEmpty && !account.account.isEmpty {
                            Text(handleText)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
                .buttonStyle(.plain)

                if let detail = emailDetail, !detail.isEmpty {
                    HStack(spacing: 4) {
                        Text(detail)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button {
                            model.toggleHideEmail()
                        } label: {
                            Image(systemName: model.hideEmail ? "eye" : "eye.slash")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .frame(minWidth: 36, minHeight: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(
                            model.hideEmail
                                ? model.l10n("show_email", fallback: "显示邮箱")
                                : model.l10n("hide_email", fallback: "隐藏邮箱")
                        )
                    }
                } else {
                    Text("ID \(account.userId)")
                        .font(.system(size: 12.5, weight: .regular).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Button {
                    openMyFollowing(account: account)
                } label: {
                    HStack(spacing: 3) {
                        let label = model.l10n("me_my_following", fallback: "我的关注")
                        let count: Int? = (model.followingCountUserId == account.userId ? model.followingCount : nil)
                            ?? model.cachedFollowingCount(forUserId: account.userId)
                        Text(count.map { "\(label) · \($0)" } ?? label)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.accentColor.opacity(0.85))
                    }
                    .padding(.top, 1)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings-me-following")
            }

            Spacer(minLength: 6)

            Button {
                model.presentAccountsSheet()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.75))
                    .frame(width: 36, height: 36)
                    .background(Color(uiColor: .secondarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.l10n("account_change"))
            .accessibilityIdentifier("settings-more-accounts")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private var guestHeader: some View {
        Button {
            PixAPNavigationBus.navigate(.login)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.system(size: 42))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.l10n("login", fallback: "登录 Pixiv"))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(model.l10n("quick_view_guest_subtitle", fallback: "登录以同步收藏、关注与动态"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-more-login")
    }

    @ViewBuilder
    private var avatarView: some View {
        if let path = model.avatar, !path.isEmpty, let img = UIImage(contentsOfFile: path) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipShape(Circle())
                .overlay(
                    Circle().strokeBorder(Color(uiColor: .separator).opacity(0.4), lineWidth: 0.5)
                )
        } else {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 56, height: 56)
                .foregroundStyle(.secondary)
        }
    }

    private func tileButton(
        destination: SettingsDestination,
        title: String,
        symbol: String,
        tint: Color,
        id: String
    ) -> some View {
        let isSelected = split && model.selected == destination.rawValue
        return Button {
            if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
            onOpenDestination(destination)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 52, height: 52)
                    .background(
                        tint.opacity(isSelected ? 0.22 : 0.13),
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                    )
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .frame(minWidth: 68, maxWidth: 76)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PixAPCardPressButtonStyle())
        .accessibilityIdentifier(id)
    }

    private func openMyFollowing(account: AccountRecord) {
        guard let uid = Int(account.userId), uid > 0 else { return }
        guard let topVC = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?.rootViewController else { return }
        var presenter = topVC
        while let next = presenter.presentedViewController { presenter = next }
        let vc = UserFollowingListViewController(
            userId: uid,
            userName: account.name.isEmpty ? account.account : account.name,
            isMe: true,
            mode: .following
        )
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        presenter.present(nav, animated: true)
    }

    private func loadFollowingCountIfNeeded() async {
        guard let uidStr = model.account?.userId, let uid = Int(uidStr), uid > 0 else {
            model.followingCount = nil
            model.followingCountUserId = nil
            return
        }
        if model.followingCountUserId != uidStr {
            model.followingCountUserId = uidStr
            model.followingCount = model.cachedFollowingCount(forUserId: uidStr)
        }
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        if let detail = try? await rt.api.getUserDetail(userId: uid) {
            guard !Task.isCancelled,
                  rt === PixAPRuntime.shared,
                  rt.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else {
                return
            }
            await MainActor.run {
                guard self.model.account?.userId == uidStr else { return }
                self.model.storeFollowingCount(detail.profile.totalFollowUsers, forUserId: uidStr)
            }
        }
    }
}

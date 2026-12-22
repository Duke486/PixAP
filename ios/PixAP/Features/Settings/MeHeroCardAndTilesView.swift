import PixAPCore
import SwiftUI
import UIKit

/// 3.0 Me (我的) fused Hero User Card + 4-in-1 Quick Tiles (`收藏 / 历史 / 下载 / 统计`).
///
/// Confirmed user decisions:
/// - Removes legacy 2.x Manga / Novel portal cards (now top-level Home categories).
/// - User card integrates a blue clickable `我的关注 · N` entry opening `UserFollowingListViewController`.
/// - Fuses `收藏 / 历史 / 下载 / 统计` seamlessly into the lower half of the Hero User Card.
/// - On iPad Split View, each tile opens directly in the right secondary detail pane.
// 用户决策：3.0「我的」页移除旧版漫画/小说两大入口方块，将用户信息卡（含蓝色「我的关注 · N」）与「收藏 / 历史 / 下载 / 统计」四宫格融为一体，iPad 在右侧二级页打开。
struct MeHeroCardAndTilesView: View {
    @ObservedObject var model: MoreSettingsModel
    let split: Bool
    let onOpenDestination: (SettingsDestination) -> Void

    @State private var followingCount: Int?

    var body: some View {
        let _ = model.settingsRevision
        VStack(spacing: 0) {
            if let account = model.account {
                signedInHeader(account: account)
            } else {
                guestHeader
            }

            Divider()
                .padding(.horizontal, 14)

            HStack(spacing: 4) {
                tileButton(
                    destination: .bookmarks,
                    title: model.l10n("me_tile_bookmarks", fallback: "收藏"),
                    symbol: "heart.fill",
                    tint: Color(red: 0.96, green: 0.30, blue: 0.44),
                    id: "settings-me-bookmarks"
                )
                tileButton(
                    destination: .history,
                    title: model.l10n("me_tile_history", fallback: "历史"),
                    symbol: "clock.fill",
                    tint: Color(red: 0.96, green: 0.56, blue: 0.14),
                    id: "settings-more-history"
                )
                tileButton(
                    destination: .jobs,
                    title: model.l10n("me_tile_downloads", fallback: "下载"),
                    symbol: "arrow.down.circle.fill",
                    tint: Color(red: 0.16, green: 0.68, blue: 0.38),
                    id: "settings-more-jobs"
                )
                tileButton(
                    destination: .stats,
                    title: model.l10n("me_tile_stats", fallback: "统计"),
                    symbol: "chart.bar.fill",
                    tint: Color(red: 0.18, green: 0.54, blue: 0.98),
                    id: "settings-more-stats"
                )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
        }
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .task(id: model.account?.userId) {
            await loadFollowingCountIfNeeded()
        }
    }

    private func signedInHeader(account: AccountRecord) -> some View {
        HStack(spacing: 12) {
            Button {
                model.openProfile()
            } label: {
                HStack(spacing: 12) {
                    avatarView
                    VStack(alignment: .leading, spacing: 3) {
                        Text(account.name.isEmpty ? account.account : account.name)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Button {
                            openMyFollowing(account: account)
                        } label: {
                            HStack(spacing: 3) {
                                let label = model.l10n("me_my_following", fallback: "我的关注")
                                Text(followingCount.map { "\(label) · \($0)" } ?? label)
                                    .font(.subheadline.weight(.medium).monospacedDigit())
                                    .foregroundStyle(Color.accentColor)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color.accentColor.opacity(0.8))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings-me-following")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings-more-profile")

            Spacer(minLength: 8)

            Button {
                model.presentAccountsSheet()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.l10n("account_change"))
            .accessibilityIdentifier("settings-more-accounts")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var guestHeader: some View {
        Button {
            PixAPNavigationBus.navigate(.login)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.system(size: 36))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.l10n("login", fallback: "登录 Pixiv"))
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(model.l10n("quick_view_guest_subtitle", fallback: "登录以同步收藏、关注与动态"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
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
                .frame(width: 52, height: 52)
                .clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 52, height: 52)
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
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(
                        tint.opacity(isSelected ? 0.22 : 0.12),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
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
            followingCount = nil
            return
        }
        if let detail = try? await PixAPRuntime.shared.api.getUserDetail(userId: uid) {
            await MainActor.run {
                followingCount = detail.profile.totalFollowUsers
            }
        }
    }
}

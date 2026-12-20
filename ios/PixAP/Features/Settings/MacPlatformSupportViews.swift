import PixAPCore
import SwiftUI

#if targetEnvironment(macCatalyst)

/// Compact capsule badge displayed next to "PixAP" on the Mac About page to mark the macOS build as Beta.
// 用户决策：Mac 端关于页标注测试版并说明当前为有限支持，后续会持续完善，当前可能存在操作不完美的情况。
struct MacBetaBadgeView: View {
    let l10n: (String, String?) -> String

    var body: some View {
        Text(l10n("mac_beta_badge", "测试版"))
            .font(.caption2.weight(.bold))
            .foregroundStyle(Color.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.orange.opacity(0.15), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.75)
            )
            .accessibilityIdentifier("settings-about-mac-beta-badge")
    }
}

/// Informational section on the Mac About page explaining limited desktop support during beta.
struct MacBetaAboutNoticeSection: View {
    let l10n: (String, String?) -> String

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .frame(width: 32, height: 32)
                    .background(
                        Color.orange.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n("mac_limited_support_title", "Mac 测试版 · 有限支持"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(
                        l10n(
                            "mac_limited_support_about_body",
                            "Mac 版目前处于测试阶段，仅提供有限支持。后续会持续完善桌面端体验，当前可能存在部分操作不完美的情况。"
                        )
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            .settingsRowBackground()
            .accessibilityIdentifier("settings-about-mac-limited-support")
        }
    }
}

/// Notice banner shown strictly on Mac Catalyst inside the update detail sheet (never rendered on iOS/iPadOS).
// 用户决策：Mac 端软件更新详情页提示 Mac 为有限支持，该提示绝不出现在移动端检查更新中。
struct MacUpdateLimitedSupportBanner: View {
    let l10n: (String, String?) -> String

    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.orange)
                .padding(.top, 1)

            Text(
                l10n(
                    "mac_limited_support_update_notice",
                    "Mac 版目前为有限支持，后续会持续完善，当前可能存在操作不完美的情况。"
                )
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: shape)
        .overlay(shape.strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.75))
        .accessibilityIdentifier("settings-update-mac-limited-support-banner")
    }
}

/// Mac-specific update action bar: prioritizes direct macOS package download (`.dmg`/`.zip`) when attached
/// to the GitHub Release, and falls back cleanly to opening the GitHub Release page without showing iOS sideload options.
struct MacUpdateBottomActionBar: View {
    let info: ReleaseUpdateInfo
    let l10n: (String, String?) -> String
    let onIgnoreVersion: () -> Void
    let onDownloadMacPackage: (String) -> Void
    let onOpenReleasePage: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.35)
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button {
                        onIgnoreVersion()
                    } label: {
                        Text(l10n("ignore_this_version", "忽略此版本"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .accessibilityIdentifier("settings-update-detail-ignore")

                    if let macURL = info.macDownloadURL, !macURL.isEmpty {
                        Button {
                            onDownloadMacPackage(macURL)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                Text(l10n("mac_download_installer", "下载 Mac 版"))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .accessibilityIdentifier("settings-update-detail-mac-download")
                    } else {
                        Button {
                            onOpenReleasePage()
                        } label: {
                            HStack(spacing: 6) {
                                Text(l10n("mac_open_release_page", "前往发布页"))
                                    .font(.subheadline.weight(.semibold))
                                PixAPExternalLinkIcon(size: 14, lineWidth: 1.5)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .accessibilityIdentifier("settings-update-detail-download")
                    }
                }

                if info.hasMacPackage {
                    Button {
                        onOpenReleasePage()
                    } label: {
                        HStack(spacing: 5) {
                            Text(
                                info.macAssetName.map {
                                    String(format: l10n("mac_release_page_with_asset_format", "查看发布页 · %@"), $0)
                                } ?? l10n("mac_open_release_page", "前往发布页")
                            )
                            .font(.footnote.weight(.medium))
                            PixAPExternalLinkIcon(size: 11.5, lineWidth: 1.25)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-update-detail-mac-release-link")
                } else {
                    Text(l10n("mac_no_prebuilt_asset_hint", "此版本暂未附带 Mac 预编译安装包，可前往 GitHub 发布页查看"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 10)
        }
        .background(.ultraThinMaterial)
    }
}

#endif

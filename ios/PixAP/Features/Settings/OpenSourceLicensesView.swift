import PixAPCore
import SwiftUI
import UIKit

// MARK: - Open Source Licenses

private struct OpenSourceLicenseEntry: Identifiable {
    let id: String
    let name: String
    let licenseName: String
    let role: String
    let symbol: String
    let urlString: String
    let fullTextProvider: () -> String
}

struct OpenSourceLicensesView: View {
    @ObservedObject var model: MoreSettingsModel

    private var projectEntries: [OpenSourceLicenseEntry] {
        [
            OpenSourceLicenseEntry(
                id: "pixap",
                name: "PixAP",
                licenseName: "GNU GPL v3.0",
                role: model.l10n(
                    "about_licenses_pixap_role",
                    fallback: "面向 Apple 平台的自由软件，由 Duke486 于 2026 年全面重构并维护"
                ),
                symbol: "app.badge.checkmark",
                urlString: "https://github.com/Duke486/PixAP/blob/main/LICENSE",
                fullTextProvider: { OpenSourceLicenseCatalog.gplV3FullText() }
            ),
            OpenSourceLicenseEntry(
                id: "pixez-flutter",
                name: "PixEz Flutter",
                licenseName: "GNU GPL v3.0",
                role: model.l10n(
                    "about_licenses_pixez_role",
                    fallback: "上游开源项目基线（Perol_Notsfsssf）"
                ),
                symbol: "shippingbox",
                urlString: "https://github.com/Notsfsssf/pixez-flutter/blob/master/LICENSE",
                fullTextProvider: { OpenSourceLicenseCatalog.gplV3FullText() }
            ),
            OpenSourceLicenseEntry(
                id: "resource-han-rounded",
                name: "Resource Han Rounded",
                licenseName: "SIL OFL 1.1",
                role: model.l10n(
                    "about_licenses_font_role",
                    fallback: "顶部分页圆体字轻量子集（Cyano Hao / 思源柔黑）"
                ),
                symbol: "textformat",
                urlString: "https://github.com/CyanoHao/Resource-Han-Rounded",
                fullTextProvider: { OpenSourceLicenseCatalog.resourceHanRoundedOFL11Text }
            ),
            OpenSourceLicenseEntry(
                id: "holiday-anchor-detector",
                name: "YOLOX-Tiny (Holiday Anchor Detector)",
                licenseName: "Apache-2.0",
                role: model.l10n(
                    "about_licenses_holiday_detector_role",
                    fallback: "内置节日氛围作品卡片端侧视觉锚点模型（YOLOX-Tiny）"
                ),
                symbol: "sparkles",
                urlString: "https://github.com/Megvii-BaseDetection/YOLOX",
                fullTextProvider: { OpenSourceLicenseCatalog.holidayAnchorDetectorApache2Notice }
            ),
        ]
    }

    private var systemEntries: [OpenSourceLicenseEntry] {
        [
            OpenSourceLicenseEntry(
                id: "sqlite3",
                name: "SQLite 3",
                licenseName: "Public Domain",
                role: model.l10n(
                    "about_licenses_sqlite_role",
                    fallback: "本地数据与历史记录存储（libsqlite3）"
                ),
                symbol: "cylinder.split.1x2",
                urlString: "https://www.sqlite.org/copyright.html",
                fullTextProvider: { OpenSourceLicenseCatalog.sqlitePublicDomainNotice }
            ),
            OpenSourceLicenseEntry(
                id: "zlib",
                name: "zlib",
                licenseName: "zlib License",
                role: model.l10n(
                    "about_licenses_zlib_role",
                    fallback: "动图与网络响应数据解压支持（libz）"
                ),
                symbol: "archivebox",
                urlString: "https://zlib.net/zlib_license.html",
                fullTextProvider: { OpenSourceLicenseCatalog.zlibLicenseText }
            ),
        ]
    }

    var body: some View {
        let _ = model.settingsRevision

        List {
            Section(
                header: Text(
                    model.l10n("about_licenses_project_section", fallback: "项目许可")
                )
            ) {
                ForEach(projectEntries) { entry in
                    licenseRow(entry)
                }
            }

            Section {
                ForEach(systemEntries) { entry in
                    licenseRow(entry)
                }
            } header: {
                Text(
                    model.l10n("about_licenses_system_section", fallback: "系统开源组件")
                )
            } footer: {
                Text(
                    model.l10n(
                        "about_licenses_zero_third_party_footer",
                        fallback: "PixAP 仅使用系统内置组件，未引入第三方依赖库。"
                    )
                )
            }
        }
        .settingsSubpageStyle(
            title: model.l10n("about_open_source_licenses", fallback: "开放源代码许可"),
            pageKey: "open_source_licenses",
            preferredColorScheme: model.preferredColorScheme
        )
    }

    private func licenseRow(_ entry: OpenSourceLicenseEntry) -> some View {
        NavigationLink {
            LicenseDetailDocumentView(model: model, entry: entry)
        } label: {
            HStack(spacing: 12) {
                SettingsRowLabel(
                    title: entry.name,
                    detail: entry.role,
                    symbol: entry.symbol
                )
                Spacer(minLength: 8)
                Text(entry.licenseName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .settingsRowBackground()
        .accessibilityIdentifier("settings-license-\(entry.id)")
    }
}

private struct LicenseDetailDocumentView: View {
    @ObservedObject var model: MoreSettingsModel
    let entry: OpenSourceLicenseEntry
    @State private var fullText: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(entry.name)
                            .font(.headline)
                        Text(entry.licenseName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }

                    Text(entry.role)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if !entry.urlString.isEmpty {
                        Button {
                            model.triggerHaptic()
                            model.openURL(entry.urlString)
                        } label: {
                            HStack(spacing: 5) {
                                Text(
                                    model.l10n("about_licenses_view_online", fallback: "在线查看原文")
                                )
                                .font(.caption.weight(.semibold))
                                PixAPExternalLinkIcon(size: 12, lineWidth: 1.3)
                            }
                            .foregroundStyle(Color.accentColor)
                            .padding(.top, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(fullText.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(16)
                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(16)
        }
        .macSettingsDetailContainer()
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(model.preferredColorScheme, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = fullText
                    PixAPHaptics.notification(.success)
                    NativeHUD.showSuccess(model.l10n("copied_to_clipboard", fallback: "已复制到剪贴板"))
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .disabled(fullText.isEmpty)
                .accessibilityLabel(model.l10n("copy", fallback: "复制"))
            }
        }
        .task {
            if fullText.isEmpty {
                let provider = entry.fullTextProvider
                let loaded = await Task.detached(priority: .userInitiated) {
                    provider()
                }.value
                guard !Task.isCancelled else { return }
                fullText = loaded
            }
        }
        .accessibilityIdentifier("settings-license-detail-\(entry.id)")
    }
}

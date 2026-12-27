import PixAPCore
import SwiftUI

// MARK: - Reader Settings Tab (Novel & Manga)

struct MacReaderSettingsTab: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var localRevision = 0

    private var settings: AppSettingsStore { appState.runtime.settings }
    private var language: AppLanguage { settings.language }

    private func t(_ key: String, _ fallback: String) -> String {
        macL10n(key, language: language, fallback: fallback)
    }

    private func bump() {
        localRevision &+= 1
        appState.settingsRevision &+= 1
    }

    var body: some View {
        let _ = appState.settingsRevision
        let _ = localRevision

        Form {
            novelTypographySection
            novelThemeSection
            desktopLayoutSection
            mangaReaderSection
        }
        .formStyle(.grouped)
    }

    // MARK: - Novel Typography

    private var novelTypographySection: some View {
        Section(t("novel_reader_typography_section", "小说排版")) {
            Picker(
                t("novel_font_family", "正文字体"),
                selection: Binding(
                    get: { settings.novelReaderFontFamily },
                    set: { settings.novelReaderFontFamily = $0; bump() }
                )
            ) {
                Text(t("novel_font_system", "系统默认")).tag("system")
                Text(t("novel_font_serif", "宋体 / 明朝")).tag("serif")
                Text(t("novel_font_kaiti", "楷体")).tag("kaiti")
                Text(t("novel_font_rounded", "圆体")).tag("rounded")
            }

            LabeledContent(t("novel_font_size", "字号")) {
                HStack(spacing: 10) {
                    Slider(
                        value: Binding(
                            get: { settings.novelFontSize },
                            set: { settings.novelFontSize = $0; bump() }
                        ),
                        in: 12...32,
                        step: 1
                    )
                    .frame(width: 190)

                    Stepper(
                        value: Binding(
                            get: { Int(settings.novelFontSize.rounded()) },
                            set: { settings.novelFontSize = Double($0); bump() }
                        ),
                        in: 12...32
                    ) {
                        Text("\(Int(settings.novelFontSize.rounded())) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }

            LabeledContent(t("novel_line_spacing", "行间距")) {
                HStack(spacing: 10) {
                    Slider(
                        value: Binding(
                            get: { settings.novelLineSpacing },
                            set: { settings.novelLineSpacing = $0; bump() }
                        ),
                        in: 1.2...2.2,
                        step: 0.05
                    )
                    .frame(width: 190)

                    Text(String(format: "%.2f×", settings.novelLineSpacing))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .trailing)
                }
            }

            LabeledContent(t("novel_paragraph_spacing", "段间距")) {
                HStack(spacing: 10) {
                    Slider(
                        value: Binding(
                            get: { settings.novelParagraphSpacing },
                            set: { settings.novelParagraphSpacing = $0; bump() }
                        ),
                        in: 0...28,
                        step: 2
                    )
                    .frame(width: 190)

                    Text("\(Int(settings.novelParagraphSpacing.rounded())) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .trailing)
                }
            }

            Toggle(
                t("novel_bold_text", "正文加粗"),
                isOn: Binding(
                    get: { settings.novelBoldText },
                    set: { settings.novelBoldText = $0; bump() }
                )
            )

            Toggle(
                t("novel_first_line_indent", "首行缩进"),
                isOn: Binding(
                    get: { settings.novelFirstLineIndent },
                    set: { settings.novelFirstLineIndent = $0; bump() }
                )
            )
        }
    }

    // MARK: - Novel Reader Theme

    private var novelThemeSection: some View {
        let resolvedTheme = MacNovelTheme(settingValue: settings.novelReaderTheme, systemColorScheme: colorScheme)

        // 用户决策：阅读器主题与小说阅读器完全双向同步，深色阅读采用纯黑（#000000）。
        return Section(t("novel_reader_theme_section", "阅读主题")) {
            HStack(spacing: 12) {
                ForEach(MacNovelTheme.allCases) { choice in
                    let isSelected = resolvedTheme == choice
                    Button {
                        settings.novelReaderTheme = choice.rawValue
                        bump()
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(choice.backgroundColor)
                                    .frame(height: 44)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(
                                                isSelected ? Color.accentColor : Color.primary.opacity(0.16),
                                                lineWidth: isSelected ? 2 : 1
                                            )
                                    )

                                Text("Aa")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(choice.primaryTextColor)
                            }

                            Text(choice.title(language: language))
                                .font(.caption)
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)

            Picker(
                t("novel_margin_preset", "页边距"),
                selection: Binding(
                    get: { settings.novelMarginPreset },
                    set: { settings.novelMarginPreset = $0; bump() }
                )
            ) {
                Text(t("novel_margin_narrow", "窄")).tag("narrow")
                Text(t("novel_margin_standard", "标准")).tag("standard")
                Text(t("novel_margin_wide", "宽")).tag("wide")
            }
        }
    }

    // MARK: - Desktop Reading Layout

    private var desktopLayoutSection: some View {
        Section(t("novel_desktop_layout_section", "桌面排版")) {
            Picker(
                t("novel_desktop_default_layout", "默认桌面布局"),
                selection: Binding<MacNovelDesktopLayout>(
                    get: { MacNovelDesktopLayout.load(settings: settings) },
                    set: {
                        MacNovelDesktopLayout.save($0, settings: settings)
                        bump()
                    }
                )
            ) {
                ForEach(MacNovelDesktopLayout.allCases) { mode in
                    Text(mode.title(language: language)).tag(mode)
                }
            }
        }
    }

    // MARK: - Manga Reader

    private var mangaReaderSection: some View {
        Section(t("manga", "漫画")) {
            // 用户决策：提供默认关闭的「漫画向右翻页」开关，开启后漫画大图采用日漫从右向左翻页方向。
            Toggle(
                t("manga_zoom_rtl", "漫画向右翻页"),
                isOn: Binding(
                    get: { settings.mangaZoomRTL },
                    set: { settings.mangaZoomRTL = $0; bump() }
                )
            )

            Toggle(
                t("manga_continue_reading_toggle", "在漫画首页显示继续阅读"),
                isOn: Binding(
                    get: { settings.mangaContinueReadingEnabled },
                    set: { settings.mangaContinueReadingEnabled = $0; bump() }
                )
            )
        }
    }
}

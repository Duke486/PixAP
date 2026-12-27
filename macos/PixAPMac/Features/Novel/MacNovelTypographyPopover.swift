import AppKit
import PixAPCore
import SwiftUI

// MARK: - Reader Typography, Theme & Bilingual Layout Popover

/// Synchronized macOS 26 popover bound directly to `AppSettingsStore` (`novelReaderTheme`,
/// `novelFontSize`, `novelLineSpacing`, `novelReaderFontFamily`, `novelBilingualMode`,
/// `novelMarginPreset`, `novelBoldText`, `novelFirstLineIndent`).
struct MacNovelTypographyPopover: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var localRevision = 0

    private var settings: AppSettingsStore { appState.runtime.settings }
    private var lang: AppLanguage { settings.language }

    private func bump() {
        localRevision &+= 1
        appState.settingsRevision &+= 1
    }

    var body: some View {
        let _ = appState.settingsRevision
        let _ = localRevision

        VStack(alignment: .leading, spacing: 14) {
            Text(appState.l10n("novel_reader_typography_section", fallback: "排版与主题"))
                .font(.headline)

            // 3 Theme Swatches: Paper / Sepia / Pure OLED Black #000000
            let resolvedTheme = MacNovelTheme(settingValue: settings.novelReaderTheme, systemColorScheme: colorScheme)
            HStack(spacing: 10) {
                ForEach(MacNovelTheme.allCases) { theme in
                    let active = resolvedTheme == theme
                    Button {
                        settings.novelReaderTheme = theme.rawValue
                        bump()
                    } label: {
                        VStack(spacing: 5) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(theme.backgroundColor)
                                    .frame(height: 36)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(
                                                active ? Color.accentColor : Color.primary.opacity(0.18),
                                                lineWidth: active ? 2 : 1
                                            )
                                    )
                                Text("Aa")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(theme.primaryTextColor)
                            }
                            Text(theme.title(language: lang))
                                .font(.caption2)
                                .foregroundStyle(active ? Color.accentColor : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            // Font Family
            HStack {
                Text(appState.l10n("novel_font_family", fallback: "字体"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { settings.novelReaderFontFamily },
                    set: { settings.novelReaderFontFamily = $0; bump() }
                )) {
                    Text(appState.l10n("novel_font_system", fallback: "系统")).tag("system")
                    Text(appState.l10n("novel_font_serif", fallback: "宋体")).tag("serif")
                    Text(appState.l10n("novel_font_kaiti", fallback: "楷体")).tag("kaiti")
                    Text(appState.l10n("novel_font_rounded", fallback: "圆体")).tag("rounded")
                }
                .labelsHidden()
                .frame(width: 150)
            }

            // Font Size
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(appState.l10n("novel_font_size", fallback: "字号"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(settings.novelFontSize.rounded())) pt")
                        .font(.caption.monospacedDigit())
                }
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(get: { settings.novelFontSize }, set: { settings.novelFontSize = $0; bump() }),
                        in: 12...32,
                        step: 1
                    )
                    Stepper("", value: Binding(
                        get: { Int(settings.novelFontSize.rounded()) },
                        set: { settings.novelFontSize = Double($0); bump() }
                    ), in: 12...32)
                    .labelsHidden()
                }
            }

            // Line Spacing
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(appState.l10n("novel_line_spacing", fallback: "行间距"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.2f×", settings.novelLineSpacing))
                        .font(.caption.monospacedDigit())
                }
                Slider(
                    value: Binding(get: { settings.novelLineSpacing }, set: { settings.novelLineSpacing = $0; bump() }),
                    in: 1.2...2.2,
                    step: 0.05
                )
            }

            // Paragraph Spacing
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(appState.l10n("novel_paragraph_spacing", fallback: "段间距"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(settings.novelParagraphSpacing.rounded())) pt")
                        .font(.caption.monospacedDigit())
                }
                Slider(
                    value: Binding(get: { settings.novelParagraphSpacing }, set: { settings.novelParagraphSpacing = $0; bump() }),
                    in: 4...28,
                    step: 2
                )
            }

            Divider()

            // Desktop Reading Layout Mode (Single / Two-Column / Side-by-Side Bilingual)
            VStack(alignment: .leading, spacing: 6) {
                Text(appState.l10n("novel_desktop_layout_section", fallback: "桌面布局"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("", selection: Binding<MacNovelDesktopLayout>(
                    get: { MacNovelDesktopLayout.load(settings: settings) },
                    set: {
                        MacNovelDesktopLayout.save($0, settings: settings)
                        bump()
                    }
                )) {
                    ForEach(MacNovelDesktopLayout.allCases) { mode in
                        Text(mode.title(language: lang)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            // Margin Preset
            HStack {
                Text(appState.l10n("novel_margin_preset", fallback: "页边距"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { settings.novelMarginPreset },
                    set: { settings.novelMarginPreset = $0; bump() }
                )) {
                    Text(appState.l10n("novel_margin_narrow", fallback: "窄")).tag("narrow")
                    Text(appState.l10n("novel_margin_standard", fallback: "标准")).tag("standard")
                    Text(appState.l10n("novel_margin_wide", fallback: "宽")).tag("wide")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
            }

            HStack(spacing: 14) {
                Toggle(appState.l10n("novel_bold_text", fallback: "加粗"), isOn: Binding(
                    get: { settings.novelBoldText },
                    set: { settings.novelBoldText = $0; bump() }
                ))
                Toggle(appState.l10n("novel_first_line_indent", fallback: "首行缩进"), isOn: Binding(
                    get: { settings.novelFirstLineIndent },
                    set: { settings.novelFirstLineIndent = $0; bump() }
                ))
            }
            .font(.caption)
        }
        .padding(16)
        .frame(width: 300)
    }
}

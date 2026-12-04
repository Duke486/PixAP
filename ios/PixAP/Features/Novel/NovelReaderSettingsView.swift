import PixAPCore
import SwiftUI
import UIKit

private func novelSettingsL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

// MARK: - Shared Novel Reader Appearance Controls
// 用户决策：偏好设置中的「小说阅读设置」与小说阅读器内部样式设置完全双向同步，共用同一套样式调整控件。

struct NovelReaderAppearanceControls: View {
    @Binding var fontSize: Double
    @Binding var lineSpacing: Double
    @Binding var paragraphSpacing: Double
    let fontFamily: String
    @Binding var readingMode: String
    @Binding var pageTurnStyle: NovelPageTurnStyle
    @Binding var readerTheme: NovelReaderTheme
    @Binding var marginPreset: NovelMarginPreset
    @Binding var isBoldText: Bool
    @Binding var isJustifiedText: Bool
    @Binding var firstLineIndent: Bool
    @Binding var keepScreenAwake: Bool
    @Binding var showImmersiveStatusBar: Bool
    let isBilingualMode: Bool
    let showBilingualToggle: Bool

    let onAdjustFontSize: (Double) -> Void
    let onCommitFontSizeSlider: () -> Void
    let onSelectFont: (NovelFontChoice) -> Void
    let onToggleBilingual: () -> Void
    let onChanged: (_ repaginate: Bool) -> Void

    @ObservedObject private var fontManager = NovelFontManager.shared

    private var isPagedMode: Bool {
        readingMode == "paged" || readingMode == "paged_two_col"
    }

    private var lineSpacingPresetBinding: Binding<Int> {
        Binding<Int>(
            get: {
                if lineSpacing < 1.52 { return 0 }
                if lineSpacing > 1.82 { return 2 }
                return 1
            },
            set: { idx in
                lineSpacing = idx == 0 ? 1.40 : (idx == 2 ? 1.95 : 1.65)
                onChanged(isPagedMode)
            }
        )
    }

    private var paragraphSpacingPresetBinding: Binding<Int> {
        Binding<Int>(
            get: {
                let preset = NovelParagraphSpacingPreset(points: paragraphSpacing)
                return NovelParagraphSpacingPreset.allCases.firstIndex(of: preset) ?? 1
            },
            set: { idx in
                let presets = NovelParagraphSpacingPreset.allCases
                guard presets.indices.contains(idx) else { return }
                paragraphSpacing = Double(presets[idx].points)
                onChanged(isPagedMode)
            }
        )
    }

    private var marginPresetBinding: Binding<Int> {
        Binding<Int>(
            get: {
                switch marginPreset {
                case .narrow: return 0
                case .standard: return 1
                case .wide: return 2
                }
            },
            set: { idx in
                marginPreset = idx == 0 ? .narrow : (idx == 2 ? .wide : .standard)
                onChanged(isPagedMode)
            }
        )
    }

    private var readingModeTitles: [String] {
        UIDevice.current.isPadOrMac
            ? [
                novelSettingsL10n("novel_reading_mode_scroll", fallback: "上下滚动"),
                novelSettingsL10n("novel_reading_mode_paged_single", fallback: "单栏翻页"),
                novelSettingsL10n("novel_reading_mode_paged_two_col", fallback: "双栏翻页"),
            ]
            : [
                novelSettingsL10n("novel_reading_mode_scroll", fallback: "上下滚动"),
                novelSettingsL10n("novel_reading_mode_paged", fallback: "左右翻页"),
            ]
    }

    private var readingModeBinding: Binding<Int> {
        Binding<Int>(
            get: {
                if UIDevice.current.isPadOrMac {
                    switch readingMode {
                    case "paged": return 1
                    case "paged_two_col": return 2
                    default: return 0
                    }
                }
                return isPagedMode ? 1 : 0
            },
            set: { idx in
                if UIDevice.current.isPadOrMac {
                    switch idx {
                    case 1: readingMode = "paged"
                    case 2: readingMode = "paged_two_col"
                    default: readingMode = "scroll"
                    }
                } else {
                    readingMode = idx == 1 ? "paged" : "scroll"
                }
                onChanged(true)
            }
        )
    }

    private var pageTurnStyleBinding: Binding<Int> {
        Binding<Int>(
            get: {
                isPagedMode ? pageTurnStyle.segmentIndex : UISegmentedControl.noSegment
            },
            set: { idx in
                guard NovelPageTurnStyle.allCases.indices.contains(idx) else { return }
                let chosen = NovelPageTurnStyle.allCases[idx]
                pageTurnStyle = chosen
                let switchedToPaged = !isPagedMode
                if switchedToPaged {
                    readingMode = "paged"
                }
                onChanged(switchedToPaged)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1) Font Size (Unified A- / Slider / A+ / Bold Row)
            HStack(spacing: 8) {
                Button {
                    onAdjustFontSize(-1)
                } label: {
                    Text("A-")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 40, height: 34)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(fontSize <= 12)

                Slider(
                    value: $fontSize,
                    in: 12...32,
                    step: 1
                ) { editing in
                    if !editing {
                        onCommitFontSizeSlider()
                    }
                }
                .tint(.accentColor)

                Text("\(Int(fontSize))")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 24)

                Button {
                    onAdjustFontSize(1)
                } label: {
                    Text("A+")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 40, height: 34)
                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(fontSize >= 32)

                Button {
                    isBoldText.toggle()
                    PixAPHaptics.selection()
                    onChanged(isPagedMode)
                } label: {
                    Text("B")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(isBoldText ? Color.white : .primary)
                        .frame(width: 34, height: 34)
                        .background(
                            isBoldText ? Color.accentColor : Color(uiColor: .tertiarySystemFill),
                            in: Circle()
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(novelSettingsL10n("novel_bold_text", fallback: "粗体正文"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            // 2) Theme Swatches (5 Eye-Care & OLED Pure Black Themes)
            HStack(spacing: 8) {
                ForEach(NovelReaderTheme.allCases) { theme in
                    let selected = readerTheme == theme
                    Button {
                        readerTheme = theme
                        PixAPHaptics.selection()
                        onChanged(false)
                    } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(theme.backgroundColor)
                                    .frame(height: 44)
                                Text("Aa")
                                    .font(NovelTypography.swiftUIFont(size: 15.5, family: fontFamily, bold: true))
                                    .foregroundStyle(theme.primaryTextColor)
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        selected ? Color.accentColor : Color.primary.opacity(0.14),
                                        lineWidth: selected ? 2 : 0.75
                                    )
                            )
                            Text(theme.title)
                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            // 3) Unified Full-Coverage CJK Fonts (with CoreText On-Demand Download on iOS)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    ForEach(NovelFontChoice.allCases) { choice in
                        let selected = fontFamily == choice.rawValue
                        let installed = fontManager.isInstalled(choice)
                        let reactivating = fontManager.isReactivating(choice)
                        let dlProgress = fontManager.downloadingProgress[choice]
                        Button {
                            onSelectFont(choice)
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                VStack(spacing: 3) {
                                    Text(choice.previewGlyph)
                                        .font(
                                            installed
                                                ? NovelTypography.swiftUIFont(size: 19, family: choice.rawValue, bold: false)
                                                : .system(size: 19, weight: .regular)
                                        )
                                        .foregroundStyle(selected ? Color.accentColor : .primary)
                                    Text(choice.title)
                                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    selected ? Color.accentColor.opacity(0.13) : Color(uiColor: .tertiarySystemFill),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                                )

                                if let progress = dlProgress {
                                    ProgressView(value: progress)
                                        .progressViewStyle(.circular)
                                        .controlSize(.mini)
                                        .padding(4)
                                } else if !installed && !reactivating {
                                    Image(systemName: "icloud.and.arrow.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(5)
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                let hasDownloadableFonts = NovelFontChoice.allCases.contains {
                    !fontManager.isInstalled($0) && !fontManager.isReactivating($0)
                }
                if hasDownloadableFonts {
                    Text(novelSettingsL10n("novel_font_download_hint", fallback: "带云朵图标的字体轻点即可下载"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 2)
                }
            }
            .padding(10)
            .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            // 4) Layout & Page-Turn Animation Controls
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    Text(novelSettingsL10n("novel_line_spacing", fallback: "行距"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 6)
                    LiquidGlassSegmentedBar(
                        titles: [
                            novelSettingsL10n("novel_spacing_compact", fallback: "紧凑"),
                            novelSettingsL10n("novel_spacing_standard", fallback: "标准"),
                            novelSettingsL10n("novel_spacing_wide", fallback: "宽松"),
                        ],
                        selectedIndex: lineSpacingPresetBinding,
                        height: 34,
                        horizontalItemPadding: 10,
                        fontSize: 13
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(height: 34)
                }

                // 用户决策：小说阅读排版提供段距三档调节，使用单层真液态玻璃分段控件。
                HStack(spacing: 10) {
                    Text(novelSettingsL10n("novel_paragraph_spacing", fallback: "段距"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 6)
                    LiquidGlassSegmentedBar(
                        titles: NovelParagraphSpacingPreset.allCases.map(\.title),
                        selectedIndex: paragraphSpacingPresetBinding,
                        height: 34,
                        horizontalItemPadding: 10,
                        fontSize: 13
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(height: 34)
                }

                HStack(spacing: 10) {
                    Text(novelSettingsL10n("novel_page_margin", fallback: "页边距"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 6)
                    LiquidGlassSegmentedBar(
                        titles: NovelMarginPreset.allCases.map(\.title),
                        selectedIndex: marginPresetBinding,
                        height: 34,
                        horizontalItemPadding: 10,
                        fontSize: 13
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(height: 34)
                }

                HStack(spacing: 10) {
                    Text(novelSettingsL10n("novel_reading_mode", fallback: "翻页"))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 6)
                    LiquidGlassSegmentedBar(
                        titles: readingModeTitles,
                        selectedIndex: readingModeBinding,
                        height: 34,
                        horizontalItemPadding: 10,
                        fontSize: 13
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(height: 34)
                }

                // 用户决策：提供多种成熟阅读器级翻页动画（仿真、覆盖、平移、淡入、无），使用单层真液态玻璃分段控件。
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(novelSettingsL10n("novel_page_turn_animation", fallback: "翻页动画"))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !isPagedMode {
                            Text(novelSettingsL10n("novel_page_turn_tap_hint", fallback: "轻点任意动效切换翻页"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    LiquidGlassSegmentedBar(
                        titles: NovelPageTurnStyle.allCases.map(\.title),
                        selectedIndex: pageTurnStyleBinding,
                        height: 34,
                        apportionsByContent: false,
                        horizontalItemPadding: 8,
                        fillsProposedWidth: true
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .opacity(isPagedMode ? 1.0 : 0.72)
                    .accessibilityIdentifier("novel-reader-page-turn-style")
                }

                Divider()

                // 用户决策：小说阅读排版提供首行缩进、两端对齐、屏幕常亮、沉浸状态栏信息及双语对照快捷开关。
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        toggleChip(
                            title: novelSettingsL10n("novel_first_line_indent", fallback: "首行缩进"),
                            icon: "increase.indent",
                            isOn: firstLineIndent
                        ) {
                            firstLineIndent.toggle()
                            PixAPHaptics.selection()
                            onChanged(isPagedMode)
                        }

                        toggleChip(
                            title: novelSettingsL10n("novel_justified_text", fallback: "两端对齐"),
                            icon: "text.justify",
                            isOn: isJustifiedText
                        ) {
                            isJustifiedText.toggle()
                            PixAPHaptics.selection()
                            onChanged(isPagedMode)
                        }

                        toggleChip(
                            title: novelSettingsL10n("novel_keep_screen_awake", fallback: "屏幕常亮"),
                            icon: "sun.max.trianglebadge.exclamationmark",
                            isOn: keepScreenAwake
                        ) {
                            keepScreenAwake.toggle()
                            PixAPHaptics.selection()
                            onChanged(false)
                        }
                    }

                    HStack(spacing: 8) {
                        toggleChip(
                            title: novelSettingsL10n("novel_immersive_status_bar", fallback: "状态栏信息"),
                            icon: "clock",
                            isOn: showImmersiveStatusBar
                        ) {
                            showImmersiveStatusBar.toggle()
                            PixAPHaptics.selection()
                            onChanged(false)
                        }

                        if showBilingualToggle {
                            toggleChip(
                                title: novelSettingsL10n("novel_bilingual_mode", fallback: "双语对照"),
                                icon: "rectangle.split.1x2",
                                isOn: isBilingualMode
                            ) {
                                onToggleBilingual()
                            }
                            .accessibilityIdentifier("novel-reader-bilingual-toggle")
                        }
                    }
                }
            }
            .padding(12)
            .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func toggleChip(title: String, icon: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(isOn ? Color.accentColor : .primary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(
                isOn ? Color.accentColor.opacity(0.14) : Color(uiColor: .tertiarySystemFill),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Live Synced Store for Preferences -> 小说阅读设置

@MainActor
final class NovelReaderAppearanceStore: ObservableObject {
    @Published var fontSize: Double
    @Published var lineSpacing: Double
    @Published var paragraphSpacing: Double
    @Published var fontFamily: String
    @Published var readingMode: String
    @Published var pageTurnStyle: NovelPageTurnStyle
    @Published var readerTheme: NovelReaderTheme
    @Published var marginPreset: NovelMarginPreset
    @Published var isBoldText: Bool
    @Published var isJustifiedText: Bool
    @Published var firstLineIndent: Bool
    @Published var keepScreenAwake: Bool
    @Published var showImmersiveStatusBar: Bool
    @Published var isBilingualMode: Bool

    private var settingsObserver: NSObjectProtocol?
    private var isApplyingExternalSync = false

    init() {
        let s = PixAPRuntime.shared.settings
        self.fontSize = s.novelFontSize
        self.lineSpacing = s.novelLineSpacing
        self.paragraphSpacing = s.novelParagraphSpacing
        let savedFamily = s.novelReaderFontFamily
        if let choice = NovelFontChoice(rawValue: savedFamily) {
            self.fontFamily = choice.rawValue
            if choice != .system {
                let mgr = NovelFontManager.shared
                mgr.reactivatePersistedFontsIfNeeded()
                mgr.reactivateIfNeeded(choice)
            }
        } else {
            self.fontFamily = NovelFontChoice.system.rawValue
        }
        self.readingMode = s.novelReadingMode
        self.pageTurnStyle = NovelPageTurnStyle(persistedRawValue: s.novelPageTurnStyle)
        self.readerTheme = NovelReaderTheme(persistedRawValue: s.novelReaderTheme)
        self.marginPreset = NovelMarginPreset(rawValue: s.novelMarginPreset) ?? .standard
        self.isBoldText = s.novelBoldText
        self.isJustifiedText = s.novelJustifiedText
        self.firstLineIndent = s.novelFirstLineIndent
        self.keepScreenAwake = s.novelKeepScreenAwake
        self.showImmersiveStatusBar = s.novelImmersiveStatusBar
        self.isBilingualMode = s.novelBilingualMode

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let cats = AppSettingsStore.changeCategory(from: note)
            guard cats.contains(.novelReader) else { return }
            MainActor.assumeIsolated {
                self?.syncFromSettings()
            }
        }
    }

    deinit {
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
    }

    var isPagedMode: Bool {
        readingMode == "paged" || readingMode == "paged_two_col"
    }

    func syncFromSettings() {
        guard !isApplyingExternalSync else { return }
        isApplyingExternalSync = true
        defer { isApplyingExternalSync = false }
        let s = PixAPRuntime.shared.settings
        if abs(fontSize - s.novelFontSize) > 0.001 { fontSize = s.novelFontSize }
        if abs(lineSpacing - s.novelLineSpacing) > 0.001 { lineSpacing = s.novelLineSpacing }
        if abs(paragraphSpacing - s.novelParagraphSpacing) > 0.001 { paragraphSpacing = s.novelParagraphSpacing }
        if fontFamily != s.novelReaderFontFamily { fontFamily = s.novelReaderFontFamily }
        if readingMode != s.novelReadingMode { readingMode = s.novelReadingMode }
        let nextStyle = NovelPageTurnStyle(persistedRawValue: s.novelPageTurnStyle)
        if pageTurnStyle != nextStyle { pageTurnStyle = nextStyle }
        let nextTheme = NovelReaderTheme(persistedRawValue: s.novelReaderTheme)
        if readerTheme != nextTheme { readerTheme = nextTheme }
        let nextMargin = NovelMarginPreset(rawValue: s.novelMarginPreset) ?? .standard
        if marginPreset != nextMargin { marginPreset = nextMargin }
        if isBoldText != s.novelBoldText { isBoldText = s.novelBoldText }
        if isJustifiedText != s.novelJustifiedText { isJustifiedText = s.novelJustifiedText }
        if firstLineIndent != s.novelFirstLineIndent { firstLineIndent = s.novelFirstLineIndent }
        if keepScreenAwake != s.novelKeepScreenAwake { keepScreenAwake = s.novelKeepScreenAwake }
        if showImmersiveStatusBar != s.novelImmersiveStatusBar { showImmersiveStatusBar = s.novelImmersiveStatusBar }
        if isBilingualMode != s.novelBilingualMode { isBilingualMode = s.novelBilingualMode }
    }

    func persist() {
        guard !isApplyingExternalSync else { return }
        isApplyingExternalSync = true
        defer { isApplyingExternalSync = false }
        let s = PixAPRuntime.shared.settings
        s.novelFontSize = fontSize
        s.novelLineSpacing = lineSpacing
        s.novelParagraphSpacing = paragraphSpacing
        s.novelReaderFontFamily = fontFamily
        s.novelReadingMode = readingMode
        s.novelPageTurnStyle = pageTurnStyle.rawValue
        s.novelReaderTheme = readerTheme.rawValue
        s.novelMarginPreset = marginPreset.rawValue
        s.novelBoldText = isBoldText
        s.novelJustifiedText = isJustifiedText
        s.novelFirstLineIndent = firstLineIndent
        s.novelKeepScreenAwake = keepScreenAwake
        s.novelImmersiveStatusBar = showImmersiveStatusBar
        s.novelBilingualMode = isBilingualMode
    }

    func adjustFontSize(delta: Double) {
        let next = min(max(fontSize + delta, 12.0), 32.0)
        guard abs(next - fontSize) > 0.001 else { return }
        fontSize = next
        PixAPHaptics.selection()
        persist()
    }

    func selectFont(_ choice: NovelFontChoice) {
        let mgr = NovelFontManager.shared
        if mgr.isInstalled(choice) || mgr.isReactivating(choice) {
            fontFamily = choice.rawValue
            PixAPHaptics.selection()
            persist()
            if !mgr.isInstalled(choice) {
                mgr.reactivateIfNeeded(choice)
            }
            return
        }
        PixAPHaptics.impact(.light)
        mgr.ensureInstalled(choice) { [weak self] success in
            guard let self, success else { return }
            self.fontFamily = choice.rawValue
            self.persist()
        }
    }

    func toggleBilingual() {
        PixAPHaptics.selection()
        isBilingualMode.toggle()
        persist()
    }

    func resetTypographyDefaults() {
        PixAPHaptics.impact(.light)
        fontSize = 16.0
        lineSpacing = 1.65
        paragraphSpacing = 10.0
        fontFamily = "system"
        readerTheme = .auto
        marginPreset = .standard
        isBoldText = false
        isJustifiedText = false
        firstLineIndent = false
        persist()
        NativeHUD.showInfo(novelSettingsL10n("novel_typography_reset_toast", fallback: "已恢复默认排版"))
    }
}

// MARK: - Alice in Wonderland Live Reader Preview Viewport
// 用户决策：偏好设置「小说阅读设置」顶部展示实时阅读效果视口（含背景、字体、双语、翻译、翻页动效），示例文本采用《爱丽丝梦游仙境》开篇数句。

private enum NovelPreviewDisplayMode: Int, CaseIterable {
    case original = 0
    case translated = 1
    case bilingual = 2

    var title: String {
        switch self {
        case .original: return novelSettingsL10n("novel_preview_original", fallback: "原文")
        case .translated: return novelSettingsL10n("novel_preview_translated", fallback: "译文")
        case .bilingual: return novelSettingsL10n("novel_preview_bilingual", fallback: "双语")
        }
    }
}

private struct AlicePreviewParagraph: Identifiable {
    let id: Int
    let originalRaw: String
    let originalPlain: String
    let translated: String

    var parsedSegments: [NovelParsedSegment] {
        NovelMarkupParser.parseSegments(text: originalRaw, images: [:], illusts: [:])
    }
}

private enum AlicePreviewContent {
    static let originalTitle = "不思議の国のアリス"
    static let translatedTitle = "爱丽丝梦游仙境"
    static let originalChapter = "第一章　ウサギの穴をまっさかさま"
    static let translatedChapter = "第一章　掉进兔子洞"

    static let paragraphs: [AlicePreviewParagraph] = [
        AlicePreviewParagraph(
            id: 0,
            originalRaw: "アリスは、川辺の土手でお姉さんのとなりにすわって、なにもすることがないのにすっかり退屈しはじめていました。一度か二度、お姉さんが読んでいる本をのぞきこんではみたのですが、そこには絵もなければ会話もありません。「絵も会話もない本なんて、なんの役に立つのかしら」とアリスは思いました。",
            originalPlain: "アリスは、川辺の土手でお姉さんのとなりにすわって、なにもすることがないのにすっかり退屈しはじめていました。一度か二度、お姉さんが読んでいる本をのぞきこんではみたのですが、そこには絵もなければ会話もありません。「絵も会話もない本なんて、なんの役に立つのかしら」とアリスは思いました。",
            translated: "爱丽丝坐在河岸边，挨着姐姐，实在无事可做，渐渐感到十分无聊。她凑过去偷看了一两眼姐姐正在读的书，可书里既没有插画，也没有对话。“既没有插画又没有对话的书，究竟有什么用呢？”爱丽丝心想。"
        ),
        AlicePreviewParagraph(
            id: 1,
            originalRaw: "ちょうどそのとき、ピンク色の目をした白いウサギが、すぐそばを走りぬけていったのです。それだけなら、別にそれほど[[rb:不思議 > ふしぎ]]なことではありませんでした。けれども、そのウサギがチョッキのポケットから[[rb:懐中時計 > かいちゅうどけい]]を取りだしてちらりと見やり、急ぎ足で駆けだしたとき、アリスは思わず立ちあがりました。",
            originalPlain: "ちょうどそのとき、ピンク色の目をした白いウサギが、すぐそばを走りぬけていったのです。それだけなら、別にそれほど不思議なことではありませんでした。けれども、そのウサギがチョッキのポケットから懐中時計を取りだしてちらりと見やり、急ぎ足で駆けだしたとき、アリスは思わず立ちあがりました。",
            translated: "就在这时，一只粉红眼睛的白兔从她身旁飞快地跑了过去。单是这样倒也不算多么稀奇；可当那只兔子竟从背心口袋里掏出一块怀表瞄了一眼，随后迈开步子急匆匆地跑起来时，爱丽丝不由得一下子站起身来。"
        ),
        AlicePreviewParagraph(
            id: 2,
            originalRaw: "燃えるような[[rb:好奇心 > こうきしん]]にかられて、アリスはウサギを追って原っぱを横切り、生け垣の下にある大きなウサギの穴へウサギが飛びこむところを、かろうじて目にしました。次の瞬間、アリスもどうやって外へ出るかなんてまるで考えもせず、そのままウサギのあとを追って飛びこんでいました。",
            originalPlain: "燃えるような好奇心にかられて、アリスはウサギを追って原っぱを横切り、生け垣の下にある大きなウサギの穴へウサギが飛びこむところを、かろうじて目にしました。次の瞬間、アリスもどうやって外へ出るかなんてまるで考えもせず、そのままウサギのあとを追って飛びこんでいました。",
            translated: "在强烈的好奇心驱使下，爱丽丝追着白兔穿过草地，勉强看见它一头钻进了树篱底下那个大兔子洞。下一瞬间，爱丽丝压根没想过之后该怎么出来，便也跟着它纵身跳了进去。"
        ),
    ]
}

// MARK: - Preferences -> 小说阅读设置 Page

struct NovelReaderSettingsView: View {
    @ObservedObject var model: MoreSettingsModel
    @StateObject private var store = NovelReaderAppearanceStore()
    @ObservedObject private var fontManager = NovelFontManager.shared
    @Environment(\.colorScheme) private var systemColorScheme

    @State private var previewMode: NovelPreviewDisplayMode = .bilingual
    @State private var previewPageIndex: Int = 0
    @State private var previewTurnProgress: CGFloat = 0
    @State private var isDraggingPreview = false
    @GestureState private var isPreviewDragGestureActive = false
    @State private var inFlightPreviewDirection: Int = 0
    @State private var previewTurnToken: UInt64 = 0
    @State private var curlTurnRequest = NovelCurlTurnRequest()
    @State private var previewViewportWidth: CGFloat = 0

    private var previewTotalPages: Int { AlicePreviewContent.paragraphs.count }

    private var effectivePreviewDark: Bool {
        switch store.readerTheme {
        case .night: return true
        case .paper, .sepia, .sage: return false
        case .auto: return systemColorScheme == .dark
        }
    }

    private func previewTwoColumn(for width: CGFloat) -> Bool {
        store.readingMode == "paged_two_col" && UIDevice.current.isPadOrMac && width >= 540
    }

    private func previewStep(for width: CGFloat) -> Int {
        previewTwoColumn(for: width) ? 2 : 1
    }

    private func canGoPreviewPrev() -> Bool {
        store.isPagedMode && previewPageIndex > 0
    }

    private func canGoPreviewNext(for width: CGFloat) -> Bool {
        store.isPagedMode && (previewPageIndex + previewStep(for: width)) < previewTotalPages
    }

    private func resetPreviewTurnState() {
        inFlightPreviewDirection = 0
        isDraggingPreview = false
        previewTurnToken &+= 1
        previewTurnProgress = 0
    }

    private func flushPreviewInFlight(width: CGFloat) {
        guard inFlightPreviewDirection != 0 else { return }
        let dir = inFlightPreviewDirection
        let step = previewStep(for: width)
        inFlightPreviewDirection = 0
        previewTurnToken &+= 1
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            if dir > 0, previewPageIndex + step < previewTotalPages {
                previewPageIndex += step
            } else if dir < 0, previewPageIndex > 0 {
                previewPageIndex = max(0, previewPageIndex - step)
            }
            previewTurnProgress = 0
        }
    }

    private func triggerPreviewTurn(direction: Int, width: CGFloat, velocityX: CGFloat = 0, fromDrag: Bool = false) {
        let step = previewStep(for: width)
        if store.pageTurnStyle == .curl {
            curlTurnRequest = NovelCurlTurnRequest(token: curlTurnRequest.token &+ 1, direction: direction)
            return
        }
        flushPreviewInFlight(width: width)
        let allowed = direction > 0 ? (previewPageIndex + step < previewTotalPages) : (previewPageIndex > 0)
        guard allowed else {
            withAnimation(NovelPageTurnTiming.snapBackAnimation(currentProgress: previewTurnProgress)) {
                previewTurnProgress = 0
            }
            return
        }
        if store.pageTurnStyle == .none {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                previewPageIndex = direction > 0
                    ? min(previewTotalPages - 1, previewPageIndex + step)
                    : max(0, previewPageIndex - step)
                previewTurnProgress = 0
            }
            return
        }
        previewTurnToken &+= 1
        let token = previewTurnToken
        inFlightPreviewDirection = direction
        let target: CGFloat = direction > 0 ? -1.0 : 1.0
        let remaining = max(0, 1.0 - abs(previewTurnProgress))
        let anim: Animation = fromDrag
            ? NovelPageTurnTiming.releaseCommitAnimation(
                style: store.pageTurnStyle,
                remainingProgress: remaining,
                pageWidth: width,
                velocityX: velocityX
            )
            : (store.pageTurnStyle == .fade ? NovelPageTurnTiming.tapFadeCurve : NovelPageTurnTiming.tapSlideCurve)

        withAnimation(anim) {
            previewTurnProgress = target
        } completion: {
            guard previewTurnToken == token else { return }
            inFlightPreviewDirection = 0
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                previewPageIndex = direction > 0
                    ? min(previewTotalPages - 1, previewPageIndex + step)
                    : max(0, previewPageIndex - step)
                previewTurnProgress = 0
            }
        }
    }

    var body: some View {
        let _ = model.settingsRevision
        let viewportHeight: CGFloat = UIDevice.current.isPadOrMac ? 286 : 244

        VStack(spacing: 0) {
            // Pinned live Alice in Wonderland reader preview viewport
            previewCard
                .frame(height: viewportHeight)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 10)
                .frame(maxWidth: UIDevice.current.isPadOrMac ? 760 : .infinity)

            Divider()
                .opacity(0.45)

            ScrollView {
                NovelReaderAppearanceControls(
                    fontSize: $store.fontSize,
                    lineSpacing: $store.lineSpacing,
                    paragraphSpacing: $store.paragraphSpacing,
                    fontFamily: store.fontFamily,
                    readingMode: $store.readingMode,
                    pageTurnStyle: $store.pageTurnStyle,
                    readerTheme: $store.readerTheme,
                    marginPreset: $store.marginPreset,
                    isBoldText: $store.isBoldText,
                    isJustifiedText: $store.isJustifiedText,
                    firstLineIndent: $store.firstLineIndent,
                    keepScreenAwake: $store.keepScreenAwake,
                    showImmersiveStatusBar: $store.showImmersiveStatusBar,
                    isBilingualMode: store.isBilingualMode,
                    showBilingualToggle: TranslationService.shared.isFeatureAvailable,
                    onAdjustFontSize: { delta in
                        store.adjustFontSize(delta: delta)
                    },
                    onCommitFontSizeSlider: {
                        store.persist()
                    },
                    onSelectFont: { choice in
                        store.selectFont(choice)
                    },
                    onToggleBilingual: {
                        store.toggleBilingual()
                        if store.isBilingualMode {
                            previewMode = .bilingual
                        } else if previewMode == .bilingual {
                            previewMode = .translated
                        }
                    },
                    onChanged: { _ in
                        store.persist()
                    }
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: UIDevice.current.isPadOrMac ? 760 : .infinity)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(model.l10n("novel_reading_settings", fallback: "小说阅读设置"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings-page-novel_reader")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(novelSettingsL10n("novel_reset_defaults", fallback: "恢复默认")) {
                    store.resetTypographyDefaults()
                }
                .font(.system(size: 14, weight: .medium))
            }
        }
        .onAppear {
            store.syncFromSettings()
            fontManager.refreshInstalledChoices()
            fontManager.reactivatePersistedFontsIfNeeded()
            if store.isBilingualMode {
                previewMode = .bilingual
            } else if TranslationService.shared.canTranslate {
                previewMode = .translated
            } else {
                previewMode = .original
            }
        }
        .onChange(of: store.isBilingualMode) { _, bilingual in
            if bilingual {
                previewMode = .bilingual
            } else if previewMode == .bilingual {
                previewMode = .translated
            }
        }
        .onChange(of: store.readingMode) { _, _ in
            resetPreviewTurnState()
            previewPageIndex = 0
        }
        .onChange(of: store.pageTurnStyle) { _, _ in
            resetPreviewTurnState()
        }
    }

    private var previewCard: some View {
        let theme = store.readerTheme
        let headerTitle = previewMode == .original
            ? AlicePreviewContent.originalTitle
            : AlicePreviewContent.translatedTitle

        return VStack(spacing: 0) {
            // Subtle reader preview chrome bar
            HStack(spacing: 8) {
                Text(headerTitle)
                    .font(NovelTypography.swiftUIFont(size: 11.5, family: store.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.85))
                    .lineLimit(1)

                Spacer(minLength: 8)

                // Single-layer Liquid Glass Original / Translated / Bilingual switcher for live preview inspection only
                LiquidGlassSegmentedBar(
                    titles: NovelPreviewDisplayMode.allCases.map(\.title),
                    selectedIndex: Binding<Int>(
                        get: { previewMode.rawValue },
                        set: { idx in
                            guard let mode = NovelPreviewDisplayMode(rawValue: idx) else { return }
                            previewMode = mode
                        }
                    ),
                    height: 28,
                    apportionsByContent: false,
                    horizontalItemPadding: 8,
                    fontSize: 11.5
                )
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: 28)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 6)

            // Live reader body surface
            GeometryReader { geo in
                let size = geo.size
                let isTwoCol = previewTwoColumn(for: size.width)
                if store.isPagedMode {
                    pagedPreviewBody(size: size, isTwoColumn: isTwoCol, theme: theme)
                } else {
                    scrollPreviewBody(theme: theme)
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                if abs(newWidth - previewViewportWidth) > 1 {
                    previewViewportWidth = newWidth
                }
            }
            .clipped()

            // Minimal reader footer bar
            let effectiveWidth = previewViewportWidth > 0
                ? previewViewportWidth
                : (UIDevice.current.isPadOrMac ? 600 : 350)
            let footerTwoCol = previewTwoColumn(for: effectiveWidth)
            let footerStart = footerTwoCol ? (previewPageIndex - (previewPageIndex % 2)) : previewPageIndex
            let footerLabel: String = {
                if !store.isPagedMode {
                    return novelSettingsL10n("novel_preview_scroll_mode", fallback: "上下滚动模式")
                }
                if footerTwoCol && (footerStart + 1) < previewTotalPages {
                    return String(
                        format: novelSettingsL10n("novel_preview_page_range_format", fallback: "第 %d–%d / %d 页 · %@"),
                        footerStart + 1,
                        footerStart + 2,
                        previewTotalPages,
                        store.pageTurnStyle.title
                    )
                }
                return String(
                    format: novelSettingsL10n("novel_preview_page_single_format", fallback: "第 %d / %d 页 · %@"),
                    footerStart + 1,
                    previewTotalPages,
                    store.pageTurnStyle.title
                )
            }()
            HStack(spacing: 8) {
                Text(footerLabel)
                .font(NovelTypography.swiftUIFont(size: 11, family: store.fontFamily, bold: false))
                .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                .lineLimit(1)

                Spacer(minLength: 8)

                if store.showImmersiveStatusBar {
                    NovelImmersiveStatusInfoView(
                        fontFamily: store.fontFamily,
                        textColor: theme.secondaryTextColor.opacity(0.75)
                    )
                } else {
                    Text(
                        store.isPagedMode
                            ? novelSettingsL10n("novel_preview_paged_hint", fallback: "轻点或左右滑动试翻")
                            : novelSettingsL10n("novel_preview_scroll_hint", fallback: "可上下滑动预览排版")
                    )
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.secondaryTextColor.opacity(0.65))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
        .background(theme.backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    effectivePreviewDark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                    lineWidth: 0.75
                )
        )
        .shadow(color: Color.black.opacity(effectivePreviewDark ? 0.25 : 0.06), radius: 10, y: 3)
        .environment(\.colorScheme, effectivePreviewDark ? .dark : .light)
    }

    private func previewHorizontalPadding(isTwoColumn: Bool) -> CGFloat {
        let base = store.marginPreset.horizontalPadding(isPadOrMac: false)
        return isTwoColumn ? max(12, base * 0.72) : max(12, base * 0.85)
    }

    private func scrollPreviewBody(theme: NovelReaderTheme) -> some View {
        let hPad = previewHorizontalPadding(isTwoColumn: false)
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: max(4, CGFloat(store.paragraphSpacing))) {
                previewChapterHeading(theme: theme)
                ForEach(AlicePreviewContent.paragraphs) { para in
                    previewParagraphView(para, theme: theme)
                }
            }
            .padding(.horizontal, hPad)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func previewCurlContentVersion(theme: NovelReaderTheme) -> Int {
        var hasher = Hasher()
        hasher.combine(previewMode.rawValue)
        hasher.combine(store.fontSize)
        hasher.combine(store.lineSpacing)
        hasher.combine(store.paragraphSpacing)
        hasher.combine(store.fontFamily)
        hasher.combine(store.marginPreset.rawValue)
        hasher.combine(store.isBoldText)
        hasher.combine(store.isJustifiedText)
        hasher.combine(store.firstLineIndent)
        hasher.combine(theme.rawValue)
        hasher.combine(effectivePreviewDark)
        hasher.combine(fontManager.fontRevision)
        return hasher.finalize()
    }

    @ViewBuilder
    private func pagedPreviewBody(size: CGSize, isTwoColumn: Bool, theme: NovelReaderTheme) -> some View {
        let w = max(size.width, 1)
        let step = isTwoColumn ? 2 : 1
        let prevIdx = max(0, previewPageIndex - step)
        let nextIdx = previewPageIndex + step
        let canPrev = previewPageIndex > 0
        let canNext = nextIdx < previewTotalPages

        if store.pageTurnStyle == .curl {
            let version = previewCurlContentVersion(theme: theme)
            NovelPageCurlView(
                currentPageIndex: previewPageIndex,
                totalPages: previewTotalPages,
                isTwoColumn: isTwoColumn,
                theme: theme,
                contentVersion: version,
                turnRequest: curlTurnRequest,
                allowsTapZones: true,
                leftTapRatio: 0.32,
                rightTapRatio: 0.68,
                onCommitPageIndex: { idx in
                    previewPageIndex = idx
                },
                onCenterTap: {
                    // Tapping center in preview advances or cycles cleanly so users can preview curl with one tap
                    if previewPageIndex + step < previewTotalPages {
                        curlTurnRequest = NovelCurlTurnRequest(token: curlTurnRequest.token &+ 1, direction: 1)
                    } else if previewPageIndex > 0 {
                        curlTurnRequest = NovelCurlTurnRequest(token: curlTurnRequest.token &+ 1, direction: -1)
                    }
                },
                pageBuilder: { slotIdx in
                    previewSingleSlotPage(slotIndex: slotIdx, isTwoColumn: isTwoColumn, theme: theme)
                }
            )
            .id(isTwoColumn)
            .frame(width: size.width, height: size.height)
        } else {
            let p = previewTurnProgress
            ZStack {
                switch store.pageTurnStyle {
                case .cover:
                    if canNext {
                        let f = p < 0 ? min(1, -p) : 0
                        previewSpreadPage(startIndex: nextIdx, isTwoColumn: isTwoColumn, theme: theme)
                            .frame(width: size.width, height: size.height)
                            .background(theme.backgroundColor)
                            .overlay(
                                Color.black.opacity(p < 0 ? (1.0 - Double(f)) * (effectivePreviewDark ? 0.20 : 0.09) : 0)
                                    .allowsHitTesting(false)
                            )
                            .zIndex(0)
                    }

                    previewSpreadPage(startIndex: previewPageIndex, isTwoColumn: isTwoColumn, theme: theme)
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                        .overlay(
                            Color.black.opacity(p > 0 && canPrev ? Double(min(1, p)) * (effectivePreviewDark ? 0.20 : 0.09) : 0)
                                .allowsHitTesting(false)
                        )
                        .overlay(alignment: .trailing) {
                            if p < 0 && canNext {
                                NovelPageEdgeShadow(
                                    progress: min(1, -p),
                                    width: 22,
                                    isDarkTheme: effectivePreviewDark,
                                    isCoverStyle: true
                                )
                                .offset(x: 22)
                            }
                        }
                        .offset(x: (p < 0 || !canPrev) ? p * w : 0)
                        .zIndex(1)

                    if canPrev {
                        let b = p > 0 ? min(1, p) : 0
                        previewSpreadPage(startIndex: prevIdx, isTwoColumn: isTwoColumn, theme: theme)
                            .frame(width: size.width, height: size.height)
                            .background(theme.backgroundColor)
                            .overlay(alignment: .trailing) {
                                if p > 0 {
                                    NovelPageEdgeShadow(
                                        progress: b,
                                        width: 22,
                                        isDarkTheme: effectivePreviewDark,
                                        isCoverStyle: true
                                    )
                                    .offset(x: 22)
                                }
                            }
                            .offset(x: p > 0 ? (-1.0 + b) * w : -w)
                            .zIndex(2)
                    }

                case .slide:
                    if canPrev {
                        previewSpreadPage(startIndex: prevIdx, isTwoColumn: isTwoColumn, theme: theme)
                            .frame(width: size.width, height: size.height)
                            .background(theme.backgroundColor)
                            .overlay(alignment: .trailing) {
                                if p > 0 {
                                    NovelPageEdgeShadow(
                                        progress: min(1, p),
                                        width: 14,
                                        isDarkTheme: effectivePreviewDark,
                                        isCoverStyle: false
                                    )
                                    .offset(x: 14)
                                }
                            }
                            .offset(x: (-1.0 + p) * w)
                    }

                    previewSpreadPage(startIndex: previewPageIndex, isTwoColumn: isTwoColumn, theme: theme)
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                        .overlay(alignment: .trailing) {
                            if p < 0 && canNext {
                                NovelPageEdgeShadow(
                                    progress: min(1, -p),
                                    width: 14,
                                    isDarkTheme: effectivePreviewDark,
                                    isCoverStyle: false
                                )
                                .offset(x: 14)
                            }
                        }
                        .offset(x: p * w)
                        .zIndex(1)

                    if canNext {
                        previewSpreadPage(startIndex: nextIdx, isTwoColumn: isTwoColumn, theme: theme)
                            .frame(width: size.width, height: size.height)
                            .background(theme.backgroundColor)
                            .offset(x: (1.0 + p) * w)
                    }

                case .fade:
                    let validFade = (p < 0 && canNext) || (p > 0 && canPrev)
                    if canPrev {
                        previewSpreadPage(startIndex: prevIdx, isTwoColumn: isTwoColumn, theme: theme)
                            .frame(width: size.width, height: size.height)
                            .background(theme.backgroundColor)
                            .modifier(NovelFadePhaseModifier(progress: p > 0 ? min(1, p) : 0, isIncoming: true))
                            .allowsHitTesting(false)
                    }
                    if canNext {
                        previewSpreadPage(startIndex: nextIdx, isTwoColumn: isTwoColumn, theme: theme)
                            .frame(width: size.width, height: size.height)
                            .background(theme.backgroundColor)
                            .modifier(NovelFadePhaseModifier(progress: p < 0 ? min(1, -p) : 0, isIncoming: true))
                            .allowsHitTesting(false)
                    }
                    previewSpreadPage(startIndex: previewPageIndex, isTwoColumn: isTwoColumn, theme: theme)
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                        .modifier(NovelFadePhaseModifier(progress: validFade ? min(1, abs(p)) : 0, isIncoming: false))
                        .offset(x: validFade ? 0 : p * 18)

                case .none, .curl:
                    previewSpreadPage(startIndex: previewPageIndex, isTwoColumn: isTwoColumn, theme: theme)
                        .frame(width: size.width, height: size.height)
                        .background(theme.backgroundColor)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { loc in
                let ratio = loc.x / w
                if ratio < 0.36 {
                    triggerPreviewTurn(direction: -1, width: w)
                } else {
                    if canNext {
                        triggerPreviewTurn(direction: 1, width: w)
                    } else if canPrev {
                        triggerPreviewTurn(direction: -1, width: w)
                    }
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .local)
                    .updating($isPreviewDragGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { value in
                        if inFlightPreviewDirection != 0 {
                            flushPreviewInFlight(width: w)
                        }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        if !isDraggingPreview {
                            guard abs(dx) > abs(dy) * 1.1, abs(dx) > 6 else { return }
                            isDraggingPreview = true
                        }
                        if (dx > 0 && !canPrev) || (dx < 0 && !canNext) {
                            previewTurnProgress = NovelPageTurnTiming.rubberBandProgress(dx: dx, pageWidth: w)
                        } else if store.pageTurnStyle == .none {
                            previewTurnProgress = 0
                        } else if store.pageTurnStyle == .fade {
                            previewTurnProgress = max(-1, min(1, dx / (w * 0.50)))
                        } else {
                            previewTurnProgress = max(-1, min(1, dx / w))
                        }
                    }
                    .onEnded { value in
                        guard isDraggingPreview else { return }
                        isDraggingPreview = false
                        let dx = value.translation.width
                        let vx = value.velocity.width
                        let decision = NovelPageTurnTiming.evaluateDragCommit(
                            dx: dx,
                            velocityX: vx,
                            pageWidth: w,
                            canGoNext: canNext,
                            canGoPrev: canPrev
                        )
                        if decision != 0 {
                            triggerPreviewTurn(direction: decision, width: w, velocityX: vx, fromDrag: true)
                        } else {
                            withAnimation(NovelPageTurnTiming.snapBackAnimation(currentProgress: previewTurnProgress)) {
                                previewTurnProgress = 0
                            }
                        }
                    }
            )
            .onChange(of: isPreviewDragGestureActive) { _, active in
                if !active && isDraggingPreview {
                    isDraggingPreview = false
                    if inFlightPreviewDirection == 0 && abs(previewTurnProgress) > 0.001 {
                        withAnimation(NovelPageTurnTiming.snapBackAnimation(currentProgress: previewTurnProgress)) {
                            previewTurnProgress = 0
                        }
                    }
                }
            }
        }
    }

    private func previewSpreadPage(startIndex: Int, isTwoColumn: Bool, theme: NovelReaderTheme) -> some View {
        let hPad = previewHorizontalPadding(isTwoColumn: isTwoColumn)
        return Group {
            if isTwoColumn {
                HStack(alignment: .top, spacing: 0) {
                    previewSingleColumnContent(pageIndex: startIndex, theme: theme)
                        .padding(.leading, hPad)
                        .padding(.trailing, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                    Rectangle()
                        .fill(theme.secondaryTextColor.opacity(0.18))
                        .frame(width: 0.75)
                        .padding(.vertical, 6)

                    previewSingleColumnContent(pageIndex: startIndex + 1, theme: theme)
                        .padding(.leading, 14)
                        .padding(.trailing, hPad)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                previewSingleColumnContent(pageIndex: startIndex, theme: theme)
                    .padding(.horizontal, hPad)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(.vertical, 4)
    }

    private func previewSingleSlotPage(slotIndex: Int, isTwoColumn: Bool, theme: NovelReaderTheme) -> some View {
        let hPad = previewHorizontalPadding(isTwoColumn: isTwoColumn)
        let isLeftHalf = isTwoColumn && (slotIndex % 2 == 0)
        let isRightHalf = isTwoColumn && (slotIndex % 2 == 1)
        return previewSingleColumnContent(pageIndex: slotIndex, theme: theme)
            .padding(.leading, isRightHalf ? 14 : hPad)
            .padding(.trailing, isLeftHalf ? 14 : hPad)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.backgroundColor)
            .overlay(alignment: .leading) {
                if isRightHalf {
                    Rectangle()
                        .fill(theme.secondaryTextColor.opacity(0.18))
                        .frame(width: 0.75)
                        .padding(.vertical, 6)
                }
            }
    }

    @ViewBuilder
    private func previewSingleColumnContent(pageIndex: Int, theme: NovelReaderTheme) -> some View {
        if AlicePreviewContent.paragraphs.indices.contains(pageIndex) {
            VStack(alignment: .leading, spacing: max(4, CGFloat(store.paragraphSpacing))) {
                if pageIndex == 0 {
                    previewChapterHeading(theme: theme)
                }
                previewParagraphView(AlicePreviewContent.paragraphs[pageIndex], theme: theme)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        } else {
            VStack {
                Spacer()
                Text(novelSettingsL10n("novel_preview_sample_end", fallback: "—— 示例终 ——"))
                    .font(NovelTypography.swiftUIFont(size: 12, family: store.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor.opacity(0.7))
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func previewChapterHeading(theme: NovelReaderTheme) -> some View {
        let headingSize = min(22, store.fontSize + 2.5)
        let primaryTitle = previewMode == .original
            ? AlicePreviewContent.originalChapter
            : AlicePreviewContent.translatedChapter
        return VStack(alignment: .leading, spacing: 3) {
            Text(primaryTitle)
                .font(NovelTypography.swiftUIFont(size: headingSize, family: store.fontFamily, bold: true))
                .foregroundStyle(theme.primaryTextColor)
                .lineLimit(1)
            if previewMode == .bilingual {
                Text(AlicePreviewContent.originalChapter)
                    .font(NovelTypography.swiftUIFont(size: max(11, store.fontSize - 3), family: store.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor)
                    .lineLimit(1)
            }
            Rectangle()
                .fill(Color.accentColor.opacity(0.35))
                .frame(width: 34, height: 2)
                .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private func previewParagraphView(_ para: AlicePreviewParagraph, theme: NovelReaderTheme) -> some View {
        let _ = fontManager.fontRevision
        let extraLineSpacing = CGFloat(store.fontSize) * CGFloat(max(0.15, store.lineSpacing - 1.15))
        let bodyFont = NovelTypography.swiftUIFont(size: store.fontSize, family: store.fontFamily, bold: store.isBoldText)
        let paraSpacingCG = CGFloat(store.paragraphSpacing)

        switch previewMode {
        case .original:
            let hasRuby = para.parsedSegments.contains {
                if case .ruby = $0 { return true }
                return false
            }
            if hasRuby {
                let attributed = NovelTypography.buildAttributedProse(
                    segments: para.parsedSegments,
                    fontSize: store.fontSize,
                    lineSpacing: store.lineSpacing,
                    paragraphSpacing: paraSpacingCG,
                    fontFamily: store.fontFamily,
                    bold: store.isBoldText,
                    firstLineIndent: store.firstLineIndent,
                    justified: store.isJustifiedText,
                    textColor: theme.primaryUITextColor,
                    secondaryColor: theme.secondaryUITextColor
                )
                NovelTextKit2View(
                    contentKey: "alice-preview-ruby-\(para.id)-\(store.fontSize)-\(store.lineSpacing)-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isBoldText)-\(store.isJustifiedText)-\(store.firstLineIndent)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(attributed.string))",
                    attributedText: attributed
                ) { _ in }
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let formatted = NovelTypography.formatProse(para.originalPlain, firstLineIndent: store.firstLineIndent)
                if store.isJustifiedText {
                    let attributed = NovelTypography.buildPlainAttributedProse(
                        text: formatted,
                        fontSize: store.fontSize,
                        lineSpacing: store.lineSpacing,
                        paragraphSpacing: paraSpacingCG,
                        fontFamily: store.fontFamily,
                        bold: store.isBoldText,
                        justified: true,
                        textColor: theme.primaryUITextColor
                    )
                    NovelTextKit2View(
                        contentKey: "alice-preview-orig-\(para.id)-\(store.fontSize)-\(store.lineSpacing)-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isBoldText)-\(store.isJustifiedText)-\(store.firstLineIndent)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(formatted))",
                        attributedText: attributed
                    ) { _ in }
                        .allowsHitTesting(false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(formatted)
                        .font(bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .lineSpacing(extraLineSpacing)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

        case .translated:
            let formatted = NovelTypography.formatProse(para.translated, firstLineIndent: store.firstLineIndent)
            if store.isJustifiedText {
                let attributed = NovelTypography.buildPlainAttributedProse(
                    text: formatted,
                    fontSize: store.fontSize,
                    lineSpacing: store.lineSpacing,
                    paragraphSpacing: paraSpacingCG,
                    fontFamily: store.fontFamily,
                    bold: store.isBoldText,
                    justified: true,
                    textColor: theme.primaryUITextColor
                )
                NovelTextKit2View(
                    contentKey: "alice-preview-trans-\(para.id)-\(store.fontSize)-\(store.lineSpacing)-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isBoldText)-\(store.isJustifiedText)-\(store.firstLineIndent)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(formatted))",
                    attributedText: attributed
                ) { _ in }
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(formatted)
                    .font(bodyFont)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineSpacing(extraLineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

        case .bilingual:
            let origSize = max(12.0, store.fontSize - 2.0)
            let origFont = NovelTypography.swiftUIFont(size: origSize, family: store.fontFamily, bold: false)
            let origLineSpacing = CGFloat(origSize) * CGFloat(max(0.12, store.lineSpacing - 1.2))
            let formattedTranslated = NovelTypography.formatProse(para.translated, firstLineIndent: store.firstLineIndent)
            let formattedOriginal = NovelTypography.formatProse(para.originalPlain, firstLineIndent: false)
            VStack(alignment: .leading, spacing: 5) {
                if store.isJustifiedText {
                    let translatedAttr = NovelTypography.buildPlainAttributedProse(
                        text: formattedTranslated,
                        fontSize: store.fontSize,
                        lineSpacing: store.lineSpacing,
                        paragraphSpacing: paraSpacingCG,
                        fontFamily: store.fontFamily,
                        bold: store.isBoldText,
                        justified: true,
                        textColor: theme.primaryUITextColor
                    )
                    NovelTextKit2View(
                        contentKey: "alice-preview-bi-tr-\(para.id)-\(store.fontSize)-\(store.lineSpacing)-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isBoldText)-\(store.isJustifiedText)-\(store.firstLineIndent)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(formattedTranslated))",
                        attributedText: translatedAttr
                    ) { _ in }
                        .allowsHitTesting(false)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    let originalAttr = NovelTypography.buildPlainAttributedProse(
                        text: formattedOriginal,
                        fontSize: origSize,
                        lineSpacing: store.lineSpacing,
                        extraLineSpacingOverride: origLineSpacing,
                        paragraphSpacing: paraSpacingCG,
                        fontFamily: store.fontFamily,
                        bold: false,
                        justified: true,
                        textColor: theme.secondaryUITextColor
                    )
                    NovelTextKit2View(
                        contentKey: "alice-preview-bi-orig-\(para.id)-\(origSize)-\(store.lineSpacing)-\(Int(origLineSpacing * 10))-\(store.paragraphSpacing)-\(store.fontFamily)-\(store.isJustifiedText)-\(theme.rawValue)-\(effectivePreviewDark ? 1 : 0)-\(fontManager.fontRevision)-\(NovelTypography.stableTextFingerprint(formattedOriginal))",
                        attributedText: originalAttr
                    ) { _ in }
                        .allowsHitTesting(false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(theme.secondaryTextColor.opacity(0.28))
                                .frame(width: 2)
                                .padding(.vertical, 2)
                        }
                } else {
                    Text(formattedTranslated)
                        .font(bodyFont)
                        .foregroundStyle(theme.primaryTextColor)
                        .lineSpacing(extraLineSpacing)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(formattedOriginal)
                        .font(origFont)
                        .foregroundStyle(theme.secondaryTextColor)
                        .lineSpacing(origLineSpacing)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(theme.secondaryTextColor.opacity(0.28))
                                .frame(width: 2)
                                .padding(.vertical, 2)
                        }
                }
            }
        }
    }
}

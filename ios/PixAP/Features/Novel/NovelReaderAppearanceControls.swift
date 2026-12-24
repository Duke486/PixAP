import CoreText
import PixAPCore
import SwiftUI
import UIKit

func novelSettingsL10n(_ key: String, fallback: String) -> String {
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
    let bilingualAutoSplitLong: Bool

    let onAdjustFontSize: (Double) -> Void
    let onCommitFontSizeSlider: () -> Void
    let onSelectFont: (NovelFontChoice) -> Void
    let onToggleBilingual: () -> Void
    let onToggleBilingualAutoSplitLong: () -> Void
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
            // 用户决策：阅读器字体下载使用确定进度环形指示与内联进度条/百分比反馈，支持停滞提示、取消与失败重试提示。
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    ForEach(NovelFontChoice.allCases) { choice in
                        fontChoiceButton(choice)
                    }
                }

                let activeDownloads = NovelFontChoice.allCases.compactMap { choice -> (NovelFontChoice, Double)? in
                    guard let progress = fontManager.downloadingProgress[choice] else { return nil }
                    return (choice, progress)
                }
                if let active = activeDownloads.first {
                    let isStalled = fontManager.isStalled(active.0)
                    let pct = Int((min(max(active.1, 0.01), 0.99) * 100).rounded())
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(
                                isStalled
                                    ? String(
                                        format: novelSettingsL10n(
                                            "novel_font_download_stalled_format",
                                            fallback: "「%@」连接缓慢，正在等待系统响应…"
                                        ),
                                        active.0.title
                                    )
                                    : String(
                                        format: novelSettingsL10n(
                                            "novel_font_downloading_progress_format",
                                            fallback: "正在下载「%@」字体… %d%%"
                                        ),
                                        active.0.title,
                                        pct
                                    )
                            )
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(isStalled ? Color.orange : Color.secondary)
                            .lineLimit(2)

                            Spacer(minLength: 6)

                            Button(novelSettingsL10n("cancel", fallback: "取消")) {
                                PixAPHaptics.selection()
                                fontManager.cancelDownload(active.0)
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .buttonStyle(.borderless)
                        }

                        ProgressView(value: min(max(active.1, 0.02), 1.0))
                            .progressViewStyle(.linear)
                            .tint(isStalled ? .orange : .accentColor)
                    }
                    .padding(.horizontal, 2)
                } else if let errorMsg = fontManager.lastDownloadErrorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text(errorMsg)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 2)
                } else {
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
                            Text(novelSettingsL10n("novel_page_turn_tap_hint", fallback: "轻点切换并预览翻页效果"))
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

                        toggleChip(title: novelSettingsL10n("novel_keep_screen_awake", fallback: "屏幕常亮"), icon: "sun.max.trianglebadge.exclamationmark", isOn: keepScreenAwake) {
                            keepScreenAwake.toggle(); PixAPHaptics.selection(); onChanged(false)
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

                    if showBilingualToggle && isBilingualMode {
                        toggleChip(
                            title: novelSettingsL10n("novel_bilingual_auto_split_long", fallback: "双语自动拆解长段落"),
                            icon: "text.alignleft",
                            isOn: bilingualAutoSplitLong
                        ) {
                            onToggleBilingualAutoSplitLong()
                        }
                        .accessibilityIdentifier("novel-reader-bilingual-auto-split-toggle")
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

    @ViewBuilder
    private func fontChoiceButton(_ choice: NovelFontChoice) -> some View {
        let selected = fontFamily == choice.rawValue
        let installed = fontManager.isInstalled(choice)
        let reactivating = fontManager.isReactivating(choice)
        let dlProgress = fontManager.downloadingProgress[choice]
        let isStalled = fontManager.isStalled(choice)
        let percentText: String? = dlProgress.map { progress in
            let clamped = min(max(progress, 0.01), 0.99)
            return "\(Int((clamped * 100).rounded()))%"
        }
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
                        .lineLimit(1)
                        .frame(height: 24)
                        .foregroundStyle(selected ? Color.accentColor : .primary)
                    if let percentText {
                        Text(percentText)
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .frame(height: 14)
                            .foregroundStyle(isStalled ? Color.orange : Color.accentColor)
                    } else {
                        Text(choice.title)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(height: 14)
                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                    }
                }
                // 用户决策：固定各字体选项卡片高度（58pt）与字形行高，避免不同 CJK 字体固有行高差异导致按钮大小不一。
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .background(
                    selected ? Color.accentColor.opacity(0.13) : Color(uiColor: .tertiarySystemFill),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                )

                if let progress = dlProgress {
                    NovelFontDownloadRing(progress: progress, isStalled: isStalled)
                        .frame(width: 14, height: 14)
                        .padding(5)
                } else if !installed && !reactivating && ProcessInfo.processInfo.environment["PIXAP_DEMO_HIDE_FONT_CLOUDS"] != "1" {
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

private struct NovelFontDownloadRing: View {
    let progress: Double
    let isStalled: Bool

    var body: some View {
        let clamped = min(max(progress, 0.04), 1.0)
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.16), lineWidth: 2)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    isStalled ? Color.orange : Color.accentColor,
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.2), value: clamped)
        }
        .accessibilityHidden(true)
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
    @Published var bilingualAutoSplitLongParagraphs: Bool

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
        self.bilingualAutoSplitLongParagraphs = s.novelBilingualAutoSplitLongParagraphs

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
        if bilingualAutoSplitLongParagraphs != s.novelBilingualAutoSplitLongParagraphs {
            bilingualAutoSplitLongParagraphs = s.novelBilingualAutoSplitLongParagraphs
        }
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
        s.novelBilingualAutoSplitLongParagraphs = bilingualAutoSplitLongParagraphs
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
        if mgr.isInstalled(choice) {
            mgr.clearDownloadError()
            fontFamily = choice.rawValue
            PixAPHaptics.selection()
            persist()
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

    func toggleBilingualAutoSplitLongParagraphs() {
        PixAPHaptics.selection()
        bilingualAutoSplitLongParagraphs.toggle()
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

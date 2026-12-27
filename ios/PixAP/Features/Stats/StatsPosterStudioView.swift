import Photos
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Poster Layout & Aesthetic Theme Definitions

// 用户决策：海报支持「完整长图 / 3:4 精简卡片」双版式、6 套精选配色（极简浅色 / OLED 极夜 / 主题流光 / 樱花粉 / 男娘蓝粉 / 森屿青岚），Logo 严格跟随海报深浅色主题渲染，并提供「隐藏限制级 / 隐藏昵称」一键开关。
enum StatsPosterLayoutKind: Int, CaseIterable, Identifiable {
    case longEditorial = 0
    case compactCard = 1

    var id: Int { rawValue }
}

enum StatsPosterTheme: Int, CaseIterable, Identifiable {
    case minimalLight = 0
    case oledDark = 1
    case themeGlow = 2
    case sakuraPink = 3
    case pastelBluePink = 4
    case mintBreeze = 5

    var id: Int { rawValue }

    var isDark: Bool {
        switch self {
        case .oledDark, .themeGlow:
            return true
        case .minimalLight, .sakuraPink, .pastelBluePink, .mintBreeze:
            return false
        }
    }

    var effectiveColorScheme: ColorScheme {
        isDark ? .dark : .light
    }

    static func demoOverrideTheme() -> StatsPosterTheme? {
        #if targetEnvironment(simulator)
        guard PixAPRuntime.shared.isDemoMode,
              let raw = ProcessInfo.processInfo.environment["PIXAP_DEMO_POSTER_THEME"]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() else {
            return nil
        }
        switch raw {
        case "light": return .minimalLight
        case "oled", "dark": return .oledDark
        case "glow": return .themeGlow
        case "sakura", "pink": return .sakuraPink
        case "bluepink", "pastel": return .pastelBluePink
        case "mint": return .mintBreeze
        default: return nil
        }
        #else
        return nil
        #endif
    }
}

// MARK: - Poster Studio Sheet

struct StatsPosterStudioView: View {
    @ObservedObject var viewModel: StatsViewModel
    let initialScope: StatsTimeScope
    let onDismiss: () -> Void

    private enum ExportAction {
        case save
        case share
    }

    @State private var layoutKindIndex: Int = 0
    @State private var theme: StatsPosterTheme
    @State private var hideR18: Bool
    @State private var hideAccountName: Bool = false
    @State private var activeExportAction: ExportAction?
    @State private var cachedSnapshot: StatsSnapshot?
    @State private var isLoadingSnapshot: Bool = false

    private var isExporting: Bool {
        activeExportAction != nil
    }

    private var hasExportableData: Bool {
        guard let snap = cachedSnapshot else { return false }
        return !snap.isEmptyInScope
    }

    private static let exportCanvasWidth: CGFloat = 390
    @State private var canvasMeasuredHeight: CGFloat = 0

    private var layoutKind: StatsPosterLayoutKind {
        StatsPosterLayoutKind(rawValue: layoutKindIndex) ?? .longEditorial
    }

    private var language: AppLanguage { viewModel.language }

    func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    init(viewModel: StatsViewModel, initialScope: StatsTimeScope, onDismiss: @escaping () -> Void) {
        self.viewModel = viewModel
        self.initialScope = initialScope
        self.onDismiss = onDismiss
        _theme = State(initialValue: StatsPosterTheme.demoOverrideTheme() ?? .minimalLight)
        _hideR18 = State(initialValue: true)
        let reusableInitial: StatsSnapshot? = {
            guard viewModel.lockState == .unlocked,
                  let existing = viewModel.snapshot,
                  existing.scope == initialScope,
                  existing.hideR18 == true else {
                return nil
            }
            return existing
        }()
        _cachedSnapshot = State(initialValue: reusableInitial)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Single-layer Liquid Glass layout selector
                LiquidGlassSegmentedBar(
                    titles: [
                        l10n("stats_poster_layout_long", "完整长图"),
                        l10n("stats_poster_layout_card", "精简卡片"),
                    ],
                    selectedIndex: $layoutKindIndex,
                    height: 38,
                    apportionsByContent: false,
                    fillsProposedWidth: true,
                    selectionAnimation: .spring(duration: 0.30, bounce: 0.08)
                )
                .frame(maxWidth: 320)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 12)

                // Live WYSIWYG Poster Preview Stage (always laid out at 390pt export width, scaled proportionally)
                GeometryReader { geo in
                    let availableWidth = max(260, geo.size.width - 32)
                    let scale = min(1.0, availableWidth / Self.exportCanvasWidth)
                    let displayWidth = Self.exportCanvasWidth * scale
                    ScrollView(showsIndicators: false) {
                        if let snap = cachedSnapshot {
                            if snap.isEmptyInScope {
                                emptyPosterPlaceholder
                                    .frame(maxWidth: Self.exportCanvasWidth)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 24)
                                    .frame(maxWidth: .infinity, minHeight: max(260, geo.size.height - 16))
                            } else {
                                posterCanvas(snapshot: snap, width: Self.exportCanvasWidth)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .onGeometryChange(for: CGFloat.self) { proxy in
                                        proxy.size.height
                                    } action: { _, newHeight in
                                        if abs(canvasMeasuredHeight - newHeight) > 0.5 {
                                            canvasMeasuredHeight = newHeight
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                    .scaleEffect(scale, anchor: .top)
                                    .frame(
                                        width: displayWidth,
                                        height: canvasMeasuredHeight > 0 ? canvasMeasuredHeight * scale : nil,
                                        alignment: .top
                                    )
                                    .shadow(color: .black.opacity(0.22), radius: 22, y: 10)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity)
                            }
                        } else {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: max(240, geo.size.height - 16))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom Craft Control Dock
                controlDock
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(l10n("stats_poster_studio_title", "分享海报"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("close", "关闭")) {
                        onDismiss()
                    }
                }
            }
        }
        .task(id: hideR18) {
            await loadSnapshot(hideR18: hideR18)
        }
        .accessibilityIdentifier("stats-poster-studio")
    }

    @MainActor
    private func loadSnapshot(hideR18 targetHideR18: Bool) async {
        guard viewModel.lockState == .unlocked else {
            cachedSnapshot = nil
            isLoadingSnapshot = false
            return
        }
        let accountKey = viewModel.accountKey
        let anchorDate = viewModel.anchorDate
        let targetScope = initialScope

        if let existing = viewModel.snapshot,
           existing.accountKey == accountKey,
           existing.scope == targetScope,
           existing.anchorDate == anchorDate,
           existing.hideR18 == targetHideR18 {
            cachedSnapshot = existing
            isLoadingSnapshot = false
            return
        }

        isLoadingSnapshot = true
        let runtime = PixAPRuntime.shared
        let useMock = runtime.settings.debugMockBrowsingStatsEnabled
        let store = runtime.activeStatsDisplayStore

        let loaded: StatsSnapshot? = await Task.detached(priority: .userInitiated) {
            if useMock {
                store.seedDemoStatsIfNeeded(targetAccountKey: accountKey)
            }
            return try? store.buildSnapshot(
                accountKey: accountKey,
                scope: targetScope,
                anchorDate: anchorDate,
                hideR18: targetHideR18
            )
        }.value

        guard !Task.isCancelled else { return }
        isLoadingSnapshot = false
        guard viewModel.lockState == .unlocked else {
            cachedSnapshot = nil
            return
        }
        if let loaded {
            cachedSnapshot = loaded
        } else if let fallback = viewModel.snapshot,
                  fallback.accountKey == accountKey,
                  fallback.scope == targetScope,
                  fallback.hideR18 == targetHideR18 {
            cachedSnapshot = fallback
        }
    }

    private var controlDock: some View {
        VStack(spacing: 12) {
            // 6 curated Apple-grade & pastel themes in a smooth horizontal Liquid Glass strip
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(StatsPosterTheme.allCases) { item in
                            themeButton(item)
                                .id(item)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 2)
                }
                .onAppear {
                    proxy.scrollTo(theme, anchor: .center)
                }
                .onChange(of: theme) { _, next in
                    withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
                        proxy.scrollTo(next, anchor: .center)
                    }
                }
            }

            // Privacy redaction toggles (Liquid Glass interactive capsules)
            HStack(spacing: 10) {
                privacyToggleChip(
                    title: l10n("stats_hide_r18_short", "隐藏限制级"),
                    symbol: "eye.slash",
                    isOn: $hideR18
                )
                privacyToggleChip(
                    title: l10n("stats_hide_account_name", "隐藏昵称"),
                    symbol: "person.fill.xmark",
                    isOn: $hideAccountName
                )
            }
            .padding(.horizontal, 18)

            // Save & Share actions (native Liquid Glass buttons)
            HStack(spacing: 12) {
                Button {
                    savePosterToPhotos()
                } label: {
                    HStack(spacing: 7) {
                        if activeExportAction == .save {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.down.to.line")
                                .font(.subheadline.weight(.semibold))
                        }
                        Text(l10n("stats_poster_save_photos", "保存到相册"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(isExporting || isLoadingSnapshot || !hasExportableData)
                .accessibilityIdentifier("stats-poster-save-button")

                Button {
                    sharePosterImage()
                } label: {
                    HStack(spacing: 7) {
                        if activeExportAction == .share {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                        }
                        Text(l10n("share", "分享"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(isExporting || isLoadingSnapshot || !hasExportableData)
                .accessibilityIdentifier("stats-poster-share-button")
            }
            .padding(.horizontal, 18)
        }
        .padding(.top, 12)
        .padding(.bottom, 16)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider().opacity(0.35)
        }
    }

    private func themeButton(_ item: StatsPosterTheme) -> some View {
        let selected = theme == item
        let (title, swatchA, swatchB): (String, Color, Color) = {
            switch item {
            case .minimalLight:
                return (l10n("stats_poster_theme_light", "极简浅色"), Color(white: 0.98), Color(white: 0.84))
            case .oledDark:
                return (l10n("stats_poster_theme_oled", "OLED 极夜"), Color.black, Color(white: 0.24))
            case .themeGlow:
                let accent = StatsPalette.accentFromSettings()
                return (l10n("stats_poster_theme_glow", "主题流光"), accent, Color(red: 0.14, green: 0.16, blue: 0.34))
            case .sakuraPink:
                return (l10n("stats_poster_theme_sakura", "樱花粉"), Color(red: 1.0, green: 0.87, blue: 0.92), Color(red: 0.95, green: 0.56, blue: 0.72))
            case .pastelBluePink:
                return (l10n("stats_poster_theme_blue_pink", "男娘蓝粉"), Color(red: 0.58, green: 0.84, blue: 1.0), Color(red: 1.0, green: 0.68, blue: 0.84))
            case .mintBreeze:
                return (l10n("stats_poster_theme_mint", "森屿青岚"), Color(red: 0.64, green: 0.94, blue: 0.86), Color(red: 0.54, green: 0.82, blue: 0.96))
            }
        }()

        return Button {
            PixAPHaptics.selection()
            withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
                theme = item
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(LinearGradient(colors: [swatchA, swatchB], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 15, height: 15)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.6))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selected ? Color.accentColor : .primary)
                    .lineLimit(1)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .glassEffect(
                selected ? .regular.tint(Color.accentColor.opacity(0.16)).interactive() : .regular.interactive(),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func privacyToggleChip(title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        Button {
            PixAPHaptics.selection()
            withAnimation(.spring(duration: 0.24, bounce: 0.08)) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isOn.wrappedValue ? Color.accentColor : .secondary)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .glassEffect(
                isOn.wrappedValue ? .regular.tint(Color.accentColor.opacity(0.14)).interactive() : .regular.interactive(),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }

    private var emptyPosterPlaceholder: some View {
        StatsCardContainer(padding: 26) {
            VStack(spacing: 12) {
                Image(systemName: hideR18 ? "eye.slash" : "photo.artframe")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(l10n("stats_period_empty", "该时间范围内暂无记录"))
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                if hideR18 {
                    Text(l10n("stats_poster_empty_r18_hint", "当前已隐藏限制级内容，关闭下方「隐藏限制级」后即可生成海报。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
        .accessibilityIdentifier("stats-poster-empty-hint")
    }

    @ViewBuilder
    private func posterCanvas(snapshot: StatsSnapshot, width: CGFloat = 390) -> some View {
        StatsPosterRenderableView(
            snapshot: snapshot,
            layoutKind: layoutKind,
            theme: theme,
            accountName: hideAccountName ? nil : viewModel.accountDisplayName,
            language: language,
            canvasWidth: width
        )
        .environment(\.colorScheme, theme.effectiveColorScheme)
    }

    @MainActor
    private func renderHighResPosterImage() -> UIImage? {
        guard let snap = cachedSnapshot, !snap.isEmptyInScope else { return nil }
        let view = StatsPosterRenderableView(
            snapshot: snap,
            layoutKind: layoutKind,
            theme: theme,
            accountName: hideAccountName ? nil : viewModel.accountDisplayName,
            language: language,
            canvasWidth: 390
        )
        .environment(\.colorScheme, theme.effectiveColorScheme)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 3.0
        renderer.isOpaque = true
        return renderer.uiImage
    }

    private func savePosterToPhotos() {
        guard !isExporting, hasExportableData else { return }
        activeExportAction = .save
        Task { @MainActor in
            // Yield one frame so SwiftUI presents the loading spinner before synchronous @3x rendering.
            await Task.yield()
            guard let image = renderHighResPosterImage() else {
                activeExportAction = nil; NativeHUD.showError(l10n("save_failed", "保存失败")); return
            }
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else {
                    Task { @MainActor in self.activeExportAction = nil; NativeHUD.showError(self.l10n("stats_photos_denied", "请在系统设置中允许访问相册")) }
                    return
                }
                PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.creationRequestForAsset(from: image) }) { success, error in
                    Task { @MainActor in
                        self.activeExportAction = nil
                        if success {
                            PixAPHaptics.notification(.success)
                            NativeHUD.showSuccess(self.l10n("stats_poster_saved", "海报已保存到相册"))
                        } else {
                            NativeHUD.showError(error?.localizedDescription ?? self.l10n("save_failed", "保存失败"))
                        }
                    }
                }
            }
        }
    }

    private func sharePosterImage() {
        guard !isExporting, hasExportableData else { return }
        activeExportAction = .share
        Task { @MainActor in
            await Task.yield()
            guard let image = renderHighResPosterImage() else {
                activeExportAction = nil
                NativeHUD.showError(l10n("save_failed", "保存失败"))
                return
            }
            // Write rendered poster to a temporary PNG file so the share sheet streams from disk
            // instead of pinning a full uncompressed @3x RGBA bitmap in RAM.
            let tempURL: URL? = await Task.detached(priority: .userInitiated) {
                guard let pngData = image.pngData() else { return nil }
                let fileName = "PixAP_Stats_\(UUID().uuidString.prefix(8)).png"
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
                do {
                    try pngData.write(to: url, options: [.atomic, .completeFileProtection])
                    return url
                } catch {
                    return nil
                }
            }.value

            activeExportAction = nil
            guard let tempURL else {
                NativeHUD.showError(l10n("save_failed", "保存失败"))
                return
            }
            guard let host = AppRootCoordinator.visibleViewController() else {
                try? FileManager.default.removeItem(at: tempURL)
                return
            }
            let activity = UIActivityViewController(activityItems: [tempURL], applicationActivities: nil)
            activity.completionWithItemsHandler = { _, _, _, _ in
                try? FileManager.default.removeItem(at: tempURL)
            }
            if let pop = activity.popoverPresentationController {
                pop.sourceView = host.view
                pop.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.maxY - 80, width: 1, height: 1)
                pop.permittedArrowDirections = []
            }
            host.present(activity, animated: true)
        }
    }
}

// MARK: - Editorial Renderable Poster Canvas (Rendered Live & via @3x ImageRenderer)

struct StatsPosterRenderableView: View {
    let snapshot: StatsSnapshot
    let layoutKind: StatsPosterLayoutKind
    let theme: StatsPosterTheme
    let accountName: String?
    let language: AppLanguage
    var canvasWidth: CGFloat = 390

    func l10n(_ key: String, _ fallback: String) -> String {
        StatsFormatters.l10n(key, language: language, fallback: fallback)
    }

    private var accent: Color { StatsPalette.accentFromSettings() }

    private var primaryText: Color {
        switch theme {
        case .minimalLight: return Color(red: 0.08, green: 0.08, blue: 0.10)
        case .oledDark, .themeGlow: return .white
        case .sakuraPink: return Color(red: 0.24, green: 0.10, blue: 0.16)
        case .pastelBluePink: return Color(red: 0.14, green: 0.15, blue: 0.26)
        case .mintBreeze: return Color(red: 0.08, green: 0.18, blue: 0.20)
        }
    }

    private var secondaryText: Color {
        switch theme {
        case .minimalLight: return Color.black.opacity(0.56)
        case .oledDark, .themeGlow: return Color.white.opacity(0.68)
        case .sakuraPink: return Color(red: 0.42, green: 0.20, blue: 0.30).opacity(0.74)
        case .pastelBluePink: return Color(red: 0.26, green: 0.27, blue: 0.42).opacity(0.74)
        case .mintBreeze: return Color(red: 0.16, green: 0.32, blue: 0.34).opacity(0.72)
        }
    }

    private var cardFill: Color {
        switch theme {
        case .minimalLight: return Color.white
        case .oledDark: return Color(red: 0.085, green: 0.085, blue: 0.095)
        case .themeGlow: return Color.white.opacity(0.11)
        case .sakuraPink: return Color.white.opacity(0.84)
        case .pastelBluePink: return Color.white.opacity(0.82)
        case .mintBreeze: return Color.white.opacity(0.86)
        }
    }

    private var cardStroke: Color {
        switch theme {
        case .minimalLight: return Color.black.opacity(0.06)
        case .oledDark: return Color.white.opacity(0.10)
        case .themeGlow: return Color.white.opacity(0.18)
        case .sakuraPink: return Color(red: 0.90, green: 0.45, blue: 0.64).opacity(0.20)
        case .pastelBluePink: return Color(red: 0.62, green: 0.72, blue: 0.96).opacity(0.26)
        case .mintBreeze: return Color(red: 0.12, green: 0.58, blue: 0.54).opacity(0.18)
        }
    }

    private var highlightTint: Color {
        switch theme {
        case .minimalLight, .oledDark: return accent
        case .themeGlow: return Color.white
        case .sakuraPink: return Color(red: 0.88, green: 0.31, blue: 0.55)
        case .pastelBluePink: return Color(red: 0.89, green: 0.38, blue: 0.65)
        case .mintBreeze: return Color(red: 0.09, green: 0.60, blue: 0.55)
        }
    }

    // 用户决策：海报 Logo 按海报自身的深浅色主题显式解析 PixAPBrandIcon，避免预览或导出时因系统深浅色不匹配而渲染错误。
    private var resolvedBrandIconImage: UIImage? {
        let style: UIUserInterfaceStyle = theme.isDark ? .dark : .light
        let trait = UITraitCollection(userInterfaceStyle: style)
        guard let base = UIImage(named: "PixAPBrandIcon", in: .main, compatibleWith: trait) else {
            return nil
        }
        return base.imageAsset?.image(with: trait) ?? base
    }

    var body: some View {
        let compactHeight = (canvasWidth * 4.0 / 3.0).rounded()
        Group {
            if layoutKind == .longEditorial {
                ZStack {
                    posterBackground
                    longEditorialBody
                }
                .frame(width: canvasWidth)
            } else {
                // Strictly lock 3:4 compact social card to exact 3:4 aspect ratio (e.g. 390x520 @3x = 1170x1560).
                ZStack {
                    posterBackground
                    compact34CardBody
                }
                .frame(width: canvasWidth, height: compactHeight)
                .clipped()
                .environment(\.dynamicTypeSize, .medium)
            }
        }
        .environment(\.colorScheme, theme.effectiveColorScheme)
    }

    @ViewBuilder
    private var posterBackground: some View {
        switch theme {
        case .minimalLight:
            LinearGradient(
                colors: [Color(red: 0.965, green: 0.968, blue: 0.978), Color(red: 0.94, green: 0.945, blue: 0.96)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .oledDark:
            ZStack {
                Color.black
                RadialGradient(
                    colors: [accent.opacity(0.16), .clear],
                    center: .topTrailing,
                    startRadius: 10,
                    endRadius: 340
                )
            }
        case .themeGlow:
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.07, green: 0.09, blue: 0.18), Color(red: 0.05, green: 0.06, blue: 0.12)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [accent.opacity(0.70), accent.opacity(0.18), .clear],
                    center: UnitPoint(x: 0.18, y: 0.12),
                    startRadius: 20,
                    endRadius: 380
                )
                RadialGradient(
                    colors: [StatsPalette.ugoira.opacity(0.45), .clear],
                    center: UnitPoint(x: 0.88, y: 0.84),
                    startRadius: 15,
                    endRadius: 340
                )
            }
        case .sakuraPink:
            ZStack {
                LinearGradient(
                    colors: [Color(red: 1.0, green: 0.968, blue: 0.980), Color(red: 1.0, green: 0.898, blue: 0.938)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(red: 1.0, green: 0.72, blue: 0.84).opacity(0.42), .clear],
                    center: UnitPoint(x: 0.86, y: 0.10),
                    startRadius: 12,
                    endRadius: 340
                )
                RadialGradient(
                    colors: [Color(red: 1.0, green: 0.84, blue: 0.88).opacity(0.45), .clear],
                    center: UnitPoint(x: 0.14, y: 0.88),
                    startRadius: 18,
                    endRadius: 340
                )
            }
        case .pastelBluePink:
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.855, green: 0.945, blue: 1.0),
                        Color(red: 1.0, green: 0.968, blue: 0.986),
                        Color(red: 1.0, green: 0.845, blue: 0.925),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(red: 0.50, green: 0.80, blue: 1.0).opacity(0.44), .clear],
                    center: UnitPoint(x: 0.14, y: 0.12),
                    startRadius: 14,
                    endRadius: 360
                )
                RadialGradient(
                    colors: [Color(red: 1.0, green: 0.62, blue: 0.82).opacity(0.44), .clear],
                    center: UnitPoint(x: 0.88, y: 0.84),
                    startRadius: 14,
                    endRadius: 360
                )
            }
        case .mintBreeze:
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.935, green: 0.992, blue: 0.972), Color(red: 0.875, green: 0.955, blue: 0.996)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color(red: 0.48, green: 0.89, blue: 0.81).opacity(0.36), .clear],
                    center: UnitPoint(x: 0.84, y: 0.14),
                    startRadius: 16,
                    endRadius: 340
                )
            }
        }
    }

    // MARK: - Editorial Long Poster

    private var longEditorialBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            posterHeader

            // 4 KPI Bento
            HStack(spacing: 10) {
                posterKPI(
                    label: l10n("stats_metric_works", "浏览作品"),
                    value: StatsFormatters.compactCount(snapshot.totalUniqueWorks, language: language)
                )
                posterKPI(
                    label: l10n("stats_metric_duration", "使用时长"),
                    value: StatsFormatters.durationShort(seconds: snapshot.totalUsageSeconds, language: language)
                )
            }
            HStack(spacing: 10) {
                posterKPI(
                    label: l10n("stats_metric_active_days", "活跃天数"),
                    value: "\(snapshot.activeDays) \(l10n("stats_metric_days_unit", "天"))"
                )
                posterKPI(
                    label: l10n("stats_metric_streak", "最长连续"),
                    value: "\(snapshot.longestStreakDays) \(l10n("stats_metric_days_unit", "天"))"
                )
            }

            // Rhythm & Peak Window
            posterCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(
                            StatsFormatters.chronotypeTitle(snapshot.chronotype, language: language),
                            systemImage: StatsFormatters.chronotypeSymbol(snapshot.chronotype)
                        )
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(primaryText)
                        Spacer()
                        Text(snapshot.peakWindowFormatted)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(highlightTint)
                    }
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(snapshot.hourlyActivity) { b in
                            let isPeak = b.hour == snapshot.peakWindowStartHour
                                || b.hour == (snapshot.peakWindowStartHour + 1) % 24
                                || b.hour == (snapshot.peakWindowStartHour + 2) % 24
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(isPeak ? highlightTint : primaryText.opacity(0.16))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(4, 44 * CGFloat(b.score)))
                        }
                    }
                    .frame(height: 46, alignment: .bottom)
                }
            }

            // Content Mix + AI ratio
            posterCard {
                let mix = snapshot.contentBreakdown
                let ai = snapshot.aiBreakdown
                VStack(alignment: .leading, spacing: 10) {
                    Text(l10n("stats_content_mix_title", "内容构成"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(primaryText)

                    let barTotalWidth = max(200, canvasWidth - 72)
                    let items: [(Int, Color)] = [
                        (mix.illustCount, StatsPalette.illust),
                        (mix.mangaCount, StatsPalette.manga),
                        (mix.ugoiraCount, StatsPalette.ugoira),
                        (mix.novelCount, StatsPalette.novel),
                    ]
                    let widths = StatsContentBreakdownCard.proportionalSegmentWidths(
                        values: items.map(\.0),
                        totalWidth: barTotalWidth,
                        spacing: 3
                    )
                    HStack(spacing: 3) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, pair in
                            if pair.0 > 0 {
                                Capsule()
                                    .fill(pair.1)
                                    .frame(width: widths[idx])
                            }
                        }
                        if mix.total == 0 {
                            Capsule()
                                .fill(primaryText.opacity(0.08))
                                .frame(width: barTotalWidth)
                        }
                    }
                    .frame(width: barTotalWidth, height: 8, alignment: .leading)

                    posterLegendRow(mix: mix)

                    if ai.total > 0 || mix.novelWordsRead > 0 {
                        HStack {
                            if ai.total > 0 {
                                Text("\(l10n("stats_hand_drawn", "手绘")) \(Int((ai.handDrawnShare * 100).rounded()))% · AI \(Int((ai.aiShare * 100).rounded()))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(secondaryText)
                            }
                            Spacer()
                            if mix.novelWordsRead > 0 {
                                Text(StatsFormatters.novelWords(mix.novelWordsRead, language: language))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(secondaryText)
                            }
                        }
                    }
                }
            }

            // Top 5 Tags
            if !snapshot.topTags.isEmpty {
                posterCard {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(l10n("stats_top_tags_title", "最爱标签"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(primaryText)

                        ForEach(Array(snapshot.topTags.prefix(5).enumerated()), id: \.element.id) { idx, tag in
                            HStack(spacing: 8) {
                                Text("\(idx + 1)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(idx < 3 ? highlightTint : secondaryText)
                                    .frame(width: 14, alignment: .leading)
                                Text("#\(tag.displayTitle)")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(primaryText)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(tag.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(secondaryText)
                                    .lineLimit(1)
                                    .layoutPriority(1)
                            }
                        }
                    }
                }
            }

            // Monthly Favorite Tag Shift strip
            if !snapshot.monthlyTopTags.isEmpty {
                posterCard {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(l10n("stats_monthly_tag_shift_title", "每月最爱标签变化"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(primaryText)
                        let recent = Array(snapshot.monthlyTopTags.suffix(4))
                        HStack(spacing: 8) {
                            ForEach(recent) { shift in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(StatsFormatters.monthBadgeLabel(shift.monthKey, language: language))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(secondaryText)
                                    Text("#\(shift.displayTopTag)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(primaryText)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(primaryText.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }
            }

            // Top 3 Authors
            if !snapshot.topAuthors.isEmpty {
                posterCard {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(l10n("stats_top_authors_title", "最常看画师"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(primaryText)
                        HStack(spacing: 10) {
                            ForEach(Array(snapshot.topAuthors.prefix(3))) { author in
                                VStack(spacing: 6) {
                                    StatsLocalAuthorAvatarView(
                                        authorId: author.authorId,
                                        authorName: author.authorName,
                                        avatarUrl: author.avatarUrl,
                                        size: 38,
                                        allowSyncDiskLookup: true
                                    )
                                    Text(author.authorName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(primaryText)
                                        .lineLimit(1)
                                    Text(String(format: l10n("stats_author_views_count", "%d 次"), author.viewCount))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(secondaryText)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
            }

            posterFooter
        }
        .padding(22)
    }

    // MARK: - Compact 3:4 Social Card

    private var compact34CardBody: some View {
        let isNarrowPreview = canvasWidth < 350
        let outerPadding: CGFloat = isNarrowPreview ? 16 : 20
        let sectionSpacing: CGFloat = isNarrowPreview ? 10 : 14
        let cardPadding: CGFloat = isNarrowPreview ? 11 : 13

        return VStack(alignment: .leading, spacing: sectionSpacing) {
            posterHeader

            // Hero stat block
            posterCard(padding: cardPadding) {
                VStack(alignment: .leading, spacing: isNarrowPreview ? 8 : 11) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(l10n("stats_metric_works", "浏览作品"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(secondaryText)
                                .lineLimit(1)
                            Text(StatsFormatters.compactCount(snapshot.totalUniqueWorks, language: language))
                                .font(.system(size: isNarrowPreview ? 32 : 36, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(primaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(l10n("stats_metric_duration", "使用时长"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(secondaryText)
                                .lineLimit(1)
                            Text(StatsFormatters.durationShort(seconds: snapshot.totalUsageSeconds, language: language))
                                .font(.system(size: isNarrowPreview ? 21 : 24, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(highlightTint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }

                    Divider().overlay(primaryText.opacity(0.08))

                    HStack(spacing: 8) {
                        Label(
                            StatsFormatters.chronotypeTitle(snapshot.chronotype, language: language),
                            systemImage: StatsFormatters.chronotypeSymbol(snapshot.chronotype)
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Text(snapshot.peakWindowFormatted)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
            }

            // Top 3 Tags pill showcase
            if !snapshot.topTags.isEmpty {
                posterCard(padding: cardPadding) {
                    VStack(alignment: .leading, spacing: isNarrowPreview ? 7 : 9) {
                        Text(l10n("stats_top_tags_title", "最爱标签"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)

                        HStack(spacing: 8) {
                            ForEach(Array(snapshot.topTags.prefix(3).enumerated()), id: \.element.id) { idx, tag in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("#\(idx + 1)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .foregroundStyle(idx == 0 ? highlightTint : secondaryText)
                                    Text(tag.displayTitle)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(primaryText)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, isNarrowPreview ? 9 : 11)
                                .padding(.vertical, isNarrowPreview ? 7 : 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(primaryText.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                }
            }

            // Content & AI ribbon
            posterCard(padding: cardPadding) {
                let mix = snapshot.contentBreakdown
                let ai = snapshot.aiBreakdown
                VStack(alignment: .leading, spacing: 7) {
                    posterLegendRow(mix: mix)
                    if ai.total > 0 {
                        Text("\(l10n("stats_hand_drawn", "手绘")) \(Int((ai.handDrawnShare * 100).rounded()))% · AI \(Int((ai.aiShare * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }

            Spacer(minLength: 0)
            posterFooter
        }
        .padding(outerPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Shared Poster Subcomponents

    private var posterHeader: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(StatsFormatters.replayTitle(scope: snapshot.scope, anchorDate: snapshot.anchorDate, language: language))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let accountName, !accountName.isEmpty {
                    Text(accountName)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                } else {
                    Text(l10n("stats_poster_anonymous_subtitle", "我的本地浏览轨迹"))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer()
            Group {
                if let resolved = resolvedBrandIconImage {
                    Image(uiImage: resolved)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image("PixAPBrandIcon")
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(primaryText.opacity(0.12), lineWidth: 0.6)
            )
        }
    }

    private var posterFooter: some View {
        HStack {
            Text("PixAP")
                .font(.caption.weight(.bold))
                .foregroundStyle(primaryText.opacity(0.75))
            Text("·")
                .foregroundStyle(secondaryText)
            Text(l10n("stats_poster_local_badge", "纯本地统计生成"))
                .font(.caption2)
                .foregroundStyle(secondaryText)
            Spacer()
            Text(StatsFormatters.periodTitle(scope: snapshot.scope, anchorDate: snapshot.anchorDate, language: language))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(secondaryText)
        }
        .padding(.top, 4)
    }

    private func posterKPI(label: String, value: String) -> some View {
        posterCard(padding: 13) {
            VStack(alignment: .leading, spacing: 5) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                Text(value)
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }

    private func posterCard<Content: View>(padding: CGFloat = 14, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardFill, in: shape)
            .overlay(shape.strokeBorder(cardStroke, lineWidth: 0.7))
    }

    private func posterLegendRow(mix: StatsContentBreakdown) -> some View {
        HStack(spacing: 6) {
            posterLegendDot(l10n("illust", "插画"), mix.illustCount, StatsPalette.illust)
            Spacer(minLength: 2)
            posterLegendDot(l10n("manga", "漫画"), mix.mangaCount, StatsPalette.manga)
            Spacer(minLength: 2)
            posterLegendDot(l10n("stats_type_ugoira", "动图"), mix.ugoiraCount, StatsPalette.ugoira)
            Spacer(minLength: 2)
            posterLegendDot(l10n("novel", "小说"), mix.novelCount, StatsPalette.novel)
        }
    }

    private func posterLegendDot(_ title: String, _ count: Int, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(title) \(count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(primaryText.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

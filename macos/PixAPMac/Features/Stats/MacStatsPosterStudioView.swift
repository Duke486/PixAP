import AppKit
import PixAPCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Dual-Layout × 6-Theme Poster Definitions

// 用户决策：海报工坊支持双版式（竖版海报 / 宽屏海报）与 6 套精选配色（极简浅色 / OLED 极夜 / 主题流光 / 樱花粉 / 男娘蓝粉 / 森屿青岚），并支持导出高分辨率 PNG 与一键复制到剪贴板。
enum MacStatsPosterLayout: Int, CaseIterable, Identifiable {
    case portrait = 0
    case landscape = 1

    var id: Int { rawValue }
    var canvasSize: CGSize { self == .portrait ? CGSize(width: 420, height: 610) : CGSize(width: 640, height: 400) }
    var fileSlug: String { self == .portrait ? "portrait" : "landscape" }

    func title(language: AppLanguage) -> String {
        switch self {
        case .portrait: return language == .enUS ? "Portrait Poster" : "竖版海报"
        case .landscape: return language == .enUS ? "Widescreen Poster" : "宽屏海报"
        }
    }
}

enum MacStatsPosterTheme: Int, CaseIterable, Identifiable {
    case minimalLight = 0
    case oledDark = 1
    case themeGlow = 2
    case sakuraPink = 3
    case pastelBluePink = 4
    case mintBreeze = 5

    var id: Int { rawValue }
    var isDark: Bool { self == .oledDark || self == .themeGlow }

    func title(language: AppLanguage) -> String {
        switch self {
        case .minimalLight: return MacStatsFormatters.l10n("stats_poster_theme_light", language: language, fallback: "极简浅色")
        case .oledDark: return MacStatsFormatters.l10n("stats_poster_theme_oled", language: language, fallback: "OLED 极夜")
        case .themeGlow: return MacStatsFormatters.l10n("stats_poster_theme_glow", language: language, fallback: "主题流光")
        case .sakuraPink: return MacStatsFormatters.l10n("stats_poster_theme_sakura", language: language, fallback: "樱花粉")
        case .pastelBluePink: return MacStatsFormatters.l10n("stats_poster_theme_blue_pink", language: language, fallback: "男娘蓝粉")
        case .mintBreeze: return MacStatsFormatters.l10n("stats_poster_theme_mint", language: language, fallback: "森屿青岚")
        }
    }

    func swatchPair(accent: Color) -> (Color, Color) {
        switch self {
        case .minimalLight: return (Color(white: 0.98), Color(white: 0.84))
        case .oledDark: return (Color.black, Color(white: 0.24))
        case .themeGlow: return (accent, Color(red: 0.14, green: 0.16, blue: 0.34))
        case .sakuraPink: return (Color(red: 1.0, green: 0.87, blue: 0.92), Color(red: 0.95, green: 0.56, blue: 0.72))
        case .pastelBluePink: return (Color(red: 0.58, green: 0.84, blue: 1.0), Color(red: 1.0, green: 0.68, blue: 0.84))
        case .mintBreeze: return (Color(red: 0.64, green: 0.94, blue: 0.86), Color(red: 0.54, green: 0.82, blue: 0.96))
        }
    }

    var primaryText: Color {
        switch self {
        case .minimalLight: return Color(red: 0.08, green: 0.08, blue: 0.10)
        case .oledDark, .themeGlow: return .white
        case .sakuraPink: return Color(red: 0.24, green: 0.10, blue: 0.16)
        case .pastelBluePink: return Color(red: 0.14, green: 0.15, blue: 0.26)
        case .mintBreeze: return Color(red: 0.08, green: 0.18, blue: 0.20)
        }
    }

    var secondaryText: Color {
        switch self {
        case .minimalLight: return Color.black.opacity(0.56)
        case .oledDark, .themeGlow: return Color.white.opacity(0.68)
        case .sakuraPink: return Color(red: 0.42, green: 0.20, blue: 0.30).opacity(0.76)
        case .pastelBluePink: return Color(red: 0.26, green: 0.27, blue: 0.42).opacity(0.76)
        case .mintBreeze: return Color(red: 0.16, green: 0.32, blue: 0.34).opacity(0.74)
        }
    }

    var cardFill: Color {
        switch self {
        case .minimalLight: return .white
        case .oledDark: return Color(red: 0.085, green: 0.085, blue: 0.095)
        case .themeGlow: return Color.white.opacity(0.11)
        case .sakuraPink: return Color.white.opacity(0.84)
        case .pastelBluePink: return Color.white.opacity(0.82)
        case .mintBreeze: return Color.white.opacity(0.86)
        }
    }

    var cardStroke: Color {
        switch self {
        case .minimalLight: return Color.black.opacity(0.06)
        case .oledDark: return Color.white.opacity(0.10)
        case .themeGlow: return Color.white.opacity(0.18)
        case .sakuraPink: return Color(red: 0.90, green: 0.45, blue: 0.64).opacity(0.22)
        case .pastelBluePink: return Color(red: 0.62, green: 0.72, blue: 0.96).opacity(0.28)
        case .mintBreeze: return Color(red: 0.12, green: 0.58, blue: 0.54).opacity(0.20)
        }
    }

    func highlightTint(accent: Color) -> Color {
        switch self {
        case .minimalLight, .oledDark: return accent
        case .themeGlow: return .white
        case .sakuraPink: return Color(red: 0.88, green: 0.31, blue: 0.55)
        case .pastelBluePink: return Color(red: 0.89, green: 0.38, blue: 0.65)
        case .mintBreeze: return Color(red: 0.09, green: 0.60, blue: 0.55)
        }
    }
}

// MARK: - Interactive Desktop Poster Studio Sheet (`920 × 680`)

struct MacStatsPosterStudioView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let snapshot: StatsSnapshot
    let accountDisplayName: String
    let language: AppLanguage
    let onDismiss: () -> Void

    @State private var layout: MacStatsPosterLayout = .portrait
    @State private var theme: MacStatsPosterTheme = .oledDark
    @State private var showArtistNames: Bool = true
    @State private var showAccountName: Bool = true
    @State private var showWatermark: Bool = true
    @State private var revealInFinderAfterExport: Bool = true
    @State private var isExporting: Bool = false
    @State private var lastExportedURL: URL?
    @State private var topArtistAvatar: NSImage?

    private var accentColor: Color { MacStatsPalette.accentColor(settings: appState.runtime.settings) }
    private func t(_ key: String, _ fallback: String) -> String { MacStatsFormatters.l10n(key, language: language, fallback: fallback) }

    var body: some View {
        HStack(spacing: 0) {
            leftControlSidebar
                .frame(width: 296)
                .background(colorScheme == .dark ? Color(white: 0.06) : Color(nsColor: .controlBackgroundColor))
            Divider().opacity(0.35)
            rightPreviewStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 920, height: 680)
        .task(id: snapshot.topAuthors.first?.avatarUrl ?? "") { await loadTopArtistAvatar() }
    }

    // MARK: - Left Controls Sidebar

    private var leftControlSidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("海报工坊", systemImage: "photo.artframe").font(.title3.weight(.bold))
                Spacer()
                Button { onDismiss() } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 24).background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("海报版式").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("", selection: $layout) {
                    ForEach(MacStatsPosterLayout.allCases) { item in
                        Text(item.title(language: language)).tag(item)
                    }
                }
                .pickerStyle(.segmented).labelsHidden()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("主题配色（6 款）").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                    ForEach(MacStatsPosterTheme.allCases) { themeSwatchButton($0) }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("显示选项").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Toggle("显示画师名", isOn: $showArtistNames)
                Toggle("显示用户名", isOn: $showAccountName)
                Toggle("显示 PixAP 水印", isOn: $showWatermark)
                Toggle("导出后在访达中显示", isOn: $revealInFinderAfterExport)
            }
            .font(.subheadline).toggleStyle(.switch).controlSize(.small)

            Spacer(minLength: 0)

            if let lastExportedURL {
                Button { MacFinderSaveManager.shared.revealFile(at: lastExportedURL) } label: {
                    Label("在访达中查看上次导出", systemImage: "folder").font(.caption.weight(.medium)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.link)
            }

            VStack(spacing: 10) {
                Button { exportPosterPNG() } label: {
                    HStack(spacing: 8) {
                        if isExporting { ProgressView().controlSize(.small) } else { Image(systemName: "square.and.arrow.down") }
                        Text("导出 PNG").font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.glassProminent).controlSize(.large).disabled(isExporting)

                Button { copyPosterToClipboard() } label: {
                    Label("复制到剪贴板", systemImage: "doc.on.doc").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.glass).controlSize(.large).disabled(isExporting)
            }
        }
        .padding(20)
    }

    private func themeSwatchButton(_ item: MacStatsPosterTheme) -> some View {
        let selected = theme == item
        let pair = item.swatchPair(accent: accentColor)
        return Button {
            withAnimation(.spring(duration: 0.25, bounce: 0.08)) { theme = item }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(LinearGradient(colors: [pair.0, pair.1], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.6))
                Text(item.title(language: language))
                    .font(.caption.weight(.semibold)).foregroundStyle(selected ? accentColor : .primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(selected ? accentColor.opacity(0.14) : Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? accentColor.opacity(0.75) : .clear, lineWidth: 1.2))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Right Live Scaled Preview Stage

    private var rightPreviewStage: some View {
        GeometryReader { geo in
            let canvas = layout.canvasSize
            let scale = min(1.0, min(max(240, geo.size.width - 56) / canvas.width, max(240, geo.size.height - 56) / canvas.height))
            ZStack {
                posterCanvasView
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.20), radius: 26, y: 12)
                    .scaleEffect(scale)
                    .frame(width: canvas.width * scale, height: canvas.height * scale)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.spring(duration: 0.30, bounce: 0.06), value: layout)
            .animation(.easeInOut(duration: 0.24), value: theme)
        }
    }

    private var posterCanvasView: some View {
        MacStatsPosterCanvasView(
            snapshot: snapshot, layout: layout, theme: theme, accentColor: accentColor,
            accountName: showAccountName ? accountDisplayName : nil,
            showArtistNames: showArtistNames, showWatermark: showWatermark,
            topArtistAvatar: topArtistAvatar, brandIcon: MacStatsFormatters.brandIconNSImage(),
            language: language
        )
    }

    // MARK: - High-DPI Rendering, NSSavePanel Export & Clipboard Copy

    @MainActor
    private func loadTopArtistAvatar() async {
        guard let url = snapshot.topAuthors.first?.avatarUrl, !url.isEmpty else { topArtistAvatar = nil; return }
        topArtistAvatar = await MacImageLoaderCache.shared.loadImage(urlString: url, maxPixelSize: 160, runtime: appState.runtime)
    }

    @MainActor
    private func renderHighDPIPNG() -> (cgImage: CGImage, pngData: Data)? {
        let renderer = ImageRenderer(content: posterCanvasView)
        renderer.scale = 3.0
        renderer.isOpaque = true
        guard let cgImage = renderer.cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = layout.canvasSize
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return nil }
        return (cgImage, pngData)
    }

    private func exportPosterPNG() {
        guard !isExporting else { return }
        isExporting = true
        Task { @MainActor in
            defer { isExporting = false }
            await Task.yield()
            guard let rendered = renderHighDPIPNG() else {
                appState.showToast(t("save_failed", "生成海报失败"), isError: true); return
            }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = "PixAP_Stats_\(layout.fileSlug)_\(Int(Date().timeIntervalSince1970)).png"
            panel.directoryURL = MacFinderSaveManager.shared.defaultDownloadDirectoryURL
            guard panel.runModal() == .OK, let targetURL = panel.url else { return }
            do {
                try rendered.pngData.write(to: targetURL, options: [.atomic])
                lastExportedURL = targetURL
                appState.showToast("海报已导出：\(targetURL.lastPathComponent)")
                if revealInFinderAfterExport { MacFinderSaveManager.shared.revealFile(at: targetURL) }
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func copyPosterToClipboard() {
        guard !isExporting else { return }
        isExporting = true
        Task { @MainActor in
            defer { isExporting = false }
            await Task.yield()
            guard let rendered = renderHighDPIPNG() else {
                appState.showToast(t("save_failed", "生成海报失败"), isError: true); return
            }
            let image = NSImage(cgImage: rendered.cgImage, size: layout.canvasSize)
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([image])
            pb.setData(rendered.pngData, forType: .png)
            appState.showToast("海报已复制到剪贴板")
        }
    }
}

// MARK: - Pure SwiftUI Renderable Poster Canvas (WYSIWYG & @3x ImageRenderer)

private struct MacStatsPosterCanvasView: View {
    let snapshot: StatsSnapshot
    let layout: MacStatsPosterLayout
    let theme: MacStatsPosterTheme
    let accentColor: Color
    let accountName: String?
    let showArtistNames: Bool
    let showWatermark: Bool
    let topArtistAvatar: NSImage?
    let brandIcon: NSImage?
    let language: AppLanguage

    private var cleanTags: [StatsTagRank] { MacStatsFormatters.filteredTags(snapshot.topTags) }
    private var highlightTint: Color { theme.highlightTint(accent: accentColor) }

    var body: some View {
        ZStack {
            posterBackground
            if layout == .portrait { portraitBody } else { landscapeBody }
        }
        .frame(width: layout.canvasSize.width, height: layout.canvasSize.height)
        .clipped()
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }

    @ViewBuilder
    private var posterBackground: some View {
        switch theme {
        case .minimalLight:
            LinearGradient(colors: [Color(red: 0.965, green: 0.968, blue: 0.978), Color(red: 0.94, green: 0.945, blue: 0.96)], startPoint: .top, endPoint: .bottom)
        case .oledDark:
            ZStack {
                Color.black
                RadialGradient(colors: [accentColor.opacity(0.18), .clear], center: .topTrailing, startRadius: 10, endRadius: 360)
            }
        case .themeGlow:
            ZStack {
                LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.18), Color(red: 0.05, green: 0.06, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [accentColor.opacity(0.70), accentColor.opacity(0.16), .clear], center: UnitPoint(x: 0.16, y: 0.12), startRadius: 18, endRadius: 380)
                RadialGradient(colors: [MacStatsPalette.ugoira.opacity(0.45), .clear], center: UnitPoint(x: 0.88, y: 0.86), startRadius: 16, endRadius: 340)
            }
        case .sakuraPink:
            ZStack {
                LinearGradient(colors: [Color(red: 1.0, green: 0.968, blue: 0.980), Color(red: 1.0, green: 0.898, blue: 0.938)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(red: 1.0, green: 0.72, blue: 0.84).opacity(0.42), .clear], center: UnitPoint(x: 0.86, y: 0.10), startRadius: 12, endRadius: 340)
            }
        case .pastelBluePink:
            ZStack {
                LinearGradient(colors: [Color(red: 0.855, green: 0.945, blue: 1.0), Color(red: 1.0, green: 0.968, blue: 0.986), Color(red: 1.0, green: 0.845, blue: 0.925)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(red: 0.50, green: 0.80, blue: 1.0).opacity(0.42), .clear], center: UnitPoint(x: 0.14, y: 0.12), startRadius: 14, endRadius: 360)
                RadialGradient(colors: [Color(red: 1.0, green: 0.62, blue: 0.82).opacity(0.42), .clear], center: UnitPoint(x: 0.88, y: 0.84), startRadius: 14, endRadius: 360)
            }
        case .mintBreeze:
            ZStack {
                LinearGradient(colors: [Color(red: 0.935, green: 0.992, blue: 0.972), Color(red: 0.875, green: 0.955, blue: 0.996)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(red: 0.48, green: 0.89, blue: 0.81).opacity(0.36), .clear], center: UnitPoint(x: 0.84, y: 0.14), startRadius: 16, endRadius: 340)
            }
        }
    }

    private var portraitBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow
            kpiGridRow(compact: false)
            sparklineCard(height: 50)
            if showArtistNames, let topAuthor = snapshot.topAuthors.first { topArtistCard(author: topAuthor) }
            if !cleanTags.isEmpty { topTagsCard(limit: 5) }
            Spacer(minLength: 0)
            if showWatermark { footerRow }
        }
        .padding(22)
    }

    private var landscapeBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    kpiGridRow(compact: true)
                    sparklineCard(height: 44)
                }
                .frame(maxWidth: .infinity)
                VStack(spacing: 12) {
                    if showArtistNames, let topAuthor = snapshot.topAuthors.first { topArtistCard(author: topAuthor) }
                    if !cleanTags.isEmpty { topTagsCard(limit: showArtistNames ? 4 : 6) }
                }
                .frame(width: 248)
            }
            Spacer(minLength: 0)
            if showWatermark { footerRow }
        }
        .padding(22)
    }

    private var headerRow: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(MacStatsFormatters.replayTitle(scope: snapshot.scope, anchorDate: snapshot.anchorDate, language: language))
                    .font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(theme.primaryText).lineLimit(1).minimumScaleFactor(0.78)
                Text(accountName ?? MacStatsFormatters.l10n("stats_poster_anonymous_subtitle", language: language, fallback: "我的本地浏览轨迹"))
                    .font(.caption.weight(.medium)).foregroundStyle(theme.secondaryText).lineLimit(1)
            }
            Spacer()
            if let brandIcon {
                Image(nsImage: brandIcon).resizable().scaledToFill()
                    .frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.primaryText.opacity(0.12), lineWidth: 0.6))
            }
        }
    }

    private func kpiGridRow(compact: Bool) -> some View {
        let sp: CGFloat = compact ? 8 : 10
        return VStack(spacing: sp) {
            HStack(spacing: sp) {
                kpiTile("总浏览", MacStatsFormatters.compactCount(snapshot.totalViews, language: language), compact)
                kpiTile("浏览作品", MacStatsFormatters.compactCount(snapshot.totalUniqueWorks, language: language), compact)
            }
            HStack(spacing: sp) {
                kpiTile("使用时长", MacStatsFormatters.durationShort(seconds: snapshot.totalUsageSeconds, language: language), compact)
                kpiTile("活跃 / 连续", "\(snapshot.activeDays)天 · \(snapshot.longestStreakDays)连", compact)
            }
        }
    }

    private func kpiTile(_ title: String, _ value: String, _ compact: Bool) -> some View {
        posterCard(padding: compact ? 10 : 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption2.weight(.medium)).foregroundStyle(theme.secondaryText)
                Text(value).font(.system(size: compact ? 18 : 21, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(theme.primaryText).lineLimit(1).minimumScaleFactor(0.75)
            }
        }
    }

    private func sparklineCard(height: CGFloat) -> some View {
        posterCard(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(MacStatsFormatters.chronotypeTitle(snapshot.chronotype, language: language),
                          systemImage: MacStatsFormatters.chronotypeSymbol(snapshot.chronotype))
                        .font(.caption.weight(.bold)).foregroundStyle(theme.primaryText)
                    Spacer()
                    Text(snapshot.peakWindowFormatted).font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(highlightTint)
                }
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(snapshot.hourlyActivity) { bucket in
                        let isPeak = bucket.hour == snapshot.peakWindowStartHour
                            || bucket.hour == (snapshot.peakWindowStartHour + 1) % 24
                            || bucket.hour == (snapshot.peakWindowStartHour + 2) % 24
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(isPeak ? highlightTint : theme.primaryText.opacity(0.16))
                            .frame(maxWidth: .infinity).frame(height: max(4, height * CGFloat(bucket.score)))
                    }
                }
                .frame(height: height, alignment: .bottom)
            }
        }
    }

    private func topArtistCard(author: StatsAuthorRank) -> some View {
        posterCard(padding: 12) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(highlightTint.opacity(0.16))
                    if let topArtistAvatar {
                        Image(nsImage: topArtistAvatar).resizable().scaledToFill()
                    } else {
                        Text(String(author.authorName.prefix(1)).uppercased()).font(.subheadline.weight(.bold)).foregroundStyle(highlightTint)
                    }
                }
                .frame(width: 36, height: 36).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("最常看画师").font(.caption2.weight(.medium)).foregroundStyle(theme.secondaryText)
                    Text(author.authorName).font(.subheadline.weight(.bold)).foregroundStyle(theme.primaryText).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(author.viewCount) 次").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(highlightTint)
            }
        }
    }

    private func topTagsCard(limit: Int) -> some View {
        posterCard(padding: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text("最爱标签").font(.caption.weight(.bold)).foregroundStyle(theme.primaryText)
                ForEach(Array(cleanTags.prefix(limit).enumerated()), id: \.element.id) { idx, tag in
                    HStack(spacing: 6) {
                        Text("\(idx + 1)").font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(idx < 3 ? highlightTint : theme.secondaryText).frame(width: 14, alignment: .leading)
                        Text("#\(tag.displayTitle)").font(.caption.weight(.semibold)).foregroundStyle(theme.primaryText).lineLimit(1)
                        Spacer()
                        Text("\(tag.count)").font(.caption2.monospacedDigit()).foregroundStyle(theme.secondaryText)
                    }
                }
            }
        }
    }

    private var footerRow: some View {
        HStack {
            Text("PixAP").font(.caption.weight(.bold)).foregroundStyle(theme.primaryText.opacity(0.78))
            Text("·").foregroundStyle(theme.secondaryText)
            Text(MacStatsFormatters.l10n("stats_poster_local_badge", language: language, fallback: "纯本地统计生成"))
                .font(.caption2).foregroundStyle(theme.secondaryText)
            Spacer()
            Text(MacStatsFormatters.periodTitle(scope: snapshot.scope, anchorDate: snapshot.anchorDate, language: language))
                .font(.caption2.monospacedDigit()).foregroundStyle(theme.secondaryText)
        }
    }

    private func posterCard<Content: View>(padding: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return content().padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.cardFill, in: shape)
            .overlay(shape.strokeBorder(theme.cardStroke, lineWidth: 0.75))
    }
}

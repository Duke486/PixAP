import AppKit
import PixAPCore
import SwiftUI

// MARK: - Spotlight-Style Endless Horizontal Progress Bar (Native macOS)

struct MacSpotlightEndlessProgressBar: View {
    var isAnimating: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))

                if isAnimating {
                    if reduceMotion {
                        Capsule()
                            .fill(Color.accentColor.opacity(0.65))
                            .frame(width: width * 0.42)
                    } else {
                        TimelineView(.animation) { timeline in
                            let t = timeline.date.timeIntervalSinceReferenceDate
                            let period: Double = 1.45
                            let phase = (t.truncatingRemainder(dividingBy: period)) / period
                            // Non-linear ease-in-out sweep matching iOS NonLinearHorizontalProgressBar(.spotlight)
                            let eased = phase < 0.5
                                ? 2 * phase * phase
                                : 1 - pow(-2 * phase + 2, 2) / 2
                            let barFrac = 0.22 + 0.24 * sin(phase * .pi)
                            let barWidth = max(28, width * barFrac)
                            let travel = width + barWidth
                            let x = -barWidth + travel * eased
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color.accentColor.opacity(0.55),
                                            Color.accentColor,
                                            Color.accentColor.opacity(0.75),
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: barWidth)
                                .offset(x: x)
                        }
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

// MARK: - Square Subscription List Cover (4-Quad Collage / Single / Kaomoji)

struct MacSubscriptionSquareCoverView: View {
    let coverDisplay: SubscriptionCoverDisplay
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    init(coverDisplay: SubscriptionCoverDisplay, cornerRadius: CGFloat = 12) {
        self.coverDisplay = coverDisplay
        self.cornerRadius = cornerRadius
    }

    private var placeholderSurface: Color {
        colorScheme == .dark ? Color.white.opacity(0.07) : Color.primary.opacity(0.05)
    }

    var body: some View {
        ZStack {
            placeholderSurface
            switch coverDisplay {
            case let .emptyKaomoji(face):
                Text(face)
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(8)

            case let .single(url):
                MacAsyncImageView(urlString: url, maxPixelSize: 480, contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

            case let .quad(urls):
                let safe = Array(urls.prefix(4))
                VStack(spacing: 1.5) {
                    HStack(spacing: 1.5) {
                        quadCell(safe[0])
                        quadCell(safe[1])
                    }
                    HStack(spacing: 1.5) {
                        quadCell(safe[2])
                        quadCell(safe[3])
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75)
        )
    }

    private func quadCell(_ url: String) -> some View {
        MacAsyncImageView(urlString: url, maxPixelSize: 280, contentMode: .fill)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
    }
}

// MARK: - Editorial Full-Bleed Landscape Guide Cards (Unified Accent + Zero Nested Boxes)

struct MacSubscriptionMinimalGuideDiagramsView: View {
    let language: AppLanguage
    var compact: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var cardBg: Color {
        colorScheme == .dark ? Color.white.opacity(0.055) : Color(nsColor: .controlBackgroundColor)
    }

    private var menuSurface: Color {
        colorScheme == .dark ? Color(white: 0.14) : Color(nsColor: .windowBackgroundColor)
    }

    private var borderStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)
    }

    var body: some View {
        VStack(spacing: compact ? 8 : 10) {
            editorialCard(
                title: t("subscription_diagram_combine", "组合标签与作者"),
                subtitle: t("subscription_diagram_combine_desc", "自由组合感兴趣的标签与作者，打造专属信息流")
            ) {
                combineBleedGraphic
            }

            editorialCard(
                title: t("subscription_diagram_quick_add", "点按标签加入"),
                subtitle: t("subscription_diagram_quick_add_desc", "点按作品标签或作者菜单，一键加入清单或新建")
            ) {
                quickAddBleedGraphic
            }

            editorialCard(
                title: t("subscription_diagram_browse", "在动态中浏览"),
                subtitle: t("subscription_diagram_browse_desc", "在「动态 → 订阅」中随时切换多个清单流畅浏览")
            ) {
                browseBleedGraphic
            }
        }
    }

    private func editorialCard<Graphic: View>(
        title: String,
        subtitle: String,
        @ViewBuilder graphic: () -> Graphic
    ) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, compact ? 11 : 13)
            .frame(maxWidth: .infinity, alignment: .leading)

            graphic()
                .frame(width: compact ? 132 : 150, height: compact ? 74 : 84)
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 74 : 84, alignment: .leading)
        .background(cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(borderStroke, lineWidth: 0.75))
    }

    private var combineBleedGraphic: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.0), Color.accentColor.opacity(0.08)],
                startPoint: .leading,
                endPoint: .trailing
            )

            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.22))
                        .frame(width: 46, height: 42)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 46, height: 42)
                }
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 46, height: 42)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.13))
                        .frame(width: 46, height: 42)
                }
            }
            .rotationEffect(.degrees(-4))
            .offset(x: 16, y: 8)

            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "number")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 24)
                    .background(Color.accentColor, in: Capsule())
                    .shadow(color: Color.accentColor.opacity(0.24), radius: 6, y: 2)

                Image(systemName: "person.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.75))
                    .frame(width: 28, height: 28)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(borderStroke, lineWidth: 0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, 10)
        }
    }

    private var quickAddBleedGraphic: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.0), Color.accentColor.opacity(0.07)],
                startPoint: .leading,
                endPoint: .trailing
            )

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Capsule()
                        .fill(Color.primary.opacity(0.16))
                        .frame(width: 54, height: 6)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider().opacity(0.45)

                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Capsule()
                        .fill(Color.accentColor.opacity(0.42))
                        .frame(width: 64, height: 6)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.accentColor.opacity(0.07))
            }
            .frame(width: 124, alignment: .leading)
            .background(menuSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(borderStroke, lineWidth: 0.7))
            .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
            .offset(x: 34, y: 20)

            Image(systemName: "number")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 38, height: 24)
                .background(Color.accentColor.opacity(0.15), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.7))
                .offset(x: 10, y: 10)
        }
    }

    private var browseBleedGraphic: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.0), Color.accentColor.opacity(0.08)],
                startPoint: .leading,
                endPoint: .trailing
            )

            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.22))
                        .frame(width: 56, height: 48)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                        .frame(width: 56, height: 34)
                }
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 56, height: 32)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.13))
                        .frame(width: 56, height: 50)
                }
            }
            .offset(x: 24, y: 28)

            HStack(spacing: 6) {
                Capsule()
                    .fill(Color.primary.opacity(0.09))
                    .frame(width: 34, height: 14)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 46, height: 14)
                Capsule()
                    .fill(Color.primary.opacity(0.09))
                    .frame(width: 38, height: 14)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(borderStroke, lineWidth: 0.5))
            .offset(x: 16, y: 8)
        }
    }
}

struct MacSubscriptionGuidePopoverView: View {
    let language: AppLanguage
    @Environment(\.colorScheme) private var colorScheme

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var cardBg: Color {
        colorScheme == .dark ? Color.white.opacity(0.055) : Color(nsColor: .controlBackgroundColor)
    }

    private var borderStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(t("subscription_lists", "订阅清单"))
                    .font(.headline)

                MacSubscriptionMinimalGuideDiagramsView(language: language, compact: true)

                VStack(alignment: .leading, spacing: 0) {
                    Text(t("subscription_guide_section_logic", "功能逻辑说明"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .padding(.bottom, 7)

                    Divider().opacity(0.35)

                    guideRow(
                        icon: "circle.grid.2x2",
                        tint: Color.accentColor,
                        title: t("subscription_guide_or_title", "并集匹配与交集筛选"),
                        detail: t("subscription_guide_or_body", "同一清单内的标签与作者为「或（OR）」关系，任一来源的作品都会汇入；如需交集筛选，可在「筛选 → 必须包含」中指定关键词。")
                    )
                    Divider().opacity(0.3).padding(.leading, 42)

                    guideRow(
                        icon: "bolt.horizontal",
                        tint: Color.accentColor,
                        title: t("subscription_guide_engine_title", "懒加载与防跳动混排"),
                        detail: t("subscription_guide_engine_body", "每次优先随机抽样 3–4 个来源极速出首屏，下滑到底后再按需继续抽样新来源并动态混排，已看过的内容不会跳动。")
                    )
                    Divider().opacity(0.3).padding(.leading, 42)

                    guideRow(
                        icon: "square.split.2x1",
                        tint: Color.accentColor,
                        title: t("subscription_guide_mode_title", "插画与小说独立模式"),
                        detail: t("subscription_guide_mode_body", "每个清单可独立设为「插画」或「小说」类型，动态页自动匹配对应瀑布流或小说视图；跨类型添加标签时会弹窗二次确认。")
                    )
                    Divider().opacity(0.3).padding(.leading, 42)

                    guideRow(
                        icon: "square.grid.2x2",
                        tint: Color.accentColor,
                        title: t("subscription_guide_cover_title", "封面拼图与过滤规则"),
                        detail: t("subscription_guide_cover_body", "清单封面会谨慎缓存最多 4 张安全作品拼图（不足 4 张显示单张，空清单显示颜文字）；屏蔽词同时过滤标题与标签，作者来源同样生效。")
                    )
                    Divider().opacity(0.3).padding(.leading, 42)

                    guideRow(
                        icon: "gearshape",
                        tint: Color.accentColor,
                        title: t("subscription_guide_toggle_title", "实验性功能开关"),
                        detail: t("subscription_guide_toggle_body", "订阅清单当前为实验性功能，可随时在「偏好设置」中关闭，关闭时可选择仅隐藏入口或同时清空清单数据。")
                    )
                }
                .background(cardBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(borderStroke, lineWidth: 0.75))
            }
            .padding(16)
        }
        .frame(width: 470, height: 540)
    }

    private func guideRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

// MARK: - Empty Default Onboarding Card (Landscape Cards + Optional Explicit CTA for Dynamic Tab Only)

struct MacSubscriptionEmptyOnboardingCard: View {
    let language: AppLanguage
    var primaryActionTitle: String? = nil
    var onPrimaryAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 16) {
            MacSubscriptionMinimalGuideDiagramsView(language: language)

            if let primaryActionTitle, let onPrimaryAction {
                Button(action: onPrimaryAction) {
                    Text(primaryActionTitle)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: 580)
    }
}

// MARK: - Per-List Immutable Session Memory + Async Disk Snapshot Cache (Zero-Blank Cold Start & Switching)

@MainActor
private final class MacSubscriptionFeedCache {
    struct MemoryEntry {
        let signature: SubscriptionListContentSignature
        let illusts: [PixivIllust]
        let novels: [PixivNovel]
        let hasMore: Bool
        let isRateLimited: Bool
        let savedAt: Date
    }

    private struct DiskPayload: Codable, Sendable {
        let signature: SubscriptionListContentSignature
        let illusts: [PixivIllust]
        let novels: [PixivNovel]
        let savedAt: Date
    }

    static let shared = MacSubscriptionFeedCache()

    private let memoryTTL: TimeInterval = 10 * 60
    private let maxMemoryEntries = 20
    private var memoryEntries: [String: MemoryEntry] = [:]
    private let ioQueue = DispatchQueue(label: "com.duke486.pixap.macSubscriptionDiskCache.io")

    private init() {
        NotificationCenter.default.addObserver(
            forName: .pixapAccountDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearMemory()
            }
            Task {
                await SubscriptionSourcePageCache.shared.invalidateAll()
                await SubscriptionPickerCache.shared.invalidateAll()
            }
        }
        NotificationCenter.default.addObserver(
            forName: .pixapDemoModeRestartRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearMemory()
            }
            Task {
                await SubscriptionSourcePageCache.shared.invalidateAll()
                await SubscriptionPickerCache.shared.invalidateAll()
            }
        }
        NotificationCenter.default.addObserver(
            forName: .pixapMuteDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearMemory()
                let rt = PixAPRuntime.shared
                let store = rt.subscriptionListStore
                let acc = rt.activeAccountKey
                Task.detached(priority: .utility) {
                    try? store.invalidateCachedCovers(forAccountKey: acc)
                }
            }
        }
        NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let cat = AppSettingsStore.changeCategory(from: note)
            guard cat.requiresFeedRefetch else { return }
            Task { @MainActor [weak self] in
                self?.clearMemory()
                let rt = PixAPRuntime.shared
                let store = rt.subscriptionListStore
                let acc = rt.activeAccountKey
                Task.detached(priority: .utility) {
                    try? store.invalidateCachedCovers(forAccountKey: acc)
                }
            }
        }
    }

    private func memoryKey(accountKey: String, isDemo: Bool, listId: UUID) -> String {
        "\(isDemo ? "demo" : "live")|\(accountKey)|\(listId.uuidString)"
    }

    private nonisolated static func diskURL(accountKey: String, listId: UUID, isDemo: Bool) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scopePrefix = isDemo ? "demo_" : "live_"
        let cleanScope = scopePrefix + accountKey.unicodeScalars.map { allowed.contains($0) ? String($0) : "_" }.joined()
        let dir = caches
            .appendingPathComponent("PixAPMac", isDirectory: true)
            .appendingPathComponent("subscription_snapshots", isDirectory: true)
            .appendingPathComponent(cleanScope, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sub_\(listId.uuidString).json")
    }

    func getMemory(
        accountKey: String,
        isDemo: Bool,
        listId: UUID,
        signature: SubscriptionListContentSignature
    ) -> MemoryEntry? {
        let key = memoryKey(accountKey: accountKey, isDemo: isDemo, listId: listId)
        guard let entry = memoryEntries[key] else { return nil }
        guard entry.signature == signature else {
            memoryEntries.removeValue(forKey: key)
            return nil
        }
        if Date().timeIntervalSince(entry.savedAt) > memoryTTL {
            memoryEntries.removeValue(forKey: key)
            return nil
        }
        return entry
    }

    func saveMemory(accountKey: String, isDemo: Bool, listId: UUID, entry: MemoryEntry) {
        let key = memoryKey(accountKey: accountKey, isDemo: isDemo, listId: listId)
        if memoryEntries.count >= maxMemoryEntries, memoryEntries[key] == nil {
            if let oldest = memoryEntries.min(by: { $0.value.savedAt < $1.value.savedAt })?.key {
                memoryEntries.removeValue(forKey: oldest)
            }
        }
        memoryEntries[key] = entry
    }

    /// Reads and decodes disk snapshot off the main thread, then replays full content & mute rules.
    nonisolated static func loadDiskAsync(
        accountKey: String,
        listId: UUID,
        signature: SubscriptionListContentSignature,
        isDemo: Bool,
        allowAI: Bool,
        runtime: PixAPRuntime
    ) async -> (illusts: [PixivIllust], novels: [PixivNovel])? {
        let decoded: DiskPayload? = await Task.detached(priority: .userInitiated) {
            guard let url = Self.diskURL(accountKey: accountKey, listId: listId, isDemo: isDemo),
                  let data = try? Data(contentsOf: url),
                  let payload = try? JSONDecoder().decode(DiskPayload.self, from: data),
                  payload.signature == signature else {
                return nil
            }
            return payload
        }.value
        guard let payload = decoded else { return nil }
        let muteSnapshot = await runtime.makeMuteFilterSnapshot()
        let filteredIllusts = payload.illusts.filter {
            !muteSnapshot.isMuted($0, allowAI: allowAI)
                && runtime.evaluateContentFilter(for: $0, allowAI: allowAI) != .hide
        }
        let filteredNovels = payload.novels.filter {
            !muteSnapshot.isMuted($0, allowAI: allowAI)
                && MacHomeNovelFilter.contentFilterDecision(for: $0, allowAI: allowAI, runtime: runtime) != .hide
        }
        if filteredIllusts.isEmpty && filteredNovels.isEmpty {
            return nil
        }
        return (filteredIllusts, filteredNovels)
    }

    func saveDisk(
        accountKey: String,
        listId: UUID,
        signature: SubscriptionListContentSignature,
        isDemo: Bool,
        illusts: [PixivIllust],
        novels: [PixivNovel]
    ) {
        guard let url = Self.diskURL(accountKey: accountKey, listId: listId, isDemo: isDemo) else { return }
        let payload = DiskPayload(
            signature: signature,
            illusts: Array(illusts.prefix(60)),
            novels: Array(novels.prefix(60)),
            savedAt: Date()
        )
        ioQueue.async {
            if let data = try? JSONEncoder().encode(payload) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func clearMemory() {
        memoryEntries.removeAll()
    }
}

// MARK: - Native macOS Subscription Feed ViewModel (`@StateObject` with `deinit` Cancellation)

@MainActor
final class MacSubscriptionFeedModel: ObservableObject {
    private final class CancellationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var startTask: Task<Void, Never>?
        private var engine: SubscriptionFeedEngine?

        func replace(startTask: Task<Void, Never>?, engine: SubscriptionFeedEngine?) {
            let (oldTask, oldEngine): (Task<Void, Never>?, SubscriptionFeedEngine?) = lock.withLock {
                let prev = (self.startTask, self.engine)
                self.startTask = startTask
                self.engine = engine
                return prev
            }
            oldTask?.cancel()
            if let oldEngine, oldEngine !== engine {
                Task { await oldEngine.cancel() }
            }
        }

        func setStartTask(_ task: Task<Void, Never>?) {
            let old: Task<Void, Never>? = lock.withLock {
                let prev = self.startTask
                self.startTask = task
                return prev
            }
            old?.cancel()
        }

        func cancelAll() {
            let (oldTask, oldEngine): (Task<Void, Never>?, SubscriptionFeedEngine?) = lock.withLock {
                let prev = (self.startTask, self.engine)
                self.startTask = nil
                self.engine = nil
                return prev
            }
            oldTask?.cancel()
            if let oldEngine {
                Task { await oldEngine.cancel() }
            }
        }
    }

    @Published var illusts: [PixivIllust] = []
    @Published var novels: [PixivNovel] = []
    @Published var isPreparingContent = false
    @Published var isRateLimited = false
    @Published var hasMore = false
    @Published var hasLoadedAtLeastOnce = false

    private var engine: SubscriptionFeedEngine?
    private let cancellationBox = CancellationBox()
    private var sessionGeneration: UInt64 = 0
    private var lastLoadedSignature: SubscriptionListContentSignature?
    private var lastLoadedAccountKey: String?
    private var lastLoadedIsDemo: Bool?
    private var activeListForResume: SubscriptionList?
    private var activeRuntimeForResume: PixAPRuntime?
    private var isShowingCachedSnapshot = false
    private var illustIdToEngineIndex: [Int: Int] = [:]
    private var novelIdToEngineIndex: [Int: Int] = [:]
    private var illustBookmarkOverrides: [Int: Bool] = [:]
    private var novelBookmarkOverrides: [Int: Bool] = [:]
    private var emptyFilterBackfillRemaining = 0

    deinit {
        cancellationBox.cancelAll()
    }

    func cancel() {
        // Preserve loaded content & signature when idle so returning to `动态 -> 订阅` is 0ms instant.
        if !isPreparingContent && (!illusts.isEmpty || !novels.isEmpty) {
            cancellationBox.setStartTask(nil)
            return
        }
        sessionGeneration &+= 1
        engine = nil
        cancellationBox.cancelAll()
        lastLoadedSignature = nil
        isPreparingContent = false
    }

    func invalidateSignature() {
        lastLoadedSignature = nil
    }

    func startIfNeeded(for list: SubscriptionList, runtime: PixAPRuntime, force: Bool) {
        let accountKey = runtime.activeAccountKey
        let isDemo = runtime.settings.isDemoMode
        let sig = list.contentSignature
        activeListForResume = list
        activeRuntimeForResume = runtime

        if !force {
            // Fast path 0: already showing this exact list with live data.
            let hasCurrentItems = (list.mode == .novel) ? !novels.isEmpty : !illusts.isEmpty
            if sig == lastLoadedSignature,
               lastLoadedAccountKey == accountKey,
               lastLoadedIsDemo == isDemo,
               (engine != nil || hasCurrentItems) {
                return
            }
            // Fast path 1: fresh immutable memory cache (0ms restore across tabs / lists / preview / pinned).
            if let mem = MacSubscriptionFeedCache.shared.getMemory(
                accountKey: accountKey,
                isDemo: isDemo,
                listId: list.id,
                signature: sig
            ) {
                let allowAI = list.filter.aiFilterType == 2
                let filteredIllusts = mem.illusts.filter { runtime.evaluateContentFilter(for: $0, allowAI: allowAI) != .hide }
                let filteredNovels = mem.novels.filter {
                    MacHomeNovelFilter.contentFilterDecision(for: $0, allowAI: allowAI, runtime: runtime) != .hide
                }
                let hasMemItems = (list.mode == .novel) ? !filteredNovels.isEmpty : !filteredIllusts.isEmpty
                if hasMemItems {
                    lastLoadedSignature = sig
                    lastLoadedAccountKey = accountKey
                    lastLoadedIsDemo = isDemo
                    sessionGeneration &+= 1
                    engine = nil
                    cancellationBox.cancelAll()
                    isShowingCachedSnapshot = false
                    illusts = filteredIllusts
                    novels = filteredNovels
                    illustIdToEngineIndex = Dictionary(uniqueKeysWithValues: filteredIllusts.enumerated().map { ($0.element.id, $0.offset) })
                    novelIdToEngineIndex = Dictionary(uniqueKeysWithValues: filteredNovels.enumerated().map { ($0.element.id, $0.offset) })
                    hasMore = mem.hasMore
                    isRateLimited = mem.isRateLimited
                    isPreparingContent = false
                    hasLoadedAtLeastOnce = true
                    return
                }
            }
        }

        let keepExistingForRefresh = force
            && sig == lastLoadedSignature
            && lastLoadedAccountKey == accountKey
            && lastLoadedIsDemo == isDemo
            && ((list.mode == .novel && !novels.isEmpty) || (list.mode == .illust && !illusts.isEmpty))

        lastLoadedSignature = sig
        lastLoadedAccountKey = accountKey
        lastLoadedIsDemo = isDemo
        sessionGeneration &+= 1
        let expectedGen = sessionGeneration
        engine = nil
        cancellationBox.cancelAll()
        if !keepExistingForRefresh {
            illusts = []
            novels = []
            illustIdToEngineIndex = [:]
            novelIdToEngineIndex = [:]
        }
        illustBookmarkOverrides = [:]
        novelBookmarkOverrides = [:]
        emptyFilterBackfillRemaining = 3
        isRateLimited = false
        hasMore = false

        guard !list.isEmptySources else {
            isShowingCachedSnapshot = false
            isPreparingContent = false
            hasLoadedAtLeastOnce = true
            return
        }

        isShowingCachedSnapshot = keepExistingForRefresh
        hasLoadedAtLeastOnce = keepExistingForRefresh
        isPreparingContent = !keepExistingForRefresh

        let dataSource = PixivSubscriptionFeedDataSource(
            api: runtime.api,
            accountKey: accountKey,
            isDemo: isDemo,
            bypassCache: force
        )
        let newEngine = SubscriptionFeedEngine(dataSource: dataSource)
        engine = newEngine
        cancellationBox.replace(startTask: nil, engine: newEngine)
        let capturedStore = runtime.subscriptionListStore
        let capturedCoverEpoch = capturedStore.currentCoverEpoch()

        let task = Task { [weak self, weak newEngine] in
            guard let self, let newEngine else { return }
            // Fast path 2: load disk snapshot asynchronously off the main thread before network arrives.
            if !keepExistingForRefresh,
               let disk = await MacSubscriptionFeedCache.loadDiskAsync(
                   accountKey: accountKey,
                   listId: list.id,
                   signature: sig,
                   isDemo: isDemo,
                   allowAI: list.filter.aiFilterType == 2,
                   runtime: runtime
               ),
               !Task.isCancelled,
               self.sessionGeneration == expectedGen,
               self.engine === newEngine,
               self.illusts.isEmpty,
               self.novels.isEmpty {
                self.illusts = disk.illusts
                self.novels = disk.novels
                self.isShowingCachedSnapshot = true
                self.hasLoadedAtLeastOnce = true
                self.isPreparingContent = false
            }

            let muteSnapshot = await runtime.makeMuteFilterSnapshot()
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            await newEngine.setUpdateHandler { [weak self, weak newEngine] snap in
                Task { @MainActor [weak self, weak newEngine] in
                    guard let self, let newEngine, self.sessionGeneration == expectedGen, self.engine === newEngine else { return }
                    self.applySnapshot(snap, list: list, runtime: runtime, accountKey: accountKey, store: capturedStore, coverEpoch: capturedCoverEpoch, expectedGen: expectedGen)
                }
            }
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            let initial = await newEngine.start(list: list, muteSnapshot: muteSnapshot)
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            self.applySnapshot(initial, list: list, runtime: runtime, accountKey: accountKey, store: capturedStore, coverEpoch: capturedCoverEpoch, expectedGen: expectedGen)
        }
        cancellationBox.setStartTask(task)
    }

    private func resumePaginationFromCachedItems() {
        guard engine == nil,
              let list = activeListForResume,
              let runtime = activeRuntimeForResume,
              !list.isEmptySources else { return }
        let accountKey = runtime.activeAccountKey
        let isDemo = runtime.settings.isDemoMode
        let capturedStore = runtime.subscriptionListStore
        let capturedCoverEpoch = capturedStore.currentCoverEpoch()
        let expectedGen = sessionGeneration
        let seedIllusts = illusts
        let seedNovels = novels

        let dataSource = PixivSubscriptionFeedDataSource(
            api: runtime.api,
            accountKey: accountKey,
            isDemo: isDemo,
            bypassCache: false
        )
        let newEngine = SubscriptionFeedEngine(dataSource: dataSource)
        engine = newEngine
        cancellationBox.replace(startTask: nil, engine: newEngine)
        isShowingCachedSnapshot = true

        let task = Task { [weak self, weak newEngine] in
            guard let self, let newEngine else { return }
            let muteSnapshot = await runtime.makeMuteFilterSnapshot()
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            await newEngine.setUpdateHandler { [weak self, weak newEngine] snap in
                Task { @MainActor [weak self, weak newEngine] in
                    guard let self, let newEngine, self.sessionGeneration == expectedGen, self.engine === newEngine else { return }
                    self.applySnapshot(snap, list: list, runtime: runtime, accountKey: accountKey, store: capturedStore, coverEpoch: capturedCoverEpoch, expectedGen: expectedGen)
                }
            }
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            let initial = await newEngine.resumeFromCachedItems(
                list: list,
                muteSnapshot: muteSnapshot,
                cachedIllusts: seedIllusts,
                cachedNovels: seedNovels
            )
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            self.applySnapshot(initial, list: list, runtime: runtime, accountKey: accountKey, store: capturedStore, coverEpoch: capturedCoverEpoch, expectedGen: expectedGen)
        }
        cancellationBox.setStartTask(task)
    }

    func markVisibleIllust(id: Int) {
        guard let engine, let engineIdx = illustIdToEngineIndex[id] else { return }
        Task { [weak engine] in await engine?.markVisibleMaxIndex(engineIdx) }
    }

    func markVisibleNovel(at displayedIndex: Int) {
        if let engine, novels.indices.contains(displayedIndex) {
            let id = novels[displayedIndex].id
            if let engineIdx = novelIdToEngineIndex[id] {
                Task { [weak engine] in await engine?.markVisibleMaxIndex(engineIdx) }
            }
        }
        if displayedIndex >= max(0, novels.count - 6) {
            loadMore()
        }
    }

    func loadMore() {
        guard hasMore, !isPreparingContent, !isRateLimited else { return }
        if let activeEngine = engine {
            let expectedGen = sessionGeneration
            Task { [weak self, weak activeEngine] in
                guard let self, let activeEngine, self.sessionGeneration == expectedGen, self.engine === activeEngine else { return }
                _ = await activeEngine.loadMore()
            }
        } else {
            // Cache-restored list reached bottom: lazily spawn a dedicated owned engine seeded with cached items.
            resumePaginationFromCachedItems()
        }
    }

    func setIllustBookmark(id: Int, isBookmarked: Bool) {
        illustBookmarkOverrides[id] = isBookmarked
        if let idx = illusts.firstIndex(where: { $0.id == id }) {
            illusts[idx].isBookmarked = isBookmarked
        }
    }

    func setNovelBookmark(id: Int, isBookmarked: Bool) {
        novelBookmarkOverrides[id] = isBookmarked
        if let idx = novels.firstIndex(where: { $0.id == id }) {
            novels[idx].isBookmarked = isBookmarked
        }
    }

    func removeMutedIllusts(using runtime: PixAPRuntime, allowAI: Bool) {
        let current = illusts
        let expectedGen = sessionGeneration
        Task {
            let filtered = await runtime.filterMuted(current, allowAI: allowAI)
            await MainActor.run { [weak self] in
                guard let self, self.sessionGeneration == expectedGen else { return }
                self.illusts = filtered
            }
        }
    }

    private func applySnapshot(
        _ snap: SubscriptionFeedSnapshot,
        list: SubscriptionList,
        runtime: PixAPRuntime,
        accountKey: String,
        store: SubscriptionListStore,
        coverEpoch: UInt64,
        expectedGen: UInt64
    ) {
        isPreparingContent = snap.isPreparingContent
        isRateLimited = snap.isRateLimited
        hasMore = snap.hasMore
        if !snap.isPreparingContent || snap.itemCount > 0 {
            hasLoadedAtLeastOnce = true
        }

        let allowAI = list.filter.aiFilterType == 2
        let displayedCount: Int

        if list.mode == .illust {
            var mapped: [PixivIllust] = []
            var idMap: [Int: Int] = [:]
            mapped.reserveCapacity(snap.illusts.count)
            for (engineIdx, item) in snap.illusts.enumerated() {
                guard runtime.evaluateContentFilter(for: item, allowAI: allowAI) != .hide else { continue }
                var patched = item
                if let override = illustBookmarkOverrides[item.id] {
                    patched.isBookmarked = override
                }
                mapped.append(patched)
                idMap[item.id] = engineIdx
            }
            // Keep cached items on screen while fresh wave is still preparing (or rate-limited with 0 results).
            if mapped.isEmpty && isShowingCachedSnapshot && !illusts.isEmpty && (snap.isPreparingContent || snap.isRateLimited) {
                isPreparingContent = false
                return
            }
            if !mapped.isEmpty || !snap.isPreparingContent {
                isShowingCachedSnapshot = false
            }
            illustIdToEngineIndex = idMap
            illusts = mapped
            displayedCount = mapped.count
        } else {
            var mapped: [PixivNovel] = []
            var idMap: [Int: Int] = [:]
            mapped.reserveCapacity(snap.novels.count)
            for (engineIdx, novel) in snap.novels.enumerated() {
                guard MacHomeNovelFilter.contentFilterDecision(for: novel, allowAI: allowAI, runtime: runtime) != .hide else {
                    continue
                }
                var patched = novel
                if let override = novelBookmarkOverrides[novel.id] {
                    patched.isBookmarked = override
                }
                mapped.append(patched)
                idMap[novel.id] = engineIdx
            }
            if mapped.isEmpty && isShowingCachedSnapshot && !novels.isEmpty && (snap.isPreparingContent || snap.isRateLimited) {
                isPreparingContent = false
                return
            }
            if !mapped.isEmpty || !snap.isPreparingContent {
                isShowingCachedSnapshot = false
            }
            novelIdToEngineIndex = idMap
            novels = mapped
            displayedCount = mapped.count
        }

        if displayedCount > 0 {
            emptyFilterBackfillRemaining = 0
            let sig = list.contentSignature
            let isDemo = runtime.settings.isDemoMode
            MacSubscriptionFeedCache.shared.saveMemory(
                accountKey: accountKey,
                isDemo: isDemo,
                listId: list.id,
                entry: MacSubscriptionFeedCache.MemoryEntry(
                    signature: sig,
                    illusts: illusts,
                    novels: novels,
                    hasMore: hasMore,
                    isRateLimited: isRateLimited,
                    savedAt: Date()
                )
            )
            MacSubscriptionFeedCache.shared.saveDisk(
                accountKey: accountKey,
                listId: list.id,
                signature: sig,
                isDemo: isDemo,
                illusts: illusts,
                novels: novels
            )
        } else if !snap.isPreparingContent,
                  !snap.isRateLimited,
                  snap.hasMore,
                  emptyFilterBackfillRemaining > 0,
                  let activeEngine = engine {
            emptyFilterBackfillRemaining -= 1
            Task { [weak self, weak activeEngine] in
                guard let self, let activeEngine, self.sessionGeneration == expectedGen, self.engine === activeEngine else { return }
                _ = await activeEngine.loadMore()
            }
        }

        let allowClearEmptyCovers = !snap.isPreparingContent && !snap.isRateLimited && snap.coverCandidateURLs.isEmpty
        if !snap.coverCandidateURLs.isEmpty || allowClearEmptyCovers {
            let listId = list.id
            let expectedSig = list.contentSignature
            let candidates = snap.coverCandidateURLs
            Task.detached(priority: .utility) {
                _ = try? store.updateCoverURLsIfEligible(
                    listId: listId,
                    forAccountKey: accountKey,
                    candidateURLs: candidates,
                    expectedSignature: expectedSig,
                    expectedCoverEpoch: coverEpoch,
                    allowClearWhenEmpty: allowClearEmptyCovers
                )
            }
        }
    }
}

// MARK: - Reusable Live Dual-Mode Feed Session View (Used by Dynamic Tab, Pinned Sidebar & Preview)

struct MacSubscriptionFeedSessionView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var model = MacSubscriptionFeedModel()

    let list: SubscriptionList
    let isActive: Bool
    var allowGlobalRefresh: Bool = true
    var refreshToken: Int = 0
    var headerView: AnyView? = nil
    var onEditList: (() -> Void)? = nil

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    var body: some View {
        let allowAI = list.filter.aiFilterType == 2
        ZStack(alignment: .bottom) {
            feedCanvas(allowAI: allowAI)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating bottom endless progress bar when loading more or rate limited
            if displayedCount > 0 && (model.isPreparingContent || model.isRateLimited) {
                bottomLoadingRibbon
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            if isActive {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: false)
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: false)
            } else {
                model.cancel()
            }
        }
        .onChange(of: list) { _, updated in
            if isActive {
                model.startIfNeeded(for: updated, runtime: appState.runtime, force: false)
            } else {
                model.invalidateSignature()
            }
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            guard isActive && allowGlobalRefresh else { return }
            model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
        }
        .onChange(of: refreshToken) { _, _ in
            guard isActive else { return }
            model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
        }
        .onChange(of: appState.sessionIdentity) { _, _ in
            MacSubscriptionFeedCache.shared.clearMemory()
            model.invalidateSignature()
            if isActive {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapIllustBookmarkDidChange)) { note in
            guard let id = note.userInfo?["illustId"] as? Int,
                  let isBookmarked = note.userInfo?["isBookmarked"] as? Bool else { return }
            model.setIllustBookmark(id: id, isBookmarked: isBookmarked)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMacNovelBookmarkDidChange)) { note in
            guard let id = note.userInfo?["novelId"] as? Int,
                  let isBookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
            model.setNovelBookmark(id: id, isBookmarked: isBookmarked)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            model.invalidateSignature()
            if isActive {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { note in
            let cat = AppSettingsStore.changeCategory(from: note)
            guard cat.requiresFeedRefetch else { return }
            model.invalidateSignature()
            if isActive {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
            }
        }
    }

    private var displayedCount: Int {
        list.mode == .illust ? model.illusts.count : model.novels.count
    }

    @ViewBuilder
    private func feedCanvas(allowAI: Bool) -> some View {
        if list.isEmptySources {
            VStack(spacing: 0) {
                if let headerView { headerView }
                emptyState(message: t("subscription_preview_empty_sources", "暂未添加标签或作者"))
            }
        } else if model.isPreparingContent && displayedCount == 0 {
            VStack(spacing: 0) {
                if let headerView { headerView }
                initialPreparingView
            }
        } else if model.hasLoadedAtLeastOnce && displayedCount == 0 {
            VStack(spacing: 0) {
                if let headerView { headerView }
                emptyState(
                    message: model.isRateLimited
                        ? t("subscription_rate_limited_hint", "请求过于频繁，请稍后再试")
                        : t("subscription_preview_no_results", "这里什么也没有喵")
                )
            }
        } else if list.mode == .illust {
            MacWaterfallCollectionView(
                illusts: model.illusts,
                rankOffset: nil,
                isLoadingMore: model.isPreparingContent || model.isRateLimited,
                showLoadingFooter: false,
                allowAI: allowAI,
                headerView: headerView,
                onReachEnd: { model.loadMore() },
                onVisibleMaxIllustIDChanged: { id in model.markVisibleIllust(id: id) },
                onAction: { action in
                    appState.handleArtworkAction(
                        action,
                        onBookmarkChanged: { id, state in
                            model.setIllustBookmark(id: id, isBookmarked: state)
                        },
                        onMuted: { _ in
                            model.removeMutedIllusts(using: appState.runtime, allowAI: allowAI)
                        }
                    )
                }
            )
        } else {
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    if let headerView { headerView }
                    MacNovelCardGridView(
                        novels: model.novels,
                        rankOffset: nil,
                        isLoadingMore: model.isPreparingContent || model.isRateLimited,
                        showLoadingFooter: false,
                        onReachEnd: { model.loadMore() },
                        onItemAppear: { idx in model.markVisibleNovel(at: idx) },
                        onAction: { action in
                            appState.handleNovelAction(action) { id, state in
                                model.setNovelBookmark(id: id, isBookmarked: state)
                            }
                        }
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 56)
                }
            }
        }
    }

    private var initialPreparingView: some View {
        VStack(spacing: 12) {
            MacSpotlightEndlessProgressBar(isAnimating: true)
                .frame(maxWidth: 320)
            Text(t("subscription_preparing_content", "准备清单内容…"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var bottomLoadingRibbon: some View {
        VStack(spacing: 6) {
            if model.isPreparingContent {
                MacSpotlightEndlessProgressBar(isAnimating: true)
                    .frame(width: 240)
                Text(t("subscription_preparing_content", "准备清单内容…"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            } else if model.isRateLimited {
                Label(
                    t("subscription_rate_limited_hint", "请求过于频繁，已自动放慢加载速度"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        .padding(.bottom, 16)
    }

    private func emptyState(message: String) -> some View {
        VStack(spacing: 12) {
            Text(list.emptyKaomoji)
                .font(.system(size: 32, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if let onEditList {
                Button(t("edit", "编辑"), action: onEditList)
                    .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}

// MARK: - Dynamic -> Subscriptions Tab View (4th Tab in `MacFeedView`)

struct MacSubscriptionDynamicTabView: View {
    @EnvironmentObject private var appState: MacAppState
    let isActive: Bool

    @State private var lists: [SubscriptionList] = []
    @State private var selectedListId: UUID?

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    private var isSingleEmptyDefaultList: Bool {
        lists.count == 1 && lists[0].isEmptySources
    }

    private var activeList: SubscriptionList? {
        if let selectedListId, let hit = lists.first(where: { $0.id == selectedListId }) {
            return hit
        }
        return lists.first
    }

    var body: some View {
        let _ = appState.subscriptionListsRevision
        Group {
            if isSingleEmptyDefaultList, let defaultList = lists.first {
                ScrollView {
                    HStack {
                        Spacer(minLength: 0)
                        MacSubscriptionEmptyOnboardingCard(
                            language: lang,
                            primaryActionTitle: String(
                                format: t("subscription_edit_named_format", "编辑「%@」"),
                                defaultList.name
                            )
                        ) {
                            appState.pushDestination(.subscriptionEditor(listId: defaultList.id))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(24)
                }
            } else if let list = activeList {
                MacSubscriptionFeedSessionView(
                    list: list,
                    isActive: isActive,
                    allowGlobalRefresh: appState.navigationPath.isEmpty,
                    headerView: AnyView(listSwitcherHeader(activeList: list)),
                    onEditList: {
                        appState.pushDestination(.subscriptionEditor(listId: list.id))
                    }
                )
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { reloadLists() }
        .onChange(of: appState.subscriptionListsRevision) { _, _ in reloadLists() }
        .onChange(of: appState.sessionIdentity) { _, _ in
            selectedListId = nil
            reloadLists()
        }
    }

    private func listSwitcherHeader(activeList: SubscriptionList) -> some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(lists) { item in
                        let selected = item.id == activeList.id
                        MacFeedPillButton(title: item.name, isSelected: selected) {
                            selectedListId = item.id
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            Button {
                appState.pushDestination(.subscriptionEditor(listId: activeList.id))
            } label: {
                Label(t("edit", "编辑"), systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func reloadLists() {
        let rt = appState.runtime
        let loaded = (try? rt.subscriptionListStore.lists(
            forAccountKey: rt.activeAccountKey,
            defaultListName: t("subscription_default_list_name", "默认清单")
        )) ?? []
        lists = loaded
        if let sel = selectedListId, !loaded.contains(where: { $0.id == sel }) {
            selectedListId = loaded.first?.id
        } else if selectedListId == nil {
            selectedListId = loaded.first?.id
        }
    }
}

// MARK: - Single-List Feed View (For Pinned macOS Sidebar Entry & Manager Preview)

struct MacSubscriptionSingleListFeedView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let listId: UUID
    var isPreviewMode: Bool = false

    @State private var list: SubscriptionList?

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    var body: some View {
        let _ = appState.subscriptionListsRevision
        Group {
            if let list {
                MacSubscriptionFeedSessionView(
                    list: list,
                    isActive: true,
                    allowGlobalRefresh: isPreviewMode || appState.navigationPath.isEmpty,
                    refreshToken: isPreviewMode ? 0 : appState.pinnedSubscriptionRefreshRevision,
                    headerView: AnyView(headerStrip(for: list)),
                    onEditList: {
                        appState.pushDestination(.subscriptionEditor(listId: list.id))
                    }
                )
                .navigationTitle(list.name)
            } else {
                VStack(spacing: 10) {
                    Text("(・ω・)")
                        .font(.system(size: 30, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(t("subscription_list_not_found", "该订阅清单不存在或已被删除"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { reloadList() }
        .onChange(of: listId) { _, _ in reloadList() }
        .onChange(of: appState.subscriptionListsRevision) { _, _ in reloadList() }
        .onChange(of: appState.sessionIdentity) { _, _ in reloadList() }
    }

    private func headerStrip(for list: SubscriptionList) -> some View {
        HStack(spacing: 10) {
            if isPreviewMode {
                HStack(spacing: 6) {
                    Image(systemName: "eye")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(t("subscription_preview_banner", "预览 · 日常浏览请前往「动态 → 订阅」"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: list.mode == .novel ? "book.closed" : "photo")
                        .foregroundStyle(Color.accentColor)
                    Text(list.name)
                        .font(.subheadline.weight(.semibold))
                }
            }

            Spacer(minLength: 8)

            Button {
                togglePin(list)
            } label: {
                Label(
                    list.isPinnedToMacSidebar
                        ? t("subscription_unpin_short", "取消固定")
                        : t("subscription_pin_short", "固定"),
                    systemImage: list.isPinnedToMacSidebar ? "pin.fill" : "pin"
                )
                .font(.caption.weight(.medium))
            }
            .buttonStyle(.glass)
            .controlSize(.small)

            Button {
                appState.pushDestination(.subscriptionEditor(listId: list.id))
            } label: {
                Text(t("edit", "编辑"))
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(colorScheme == .dark ? Color.white.opacity(0.03) : Color.primary.opacity(0.02))
    }

    private func reloadList() {
        let rt = appState.runtime
        let all = (try? rt.subscriptionListStore.lists(
            forAccountKey: rt.activeAccountKey,
            defaultListName: t("subscription_default_list_name", "默认清单")
        )) ?? []
        list = all.first(where: { $0.id == listId })
    }

    private func togglePin(_ current: SubscriptionList) {
        let rt = appState.runtime
        let target = !current.isPinnedToMacSidebar
        do {
            _ = try rt.subscriptionListStore.setPinnedToMacSidebar(
                target,
                listId: current.id,
                forAccountKey: rt.activeAccountKey
            )
            reloadList()
            appState.showToast(
                target
                    ? t("subscription_pinned_toast", "已固定到侧边栏")
                    : t("subscription_unpinned_toast", "已从侧边栏取消固定")
            )
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}

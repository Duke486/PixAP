import AppKit
import PixAPCore
import SwiftUI

// MARK: - Spotlight-Style Endless Horizontal Progress Bar (Pure CoreAnimation GPU Layer)

struct MacSpotlightEndlessProgressBar: View {
    var isAnimating: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        MacSpotlightProgressNSViewRepresentable(
            isAnimating: isAnimating,
            reduceMotion: reduceMotion,
            isDark: colorScheme == .dark
        )
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

private struct MacSpotlightProgressNSViewRepresentable: NSViewRepresentable {
    let isAnimating: Bool
    let reduceMotion: Bool
    let isDark: Bool

    func makeNSView(context: Context) -> MacSpotlightProgressNSView {
        MacSpotlightProgressNSView()
    }

    func updateNSView(_ nsView: MacSpotlightProgressNSView, context: Context) {
        nsView.configure(isAnimating: isAnimating, reduceMotion: reduceMotion, isDark: isDark)
    }
}

private final class MacSpotlightProgressNSView: NSView {
    private let trackLayer = CALayer()
    private let barLayer = CAGradientLayer()
    private var isAnimating = false
    private var reduceMotion = false
    private var isDark = false
    private var lastAnimatedWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        guard let root = layer else { return }
        root.masksToBounds = true
        trackLayer.masksToBounds = true
        barLayer.startPoint = CGPoint(x: 0, y: 0.5)
        barLayer.endPoint = CGPoint(x: 1, y: 0.5)
        trackLayer.addSublayer(barLayer)
        root.addSublayer(trackLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let w = max(1, bounds.width)
        let h = max(1, bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = bounds
        trackLayer.cornerRadius = h * 0.5
        barLayer.cornerRadius = h * 0.5
        if abs(w - lastAnimatedWidth) > 0.5 {
            syncAnimation(width: w, height: h)
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            barLayer.removeAllAnimations()
            lastAnimatedWidth = 0
        } else {
            syncAnimation(width: max(1, bounds.width), height: max(1, bounds.height))
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func configure(isAnimating: Bool, reduceMotion: Bool, isDark: Bool) {
        let changedState = (self.isAnimating != isAnimating || self.reduceMotion != reduceMotion)
        self.isAnimating = isAnimating
        self.reduceMotion = reduceMotion
        self.isDark = isDark
        applyColors()
        if changedState || lastAnimatedWidth == 0 {
            syncAnimation(width: max(1, bounds.width), height: max(1, bounds.height))
        }
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = NSColor.controlAccentColor
            let trackAlpha: CGFloat = isDark ? 0.14 : 0.10
            trackLayer.backgroundColor = NSColor.labelColor.withAlphaComponent(trackAlpha).cgColor
            barLayer.colors = [
                accent.withAlphaComponent(0.55).cgColor,
                accent.cgColor,
                accent.withAlphaComponent(0.75).cgColor,
            ]
        }
    }

    private func syncAnimation(width w: CGFloat, height h: CGFloat) {
        barLayer.removeAllAnimations()
        lastAnimatedWidth = w
        guard isAnimating, window != nil, w > 2 else {
            barLayer.isHidden = true
            return
        }
        barLayer.isHidden = false
        if reduceMotion {
            barLayer.frame = CGRect(x: 0, y: 0, width: w * 0.42, height: h)
            return
        }
        let barW = max(36, w * 0.34)
        barLayer.bounds = CGRect(x: 0, y: 0, width: barW, height: h)
        barLayer.position = CGPoint(x: -barW * 0.5, y: h * 0.5)

        let posAnim = CABasicAnimation(keyPath: "position.x")
        posAnim.fromValue = -barW * 0.5
        posAnim.toValue = w + barW * 0.5
        posAnim.duration = 1.45
        posAnim.repeatCount = .infinity
        posAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        posAnim.isRemovedOnCompletion = false
        barLayer.add(posAnim, forKey: "spotlightSweep")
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
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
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
                        Color.clear
                            .overlay {
                                MacAsyncImageView(urlString: url, maxPixelSize: 480, contentMode: .fill)
                            }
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
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75)
            )
    }

    private func quadCell(_ url: String) -> some View {
        Color.clear
            .overlay {
                MacAsyncImageView(urlString: url, maxPixelSize: 280, contentMode: .fill)
            }
            .clipped()
    }
}

// MARK: - Ultra-Faint Monochrome Schematic (Manager Empty State — Linear/Waitlist Inspired)

struct MacSubscriptionMonochromeEmptySchematicView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var strokeColor: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.10)
    }

    private var surfaceBack: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.028)
    }

    private var surfaceFront: Color {
        colorScheme == .dark ? Color.white.opacity(0.045) : Color.white.opacity(0.72)
    }

    private var blockStrong: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.075)
    }

    private var blockSoft: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.045)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(surfaceBack)
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(strokeColor.opacity(0.75), lineWidth: 0.75)
                )
                .frame(width: 224, height: 114)
                .rotationEffect(.degrees(-3.5))
                .offset(x: -10, y: 6)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "number")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Color.primary.opacity(colorScheme == .dark ? 0.30 : 0.24))
                        Capsule()
                            .fill(blockStrong)
                            .frame(width: 28, height: 4.5)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(blockSoft, in: Capsule())

                    HStack(spacing: 4) {
                        Circle()
                            .fill(blockStrong)
                            .frame(width: 10, height: 10)
                        Capsule()
                            .fill(blockStrong)
                            .frame(width: 26, height: 4.5)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(blockSoft, in: Capsule())

                    Spacer(minLength: 0)
                }

                HStack(alignment: .top, spacing: 7) {
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(blockStrong)
                            .frame(height: 36)
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(blockSoft)
                            .frame(height: 20)
                    }
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(blockSoft)
                            .frame(height: 22)
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(blockStrong)
                            .frame(height: 34)
                    }
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(blockStrong.opacity(0.85))
                            .frame(height: 30)
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(blockSoft)
                            .frame(height: 26)
                    }
                }
            }
            .padding(13)
            .frame(width: 224, height: 118)
            .background {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(surfaceFront)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.03), radius: 10, y: 4)
        }
        .frame(width: 244, height: 134)
        .accessibilityHidden(true)
    }
}

// MARK: - Native Apple Welcome-Style Guide Popover (Pure Canvas, Zero Cards, Bare SF Symbols)

struct MacSubscriptionGuidePopoverView: View {
    let language: AppLanguage
    @Environment(\.dismiss) private var dismiss

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        let guideContent = VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(t("subscription_lists", "订阅清单"))
                    .font(.title2.weight(.bold))
            }
            .padding(.bottom, 2)

            featureRow(
                symbol: "number.circle.fill",
                title: t("subscription_guide_tag_title", "点按标签，直接订阅"),
                detail: t("subscription_guide_tag_body", "在作品页点按任意标签，即可直接加入订阅清单或新建清单，刷图时随手追角色、作品与题材。")
            )

            featureRow(
                symbol: "person.crop.circle.badge.plus",
                title: t("subscription_guide_creator_title", "作者主页一键加入"),
                detail: t("subscription_guide_creator_body", "在作者主页点按「加入清单」，把喜欢的作者放进同一个订阅清单里一起追更。")
            )

            featureRow(
                symbol: "square.grid.2x2.fill",
                title: t("subscription_guide_feed_title", "打造专属动态"),
                detail: t("subscription_guide_feed_body", "在动态中随时切换不同订阅主题，插画与小说分开浏览，还支持筛选与屏蔽词。")
            )
        }
        .padding(24)

        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .vertical) {
                guideContent
                ScrollView {
                    guideContent
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            HStack {
                Spacer()
                Button(t("done", "完成")) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 18)
        }
        .frame(width: 420)
        .frame(maxHeight: 520)
    }

    private func featureRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28, alignment: .center)
                .padding(.top, 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Single-Focus Centered Hero Empty State (Dynamic -> Subscriptions)

struct MacSubscriptionDynamicEmptyHeroView: View {
    let language: AppLanguage
    let primaryActionTitle: String
    let onPrimaryAction: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(spacing: 0) {
            heroLayeredIllustration
                .padding(.bottom, 24)

            Text(t("subscription_empty_dynamic_title", "订阅喜欢的标签与作者"))
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .padding(.bottom, 8)

            Text(t("subscription_empty_dynamic_body", "在作品页点按标签即可直接订阅，\n也可以在订阅清单里自由组合。"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 320)
                .padding(.bottom, 22)

            Button(action: onPrimaryAction) {
                Text(primaryActionTitle)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(24)
    }

    private var heroLayeredIllustration: some View {
        let border = Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10)
        let cardSurface = colorScheme == .dark ? Color(white: 0.12) : Color(nsColor: .controlBackgroundColor)
        let backSurface = Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.03)
        let neutralStrong = Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08)
        let neutralSoft = Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)
        let accentSoft = Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.16)

        return ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(backSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(border.opacity(0.75), lineWidth: 0.75)
                )
                .frame(width: 240, height: 138)
                .rotationEffect(.degrees(-4))
                .offset(x: -10, y: 8)

            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "number")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                        Capsule()
                            .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.62 : 0.42))
                            .frame(width: 34, height: 5)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(accentSoft, in: Capsule())

                    HStack(spacing: 5) {
                        Image(systemName: "person.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Capsule()
                            .fill(neutralStrong)
                            .frame(width: 32, height: 5)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(neutralSoft, in: Capsule())

                    Spacer(minLength: 0)
                }

                HStack(alignment: .top, spacing: 7) {
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accentSoft)
                            .frame(height: 46)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(neutralSoft)
                            .frame(height: 26)
                    }
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(neutralStrong)
                            .frame(height: 28)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(neutralSoft)
                            .frame(height: 44)
                    }
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(neutralSoft)
                            .frame(height: 38)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(accentSoft.opacity(0.7))
                            .frame(height: 34)
                    }
                }
            }
            .padding(14)
            .frame(width: 244, height: 142)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(border, lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.06), radius: 14, y: 6)
        }
        .frame(width: 266, height: 162)
        .accessibilityHidden(true)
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
        let rateLimitedUntil: Date?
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

    private var rateLimitedUntil: Date?
    private var rateLimitWakeTask: Task<Void, Never>?
    private var engine: SubscriptionFeedEngine?
    private let cancellationBox = CancellationBox()
    private var sessionGeneration: UInt64 = 0
    private var lastLoadedSignature: SubscriptionListContentSignature?
    private var lastLoadedAccountKey: String?
    private var lastLoadedIsDemo: Bool?
    private var activeListForResume: SubscriptionList?
    private var activeRuntimeForResume: PixAPRuntime?
    private var isShowingCachedSnapshot = false
    private var isExplicitRefreshSession = false
    private var illustIdToEngineIndex: [Int: Int] = [:]
    private var novelIdToEngineIndex: [Int: Int] = [:]
    private var illustBookmarkOverrides: [Int: Bool] = [:]
    private var novelBookmarkOverrides: [Int: Bool] = [:]
    private var emptyFilterBackfillRemaining = 0
    private var isLoadingMoreInFlight = false
    private var lastLoadMoreItemCount = -1
    private var lastZeroGrowthEndedAt: Date = .distantPast
    private var viewportShortfallFillRemaining = 3

    deinit {
        cancellationBox.cancelAll()
    }

    func cancel() {
        // Preserve loaded content & signature when truly idle so returning to `动态 -> 订阅` is 0ms instant.
        if !isPreparingContent && !isLoadingMoreInFlight && (!illusts.isEmpty || !novels.isEmpty) {
            cancellationBox.setStartTask(nil)
            return
        }
        sessionGeneration &+= 1
        engine = nil
        cancellationBox.cancelAll()
        lastLoadedSignature = nil
        isLoadingMoreInFlight = false
        lastLoadMoreItemCount = -1
        lastZeroGrowthEndedAt = .distantPast
        viewportShortfallFillRemaining = 3
        if isPreparingContent { isPreparingContent = false }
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
                    isLoadingMoreInFlight = false
                    lastLoadMoreItemCount = -1
                    lastZeroGrowthEndedAt = .distantPast
                    viewportShortfallFillRemaining = 3
                    isShowingCachedSnapshot = false
                    illusts = filteredIllusts
                    novels = filteredNovels
                    illustIdToEngineIndex = Dictionary(uniqueKeysWithValues: filteredIllusts.enumerated().map { ($0.element.id, $0.offset) })
                    novelIdToEngineIndex = Dictionary(uniqueKeysWithValues: filteredNovels.enumerated().map { ($0.element.id, $0.offset) })
                    hasMore = mem.hasMore
                    if let until = mem.rateLimitedUntil, until > Date() {
                        isRateLimited = true
                        rateLimitedUntil = until
                        scheduleRateLimitWakeup(until: until, expectedGen: sessionGeneration)
                    } else {
                        isRateLimited = false
                        rateLimitedUntil = nil
                        rateLimitWakeTask?.cancel()
                        rateLimitWakeTask = nil
                    }
                    isPreparingContent = false
                    hasLoadedAtLeastOnce = true
                    if list.coverURLs.count < SubscriptionListLimits.maxCoverURLs {
                        var candidates: [String] = []
                        var seen = Set<String>()
                        if list.mode == .illust {
                            for item in filteredIllusts {
                                guard runtime.evaluateContentFilter(for: item, allowAI: allowAI) == .show else { continue }
                                let raw = item.imageUrls.squareMedium.isEmpty ? item.imageUrls.medium : item.imageUrls.squareMedium
                                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty, SubscriptionCreatorItem.isAllowedRemoteCoverURL(trimmed), seen.insert(trimmed).inserted else { continue }
                                candidates.append(trimmed)
                                if candidates.count >= SubscriptionListLimits.maxCoverURLs { break }
                            }
                        } else {
                            for item in filteredNovels {
                                guard MacHomeNovelFilter.contentFilterDecision(for: item, allowAI: allowAI, runtime: runtime) == .show else { continue }
                                let raw = item.imageUrls.medium.isEmpty ? item.imageUrls.squareMedium : item.imageUrls.medium
                                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty, SubscriptionCreatorItem.isAllowedRemoteCoverURL(trimmed), seen.insert(trimmed).inserted else { continue }
                                candidates.append(trimmed)
                                if candidates.count >= SubscriptionListLimits.maxCoverURLs { break }
                            }
                        }
                        if !candidates.isEmpty {
                            let capturedStore = runtime.subscriptionListStore
                            let capturedCoverEpoch = capturedStore.currentCoverEpoch()
                            let listId = list.id
                            let expectedSig = list.contentSignature
                            Task.detached(priority: .utility) {
                                _ = try? capturedStore.updateCoverURLsIfEligible(
                                    listId: listId,
                                    forAccountKey: accountKey,
                                    candidateURLs: candidates,
                                    expectedSignature: expectedSig,
                                    expectedCoverEpoch: capturedCoverEpoch
                                )
                            }
                        }
                    }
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
        isLoadingMoreInFlight = false
        lastLoadMoreItemCount = -1
        lastZeroGrowthEndedAt = .distantPast
        viewportShortfallFillRemaining = 3
        isRateLimited = false
        hasMore = false
        isExplicitRefreshSession = force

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
    }

    /// Bounded auto-fill when local/AI filters shrink visible items below one viewport height
    /// (preventing a missing scrollbar), strictly capped at 3 waves so it can never loop or cause 429.
    func loadMoreForViewportShortfall() {
        guard viewportShortfallFillRemaining > 0,
              hasMore,
              !isPreparingContent,
              !isLoadingMoreInFlight else { return }
        if isRateLimited {
            if let until = rateLimitedUntil, until > Date() { return }
            isRateLimited = false
            rateLimitedUntil = nil
        }
        viewportShortfallFillRemaining -= 1
        loadMore(bypassZeroGrowthCooldown: true)
    }

    func resetViewportShortfallBudget() {
        viewportShortfallFillRemaining = 3
    }

    func loadMore(bypassZeroGrowthCooldown: Bool = false) {
        if isRateLimited {
            if let until = rateLimitedUntil, until > Date() {
                return
            }
            isRateLimited = false
            rateLimitedUntil = nil
        }
        guard hasMore, !isPreparingContent, !isLoadingMoreInFlight else { return }
        let currentCount = max(illusts.count, novels.count)
        if !bypassZeroGrowthCooldown,
           currentCount == lastLoadMoreItemCount,
           Date().timeIntervalSince(lastZeroGrowthEndedAt) < 1.2 {
            return
        }
        isLoadingMoreInFlight = true
        lastLoadMoreItemCount = currentCount
        if let activeEngine = engine {
            let expectedGen = sessionGeneration
            Task { [weak self, weak activeEngine] in
                guard let self, let activeEngine, self.sessionGeneration == expectedGen, self.engine === activeEngine else { return }
                let snap = await activeEngine.loadMore()
                if !snap.isPreparingContent, self.sessionGeneration == expectedGen {
                    self.isLoadingMoreInFlight = false
                }
            }
        } else {
            // Cache-restored list reached bottom: lazily spawn a dedicated owned engine seeded with cached items.
            resumePaginationFromCachedItems()
        }
    }

    private func scheduleRateLimitWakeup(until: Date, expectedGen: UInt64) {
        rateLimitWakeTask?.cancel()
        let delay = max(0.05, until.timeIntervalSinceNow)
        rateLimitWakeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled, self.sessionGeneration == expectedGen else { return }
            self.isRateLimited = false
            self.rateLimitedUntil = nil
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
        if !snap.isPreparingContent {
            if isLoadingMoreInFlight {
                let nextCount = list.mode == .illust ? snap.illusts.count : snap.novels.count
                if nextCount <= lastLoadMoreItemCount {
                    lastZeroGrowthEndedAt = Date()
                }
            }
            isLoadingMoreInFlight = false
        }
        if isPreparingContent != snap.isPreparingContent {
            isPreparingContent = snap.isPreparingContent
        }
        if isRateLimited != snap.isRateLimited {
            isRateLimited = snap.isRateLimited
        }
        rateLimitedUntil = snap.rateLimitedUntil
        rateLimitWakeTask?.cancel()
        rateLimitWakeTask = nil
        if hasMore != snap.hasMore {
            hasMore = snap.hasMore
        }
        if (!snap.isPreparingContent || snap.itemCount > 0) && !hasLoadedAtLeastOnce {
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
                    rateLimitedUntil: rateLimitedUntil,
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
            Task { [weak self, weak activeEngine] in
                guard let self, let activeEngine, self.sessionGeneration == expectedGen, self.engine === activeEngine else { return }
                let nextSnap = await activeEngine.loadMore()
                if nextSnap.isPreparingContent, self.sessionGeneration == expectedGen, self.emptyFilterBackfillRemaining > 0 {
                    self.emptyFilterBackfillRemaining -= 1
                }
            }
        }

        let allowClearEmptyCovers = !snap.isPreparingContent && !snap.isRateLimited && snap.coverCandidateURLs.isEmpty
        if !snap.coverCandidateURLs.isEmpty || allowClearEmptyCovers {
            let listId = list.id
            let expectedSig = list.contentSignature
            let candidates = snap.coverCandidateURLs
            let forceCover = isExplicitRefreshSession && !snap.coverCandidateURLs.isEmpty
            Task.detached(priority: .utility) {
                _ = try? store.updateCoverURLsIfEligible(
                    listId: listId,
                    forAccountKey: accountKey,
                    candidateURLs: candidates,
                    expectedSignature: expectedSig,
                    expectedCoverEpoch: coverEpoch,
                    allowClearWhenEmpty: allowClearEmptyCovers,
                    force: forceCover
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

    private struct NovelScrollMetrics: Equatable {
        let contentOffsetY: CGFloat
        let visibleMaxY: CGFloat
        let contentHeight: CGFloat
        let viewportHeight: CGFloat
    }

    private final class ScrollMetricsBox {
        var latest = NovelScrollMetrics(contentOffsetY: 0, visibleMaxY: 0, contentHeight: 0, viewportHeight: 0)
    }

    @State private var scrollMetricsBox = ScrollMetricsBox()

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
                        onReachEnd: nil,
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
            .scrollBounceBehavior(.always, axes: .vertical)
            .onScrollGeometryChange(for: NovelScrollMetrics.self) { geo in
                NovelScrollMetrics(
                    contentOffsetY: geo.contentOffset.y,
                    visibleMaxY: geo.visibleRect.maxY,
                    contentHeight: geo.contentSize.height,
                    viewportHeight: geo.containerSize.height
                )
            } action: { oldValue, newValue in
                scrollMetricsBox.latest = newValue
                guard newValue.contentHeight > 0, newValue.viewportHeight > 0 else { return }
                // 1) If local/AI filters left fewer items than one full viewport (no scrollbar yet),
                //    allow bounded auto-fill (max 3 waves) until a scrollable page is established.
                if newValue.contentHeight < newValue.viewportHeight + 80 {
                    model.loadMoreForViewportShortfall()
                    return
                }
                // 2) Once the viewport is filled, NEVER auto-fetch at y = 0; only trigger when the user
                //    genuinely scrolls downward (including gentle 120Hz trackpad deltas > 0.25pt/frame)
                //    while contentHeight is stable and within 320pt of the bottom.
                guard oldValue.contentHeight > 0,
                      abs(newValue.contentHeight - oldValue.contentHeight) < 0.5 else { return }
                let scrolledDown = (newValue.contentOffsetY > oldValue.contentOffsetY + 0.25)
                    || (newValue.visibleMaxY > oldValue.visibleMaxY + 0.25)
                let distanceToBottom = newValue.contentHeight - newValue.visibleMaxY
                if scrolledDown {
                    model.resetViewportShortfallBudget()
                    if distanceToBottom <= 320 {
                        model.loadMore()
                    }
                }
            }
            .onChange(of: model.isPreparingContent) { wasPreparing, nowPreparing in
                guard wasPreparing, !nowPreparing else { return }
                let m = scrollMetricsBox.latest
                if m.contentHeight > 0, m.viewportHeight > 0, m.contentHeight < m.viewportHeight + 80 {
                    model.loadMoreForViewportShortfall()
                }
            }
        }
    }

    private var initialPreparingView: some View {
        VStack(spacing: 12) {
            MacSpotlightEndlessProgressBar(isAnimating: isActive)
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
                MacSpotlightEndlessProgressBar(isAnimating: isActive)
                    .frame(width: 240)
                Text(t("subscription_preparing_content", "准备清单内容…"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            } else if model.isRateLimited {
                Label(
                    t("subscription_rate_limited_hint", "请求较频繁，已自动放慢加载速度"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            Capsule()
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        }
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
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

    private struct NovelScrollMetrics: Equatable {
        let contentOffsetY: CGFloat
        let visibleMaxY: CGFloat
        let contentHeight: CGFloat
        let viewportHeight: CGFloat
    }

    private final class ScrollMetricsBox {
        var latest = NovelScrollMetrics(contentOffsetY: 0, visibleMaxY: 0, contentHeight: 0, viewportHeight: 0)
    }

    @State private var scrollMetricsBox = ScrollMetricsBox()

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
            if isSingleEmptyDefaultList {
                GeometryReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            Spacer(minLength: 16)
                            MacSubscriptionDynamicEmptyHeroView(
                                language: lang,
                                primaryActionTitle: t("subscription_go_to_manager", "前往订阅清单")
                            ) {
                                appState.selectedPinnedSubscriptionId = nil
                                appState.selectedSection = .subscriptions
                            }
                            .frame(maxWidth: 480)
                            Spacer(minLength: 24)
                        }
                        .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - 48))
                        .padding(24)
                    }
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
                Label(t("edit", "编辑"), systemImage: "pencil")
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

    private struct NovelScrollMetrics: Equatable {
        let contentOffsetY: CGFloat
        let visibleMaxY: CGFloat
        let contentHeight: CGFloat
        let viewportHeight: CGFloat
    }

    private final class ScrollMetricsBox {
        var latest = NovelScrollMetrics(contentOffsetY: 0, visibleMaxY: 0, contentHeight: 0, viewportHeight: 0)
    }

    @State private var scrollMetricsBox = ScrollMetricsBox()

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
                    onEditList: isPreviewMode ? nil : {
                        appState.pushDestination(.subscriptionEditor(listId: list.id))
                    }
                )
                .navigationTitle(list.name)
            } else {
                VStack(spacing: 10) {
                    Text("(・ω・)")
                        .font(.system(size: 30, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(t("subscription_list_not_found", "未找到该订阅清单"))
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
                    Text(list.name)
                        .font(.subheadline.weight(.semibold))
                    Text(t("subscription_preview_action", "预览"))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), in: Capsule())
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

            if !isPreviewMode {
                Button {
                    appState.pushDestination(.subscriptionEditor(listId: list.id))
                } label: {
                    Label(t("edit", "编辑"), systemImage: "pencil")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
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
                    : t("subscription_unpinned_toast", "已取消固定")
            )
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}

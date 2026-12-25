import PixAPCore
import SwiftUI
import UIKit

// MARK: - Remote / Demo Thumbnail Loader (Backed by NativeArtworkImageLoader)

struct SubscriptionRemoteThumbnailView: View {
    let urlString: String
    var maxPixelDimension: CGFloat = 360
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?
    @State private var loaderToken: UUID?
    @State private var loadedURL: String?

    var body: some View {
        Color(uiColor: .secondarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                }
            }
            .clipped()
            .onAppear { loadIfNeeded() }
            .onChange(of: urlString) { _, _ in loadIfNeeded() }
            .onDisappear { cancelLoad() }
    }

    private func loadIfNeeded() {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            cancelLoad()
            image = nil
            loadedURL = nil
            return
        }
        if loadedURL == trimmed, image != nil { return }
        cancelLoad()
        loadedURL = trimmed

        let isLocalAsset = trimmed.hasPrefix("assets/demo/")
        let pathArg: String? = isLocalAsset ? trimmed : nil
        let urlArg: String? = isLocalAsset ? nil : trimmed

        if let hit = NativeArtworkImageLoader.shared.cachedImage(
            path: pathArg,
            url: urlArg,
            blurred: false,
            maxPixelDimension: maxPixelDimension
        ) {
            image = hit
            return
        }

        image = nil
        let targetURL = trimmed
        loaderToken = NativeArtworkImageLoader.shared.loadImage(
            path: pathArg,
            url: urlArg,
            blurred: false,
            priority: false,
            maxPixelDimension: maxPixelDimension
        ) { loaded in
            guard loadedURL == targetURL else { return }
            image = loaded
        }
    }

    private func cancelLoad() {
        if let token = loaderToken {
            NativeArtworkImageLoader.shared.cancel(token)
            loaderToken = nil
        }
    }
}

// MARK: - Square Subscription Cover (4-Quad Collage / Single / Empty Kaomoji)

struct SubscriptionSquareCoverView: View {
    let coverDisplay: SubscriptionCoverDisplay
    var cornerRadius: CGFloat = 12
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                switch coverDisplay {
                case .quad(let urls):
                    let half = max(1, (side - 1.5) * 0.5)
                    VStack(spacing: 1.5) {
                        HStack(spacing: 1.5) {
                            SubscriptionRemoteThumbnailView(urlString: urls[0], maxPixelDimension: 260)
                                .frame(width: half, height: half)
                                .clipped()
                            SubscriptionRemoteThumbnailView(urlString: urls[1], maxPixelDimension: 260)
                                .frame(width: half, height: half)
                                .clipped()
                        }
                        HStack(spacing: 1.5) {
                            SubscriptionRemoteThumbnailView(urlString: urls[2], maxPixelDimension: 260)
                                .frame(width: half, height: half)
                                .clipped()
                            SubscriptionRemoteThumbnailView(urlString: urls[3], maxPixelDimension: 260)
                                .frame(width: half, height: half)
                                .clipped()
                        }
                    }
                    .frame(width: side, height: side)
                    .background(Color(uiColor: .separator).opacity(0.18))

                case .single(let url):
                    SubscriptionRemoteThumbnailView(urlString: url, maxPixelDimension: 420)
                        .frame(width: side, height: side)
                        .clipped()

                case .emptyKaomoji(let kaomoji):
                    ZStack {
                        colorScheme == .dark ? Color.white.opacity(0.06) : Color(uiColor: .tertiarySystemFill)
                        Text(kaomoji)
                            .font(.system(size: max(15, min(26, side * 0.16)), weight: .regular, design: .rounded))
                            .foregroundStyle(.secondary.opacity(0.78))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 8)
                    }
                    .frame(width: side, height: side)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.20), lineWidth: 0.5)
            )
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Spotlight-Style Endless Horizontal Progress Bar (SwiftUI Bridge)

struct SpotlightEndlessProgressBarView: UIViewRepresentable {
    var isAnimating: Bool

    func makeUIView(context: Context) -> NonLinearHorizontalProgressBar {
        let bar = NonLinearHorizontalProgressBar(style: .spotlight)
        bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if isAnimating {
            bar.startAnimating()
        }
        return bar
    }

    func updateUIView(_ uiView: NonLinearHorizontalProgressBar, context: Context) {
        if isAnimating {
            uiView.startAnimating()
        } else {
            uiView.stopAnimating(animated: true)
        }
    }
}

// MARK: - Minimal Landscape Guide Cards (Clear Separation, Zero Overlap, Self-Explanatory)

struct SubscriptionMinimalGuideDiagramsView: View {
    let language: AppLanguage
    var compact: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var accentSoft: Color {
        colorScheme == .dark ? Color.accentColor.opacity(0.38) : Color.accentColor.opacity(0.24)
    }

    private var accentSubtle: Color {
        colorScheme == .dark ? Color.accentColor.opacity(0.24) : Color.accentColor.opacity(0.15)
    }

    private var neutralTile: Color {
        colorScheme == .dark ? Color.white.opacity(0.16) : Color.primary.opacity(0.09)
    }

    var body: some View {
        VStack(spacing: compact ? 12 : 14) {
            guideCard(
                title: t("subscription_diagram_combine", "组合标签与作者"),
                subtitle: t("subscription_diagram_combine_desc", "把喜欢的标签和作者收进同一清单")
            ) {
                combineSchematic
            }

            guideCard(
                title: t("subscription_diagram_quick_add", "点按标签加入"),
                subtitle: t("subscription_diagram_quick_add_desc", "在作品页点按标签，即可加入或新建清单")
            ) {
                quickAddSchematic
            }

            guideCard(
                title: t("subscription_diagram_browse", "在动态中浏览"),
                subtitle: t("subscription_diagram_browse_desc", "在「动态 → 订阅」中随时切换清单浏览")
            ) {
                browseSchematic
            }
        }
    }

    private func guideCard<Graphic: View>(
        title: String,
        subtitle: String,
        @ViewBuilder graphic: () -> Graphic
    ) -> some View {
        HStack(spacing: 12) {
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
            .frame(maxWidth: .infinity, alignment: .leading)

            graphic()
                .frame(width: 96, height: 54, alignment: .center)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, compact ? 12 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    Color(uiColor: .separator).opacity(colorScheme == .dark ? 0.38 : 0.28),
                    lineWidth: 0.75
                )
        )
        .shadow(
            color: .black.opacity(colorScheme == .dark ? 0 : 0.045),
            radius: 6,
            x: 0,
            y: 2
        )
    }

    // Schematic 1: (# Tag + Author) -> Mini Waterfall Feed (uniform width ~90pt, crisp dark contrast)
    private var combineSchematic: some View {
        HStack(spacing: 7) {
            VStack(spacing: 6) {
                Image(systemName: "number")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 26, height: 18)
                    .background(accentSubtle, in: Capsule())

                Image(systemName: "person.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 18)
                    .background(neutralTile, in: Capsule())
            }

            Image(systemName: "arrow.right")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.tertiary)

            HStack(alignment: .top, spacing: 3.5) {
                VStack(spacing: 3.5) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(accentSoft)
                        .frame(width: 20, height: 24)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(neutralTile)
                        .frame(width: 20, height: 14)
                }
                VStack(spacing: 3.5) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(neutralTile)
                        .frame(width: 20, height: 14)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(accentSubtle)
                        .frame(width: 20, height: 24)
                }
            }
        }
    }

    // Schematic 2: # Tag Pill cleanly ABOVE "+ Add" menu action (aligned, zero overlap, crisp contrast)
    private var quickAddSchematic: some View {
        VStack(alignment: .center, spacing: 7) {
            HStack(spacing: 4) {
                Image(systemName: "number")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                Capsule()
                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.72 : 0.48))
                    .frame(width: 30, height: 4.5)
            }
            .padding(.horizontal, 9)
            .frame(height: 19)
            .background(accentSubtle, in: Capsule())

            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.32) : Color.primary.opacity(0.22))
                    .frame(width: 48, height: 4.5)
            }
            .padding(.horizontal, 9)
            .frame(height: 23)
            .background(
                colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(colorScheme == .dark ? 0.42 : 0.30), lineWidth: 0.6)
            )
        }
    }

    // Schematic 3: Top list-tab bar cleanly ABOVE 2-column waterfall (uniform width ~88pt, crisp dark contrast)
    private var browseSchematic: some View {
        VStack(spacing: 7) {
            HStack(spacing: 4) {
                Capsule()
                    .fill(neutralTile)
                    .frame(width: 22, height: 7)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 30, height: 7)
                Capsule()
                    .fill(neutralTile)
                    .frame(width: 22, height: 7)
            }

            HStack(alignment: .top, spacing: 5) {
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(accentSoft)
                        .frame(width: 40, height: 22)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(neutralTile)
                        .frame(width: 40, height: 12)
                }
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(neutralTile)
                        .frame(width: 40, height: 12)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(accentSubtle)
                        .frame(width: 40, height: 22)
                }
            }
        }
    }
}

// MARK: - Empty Onboarding Block (Landscape Cards + Optional Explicit CTA for Dynamic Tab Only)

struct SubscriptionEmptyOnboardingCard: View {
    let language: AppLanguage
    var primaryActionTitle: String? = nil
    var onPrimaryAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 16) {
            SubscriptionMinimalGuideDiagramsView(language: language, compact: false)

            if let primaryActionTitle, let onPrimaryAction {
                Button(action: onPrimaryAction) {
                    Text(primaryActionTitle)
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 160)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Native Preview Container (Full Waterfall/Novel + AI Translation + Zoom + Toolbar + Safe Top Inset)

struct SubscriptionPreviewContainerView: View {
    let initialList: SubscriptionList
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?

    @Environment(\.dismiss) private var dismiss
    @State private var currentList: SubscriptionList
    @State private var refreshTrigger: Int = 0
    @State private var showEditorSheet = false

    init(list: SubscriptionList, language: AppLanguage, preferredColorScheme: ColorScheme?) {
        self.initialList = list
        self._currentList = State(initialValue: list)
        self.language = language
        self.preferredColorScheme = preferredColorScheme
    }

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        SubscriptionSingleListFeedRepresentable(
            list: currentList,
            refreshTrigger: refreshTrigger
        )
        .ignoresSafeArea(edges: .bottom)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(currentList.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(currentList.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(t("subscription_preview_action", "预览"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    PixAPHaptics.impact(.light)
                    refreshTrigger &+= 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(t("refresh", "刷新"))

                Button {
                    PixAPHaptics.impact(.light)
                    showEditorSheet = true
                } label: {
                    Image(systemName: "pencil")
                }
                .accessibilityLabel(t("edit", "编辑"))
            }
        }
        .sheet(isPresented: $showEditorSheet) {
            SubscriptionModalEditorHost(
                listId: currentList.id,
                language: language,
                preferredColorScheme: preferredColorScheme
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSubscriptionListsDidChange)) { _ in
            reloadListFromStore()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            dismiss()
        }
        .pixapDisableInteractiveContentPop()
        .pixapEnableRightEdgePop()
        .preferredColorScheme(preferredColorScheme)
    }

    private func reloadListFromStore() {
        let rt = PixAPRuntime.shared
        if let updated = try? rt.subscriptionListStore.list(id: initialList.id, forAccountKey: rt.activeAccountKey) {
            currentList = updated
        } else {
            dismiss()
        }
    }
}

private struct SubscriptionSingleListFeedRepresentable: UIViewControllerRepresentable {
    let list: SubscriptionList
    let refreshTrigger: Int

    final class Coordinator {
        var lastRefreshTrigger: Int = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> SubscriptionDynamicFeedController {
        context.coordinator.lastRefreshTrigger = refreshTrigger
        return SubscriptionDynamicFeedController(previewList: list)
    }

    func updateUIViewController(_ uiViewController: SubscriptionDynamicFeedController, context: Context) {
        uiViewController.updatePreviewList(list)
        if context.coordinator.lastRefreshTrigger != refreshTrigger {
            context.coordinator.lastRefreshTrigger = refreshTrigger
            uiViewController.triggerPreviewRefresh()
        }
    }
}

// MARK: - Right-Edge Swipe Back Helper for SwiftUI Pushed Views (Complements Native Left-Edge Pop)

private struct PixAPRightEdgePopBridge: UIViewRepresentable {
    var isEnabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: .zero)
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.isEnabled = isEnabled
        DispatchQueue.main.async {
            context.coordinator.attachIfPossible(from: uiView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled = true
        private weak var attachedNav: UINavigationController?
        private var rightEdgePan: UIScreenEdgePanGestureRecognizer?

        func attachIfPossible(from view: UIView) {
            var responder: UIResponder? = view
            while let r = responder {
                if let vc = r as? UIViewController, let nav = vc.navigationController {
                    nav.enableSystemEdgeSwipeBack()
                    if attachedNav !== nav {
                        detach()
                        let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleRightEdge(_:)))
                        pan.edges = .right
                        pan.delegate = self
                        nav.view.addGestureRecognizer(pan)
                        attachedNav = nav
                        rightEdgePan = pan
                    }
                    rightEdgePan?.isEnabled = isEnabled
                    return
                }
                responder = r.next
            }
        }

        private func detach() {
            if let pan = rightEdgePan, let nav = attachedNav {
                nav.view.removeGestureRecognizer(pan)
            }
            rightEdgePan = nil
            attachedNav = nil
        }

        deinit {
            let pan = rightEdgePan
            let nav = attachedNav
            if let pan, let nav {
                Task { @MainActor in
                    nav.view.removeGestureRecognizer(pan)
                }
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled, let nav = attachedNav else { return false }
            return nav.viewControllers.count > 1 && nav.presentedViewController == nil
        }

        @objc private func handleRightEdge(_ pan: UIScreenEdgePanGestureRecognizer) {
            guard pan.state == .ended || pan.state == .recognized,
                  isEnabled,
                  let nav = attachedNav,
                  nav.viewControllers.count > 1 else { return }
            let dx = pan.translation(in: nav.view).x
            let vx = pan.velocity(in: nav.view).x
            if dx < -48 || vx < -320 {
                nav.popViewController(animated: true)
            }
        }
    }
}

extension View {
    func pixapEnableRightEdgePop(enabled: Bool = true) -> some View {
        background(PixAPRightEdgePopBridge(isEnabled: enabled).frame(width: 0, height: 0))
    }
}

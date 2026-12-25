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

// MARK: - Ultra-Faint Monochrome Schematic (Manager Empty State — Linear/Waitlist Inspired)

/// Extremely restrained, pure monochrome grayscale layered schematic that sits quietly in the
/// empty space below the lone default list card without competing for attention.
struct SubscriptionMonochromeEmptySchematicView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var strokeColor: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10)
    }

    private var surfaceBack: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.028)
    }

    private var surfaceFront: Color {
        colorScheme == .dark ? Color.white.opacity(0.045) : Color.white.opacity(0.68)
    }

    private var blockStrong: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.075)
    }

    private var blockSoft: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.045)
    }

    var body: some View {
        ZStack {
            // Subtle tilted back layer (pure monochrome, ghosted)
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(surfaceBack)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(strokeColor.opacity(0.75), lineWidth: 0.75)
                )
                .frame(width: 214, height: 112)
                .rotationEffect(.degrees(-3.5))
                .offset(x: -10, y: 6)

            // Front ghosted schematic card: tag & creator pills -> quiet 3-column feed silhouette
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
            .frame(width: 214, height: 116)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.pixapGroupedBackground)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(surfaceFront)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.03), radius: 10, y: 4)
        }
        .frame(width: 236, height: 132)
        .accessibilityHidden(true)
    }
}

// MARK: - Single-Focus Centered Hero Empty State (Dynamic -> Subscriptions)

/// Single-focus centered onboarding view for `动态 → 订阅` when the user has not set up any list yet:
/// one large layered preview schematic + bold title + concise human description + primary capsule CTA.
struct SubscriptionDynamicEmptyHeroView: View {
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
                .padding(.bottom, 26)

            Text(t("subscription_empty_dynamic_title", "订阅喜欢的标签与作者"))
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 8)

            Text(t("subscription_empty_dynamic_body", "在作品页点按标签就能直接订阅，\n也可以在订阅清单里自由组合。"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 300)
                .padding(.bottom, 26)

            Button(action: onPrimaryAction) {
                Text(primaryActionTitle)
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 176)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .padding(.horizontal, 24)
    }

    private var heroLayeredIllustration: some View {
        let border = Color(uiColor: .separator).opacity(colorScheme == .dark ? 0.36 : 0.24)
        let cardSurface = colorScheme == .dark ? Color(white: 0.12) : Color(uiColor: .systemBackground)
        let backSurface = colorScheme == .dark ? Color.white.opacity(0.05) : Color.primary.opacity(0.035)
        let neutralStrong = colorScheme == .dark ? Color.white.opacity(0.14) : Color.primary.opacity(0.08)
        let neutralSoft = colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.045)
        let accentSoft = colorScheme == .dark ? Color.accentColor.opacity(0.30) : Color.accentColor.opacity(0.16)

        return ZStack {
            // Back depth layer
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(backSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(border.opacity(0.75), lineWidth: 0.75)
                )
                .frame(width: 232, height: 136)
                .rotationEffect(.degrees(-4))
                .offset(x: -10, y: 8)

            // Front realistic mini-feed card
            VStack(alignment: .leading, spacing: 11) {
                // Top source chips (one soft theme-accent tag chip + one neutral creator chip)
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

                // Quiet 3-column staggered masonry preview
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
            .frame(width: 236, height: 140)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(border, lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.06), radius: 16, y: 6)
        }
        .frame(width: 260, height: 160)
        .accessibilityHidden(true)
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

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
                        Color(uiColor: .tertiarySystemFill)
                        Text(kaomoji)
                            .font(.system(size: max(15, min(26, side * 0.16)), weight: .regular, design: .rounded))
                            .foregroundStyle(.secondary.opacity(0.8))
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

// MARK: - Editorial Full-Bleed Landscape Guide Cards (Unified Accent + Zero Nested Boxes)

/// Three sleek, full-width, low-height landscape cards using strictly neutral surfaces + single
/// `Color.accentColor`, with oversized full-bleed schematic graphics cropped cleanly at the card edge.
struct SubscriptionMinimalGuideDiagramsView: View {
    let language: AppLanguage
    var compact: Bool = false

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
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
            .padding(.vertical, compact ? 12 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)

            graphic()
                .frame(width: compact ? 132 : 146, height: compact ? 76 : 84)
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 76 : 84, alignment: .leading)
        .background(Color.pixapCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
        )
    }

    // Graphic 1: Oversized 2x2 collage tiles bleeding off right/bottom edges + clean floating # & avatar
    private var combineBleedGraphic: some View {
        ZStack(alignment: .topTrailing) {
            // Soft radial accent wash behind the graphic (no inner box)
            LinearGradient(
                colors: [Color.accentColor.opacity(0.0), Color.accentColor.opacity(0.08)],
                startPoint: .leading,
                endPoint: .trailing
            )

            // Oversized 2x2 grid bleeding cleanly past right & bottom edges
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.20))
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
                        .fill(Color.accentColor.opacity(0.12))
                        .frame(width: 46, height: 42)
                }
            }
            .rotationEffect(.degrees(-4))
            .offset(x: 16, y: 8)

            // Crisp oversized # pill + circular artist token overlapping the collage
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
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, 10)
        }
    }

    // Graphic 2: Zoomed-in tag pill triggering an oversized native menu bleeding off right & bottom edges
    private var quickAddBleedGraphic: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.0), Color.accentColor.opacity(0.07)],
                startPoint: .leading,
                endPoint: .trailing
            )

            // Oversized native menu surface bleeding smoothly off bottom-right edge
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
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
            )
            .shadow(color: .black.opacity(0.07), radius: 10, y: 4)
            .offset(x: 34, y: 20)

            // Oversized # tag chip in foreground top-left
            Image(systemName: "number")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 38, height: 24)
                .background(Color.accentColor.opacity(0.15), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.7))
                .offset(x: 10, y: 10)
        }
    }

    // Graphic 3: Oversized zoomed-in waterfall feed + floating active pill bleeding off right & bottom edges
    private var browseBleedGraphic: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.0), Color.accentColor.opacity(0.08)],
                startPoint: .leading,
                endPoint: .trailing
            )

            // Oversized staggered 2-column waterfall bleeding smoothly past right & bottom edges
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

            // Oversized zoomed top pill bar cropped cleanly at right edge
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
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .offset(x: 16, y: 8)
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
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "eye")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(t("subscription_preview_banner", "预览 · 日常浏览请前往「动态 → 订阅」"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(Color.pixapCardBackground.opacity(0.85))
            .overlay(alignment: .bottom) {
                Divider().opacity(0.45)
            }

            SubscriptionSingleListFeedRepresentable(
                list: currentList,
                refreshTrigger: refreshTrigger
            )
            .ignoresSafeArea(edges: .bottom)
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(currentList.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
                    Image(systemName: "slider.horizontal.3")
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
        .pixapDisableInteractiveContentPop()
        .pixapEnableRightEdgePop()
        .preferredColorScheme(preferredColorScheme)
    }

    private func reloadListFromStore() {
        let rt = PixAPRuntime.shared
        if let updated = try? rt.subscriptionListStore.list(id: initialList.id, forAccountKey: rt.activeAccountKey) {
            currentList = updated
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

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

// MARK: - Designed Landscape Guide Cards (3 Full-Width, Low-Height Schematic Cards)

/// Three sleek, full-width, low-height landscape schematic cards explaining Subscription Lists
/// with clean vector UI miniatures on the left and crisp title + 1-line summary on the right.
struct SubscriptionMinimalGuideDiagramsView: View {
    let language: AppLanguage
    var compact: Bool = false

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(spacing: compact ? 8 : 10) {
            landscapeCard(
                step: "1",
                tint: .blue,
                title: t("subscription_diagram_combine", "组合标签与作者"),
                subtitle: t("subscription_diagram_combine_desc", "自由组合感兴趣的标签与作者，打造专属信息流")
            ) {
                combineLandscapeSchematic
            }

            landscapeCard(
                step: "2",
                tint: .indigo,
                title: t("subscription_diagram_quick_add", "点按标签加入"),
                subtitle: t("subscription_diagram_quick_add_desc", "点按作品标签或作者菜单，一键加入清单或新建")
            ) {
                quickAddLandscapeSchematic
            }

            landscapeCard(
                step: "3",
                tint: .teal,
                title: t("subscription_diagram_browse", "在动态中浏览"),
                subtitle: t("subscription_diagram_browse_desc", "在「动态 → 订阅」中随时切换多个清单流畅浏览")
            ) {
                browseFeedLandscapeSchematic
            }
        }
    }

    private func landscapeCard<Illustration: View>(
        step: String,
        tint: Color,
        title: String,
        subtitle: String,
        @ViewBuilder illustration: () -> Illustration
    ) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.11), tint.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(tint.opacity(0.14), lineWidth: 0.6)
                    )
                illustration()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
            .frame(width: compact ? 104 : 114, height: compact ? 58 : 64)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(step)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(tint)
                        .frame(width: 18, height: 18)
                        .background(tint.opacity(0.14), in: Circle())

                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, compact ? 10 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
        )
    }

    // Landscape Schematic 1: [# Tag] + [Creator Avatar] -> [2x2 Collage Card]
    private var combineLandscapeSchematic: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    Text("#")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.blue)
                        .fixedSize()
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.blue.opacity(0.32))
                        .frame(width: 15, height: 4)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3.5)
                .background(Color.blue.opacity(0.12), in: Capsule())

                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 15, height: 15)
                        .overlay(
                            Image(systemName: "person.fill")
                                .font(.system(size: 7.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        )
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.primary.opacity(0.15))
                        .frame(width: 16, height: 4)
                }
            }

            Image(systemName: "arrow.right")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.blue.opacity(0.65))
                .fixedSize()

            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.blue.opacity(0.30))
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.primary.opacity(0.11))
                }
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.primary.opacity(0.09))
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.blue.opacity(0.20))
                }
            }
            .frame(width: 28, height: 28)
            .padding(3)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
    }

    // Landscape Schematic 2: [#Tag] pill -> sleek floating action popover
    private var quickAddLandscapeSchematic: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                Text("#")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.indigo)
                    .fixedSize()
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.indigo.opacity(0.36))
                    .frame(width: 12, height: 4)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Color.indigo.opacity(0.13), in: Capsule())

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.primary.opacity(0.15))
                        .frame(width: 22, height: 3.5)
                }
                HStack(spacing: 4) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.indigo)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.indigo.opacity(0.36))
                        .frame(width: 25, height: 3.5)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
    }

    // Landscape Schematic 3: 4-tab top strip (4th active) + clean 3-column mini waterfall
    private var browseFeedLandscapeSchematic: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                Capsule().fill(Color.primary.opacity(0.11)).frame(width: 14, height: 5)
                Capsule().fill(Color.primary.opacity(0.11)).frame(width: 14, height: 5)
                Capsule().fill(Color.primary.opacity(0.11)).frame(width: 14, height: 5)
                Capsule().fill(Color.teal.opacity(0.82)).frame(width: 20, height: 5)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())

            HStack(alignment: .top, spacing: 4) {
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.teal.opacity(0.28)).frame(width: 24, height: 18)
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.primary.opacity(0.09)).frame(width: 24, height: 11)
                }
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.primary.opacity(0.11)).frame(width: 24, height: 11)
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.teal.opacity(0.20)).frame(width: 24, height: 18)
                }
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.teal.opacity(0.18)).frame(width: 24, height: 15)
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.primary.opacity(0.10)).frame(width: 24, height: 14)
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

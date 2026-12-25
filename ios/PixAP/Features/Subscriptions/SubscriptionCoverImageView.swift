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

// MARK: - Minimalist Language-Neutral Guide Diagrams (3 Subtle Schematic Illustrations)

/// Subtle, airy, language-neutral visual diagrams explaining Subscription Lists in 3 clear steps:
/// 1. Combine Tags & Creators into a list
/// 2. Tap any Tag to quick-add
/// 3. Browse in Feed -> Subscriptions
struct SubscriptionMinimalGuideDiagramsView: View {
    let language: AppLanguage
    var compact: Bool = false

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        HStack(alignment: .top, spacing: compact ? 10 : 12) {
            diagramTile(caption: t("subscription_diagram_combine", "组合标签与作者")) {
                combineIllustration
            }
            diagramTile(caption: t("subscription_diagram_quick_add", "点按标签加入")) {
                quickAddIllustration
            }
            diagramTile(caption: t("subscription_diagram_browse", "在动态中浏览")) {
                browseFeedIllustration
            }
        }
    }

    private func diagramTile<Content: View>(
        caption: String,
        @ViewBuilder illustration: () -> Content
    ) -> some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                    )
                illustration()
                    .padding(10)
            }
            .frame(height: compact ? 84 : 96)

            Text(caption)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    // Schematic 1: [#] + [Avatar] -> [2x2 List Tile]
    private var combineIllustration: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    Text("#")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.accentColor.opacity(0.32))
                        .frame(width: 14, height: 4)
                }
                .foregroundStyle(Color.accentColor.opacity(0.85))
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.10), in: Capsule())

                Circle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 18, height: 18)
                    .overlay(
                        Image(systemName: "person.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.secondary.opacity(0.75))
                    )
            }

            Image(systemName: "arrow.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.tertiary)

            // Mini 2x2 collage card
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Color.accentColor.opacity(0.24))
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Color.primary.opacity(0.10))
                }
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Color.primary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(Color.accentColor.opacity(0.16))
                }
            }
            .frame(width: 28, height: 28)
            .padding(3)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    // Schematic 2: [#Tag] pill tapping to pop a subtle floating menu with +
    private var quickAddIllustration: some View {
        VStack(spacing: 5) {
            HStack(spacing: 3) {
                Text("#")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.accentColor.opacity(0.38))
                    .frame(width: 22, height: 4)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.12), in: Capsule())

            // Mini popover menu
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(.secondary.opacity(0.7))
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 24, height: 3.5)
                }
                HStack(spacing: 4) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Color.accentColor.opacity(0.85))
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.accentColor.opacity(0.32))
                        .frame(width: 28, height: 3.5)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
    }

    // Schematic 3: 4-tab bar with 4th tab active + 2-column mini waterfall
    private var browseFeedIllustration: some View {
        VStack(spacing: 6) {
            // Mini 4-pill bar (4th highlighted)
            HStack(spacing: 3) {
                Capsule().fill(Color.primary.opacity(0.10)).frame(width: 11, height: 5)
                Capsule().fill(Color.primary.opacity(0.10)).frame(width: 11, height: 5)
                Capsule().fill(Color.primary.opacity(0.10)).frame(width: 11, height: 5)
                Capsule().fill(Color.accentColor.opacity(0.75)).frame(width: 15, height: 5)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.04), in: Capsule())

            // Mini 2-column staggered waterfall
            HStack(alignment: .top, spacing: 4) {
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.accentColor.opacity(0.20))
                        .frame(width: 24, height: 22)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.primary.opacity(0.09))
                        .frame(width: 24, height: 14)
                }
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 24, height: 14)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 24, height: 22)
                }
            }
        }
    }
}

// MARK: - Minimalist Empty Onboarding Block (Diagrams + Single CTA)

struct SubscriptionEmptyOnboardingCard: View {
    let language: AppLanguage
    let onPrimaryAction: () -> Void

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(spacing: 18) {
            SubscriptionMinimalGuideDiagramsView(language: language, compact: false)

            Button(action: onPrimaryAction) {
                Text(t("subscription_onboarding_cta", "编辑清单"))
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 140)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
    }
}

// MARK: - Native Preview Container (Reuses Full SubscriptionDynamicFeedController: Zoom, Translation, Edge Back, Scroll-to-Top & Cache)

struct SubscriptionPreviewContainerView: View {
    let list: SubscriptionList
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?

    var body: some View {
        SubscriptionSingleListFeedRepresentable(list: list)
            .ignoresSafeArea(edges: [.top, .bottom])
            .navigationTitle(list.name)
            .navigationBarTitleDisplayMode(.inline)
            .pixapDisableInteractiveContentPop()
            .pixapEnableRightEdgePop()
            .preferredColorScheme(preferredColorScheme)
    }
}

private struct SubscriptionSingleListFeedRepresentable: UIViewControllerRepresentable {
    let list: SubscriptionList

    func makeUIViewController(context: Context) -> SubscriptionDynamicFeedController {
        SubscriptionDynamicFeedController(previewList: list)
    }

    func updateUIViewController(_ uiViewController: SubscriptionDynamicFeedController, context: Context) {
        uiViewController.updatePreviewList(list)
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

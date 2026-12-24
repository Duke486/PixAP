import AppKit
import CoreImage
import PixAPCore

private extension NSView {
    func pinEdges(to container: NSView, insets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
        ])
    }
}

// MARK: - Aspect-Fill Layer Image View (AppKit)

private final class MacAspectFillImageView: NSView {
    private static let blurContext = CIContext(options: [.useSoftwareRenderer: false])
    private let imageLayer = CALayer()
    private var isBlurred: Bool = false
    private var rawCGImage: CGImage?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    func setBlurred(_ blurred: Bool) {
        guard isBlurred != blurred else { return }
        isBlurred = blurred
        applyDisplayedContents(animated: false)
    }

    func setImage(_ image: NSImage?, animated: Bool) {
        rawCGImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        applyDisplayedContents(animated: animated, fallbackImage: image)
    }

    private func applyDisplayedContents(animated: Bool, fallbackImage: NSImage? = nil) {
        let displayed: Any?
        if isBlurred, let src = rawCGImage {
            displayed = Self.makeBlurredCGImage(from: src) ?? src
        } else {
            displayed = rawCGImage ?? fallbackImage
        }
        if animated && displayed != nil && imageLayer.contents == nil {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.18
            imageLayer.add(transition, forKey: "fadeIn")
        } else {
            imageLayer.removeAnimation(forKey: "fadeIn")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = displayed
        CATransaction.commit()
    }

    private static func makeBlurredCGImage(from source: CGImage) -> CGImage? {
        let ciImage = CIImage(cgImage: source)
        let extent = ciImage.extent
        guard extent.width > 2, extent.height > 2 else { return source }
        let radius = max(18.0, min(extent.width, extent.height) * 0.055)
        let blurred = ciImage
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(radius))
            .cropped(to: extent)
        return blurContext.createCGImage(blurred, from: extent)
    }
}

// MARK: - Frosted Badge Pill

private final class MacFrostedBadgeView: NSVisualEffectView {
    init(text: String, tintColor: NSColor? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        layer?.cornerRadius = MacLayoutTokens.badgeCornerRadius
        layer?.masksToBounds = true
        if let tintColor { layer?.backgroundColor = tintColor.cgColor }

        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: MacLayoutTokens.badgeFontSize, weight: .bold)
        label.textColor = .white
        label.lineBreakMode = .byClipping
        addSubview(label)
        label.pinEdges(to: self, insets: NSEdgeInsets(top: MacLayoutTokens.badgeVerticalPadding, left: MacLayoutTokens.badgeHorizontalPadding, bottom: MacLayoutTokens.badgeVerticalPadding, right: MacLayoutTokens.badgeHorizontalPadding))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Interactive Root View (Hover, Click, Right-Click NSMenu)

private final class MacArtworkCardRootView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onClick: ((Bool) -> Void)?
    var onContextMenuRequested: (() -> NSMenu?)?
    var onAppearanceChanged: (() -> Void)?
    var interactiveControls: [NSView] = []
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); onHoverChanged?(true) }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); onHoverChanged?(false) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); onAppearanceChanged?() }
    override func menu(for event: NSEvent) -> NSMenu? { onContextMenuRequested?() }

    override func mouseUp(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(localPoint) else { super.mouseUp(with: event); return }
        for control in interactiveControls where !control.isHidden && control.alphaValue > 0.01 {
            if control.bounds.contains(control.convert(localPoint, from: self)) { return }
        }
        onClick?(event.modifierFlags.contains(.command))
    }
}

// MARK: - MacArtworkCollectionItem

/// High-performance AppKit `NSCollectionViewItem` for macOS 26 artwork waterfalls.
/// Renders off-main-thread thumbnails, frosted badges, content-filter masks, hover
/// micro-elevation, animated bookmark heart, and native macOS right-click `NSMenu`.
final class MacArtworkCollectionItem: NSCollectionViewItem {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("MacArtworkCollectionItem")

    private enum MenuActionTag: Int {
        case open = 1, openNewWindow, toggleBookmark, privateBookmark, download
        case openArtist, copyLink, reverseSearch, muteIllust, muteArtist
    }

    private let rootView = MacArtworkCardRootView()
    private let cardContainer = NSView()
    private let imageContainer = NSView()
    private let artworkImageView = MacAspectFillImageView()
    private let maskOverlayView = MacNsfwStarMaskNSView()
    private let topRightBadgeStack = NSStackView()
    private let rankBadgeHost = NSView()
    private let hoverActionsView = NSVisualEffectView()
    private let quickDownloadButton = NSButton()
    private let quickNewWindowButton = NSButton()

    private let metadataBar = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let authorButton = NSButton(title: "", target: nil, action: nil)
    private let heartButton = NSButton()

    private var currentIllust: PixivIllust?
    private var currentDecision: ContentFilterDecision = .show
    private var currentLanguage: AppLanguage = .zhCN
    private var currentImageKey: String = ""
    private var imageLoadTask: Task<Void, Never>?
    private var titleTranslationHandle: TranslationHandle?
    private var boundIllustId: Int = 0
    private var boundRawTitle: String = ""
    private var translationStateObserver: NSObjectProtocol?
    private var onAction: ((MacArtworkCardAction) -> Void)?
    private var isHovered: Bool = false

    override func loadView() {
        view = rootView
        setupHierarchy()
        setupInteractions()
        setupTranslationObserver()
        applyThemeStyling()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageLoadTask?.cancel()
        imageLoadTask = nil
        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        boundIllustId = 0
        boundRawTitle = ""
        currentImageKey = ""
        currentIllust = nil
        currentDecision = .show
        onAction = nil
        artworkImageView.setImage(nil, animated: false)
        artworkImageView.setBlurred(false)
        maskOverlayView.reset()
        setHovered(false, animated: false)
    }

    deinit {
        imageLoadTask?.cancel()
        titleTranslationHandle?.cancel()
        if let translationStateObserver {
            NotificationCenter.default.removeObserver(translationStateObserver)
        }
    }

    // MARK: - Public Configuration

    func configure(
        illust: PixivIllust,
        rank: Int?,
        decision: ContentFilterDecision,
        runtime: PixAPRuntime,
        onAction: @escaping (MacArtworkCardAction) -> Void
    ) {
        self.currentIllust = illust
        self.currentDecision = decision
        self.currentLanguage = runtime.settings.language
        self.onAction = onAction

        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        boundIllustId = illust.id
        boundRawTitle = illust.title
        applyTitleTranslation(for: illust)

        let authorName = illust.user.name.isEmpty ? "Pixiv" : illust.user.name
        authorButton.title = authorName
        authorButton.toolTip = authorName

        updateBookmarkState(illust.isBookmarked, animated: false)
        configureBadges(illust: illust, rank: rank, showAIBadge: runtime.settings.feedAIBadge)
        artworkImageView.setBlurred(decision == .mask)
        maskOverlayView.apply(decision: decision, seed: illust.id)
        applyThemeStyling()

        guard decision != .replace && decision != .hide else {
            imageLoadTask?.cancel()
            imageLoadTask = nil
            currentImageKey = ""
            artworkImageView.setImage(nil, animated: false)
            return
        }

        let urlString = illust.cardPreviewURL(feedPreviewQuality: runtime.settings.feedPreviewQuality)
        let maxPixelSize = 720
        let requestKey = "\(runtime.settings.isDemoMode ? "1" : "0")|\(maxPixelSize)|\(urlString)"

        guard currentImageKey != requestKey else { return }
        currentImageKey = requestKey
        imageLoadTask?.cancel()
        imageLoadTask = nil

        if let cached = MacImageLoaderCache.shared.cachedImage(
            for: urlString,
            maxPixelSize: maxPixelSize,
            isDemoMode: runtime.settings.isDemoMode
        ) {
            artworkImageView.setImage(cached, animated: false)
            return
        }

        artworkImageView.setImage(nil, animated: false)
        imageLoadTask = Task { @MainActor [weak self] in
            let image = await MacImageLoaderCache.shared.loadImage(
                urlString: urlString,
                maxPixelSize: maxPixelSize,
                runtime: runtime
            )
            guard let self, !Task.isCancelled, self.currentImageKey == requestKey else { return }
            self.artworkImageView.setImage(image, animated: true)
        }
    }

    func updateBookmarkState(_ isBookmarked: Bool, animated: Bool) {
        if var illust = currentIllust {
            illust.isBookmarked = isBookmarked
            currentIllust = illust
        }
        let symbolName = isBookmarked ? "heart.fill" : "heart"
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        heartButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        heartButton.contentTintColor = isBookmarked ? .systemPink : .secondaryLabelColor

        if animated, let buttonLayer = heartButton.layer {
            let cx = heartButton.bounds.midX
            let cy = heartButton.bounds.midY
            func centeredScale(_ s: CGFloat) -> CATransform3D {
                var t = CATransform3DMakeTranslation(cx, cy, 0)
                t = CATransform3DScale(t, s, s, 1)
                return CATransform3DTranslate(t, -cx, -cy, 0)
            }
            let pop = CAKeyframeAnimation(keyPath: "transform")
            pop.values = [centeredScale(1.0), centeredScale(1.28), centeredScale(0.94), centeredScale(1.0)]
            pop.keyTimes = [0.0, 0.35, 0.72, 1.0]
            pop.duration = 0.26
            buttonLayer.add(pop, forKey: "bookmarkPop")
        }
    }

    // MARK: - View Setup

    private func setupHierarchy() {
        rootView.wantsLayer = true
        rootView.layer?.masksToBounds = false

        cardContainer.wantsLayer = true
        cardContainer.layer?.cornerRadius = MacLayoutTokens.cardCornerRadius
        cardContainer.layer?.masksToBounds = true
        cardContainer.layer?.borderWidth = 1
        rootView.addSubview(cardContainer)
        cardContainer.pinEdges(to: rootView)

        imageContainer.translatesAutoresizingMaskIntoConstraints = false
        imageContainer.wantsLayer = true
        cardContainer.addSubview(imageContainer)

        imageContainer.addSubview(artworkImageView)
        artworkImageView.pinEdges(to: imageContainer)

        imageContainer.addSubview(maskOverlayView)
        maskOverlayView.pinEdges(to: imageContainer)

        topRightBadgeStack.translatesAutoresizingMaskIntoConstraints = false
        topRightBadgeStack.orientation = .horizontal
        topRightBadgeStack.spacing = MacLayoutTokens.badgeSpacing
        topRightBadgeStack.alignment = .centerY
        imageContainer.addSubview(topRightBadgeStack)

        rankBadgeHost.translatesAutoresizingMaskIntoConstraints = false
        imageContainer.addSubview(rankBadgeHost)

        setupHoverActions()
        imageContainer.addSubview(hoverActionsView)

        metadataBar.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(metadataBar)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        authorButton.translatesAutoresizingMaskIntoConstraints = false
        authorButton.isBordered = false
        authorButton.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        authorButton.contentTintColor = .secondaryLabelColor
        authorButton.alignment = .left
        authorButton.lineBreakMode = .byTruncatingTail
        authorButton.target = self
        authorButton.action = #selector(handleAuthorClick)
        authorButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        heartButton.translatesAutoresizingMaskIntoConstraints = false
        heartButton.isBordered = false
        heartButton.wantsLayer = true
        heartButton.target = self
        heartButton.action = #selector(handleHeartClick)
        heartButton.setContentHuggingPriority(.required, for: .horizontal)

        metadataBar.addSubview(titleLabel)
        metadataBar.addSubview(authorButton)
        metadataBar.addSubview(heartButton)

        NSLayoutConstraint.activate([
            metadataBar.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor),
            metadataBar.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor),
            metadataBar.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor),
            metadataBar.heightAnchor.constraint(equalToConstant: MacWaterfallLayout.defaultMetadataBarHeight),

            imageContainer.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor),
            imageContainer.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor),
            imageContainer.topAnchor.constraint(equalTo: cardContainer.topAnchor),
            imageContainer.bottomAnchor.constraint(equalTo: metadataBar.topAnchor),

            topRightBadgeStack.topAnchor.constraint(equalTo: imageContainer.topAnchor, constant: MacLayoutTokens.badgeInset),
            topRightBadgeStack.trailingAnchor.constraint(equalTo: imageContainer.trailingAnchor, constant: -MacLayoutTokens.badgeInset),
            rankBadgeHost.topAnchor.constraint(equalTo: imageContainer.topAnchor, constant: MacLayoutTokens.badgeInset),
            rankBadgeHost.leadingAnchor.constraint(equalTo: imageContainer.leadingAnchor, constant: MacLayoutTokens.badgeInset),
            hoverActionsView.trailingAnchor.constraint(equalTo: imageContainer.trailingAnchor, constant: -8),
            hoverActionsView.bottomAnchor.constraint(equalTo: imageContainer.bottomAnchor, constant: -8),

            heartButton.trailingAnchor.constraint(equalTo: metadataBar.trailingAnchor, constant: -8),
            heartButton.centerYAnchor.constraint(equalTo: metadataBar.centerYAnchor),
            heartButton.widthAnchor.constraint(equalToConstant: 26),
            heartButton.heightAnchor.constraint(equalToConstant: 26),

            titleLabel.leadingAnchor.constraint(equalTo: metadataBar.leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: heartButton.leadingAnchor, constant: -4),
            titleLabel.topAnchor.constraint(equalTo: metadataBar.topAnchor, constant: 6),

            authorButton.leadingAnchor.constraint(equalTo: metadataBar.leadingAnchor, constant: 10),
            authorButton.trailingAnchor.constraint(lessThanOrEqualTo: heartButton.leadingAnchor, constant: -4),
            authorButton.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
        ])

        rootView.interactiveControls = [authorButton, heartButton, quickDownloadButton, quickNewWindowButton]
    }

    private func setupHoverActions() {
        hoverActionsView.translatesAutoresizingMaskIntoConstraints = false
        hoverActionsView.wantsLayer = true
        hoverActionsView.material = .hudWindow
        hoverActionsView.blendingMode = .withinWindow
        hoverActionsView.state = .active
        hoverActionsView.appearance = NSAppearance(named: .darkAqua)
        hoverActionsView.layer?.cornerRadius = 8
        hoverActionsView.layer?.masksToBounds = true
        hoverActionsView.alphaValue = 0

        let iconConfig = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        for (button, symbol, action) in [
            (quickDownloadButton, "arrow.down.circle", #selector(handleQuickDownload)),
            (quickNewWindowButton, "macwindow.badge.plus", #selector(handleQuickNewWindow)),
        ] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.isBordered = false
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(iconConfig)
            button.contentTintColor = .white
            button.target = self
            button.action = action
        }

        let stack = NSStackView(views: [quickDownloadButton, quickNewWindowButton])
        stack.orientation = .horizontal
        stack.spacing = 6
        hoverActionsView.addSubview(stack)
        stack.pinEdges(to: hoverActionsView, insets: NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6))
    }

    private func setupInteractions() {
        rootView.onHoverChanged = { [weak self] in self?.setHovered($0, animated: true) }
        rootView.onClick = { [weak self] openInNewWindow in
            guard let self, let illust = self.currentIllust else { return }
            self.onAction?(.open(illust, openInNewWindow: openInNewWindow))
        }
        rootView.onContextMenuRequested = { [weak self] in self?.buildContextMenu() }
        rootView.onAppearanceChanged = { [weak self] in self?.applyThemeStyling() }
    }

    private func setupTranslationObserver() {
        guard translationStateObserver == nil else { return }
        translationStateObserver = NotificationCenter.default.addObserver(
            forName: .pixapTranslationStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTranslationStateChanged()
            }
        }
    }

    private func applyTitleTranslation(for illust: PixivIllust) {
        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil

        let rawTitle = illust.title
        let fallbackTitle = rawTitle.isEmpty ? "#\(illust.id)" : rawTitle

        guard !rawTitle.isEmpty else {
            titleLabel.stringValue = fallbackTitle
            titleLabel.toolTip = rawTitle
            return
        }

        if let cached = MacTranslatedText.cachedSync(rawTitle) {
            titleLabel.stringValue = cached
            titleLabel.toolTip = cached
            return
        }

        titleLabel.stringValue = fallbackTitle
        titleLabel.toolTip = rawTitle

        guard TranslationService.shared.canTranslate else { return }

        let targetIllustId = illust.id
        titleTranslationHandle = TranslationService.shared.translate(
            text: rawTitle,
            priority: .normal,
            context: TranslationContext(
                artworkTitle: nil,
                knownTags: illust.tags.map(\.name),
                isR18: illust.isNsfw
            ),
            debounceMs: 30
        ) { [weak self] result in
            guard let self, self.boundIllustId == targetIllustId else { return }
            if case let .translated(translated, _) = result {
                let cleaned = translated.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    self.titleLabel.stringValue = cleaned
                    self.titleLabel.toolTip = cleaned
                }
            }
        }
    }

    private func handleTranslationStateChanged() {
        guard boundIllustId != 0, !boundRawTitle.isEmpty else { return }
        if let illust = currentIllust, illust.id == boundIllustId {
            applyTitleTranslation(for: illust)
        } else if !TranslationService.shared.canTranslate {
            titleTranslationHandle?.cancel()
            titleTranslationHandle = nil
            titleLabel.stringValue = boundRawTitle
            titleLabel.toolTip = boundRawTitle
        }
    }

    private var isDarkAppearance: Bool {
        view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func applyThemeStyling() {
        let isDark = isDarkAppearance
        cardContainer.layer?.backgroundColor = (
            isDark ? NSColor(calibratedWhite: 0.09, alpha: 1.0) : NSColor.controlBackgroundColor
        ).cgColor
        imageContainer.layer?.backgroundColor = (
            isDark ? NSColor(calibratedWhite: 0.13, alpha: 1.0) : NSColor.quaternaryLabelColor.withAlphaComponent(0.16)
        ).cgColor

        let borderColor: NSColor = isHovered
            ? NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.65 : 0.55)
            : (isDark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.07))
        cardContainer.layer?.borderColor = borderColor.cgColor

        rootView.layer?.shadowColor = NSColor.black.cgColor
        rootView.layer?.shadowRadius = isHovered ? MacLayoutTokens.cardHoverShadowRadius : MacLayoutTokens.cardShadowRadius
        rootView.layer?.shadowOffset = NSSize(width: 0, height: isHovered ? -MacLayoutTokens.cardHoverShadowYOffset : -MacLayoutTokens.cardShadowYOffset)
        rootView.layer?.shadowOpacity = Float(isHovered ? (isDark ? MacLayoutTokens.cardHoverShadowOpacityDark : MacLayoutTokens.cardHoverShadowOpacityLight) : (isDark ? MacLayoutTokens.cardShadowOpacityDark : MacLayoutTokens.cardShadowOpacityLight))

        titleLabel.textColor = .labelColor
    }

    private func setHovered(_ hovering: Bool, animated: Bool) {
        guard isHovered != hovering else { return }
        isHovered = hovering
        let applyChanges = { [weak self] in
            guard let self else { return }
            self.hoverActionsView.animator().alphaValue = hovering ? 1.0 : 0.0
            self.applyThemeStyling()
            self.rootView.layer?.transform = hovering ? CATransform3DMakeTranslation(0, 2, 0) : CATransform3DIdentity
        }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.allowsImplicitAnimation = true
                applyChanges()
            }
        } else {
            hoverActionsView.alphaValue = hovering ? 1.0 : 0.0
            rootView.layer?.transform = CATransform3DIdentity
            applyThemeStyling()
        }
    }

    private func configureBadges(illust: PixivIllust, rank: Int?, showAIBadge: Bool) {
        for subview in topRightBadgeStack.arrangedSubviews {
            topRightBadgeStack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }
        rankBadgeHost.subviews.forEach { $0.removeFromSuperview() }

        if illust.isUgoira { topRightBadgeStack.addArrangedSubview(MacFrostedBadgeView(text: "GIF")) }
        let pages = illust.pageCountNormalized()
        if pages > 1 { topRightBadgeStack.addArrangedSubview(MacFrostedBadgeView(text: "\(pages)P")) }
        if illust.isAI && showAIBadge {
            topRightBadgeStack.addArrangedSubview(
                MacFrostedBadgeView(text: "AI", tintColor: NSColor.systemPurple.withAlphaComponent(0.55))
            )
        }
        if let rank, rank > 0 {
            let tint: NSColor? = switch rank {
            case 1: NSColor(calibratedRed: 0.85, green: 0.65, blue: 0.12, alpha: 0.88)
            case 2: NSColor(calibratedRed: 0.62, green: 0.66, blue: 0.72, alpha: 0.88)
            case 3: NSColor(calibratedRed: 0.76, green: 0.45, blue: 0.22, alpha: 0.88)
            default: nil
            }
            let badge = MacFrostedBadgeView(text: "#\(rank)", tintColor: tint)
            rankBadgeHost.addSubview(badge)
            badge.pinEdges(to: rankBadgeHost)
        }
    }

    // MARK: - Context Menu & Actions

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: currentLanguage, fallback: fallback)
    }

    private func makeMenuItem(_ title: String, symbol: String, tag: MenuActionTag) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(handleMenuItem(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag.rawValue
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    private func buildContextMenu() -> NSMenu? {
        guard let illust = currentIllust else { return nil }
        let menu = NSMenu(title: illust.title)
        menu.addItem(makeMenuItem(l10n("mac_open", fallback: "打开作品"), symbol: "photo", tag: .open))
        menu.addItem(makeMenuItem(l10n("mac_open_in_new_window", fallback: "在新窗口打开"), symbol: "macwindow.badge.plus", tag: .openNewWindow))
        menu.addItem(.separator())

        let bookmarkTitle = illust.isBookmarked
            ? l10n("remove_bookmark", fallback: "取消收藏")
            : l10n("bookmark", fallback: "收藏")
        menu.addItem(makeMenuItem(bookmarkTitle, symbol: illust.isBookmarked ? "heart.slash" : "heart", tag: .toggleBookmark))
        menu.addItem(makeMenuItem(l10n("private_bookmark", fallback: "私密收藏"), symbol: "lock.heart", tag: .privateBookmark))
        menu.addItem(makeMenuItem(l10n("download_all_pages", fallback: "下载全部页面"), symbol: "arrow.down.circle", tag: .download))
        menu.addItem(.separator())

        menu.addItem(makeMenuItem(l10n("history_view_artist_profile", fallback: "查看画师主页"), symbol: "person.crop.circle", tag: .openArtist))
        menu.addItem(makeMenuItem(l10n("copy_link", fallback: "复制链接"), symbol: "link", tag: .copyLink))
        menu.addItem(makeMenuItem(l10n("reverse_image_search", fallback: "以图搜图"), symbol: "sparkle.magnifyingglass", tag: .reverseSearch))
        menu.addItem(.separator())

        menu.addItem(makeMenuItem(l10n("mute_work", fallback: "屏蔽作品"), symbol: "eye.slash", tag: .muteIllust))
        menu.addItem(makeMenuItem(l10n("mute_author", fallback: "屏蔽画师"), symbol: "person.slash", tag: .muteArtist))
        return menu
    }

    @objc private func handleMenuItem(_ sender: NSMenuItem) {
        guard let illust = currentIllust, let actionTag = MenuActionTag(rawValue: sender.tag) else { return }
        switch actionTag {
        case .open: onAction?(.open(illust, openInNewWindow: false))
        case .openNewWindow: onAction?(.open(illust, openInNewWindow: true))
        case .toggleBookmark: onAction?(.toggleBookmark(illust, forcePrivate: nil))
        case .privateBookmark: onAction?(.toggleBookmark(illust, forcePrivate: true))
        case .download: onAction?(.download(illust))
        case .openArtist: onAction?(.openArtist(userId: illust.user.id, name: illust.user.name))
        case .copyLink: onAction?(.copyLink(illust))
        case .reverseSearch: onAction?(.reverseImageSearch(illust))
        case .muteIllust: onAction?(.muteIllust(illust))
        case .muteArtist: onAction?(.muteUser(userId: illust.user.id, name: illust.user.name))
        }
    }

    @objc private func handleAuthorClick() {
        guard let illust = currentIllust else { return }
        onAction?(.openArtist(userId: illust.user.id, name: illust.user.name))
    }

    @objc private func handleHeartClick() {
        guard let illust = currentIllust else { return }
        updateBookmarkState(!illust.isBookmarked, animated: true)
        onAction?(.toggleBookmark(illust, forcePrivate: nil))
    }

    @objc private func handleQuickDownload() {
        guard let illust = currentIllust else { return }
        onAction?(.download(illust))
    }

    @objc private func handleQuickNewWindow() {
        guard let illust = currentIllust else { return }
        onAction?(.open(illust, openInNewWindow: true))
    }
}

import Flutter
import UIKit

/// Native Apple-first artwork detail screen.
///
/// Renders frame 0 directly from the cached feed card image so the incoming
/// zoom transition never flashes white or black, then asynchronously enriches
/// with full metadata, multi-page images, Ugoira frames, tags, and related
/// artworks from `pixez/artworkDetail`.
final class ArtworkDetailViewController: UIViewController, UIScrollViewDelegate {

    let artworkID: Int
    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private var detail: ArtworkDetailPayload
    private let onDismiss: () -> Void
    private let onDismissToHome: () -> Void
    private let onOpenRelated: (ArtworkCardItem) -> Void
    private let onBookmarkChanged: (Int, Bool) -> Void

    // Scroll containers (single-column on iPhone/compact, two-column gallery on iPad wide)
    private let phoneScrollView = UIScrollView()
    private let phoneContentStack = UIStackView()

    private let padSplitStack = UIStackView()
    private let padLeftScroll = UIScrollView()
    private let padRightScroll = UIScrollView()
    private var isTwoColumnActive = false

    private let mediaStack = UIStackView()
    private let detailsStack = UIStackView()
    private var pageImageViews: [UIImageView] = []
    private var imageTokens: [UUID] = []
    private var nsfwRevealed = false
    private var ugoiraTimer: Timer?
    private var ugoiraImages: [UIImage] = []
    private var ugoiraDelays: [TimeInterval] = []
    private var ugoiraIndex = 0
    private var ugoiraPlaying = true
    private weak var ugoiraPlayBadge: UIButton?

    // Author / Info / Tags / Related views
    private let authorCard = UIView()
    private let authorAvatar = UIImageView()
    private let authorNameLabel = UILabel()
    private let followButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let captionLabel = UILabel()
    private let tagsContainer = TagWrapView()
    private let commentsButton = UIButton(type: .system)
    private let relatedHeaderLabel = UILabel()
    private let relatedGridStack = UIStackView()

    // Floating top bar (3 uniform 44x44 circular Liquid Glass buttons)
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let jumpButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private var isAtDetails = false

    // Centered bottom floating Liquid Glass Action Bar (ZERO FAB)
    private let bottomBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let bottomStack = UIStackView()
    private let bookmarkButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let commentBarButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private var bottomBarHidden = false
    private var lastScrollOffsetY: CGFloat = 0
    private var didFetchDetail = false

    init(
        card: ArtworkCardItem,
        nsfwMode: String,
        messenger: FlutterBinaryMessenger,
        channel: FlutterMethodChannel,
        onDismiss: @escaping () -> Void,
        onDismissToHome: @escaping () -> Void,
        onOpenRelated: @escaping (ArtworkCardItem) -> Void,
        onBookmarkChanged: @escaping (Int, Bool) -> Void
    ) {
        self.artworkID = card.id
        self.detail = ArtworkDetailPayload.fromCard(card, nsfwMode: nsfwMode)
        self.messenger = messenger
        self.channel = channel
        self.onDismiss = onDismiss
        self.onDismissToHome = onDismissToHome
        self.onOpenRelated = onOpenRelated
        self.onBookmarkChanged = onBookmarkChanged
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopUgoira()
        imageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        buildLayoutContainers()
        buildDetailsSection()
        buildFloatingTopBar()
        buildFloatingBottomBar()
        renderMediaPages()
        renderDetails()
        updateResponsiveLayout(force: true)
        fetchFullDetail()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLandscapeTopSafeInsetIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateResponsiveLayout(force: false)
        applyLandscapeTopSafeInsetIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopUgoira()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !ugoiraImages.isEmpty && ugoiraPlaying {
            scheduleNextUgoiraFrame()
        }
    }

    // MARK: - Layout Setup

    private func buildLayoutContainers() {
        phoneScrollView.translatesAutoresizingMaskIntoConstraints = false
        phoneScrollView.alwaysBounceVertical = true
        phoneScrollView.showsHorizontalScrollIndicator = false
        phoneScrollView.contentInsetAdjustmentBehavior = .never
        phoneScrollView.delegate = self

        phoneContentStack.axis = .vertical
        phoneContentStack.alignment = .fill
        phoneContentStack.spacing = 0
        phoneContentStack.translatesAutoresizingMaskIntoConstraints = false
        phoneScrollView.addSubview(phoneContentStack)

        padSplitStack.axis = .horizontal
        padSplitStack.alignment = .fill
        padSplitStack.distribution = .fill
        padSplitStack.spacing = 0
        padSplitStack.translatesAutoresizingMaskIntoConstraints = false

        padLeftScroll.alwaysBounceVertical = true
        padLeftScroll.showsHorizontalScrollIndicator = false
        padLeftScroll.contentInsetAdjustmentBehavior = .never
        padLeftScroll.delegate = self

        padRightScroll.alwaysBounceVertical = true
        padRightScroll.showsHorizontalScrollIndicator = false
        padRightScroll.contentInsetAdjustmentBehavior = .never
        padRightScroll.delegate = self

        padSplitStack.addArrangedSubview(padLeftScroll)
        padSplitStack.addArrangedSubview(padRightScroll)

        mediaStack.axis = .vertical
        mediaStack.alignment = .fill
        mediaStack.spacing = 4
        mediaStack.translatesAutoresizingMaskIntoConstraints = false

        detailsStack.axis = .vertical
        detailsStack.alignment = .fill
        detailsStack.spacing = 16
        detailsStack.isLayoutMarginsRelativeArrangement = true
        detailsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 18, leading: 16, bottom: 112, trailing: 16)
        detailsStack.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(phoneScrollView)
        view.addSubview(padSplitStack)

        NSLayoutConstraint.activate([
            phoneScrollView.topAnchor.constraint(equalTo: view.topAnchor),
            phoneScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            phoneScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            phoneScrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            phoneContentStack.topAnchor.constraint(equalTo: phoneScrollView.contentLayoutGuide.topAnchor),
            phoneContentStack.leadingAnchor.constraint(equalTo: phoneScrollView.contentLayoutGuide.leadingAnchor),
            phoneContentStack.trailingAnchor.constraint(equalTo: phoneScrollView.contentLayoutGuide.trailingAnchor),
            phoneContentStack.bottomAnchor.constraint(equalTo: phoneScrollView.contentLayoutGuide.bottomAnchor),
            phoneContentStack.widthAnchor.constraint(equalTo: phoneScrollView.frameLayoutGuide.widthAnchor),

            padSplitStack.topAnchor.constraint(equalTo: view.topAnchor),
            padSplitStack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            padSplitStack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            padSplitStack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            padLeftScroll.widthAnchor.constraint(equalTo: padSplitStack.widthAnchor, multiplier: 0.56),
        ])
    }

    private func updateResponsiveLayout(force: Bool) {
        let shouldTwoColumn = view.bounds.width >= 760
        guard force || shouldTwoColumn != isTwoColumnActive else { return }
        isTwoColumnActive = shouldTwoColumn

        mediaStack.removeFromSuperview()
        detailsStack.removeFromSuperview()

        let topSafe = view.safeAreaInsets.top
        if shouldTwoColumn {
            phoneScrollView.isHidden = true
            padSplitStack.isHidden = false
            padLeftScroll.contentInset = UIEdgeInsets(top: topSafe + 60, left: 0, bottom: 100, right: 0)
            padRightScroll.contentInset = UIEdgeInsets(top: topSafe + 60, left: 0, bottom: 100, right: 0)

            padLeftScroll.addSubview(mediaStack)
            padRightScroll.addSubview(detailsStack)
            NSLayoutConstraint.activate([
                mediaStack.topAnchor.constraint(equalTo: padLeftScroll.contentLayoutGuide.topAnchor),
                mediaStack.leadingAnchor.constraint(equalTo: padLeftScroll.contentLayoutGuide.leadingAnchor, constant: 16),
                mediaStack.trailingAnchor.constraint(equalTo: padLeftScroll.contentLayoutGuide.trailingAnchor, constant: -8),
                mediaStack.bottomAnchor.constraint(equalTo: padLeftScroll.contentLayoutGuide.bottomAnchor),
                mediaStack.widthAnchor.constraint(equalTo: padLeftScroll.frameLayoutGuide.widthAnchor, constant: -24),

                detailsStack.topAnchor.constraint(equalTo: padRightScroll.contentLayoutGuide.topAnchor),
                detailsStack.leadingAnchor.constraint(equalTo: padRightScroll.contentLayoutGuide.leadingAnchor),
                detailsStack.trailingAnchor.constraint(equalTo: padRightScroll.contentLayoutGuide.trailingAnchor),
                detailsStack.bottomAnchor.constraint(equalTo: padRightScroll.contentLayoutGuide.bottomAnchor),
                detailsStack.widthAnchor.constraint(equalTo: padRightScroll.frameLayoutGuide.widthAnchor),
            ])
        } else {
            padSplitStack.isHidden = true
            phoneScrollView.isHidden = false
            applyLandscapeTopSafeInsetIfNeeded()
            phoneContentStack.addArrangedSubview(mediaStack)
            phoneContentStack.addArrangedSubview(detailsStack)
        }
    }

    /// Clears the Dynamic Island / top safe area when the first page is a
    /// landscape illustration (`width > height`) on single-column layouts.
    private func applyLandscapeTopSafeInsetIfNeeded() {
        guard !isTwoColumnActive else { return }
        let firstW = detail.pages.first?.width ?? detail.width
        let firstH = detail.pages.first?.height ?? detail.height
        let isLandscape = firstW > firstH && firstH > 0
        let topInset: CGFloat = isLandscape ? view.safeAreaInsets.top : 0
        if phoneScrollView.contentInset.top != topInset {
            let wasNearTop = phoneScrollView.contentOffset.y <= 4
            phoneScrollView.contentInset.top = topInset
            if wasNearTop && topInset > 0 {
                phoneScrollView.contentOffset = CGPoint(x: 0, y: -topInset)
            }
        }
    }

    // MARK: - Top & Bottom Floating Liquid Glass Chrome

    private func buildFloatingTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        configureTopCircleButton(backButton, symbol: "chevron.backward", label: "返回")
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        let longBack = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressBack(_:)))
        backButton.addGestureRecognizer(longBack)

        configureTopCircleButton(jumpButton, symbol: "arrow.down.to.line", label: "跳至详情")
        jumpButton.addTarget(self, action: #selector(handleJump), for: .touchUpInside)

        configureTopCircleButton(moreButton, symbol: "ellipsis", label: "更多")
        moreButton.showsMenuAsPrimaryAction = true
        rebuildMoreMenu()

        topBar.addSubview(backButton)
        topBar.addSubview(jumpButton)
        topBar.addSubview(moreButton)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            moreButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            moreButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 44),
            moreButton.heightAnchor.constraint(equalToConstant: 44),

            jumpButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -10),
            jumpButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            jumpButton.widthAnchor.constraint(equalToConstant: 44),
            jumpButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    private func configureTopCircleButton(_ button: UIButton, symbol: String, label: String) {
        var config = UIButton.Configuration.glass()
        config.cornerStyle = .capsule
        config.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        button.configuration = config
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
    }

    private func rebuildMoreMenu() {
        let saveAll = UIAction(title: "保存全部原图", image: UIImage(systemName: "square.and.arrow.down.on.square")) { [weak self] _ in
            guard let self else { return }
            self.channel.invokeMethod("saveAll", arguments: self.artworkID)
        }
        let copyLink = UIAction(title: "复制作品链接", image: UIImage(systemName: "link")) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = "https://www.pixiv.net/artworks/\(self.artworkID)"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        let copyInfo = UIAction(title: "复制作品信息", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = "\(self.detail.title) - \(self.detail.authorName) (https://www.pixiv.net/artworks/\(self.artworkID))"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        let shareAction = UIAction(title: "分享", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            guard let self else { return }
            self.presentShareSheet(from: self.moreButton)
        }

        let muteWork = UIAction(title: "屏蔽作品", image: UIImage(systemName: "eye.slash"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            self.channel.invokeMethod("muteWork", arguments: self.artworkID)
            self.onDismiss()
        }
        let muteAuthor = UIAction(title: "屏蔽画师", image: UIImage(systemName: "person.crop.circle.badge.xmark"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            self.channel.invokeMethod("muteAuthor", arguments: self.detail.authorId)
            self.onDismiss()
        }
        let report = UIAction(title: "举报", image: UIImage(systemName: "exclamationmark.triangle"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            self.presentReportSheet()
        }
        let dangerMenu = UIMenu(options: .displayInline, children: [muteWork, muteAuthor, report])
        moreButton.menu = UIMenu(title: "", children: [saveAll, copyInfo, shareAction, copyLink, dangerMenu])
    }

    private func buildFloatingBottomBar() {
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.cornerConfiguration = .capsule()
        view.addSubview(bottomBar)

        bottomStack.axis = .horizontal
        bottomStack.alignment = .center
        bottomStack.spacing = 6
        bottomStack.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.contentView.addSubview(bottomStack)

        configureBottomButton(bookmarkButton, symbol: "heart", label: "收藏", action: #selector(handleBookmarkTap))
        let longBookmark = UILongPressGestureRecognizer(target: self, action: #selector(handleBookmarkLongPress(_:)))
        bookmarkButton.addGestureRecognizer(longBookmark)

        configureBottomButton(saveButton, symbol: "arrow.down.circle", label: "保存原图", action: #selector(handleSaveTap))
        configureBottomButton(commentBarButton, symbol: "bubble.left", label: "评论", action: #selector(handleOpenComments))
        configureBottomButton(shareButton, symbol: "square.and.arrow.up", label: "分享", action: #selector(handleShareTap))

        [bookmarkButton, saveButton, commentBarButton, shareButton].forEach { bottomStack.addArrangedSubview($0) }

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bottomBar.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14),
            bottomBar.heightAnchor.constraint(equalToConstant: 52),

            bottomStack.leadingAnchor.constraint(equalTo: bottomBar.contentView.leadingAnchor, constant: 10),
            bottomStack.trailingAnchor.constraint(equalTo: bottomBar.contentView.trailingAnchor, constant: -10),
            bottomStack.topAnchor.constraint(equalTo: bottomBar.contentView.topAnchor, constant: 4),
            bottomStack.bottomAnchor.constraint(equalTo: bottomBar.contentView.bottomAnchor, constant: -4),
        ])
        updateBookmarkAppearance()
    }

    private func configureBottomButton(_ button: UIButton, symbol: String, label: String, action: Selector) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        )
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        button.configuration = config
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 48),
            button.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    // MARK: - Media Pages & Ugoira

    private func renderMediaPages() {
        stopUgoira()
        imageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        imageTokens.removeAll()
        pageImageViews.removeAll()
        mediaStack.arrangedSubviews.forEach {
            mediaStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let effectiveNsfw = (detail.isNsfw && !nsfwRevealed) ? detail.nsfwMode : "show"
        let pages = detail.pages.isEmpty
            ? [ArtworkDetailPayload.PageImage(previewPath: nil, previewUrl: nil, originalPath: nil, originalUrl: nil, width: detail.width, height: detail.height)]
            : detail.pages

        for (index, page) in pages.enumerated() {
            let container = UIView()
            container.backgroundColor = .tertiarySystemFill
            container.clipsToBounds = true
            container.layer.cornerRadius = isTwoColumnActive ? 16 : 0
            container.layer.cornerCurve = .continuous

            let ratio = CGFloat(max(page.height, 1)) / CGFloat(max(page.width, 1))
            let clampedRatio = min(max(ratio, 0.35), 3.0)

            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.isUserInteractionEnabled = true
            imageView.tag = index
            imageView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(imageView)

            let maskView = NsfwStarMaskView()
            maskView.translatesAutoresizingMaskIntoConstraints = false
            maskView.apply(mode: effectiveNsfw, seed: detail.id + index)
            container.addSubview(maskView)

            NSLayoutConstraint.activate([
                imageView.topAnchor.constraint(equalTo: container.topAnchor),
                imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                container.heightAnchor.constraint(equalTo: container.widthAnchor, multiplier: clampedRatio),

                maskView.topAnchor.constraint(equalTo: imageView.topAnchor),
                maskView.leadingAnchor.constraint(equalTo: imageView.leadingAnchor),
                maskView.trailingAnchor.constraint(equalTo: imageView.trailingAnchor),
                maskView.bottomAnchor.constraint(equalTo: imageView.bottomAnchor),
            ])

            if pages.count > 1 {
                let pill = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
                pill.translatesAutoresizingMaskIntoConstraints = false
                pill.clipsToBounds = true
                pill.layer.cornerRadius = 11
                let label = UILabel()
                label.text = "\(index + 1) / \(pages.count)"
                label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
                label.textColor = .white
                label.translatesAutoresizingMaskIntoConstraints = false
                pill.contentView.addSubview(label)
                container.addSubview(pill)
                NSLayoutConstraint.activate([
                    pill.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                    pill.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
                    label.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor, constant: 8),
                    label.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor, constant: -8),
                    label.topAnchor.constraint(equalTo: pill.contentView.topAnchor, constant: 4),
                    label.bottomAnchor.constraint(equalTo: pill.contentView.bottomAnchor, constant: -4),
                ])
            }

            if detail.isUgoira && index == 0 {
                let playBtn = UIButton(type: .system)
                var cfg = UIButton.Configuration.glass()
                cfg.cornerStyle = .capsule
                cfg.image = UIImage(systemName: ugoiraPlaying ? "pause.fill" : "play.fill")
                cfg.baseForegroundColor = .white
                playBtn.configuration = cfg
                playBtn.translatesAutoresizingMaskIntoConstraints = false
                playBtn.addTarget(self, action: #selector(toggleUgoiraPlayback), for: .touchUpInside)
                container.addSubview(playBtn)
                NSLayoutConstraint.activate([
                    playBtn.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
                    playBtn.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
                    playBtn.widthAnchor.constraint(equalToConstant: 40),
                    playBtn.heightAnchor.constraint(equalToConstant: 40),
                ])
                ugoiraPlayBadge = playBtn
            }

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleImageTap(_:)))
            imageView.addGestureRecognizer(tap)
            pageImageViews.append(imageView)
            mediaStack.addArrangedSubview(container)

            let needsBlur = effectiveNsfw == "mask"
            if effectiveNsfw == "replace" {
                imageView.isHidden = true
            } else if let cached = NativeArtworkImageLoader.shared.cachedImage(
                path: page.previewPath,
                url: page.previewUrl,
                blurred: needsBlur
            ) {
                // Frame-0 zero-flash display!
                imageView.image = cached
            } else if let token = NativeArtworkImageLoader.shared.loadImage(
                path: page.previewPath,
                url: page.previewUrl,
                blurred: needsBlur,
                completion: { [weak imageView] image in
                    guard let imageView, let image else { return }
                    UIView.transition(
                        with: imageView,
                        duration: 0.24,
                        options: [.transitionCrossDissolve, .allowUserInteraction],
                        animations: { imageView.image = image },
                        completion: nil
                    )
                }
            ) {
                imageTokens.append(token)
            }
        }

        if detail.isUgoira, let frames = detail.ugoiraFrames, !frames.isEmpty, effectiveNsfw == "show" {
            loadUgoiraFrames(frames)
        }
    }

    private func loadUgoiraFrames(_ frames: [ArtworkDetailPayload.UgoiraFrame]) {
        var loaded = Array<UIImage?>(repeating: nil, count: frames.count)
        let group = DispatchGroup()
        for (i, frame) in frames.enumerated() {
            group.enter()
            if let token = NativeArtworkImageLoader.shared.loadImage(
                path: frame.path,
                url: frame.url,
                completion: { image in
                    loaded[i] = image
                    group.leave()
                }
            ) {
                imageTokens.append(token)
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            let images = loaded.compactMap { $0 }
            guard images.count >= 2 else { return }
            self.ugoiraImages = images
            self.ugoiraDelays = frames.prefix(images.count).map { max(0.03, TimeInterval($0.delayMs) / 1000.0) }
            self.ugoiraIndex = 0
            if self.ugoiraPlaying {
                self.scheduleNextUgoiraFrame()
            }
        }
    }

    private func scheduleNextUgoiraFrame() {
        ugoiraTimer?.invalidate()
        guard ugoiraPlaying, !ugoiraImages.isEmpty, let firstImageView = pageImageViews.first else { return }
        firstImageView.image = ugoiraImages[ugoiraIndex]
        let delay = ugoiraDelays.indices.contains(ugoiraIndex) ? ugoiraDelays[ugoiraIndex] : 0.1
        ugoiraIndex = (ugoiraIndex + 1) % ugoiraImages.count
        ugoiraTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.scheduleNextUgoiraFrame()
        }
    }

    private func stopUgoira() {
        ugoiraTimer?.invalidate()
        ugoiraTimer = nil
    }

    @objc private func toggleUgoiraPlayback() {
        ugoiraPlaying.toggle()
        var cfg = ugoiraPlayBadge?.configuration
        cfg?.image = UIImage(systemName: ugoiraPlaying ? "pause.fill" : "play.fill")
        ugoiraPlayBadge?.configuration = cfg
        if ugoiraPlaying {
            scheduleNextUgoiraFrame()
        } else {
            stopUgoira()
        }
    }

    // MARK: - Details Section

    private func buildDetailsSection() {
        // Author card
        authorCard.backgroundColor = .secondarySystemGroupedBackground
        authorCard.layer.cornerRadius = 16
        authorCard.layer.cornerCurve = .continuous
        let authorTap = UITapGestureRecognizer(target: self, action: #selector(handleOpenAuthor))
        authorCard.addGestureRecognizer(authorTap)

        authorAvatar.translatesAutoresizingMaskIntoConstraints = false
        authorAvatar.contentMode = .scaleAspectFill
        authorAvatar.backgroundColor = .tertiarySystemFill
        authorAvatar.tintColor = .tertiaryLabel
        authorAvatar.image = UIImage(systemName: "person.crop.circle.fill")
        authorAvatar.layer.cornerRadius = 21
        authorAvatar.clipsToBounds = true

        authorNameLabel.translatesAutoresizingMaskIntoConstraints = false
        authorNameLabel.font = .preferredFont(forTextStyle: .headline)
        authorNameLabel.textColor = .label
        authorNameLabel.numberOfLines = 1

        var followCfg = UIButton.Configuration.filled()
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        followButton.configuration = followCfg
        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.addTarget(self, action: #selector(handleToggleFollow), for: .touchUpInside)

        authorCard.addSubview(authorAvatar)
        authorCard.addSubview(authorNameLabel)
        authorCard.addSubview(followButton)
        NSLayoutConstraint.activate([
            authorCard.heightAnchor.constraint(equalToConstant: 64),
            authorAvatar.leadingAnchor.constraint(equalTo: authorCard.leadingAnchor, constant: 12),
            authorAvatar.centerYAnchor.constraint(equalTo: authorCard.centerYAnchor),
            authorAvatar.widthAnchor.constraint(equalToConstant: 42),
            authorAvatar.heightAnchor.constraint(equalToConstant: 42),

            authorNameLabel.leadingAnchor.constraint(equalTo: authorAvatar.trailingAnchor, constant: 12),
            authorNameLabel.centerYAnchor.constraint(equalTo: authorCard.centerYAnchor),
            authorNameLabel.trailingAnchor.constraint(lessThanOrEqualTo: followButton.leadingAnchor, constant: -10),

            followButton.trailingAnchor.constraint(equalTo: authorCard.trailingAnchor, constant: -12),
            followButton.centerYAnchor.constraint(equalTo: authorCard.centerYAnchor),
        ])

        titleLabel.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 21, weight: .bold))
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0

        metaLabel.font = .preferredFont(forTextStyle: .caption1)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 0

        captionLabel.font = .preferredFont(forTextStyle: .body)
        captionLabel.textColor = .label
        captionLabel.numberOfLines = 0

        tagsContainer.onSelectTag = { [weak self] tag in
            guard let self else { return }
            let channel = self.channel
            self.presentingViewController?.dismiss(animated: true) {
                channel.invokeMethod("openTag", arguments: tag)
            }
        }

        var commentCfg = UIButton.Configuration.filled()
        commentCfg.cornerStyle = .large
        commentCfg.baseBackgroundColor = .secondarySystemGroupedBackground
        commentCfg.baseForegroundColor = .label
        commentCfg.image = UIImage(systemName: "bubble.left.and.bubble.right")
        commentCfg.imagePadding = 8
        commentCfg.title = "查看评论"
        commentCfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        commentsButton.configuration = commentCfg
        commentsButton.addTarget(self, action: #selector(handleOpenComments), for: .touchUpInside)

        relatedHeaderLabel.text = "相关作品"
        relatedHeaderLabel.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 18, weight: .bold))
        relatedHeaderLabel.textColor = .label
        relatedHeaderLabel.isHidden = true

        relatedGridStack.axis = .vertical
        relatedGridStack.spacing = 10
        relatedGridStack.isHidden = true

        [authorCard, titleLabel, metaLabel, captionLabel, tagsContainer, commentsButton, relatedHeaderLabel, relatedGridStack]
            .forEach { detailsStack.addArrangedSubview($0) }
    }

    private func renderDetails() {
        authorNameLabel.text = detail.authorName
        titleLabel.text = detail.title
        titleLabel.isHidden = detail.title.isEmpty

        var parts: [String] = ["ID \(detail.id)", "\(detail.width) × \(detail.height)"]
        if detail.totalView > 0 { parts.append("浏览 \(detail.totalView)") }
        if detail.totalBookmarks > 0 { parts.append("收藏 \(detail.totalBookmarks)") }
        if !detail.createDate.isEmpty { parts.append(detail.createDate) }
        metaLabel.text = parts.joined(separator: "  ·  ")

        let cleanCaption = stripHTML(detail.caption)
        captionLabel.text = cleanCaption
        captionLabel.isHidden = cleanCaption.isEmpty

        tagsContainer.configure(tags: detail.tags)
        tagsContainer.isHidden = detail.tags.isEmpty

        updateFollowAppearance()
        updateBookmarkAppearance()

        if let token = NativeArtworkImageLoader.shared.loadImage(
            path: detail.authorAvatarPath,
            url: detail.authorAvatarUrl,
            completion: { [weak self] image in
                guard let self, let image else { return }
                UIView.transition(
                    with: self.authorAvatar,
                    duration: 0.22,
                    options: [.transitionCrossDissolve, .allowUserInteraction],
                    animations: { self.authorAvatar.image = image },
                    completion: nil
                )
            }
        ) {
            imageTokens.append(token)
        }

        renderRelatedArtworks()
    }

    private func renderRelatedArtworks() {
        relatedGridStack.arrangedSubviews.forEach {
            relatedGridStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        guard let related = detail.related, !related.isEmpty else {
            relatedHeaderLabel.isHidden = true
            relatedGridStack.isHidden = true
            return
        }
        relatedHeaderLabel.isHidden = false
        relatedGridStack.isHidden = false

        let items = Array(related.prefix(8))
        var idx = 0
        while idx < items.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 10
            for offset in 0..<2 {
                if idx + offset < items.count {
                    row.addArrangedSubview(makeRelatedCard(items[idx + offset]))
                } else {
                    row.addArrangedSubview(UIView())
                }
            }
            relatedGridStack.addArrangedSubview(row)
            idx += 2
        }
    }

    private func makeRelatedCard(_ item: ArtworkCardItem) -> UIView {
        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 14
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.layer.borderColor = UIColor.separator.withAlphaComponent(0.25).cgColor
        card.clipsToBounds = true

        let iv = UIImageView()
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.isUserInteractionEnabled = false
        iv.backgroundColor = .tertiarySystemFill
        iv.translatesAutoresizingMaskIntoConstraints = false

        let maskView = NsfwStarMaskView()
        maskView.translatesAutoresizingMaskIntoConstraints = false
        let effectiveMode = item.nsfw ? detail.nsfwMode : "show"
        maskView.apply(mode: effectiveMode, seed: item.id)

        let lbl = UILabel()
        lbl.text = item.title.isEmpty ? "#\(item.id)" : item.title
        lbl.font = .systemFont(ofSize: 13, weight: .semibold)
        lbl.textColor = .label
        lbl.numberOfLines = 1
        lbl.lineBreakMode = .byTruncatingTail
        lbl.isUserInteractionEnabled = false
        lbl.translatesAutoresizingMaskIntoConstraints = false

        let authorLbl = UILabel()
        authorLbl.text = item.authorName
        authorLbl.font = .preferredFont(forTextStyle: .caption2)
        authorLbl.textColor = .secondaryLabel
        authorLbl.numberOfLines = 1
        authorLbl.lineBreakMode = .byTruncatingTail
        authorLbl.isUserInteractionEnabled = false
        authorLbl.translatesAutoresizingMaskIntoConstraints = false

        let tapButton = UIButton(type: .custom)
        tapButton.translatesAutoresizingMaskIntoConstraints = false
        tapButton.backgroundColor = .clear
        tapButton.addAction(UIAction { [weak self] _ in
            self?.onOpenRelated(item)
        }, for: .touchUpInside)

        card.addSubview(iv)
        card.addSubview(maskView)
        card.addSubview(lbl)
        card.addSubview(authorLbl)
        card.addSubview(tapButton)

        NSLayoutConstraint.activate([
            iv.topAnchor.constraint(equalTo: card.topAnchor),
            iv.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            iv.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            iv.heightAnchor.constraint(equalTo: card.widthAnchor, multiplier: 1.05),

            maskView.topAnchor.constraint(equalTo: iv.topAnchor),
            maskView.leadingAnchor.constraint(equalTo: iv.leadingAnchor),
            maskView.trailingAnchor.constraint(equalTo: iv.trailingAnchor),
            maskView.bottomAnchor.constraint(equalTo: iv.bottomAnchor),

            lbl.topAnchor.constraint(equalTo: iv.bottomAnchor, constant: 7),
            lbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 9),
            lbl.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -9),

            authorLbl.topAnchor.constraint(equalTo: lbl.bottomAnchor, constant: 2),
            authorLbl.leadingAnchor.constraint(equalTo: lbl.leadingAnchor),
            authorLbl.trailingAnchor.constraint(equalTo: lbl.trailingAnchor),
            authorLbl.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),

            tapButton.topAnchor.constraint(equalTo: card.topAnchor),
            tapButton.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            tapButton.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            tapButton.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        let needsBlur = effectiveMode == "mask"
        if effectiveMode == "replace" {
            iv.isHidden = true
        } else if let cached = NativeArtworkImageLoader.shared.cachedImage(path: item.imagePath, url: item.imageUrl, blurred: needsBlur) {
            iv.image = cached
        } else if let token = NativeArtworkImageLoader.shared.loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            completion: { [weak iv] image in
                guard let iv, let image else { return }
                UIView.transition(with: iv, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    iv.image = image
                }
            }
        ) {
            imageTokens.append(token)
        }
        return card
    }

    private func updateFollowAppearance() {
        var cfg = followButton.configuration
        cfg?.title = detail.isFollowed ? "已关注" : "关注"
        cfg?.baseBackgroundColor = detail.isFollowed ? .tertiarySystemFill : .tintColor
        cfg?.baseForegroundColor = detail.isFollowed ? .label : .white
        followButton.configuration = cfg
    }

    private func updateBookmarkAppearance() {
        var cfg = bookmarkButton.configuration
        cfg?.image = UIImage(
            systemName: detail.isBookmarked ? "heart.fill" : "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        )
        cfg?.baseForegroundColor = detail.isBookmarked ? .systemPink : .label
        bookmarkButton.configuration = cfg
    }

    // MARK: - Networking via Flutter Bridge

    private func fetchFullDetail() {
        guard !didFetchDetail else { return }
        didFetchDetail = true
        channel.invokeMethod("fetchDetail", arguments: artworkID) { [weak self] raw in
            guard let self,
                  let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(ArtworkDetailPayload.self, from: data) else {
                return
            }
            let pagesChanged = decoded.pages != self.detail.pages || decoded.ugoiraFrames != self.detail.ugoiraFrames
            self.detail = decoded
            self.applyLandscapeTopSafeInsetIfNeeded()
            self.renderDetails()
            if pagesChanged {
                self.renderMediaPages()
            }
        }
    }

    // MARK: - User Actions

    @objc private func handleBack() {
        onDismiss()
    }

    @objc private func handleLongPressBack(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onDismissToHome()
    }

    @objc private func handleJump() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let scrollView = isTwoColumnActive ? padRightScroll : phoneScrollView
        if isAtDetails {
            scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: true)
            isAtDetails = false
        } else {
            let targetY = isTwoColumnActive ? max(0, scrollView.contentSize.height - scrollView.bounds.height) : mediaStack.frame.maxY - 64
            let clamped = min(max(0, targetY), max(0, scrollView.contentSize.height - scrollView.bounds.height))
            scrollView.setContentOffset(CGPoint(x: 0, y: clamped), animated: true)
            isAtDetails = true
        }
        var cfg = jumpButton.configuration
        cfg?.image = UIImage(
            systemName: isAtDetails ? "arrow.up.to.line" : "arrow.down.to.line",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        jumpButton.configuration = cfg
    }

    @objc private func handleBookmarkTap() {
        toggleBookmark(isPrivate: false)
    }

    @objc private func handleBookmarkLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "公开收藏", style: .default) { [weak self] _ in
            self?.toggleBookmark(isPrivate: false)
        })
        sheet.addAction(UIAlertAction(title: "私密收藏", style: .default) { [weak self] _ in
            self?.toggleBookmark(isPrivate: true)
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = bookmarkButton
            pop.sourceRect = bookmarkButton.bounds
        }
        present(sheet, animated: true)
    }

    @discardableResult
    private func toggleBookmark(isPrivate: Bool) -> Bool {
        detail.isBookmarked.toggle()
        updateBookmarkAppearance()
        onBookmarkChanged(artworkID, detail.isBookmarked)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIView.animate(springDuration: 0.32, bounce: 0.25) {
            self.bookmarkButton.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
        } completion: { _ in
            UIView.animate(springDuration: 0.28, bounce: 0.2) {
                self.bookmarkButton.transform = .identity
            }
        }
        channel.invokeMethod("bookmark", arguments: ["id": artworkID, "private": isPrivate])
        return detail.isBookmarked
    }

    @objc private func handleSaveTap() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        channel.invokeMethod("save", arguments: ["id": artworkID, "page": 0])
    }

    @objc private func handleOpenComments() {
        let commentsVC = ArtworkCommentsSheetController(artworkID: artworkID, channel: channel)
        let nav = UINavigationController(rootViewController: commentsVC)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        present(nav, animated: true)
    }

    private func presentReportSheet() {
        let sheet = UIAlertController(title: "举报作品", message: nil, preferredStyle: .actionSheet)
        for reason in ["不当或违规内容", "侵犯版权或盗图", "AI 生成未标注", "垃圾广告信息"] {
            sheet.addAction(UIAlertAction(title: reason, style: .destructive) { [weak self] _ in
                guard let self else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                self.channel.invokeMethod("submitReport", arguments: ["id": self.artworkID, "reason": reason])
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = moreButton
            pop.sourceRect = moreButton.bounds
        }
        present(sheet, animated: true)
    }

    @objc private func handleShareTap() {
        presentShareSheet(from: shareButton)
    }

    private func presentShareSheet(from sourceView: UIView) {
        let url = URL(string: "https://www.pixiv.net/artworks/\(artworkID)")!
        let activity = UIActivityViewController(activityItems: [detail.title, url], applicationActivities: nil)
        if let pop = activity.popoverPresentationController {
            pop.sourceView = sourceView
            pop.sourceRect = sourceView.bounds
        }
        present(activity, animated: true)
    }

    @objc private func handleOpenAuthor() {
        let profileVC = UserProfileViewController(userId: detail.authorId, messenger: messenger)
        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    @objc private func handleToggleFollow() {
        detail.isFollowed.toggle()
        UISelectionFeedbackGenerator().selectionChanged()
        updateFollowAppearance()
        channel.invokeMethod("followAuthor", arguments: ["id": detail.authorId, "follow": detail.isFollowed])
    }

    @objc private func handleImageTap(_ gesture: UITapGestureRecognizer) {
        guard let tappedImageView = gesture.view as? UIImageView else { return }
        if detail.isNsfw && !nsfwRevealed && detail.nsfwMode != "show" {
            nsfwRevealed = true
            renderMediaPages()
            return
        }
        let tappedIndex = tappedImageView.tag
        let viewer = ArtworkZoomViewController(
            pages: detail.pages,
            initialIndex: tappedIndex,
            isBookmarked: detail.isBookmarked,
            callbacks: .init(
                onSavePage: { [weak self] pageIndex in
                    guard let self else { return }
                    self.channel.invokeMethod("save", arguments: ["id": self.artworkID, "page": pageIndex])
                },
                onToggleBookmark: { [weak self] in
                    self?.toggleBookmark(isPrivate: false) ?? false
                },
                onSharePage: { [weak self] _, sourceView in
                    self?.presentShareSheet(from: sourceView)
                }
            )
        )
        viewer.modalPresentationStyle = .fullScreen
        // User requirement: even after swiping left/right inside Zoom Viewer,
        // the seamless zoom return flies back to the originally tapped image.
        let zoomOptions = UIViewController.Transition.ZoomOptions()
        viewer.preferredTransition = .zoom(options: zoomOptions) { _ in
            tappedImageView
        }
        present(viewer, animated: true)
    }

    // MARK: - Scroll Auto-Hide Bottom Bar

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let y = scrollView.contentOffset.y
        let delta = y - lastScrollOffsetY
        lastScrollOffsetY = y
        if y < 60 {
            setBottomBarHidden(false)
        } else if delta > 14 {
            setBottomBarHidden(true)
        } else if delta < -10 {
            setBottomBarHidden(false)
        }
    }

    private func setBottomBarHidden(_ hidden: Bool) {
        guard hidden != bottomBarHidden else { return }
        bottomBarHidden = hidden
        UIView.animate(springDuration: 0.36, bounce: 0.12) {
            self.bottomBar.alpha = hidden ? 0 : 1
            self.bottomBar.transform = hidden ? CGAffineTransform(translationX: 0, y: 24) : .identity
        }
    }

    private func stripHTML(_ html: String) -> String {
        guard !html.isEmpty else { return "" }
        let replaced = html
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
        return replaced.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Wrapping Tag Chips

private final class TagWrapView: UIView {
    var onSelectTag: ((String) -> Void)?
    private var buttons: [UIButton] = []

    func configure(tags: [ArtworkDetailPayload.TagItem]) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        for tag in tags {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.filled()
            cfg.cornerStyle = .capsule
            cfg.baseBackgroundColor = .secondarySystemGroupedBackground
            cfg.baseForegroundColor = .label
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            let translated = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            cfg.title = translated.isEmpty ? "#\(tag.name)" : "#\(tag.name) · \(translated)"
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 13, weight: .medium)
                return out
            }
            btn.configuration = cfg
            btn.addAction(UIAction { [weak self] _ in
                self?.onSelectTag?(tag.name)
            }, for: .touchUpInside)
            addSubview(btn)
            buttons.append(btn)
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxWidth = bounds.width
        guard maxWidth > 0 else { return }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        let hSpacing: CGFloat = 8
        let vSpacing: CGFloat = 8

        for button in buttons {
            let size = button.sizeThatFits(CGSize(width: maxWidth, height: 40))
            let w = min(size.width, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowHeight + vSpacing
                rowHeight = 0
            }
            button.frame = CGRect(x: x, y: y, width: w, height: size.height)
            x += w + hSpacing
            rowHeight = max(rowHeight, size.height)
        }
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: CGSize {
        let maxWidth = bounds.width > 0 ? bounds.width : 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for button in buttons {
            let size = button.sizeThatFits(CGSize(width: maxWidth, height: 40))
            let w = min(size.width, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowHeight + 8
                rowHeight = 0
            }
            x += w + 8
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: UIView.noIntrinsicMetric, height: buttons.isEmpty ? 0 : y + rowHeight)
    }
}

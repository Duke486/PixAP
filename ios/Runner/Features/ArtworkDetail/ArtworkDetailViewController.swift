import Flutter
import UIKit

/// Native Apple-first artwork detail screen.
///
/// Renders frame 0 directly from the cached feed card image so the incoming
/// zoom transition never flashes white or black, immediately resolves cached
/// multi-page metadata at user-configured quality (`pictureQuality` /
/// `mangaQuality`), and loads related works & comment counts non-blockingly.
final class ArtworkDetailViewController: UIViewController, UIScrollViewDelegate {

    let artworkID: Int
    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private var detail: ArtworkDetailPayload
    private let onDismiss: () -> Void
    private let onDismissToHome: () -> Void
    private let onOpenRelated: (_ items: [ArtworkCardItem], _ index: Int, _ sourceView: @escaping (Int) -> UIView?) -> Void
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
    private var relatedThumbViews: [Int: UIImageView] = [:]
    private weak var bottomEdgeReflectionView: UIImageView?
    private var bottomEdgeVisibleHeightConstraint: NSLayoutConstraint?

    // Separated token pools so refreshing media pages NEVER cancels avatar or related thumbnails!
    private var mediaImageTokens: [UUID] = []
    private var relatedImageTokens: [UUID] = []
    private var avatarImageToken: UUID?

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
    private let relatedHeaderLabel = UILabel()
    private let relatedGridStack = UIStackView()

    // Floating top bar (left Back + right More circular Liquid Glass buttons)
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)

    // Centered bottom floating Liquid Glass Action Bar
    private let bottomBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let bottomStack = UIStackView()
    private let bookmarkButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let commentBarButton = CommentCountBarButton()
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
        onOpenRelated: @escaping (_ items: [ArtworkCardItem], _ index: Int, _ sourceView: @escaping (Int) -> UIView?) -> Void,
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
        mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        relatedImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        NativeArtworkImageLoader.shared.cancel(avatarImageToken)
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
        padLeftScroll.showsVerticalScrollIndicator = false
        padLeftScroll.contentInsetAdjustmentBehavior = .never
        padLeftScroll.delegate = self

        padRightScroll.alwaysBounceVertical = true
        padRightScroll.showsHorizontalScrollIndicator = false
        padRightScroll.showsVerticalScrollIndicator = false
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
        detailsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 112, trailing: 16)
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
        let changed = shouldTwoColumn != isTwoColumnActive
        isTwoColumnActive = shouldTwoColumn

        mediaStack.removeFromSuperview()
        detailsStack.removeFromSuperview()

        let topSafe = view.safeAreaInsets.top
        if shouldTwoColumn {
            phoneScrollView.isHidden = true
            padSplitStack.isHidden = false
            detailsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 18, leading: 16, bottom: 112, trailing: 16)
            bottomEdgeReflectionView?.isHidden = true
            bottomEdgeVisibleHeightConstraint?.constant = 0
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
            detailsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 112, trailing: 16)
            bottomEdgeReflectionView?.isHidden = false
            bottomEdgeVisibleHeightConstraint?.constant = 42
            applyLandscapeTopSafeInsetIfNeeded()
            phoneContentStack.addArrangedSubview(mediaStack)
            phoneContentStack.addArrangedSubview(detailsStack)
        }
        if changed && !(detail.related ?? []).isEmpty {
            renderRelatedArtworks()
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

        configureTopCircleButton(moreButton, symbol: "ellipsis", label: "更多")
        moreButton.showsMenuAsPrimaryAction = true
        rebuildMoreMenu()

        topBar.addSubview(backButton)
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

        commentBarButton.translatesAutoresizingMaskIntoConstraints = false
        commentBarButton.accessibilityLabel = "评论"
        commentBarButton.addTarget(self, action: #selector(handleOpenComments), for: .touchUpInside)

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

    // MARK: - Media Pages, Seamless Bottom-Edge Blur & Ugoira

    private func renderMediaPages() {
        stopUgoira()
        let preservedFirstImage = pageImageViews.first?.image

        mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        mediaImageTokens.removeAll()
        pageImageViews.removeAll()
        bottomEdgeReflectionView = nil
        bottomEdgeVisibleHeightConstraint = nil
        mediaStack.arrangedSubviews.forEach {
            mediaStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let effectiveNsfw = (detail.isNsfw && !nsfwRevealed) ? detail.nsfwMode : "show"
        let pages = detail.pages.isEmpty
            ? [ArtworkDetailPayload.PageImage(previewPath: nil, previewUrl: nil, originalPath: nil, originalUrl: nil, width: detail.width, height: detail.height)]
            : detail.pages

        for (index, page) in pages.enumerated() {
            let isLastPage = index == pages.count - 1
            let container = UIView()
            container.backgroundColor = .tertiarySystemFill
            container.clipsToBounds = true
            // Requirement #18: Zero corner radius on both iPhone and iPad detail pages!
            container.layer.cornerRadius = 0
            container.translatesAutoresizingMaskIntoConstraints = false

            let ratio = CGFloat(max(page.height, 1)) / CGFloat(max(page.width, 1))
            let clampedRatio = min(max(ratio, 0.35), 3.0)

            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.backgroundColor = .clear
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

            // Requirement #3: On iPhone, attach a seamless blurred bottom-edge
            // extension underneath the last artwork page, overlapping 6pt behind
            // `container.bottomAnchor` so zero sub-pixel seam can ever appear!
            var edgeViewForLast: UIImageView?
            if isLastPage {
                let wrapper = UIView()
                wrapper.backgroundColor = .clear
                wrapper.clipsToBounds = false
                wrapper.translatesAutoresizingMaskIntoConstraints = false

                let reflectionView = UIImageView()
                reflectionView.contentMode = .scaleToFill
                reflectionView.clipsToBounds = true
                reflectionView.isUserInteractionEnabled = false
                reflectionView.isHidden = isTwoColumnActive || effectiveNsfw == "replace"
                reflectionView.translatesAutoresizingMaskIntoConstraints = false

                wrapper.addSubview(reflectionView)
                wrapper.addSubview(container) // `container` sits ON TOP of `reflectionView`!

                let visibleHeight = wrapper.bottomAnchor.constraint(
                    equalTo: container.bottomAnchor,
                    constant: (isTwoColumnActive || effectiveNsfw == "replace") ? 0 : 42
                )
                NSLayoutConstraint.activate([
                    container.topAnchor.constraint(equalTo: wrapper.topAnchor),
                    container.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                    container.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),

                    reflectionView.topAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
                    reflectionView.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                    reflectionView.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
                    reflectionView.heightAnchor.constraint(equalToConstant: 48),

                    visibleHeight,
                ])
                bottomEdgeReflectionView = reflectionView
                bottomEdgeVisibleHeightConstraint = visibleHeight
                edgeViewForLast = reflectionView
                mediaStack.addArrangedSubview(wrapper)
            } else {
                mediaStack.addArrangedSubview(container)
            }

            let needsBlur = effectiveNsfw == "mask"
            let applyEdgeIfNeeded: (UIImage, String, Bool) -> Void = { img, tag, animated in
                guard let edgeView = edgeViewForLast, effectiveNsfw != "replace" else { return }
                NativeArtworkImageLoader.shared.loadBottomEdgeReflection(
                    from: img,
                    cacheIdentifier: "\(self.artworkID)-\(index)-\(tag)-\(needsBlur)"
                ) { [weak edgeView] reflected in
                    guard let edgeView, let reflected else { return }
                    edgeView.setArtworkImage(reflected, animated: animated, duration: 0.22)
                }
            }

            if effectiveNsfw == "replace" {
                imageView.isHidden = true
                continue
            }

            // 1) Check target quality image in memory cache first.
            if let cachedTarget = NativeArtworkImageLoader.shared.cachedImage(
                path: page.previewPath,
                url: page.previewUrl,
                blurred: needsBlur
            ) {
                imageView.setArtworkImage(cachedTarget, animated: false)
                applyEdgeIfNeeded(cachedTarget, "target", false)
                continue
            }

            // 2) Keep low-res preview visible on frame 0 (zero white flash!) while
            //    upgrading to target quality (`pictureQuality` / `mangaQuality`).
            if let lowCached = (index == 0 ? preservedFirstImage : nil)
                ?? NativeArtworkImageLoader.shared.cachedImage(
                    path: page.lowPreviewPath,
                    url: page.lowPreviewUrl,
                    blurred: needsBlur
                ) {
                imageView.setArtworkImage(lowCached, animated: false)
                applyEdgeIfNeeded(lowCached, "low", false)
            } else {
                imageView.image = nil
                imageView.alpha = 0
            }

            // 3) High-priority concurrent load for all detail pages (#11 & #12).
            if let token = NativeArtworkImageLoader.shared.loadImage(
                path: page.previewPath,
                url: page.previewUrl,
                blurred: needsBlur,
                priority: true,
                completion: { [weak imageView] image in
                    guard let imageView, let image else { return }
                    imageView.setArtworkImage(image, animated: true, duration: 0.22)
                    applyEdgeIfNeeded(image, "target", true)
                }
            ) {
                mediaImageTokens.append(token)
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
                priority: true,
                completion: { image in
                    loaded[i] = image
                    group.leave()
                }
            ) {
                mediaImageTokens.append(token)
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

        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.setContentHuggingPriority(.required, for: .horizontal)
        followButton.setContentCompressionResistancePriority(.required, for: .horizontal)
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

        relatedHeaderLabel.text = "相关作品"
        relatedHeaderLabel.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 18, weight: .bold))
        relatedHeaderLabel.textColor = .label
        relatedHeaderLabel.isHidden = true

        relatedGridStack.axis = .vertical
        relatedGridStack.spacing = 8
        relatedGridStack.isHidden = true

        [authorCard, titleLabel, metaLabel, captionLabel, tagsContainer, relatedHeaderLabel, relatedGridStack]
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
        if let total = detail.totalComments {
            commentBarButton.setCount(total)
        }

        NativeArtworkImageLoader.shared.cancel(avatarImageToken)
        avatarImageToken = nil
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(
            path: detail.authorAvatarPath,
            url: detail.authorAvatarUrl
        ) {
            authorAvatar.setArtworkImage(cachedAvatar, animated: false)
        } else if let token = NativeArtworkImageLoader.shared.loadImage(
            path: detail.authorAvatarPath,
            url: detail.authorAvatarUrl,
            completion: { [weak self] image in
                guard let self, let image else { return }
                self.authorAvatar.setArtworkImage(image, animated: true)
            }
        ) {
            avatarImageToken = token
        }

        renderRelatedArtworks()
    }

    private func renderRelatedArtworks() {
        relatedImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        relatedImageTokens.removeAll()
        relatedThumbViews.removeAll()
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

        // Requirement #4: +1 column (3 cols on iPhone, 4 cols on iPad), borderless
        // pure image thumbnails without title/author text.
        let cols = isTwoColumnActive ? 4 : 3
        let items = Array(related.prefix(12))
        var idx = 0
        while idx < items.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 8
            for offset in 0..<cols {
                let itemIndex = idx + offset
                if itemIndex < items.count {
                    row.addArrangedSubview(
                        makeRelatedCard(items[itemIndex], index: itemIndex, allItems: items)
                    )
                } else {
                    row.addArrangedSubview(UIView())
                }
            }
            relatedGridStack.addArrangedSubview(row)
            idx += cols
        }
    }

    private func makeRelatedCard(
        _ item: ArtworkCardItem,
        index: Int,
        allItems: [ArtworkCardItem]
    ) -> UIView {
        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .tertiarySystemFill
        card.layer.cornerRadius = 12
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor
        card.clipsToBounds = true

        let iv = UIImageView()
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.isUserInteractionEnabled = false
        iv.backgroundColor = .clear
        iv.translatesAutoresizingMaskIntoConstraints = false
        relatedThumbViews[item.id] = iv

        let maskView = NsfwStarMaskView()
        maskView.translatesAutoresizingMaskIntoConstraints = false
        let effectiveMode = item.nsfw ? detail.nsfwMode : "show"
        maskView.apply(mode: effectiveMode, seed: item.id)

        card.addSubview(iv)
        card.addSubview(maskView)

        if item.pageCount > 1 {
            let badge = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.clipsToBounds = true
            badge.layer.cornerRadius = 9
            let lbl = UILabel()
            lbl.text = "\(item.pageCount)"
            lbl.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            lbl.textColor = .white
            lbl.translatesAutoresizingMaskIntoConstraints = false
            badge.contentView.addSubview(lbl)
            card.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.topAnchor.constraint(equalTo: card.topAnchor, constant: 5),
                badge.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -5),
                lbl.leadingAnchor.constraint(equalTo: badge.contentView.leadingAnchor, constant: 6),
                lbl.trailingAnchor.constraint(equalTo: badge.contentView.trailingAnchor, constant: -6),
                lbl.topAnchor.constraint(equalTo: badge.contentView.topAnchor, constant: 2),
                lbl.bottomAnchor.constraint(equalTo: badge.contentView.bottomAnchor, constant: -2),
            ])
        }

        let tapButton = UIButton(type: .custom)
        tapButton.translatesAutoresizingMaskIntoConstraints = false
        tapButton.backgroundColor = .clear
        tapButton.accessibilityLabel = item.title.isEmpty ? "相关作品 \(item.id)" : item.title
        tapButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onOpenRelated(allItems, index) { [weak self] targetId in
                self?.relatedThumbViews[targetId]
            }
        }, for: .touchUpInside)
        card.addSubview(tapButton)

        NSLayoutConstraint.activate([
            card.heightAnchor.constraint(equalTo: card.widthAnchor, multiplier: 1.0),

            iv.topAnchor.constraint(equalTo: card.topAnchor),
            iv.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            iv.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            iv.bottomAnchor.constraint(equalTo: card.bottomAnchor),

            maskView.topAnchor.constraint(equalTo: iv.topAnchor),
            maskView.leadingAnchor.constraint(equalTo: iv.leadingAnchor),
            maskView.trailingAnchor.constraint(equalTo: iv.trailingAnchor),
            maskView.bottomAnchor.constraint(equalTo: iv.bottomAnchor),

            tapButton.topAnchor.constraint(equalTo: card.topAnchor),
            tapButton.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            tapButton.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            tapButton.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        let needsBlur = effectiveMode == "mask"
        if effectiveMode == "replace" {
            iv.isHidden = true
        } else if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur
        ) {
            iv.setArtworkImage(cached, animated: false)
        } else {
            iv.image = nil
            iv.alpha = 0
            if let token = NativeArtworkImageLoader.shared.loadImage(
                path: item.imagePath,
                url: item.imageUrl,
                blurred: needsBlur,
                completion: { [weak iv] image in
                    guard let iv, let image else { return }
                    iv.setArtworkImage(image, animated: true)
                }
            ) {
                relatedImageTokens.append(token)
            }
        }
        return card
    }

    private func updateFollowAppearance() {
        // Requirement #3: Blue Liquid Glass follow button (`prominentGlass` tinted `.systemBlue`).
        var cfg: UIButton.Configuration
        if detail.isFollowed {
            cfg = UIButton.Configuration.glass()
            cfg.baseForegroundColor = .secondaryLabel
            cfg.title = "已关注"
        } else {
            cfg = UIButton.Configuration.prominentGlass()
            cfg.baseBackgroundColor = .systemBlue
            cfg.baseForegroundColor = .white
            cfg.title = "关注"
        }
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 15, bottom: 6, trailing: 15)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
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

    // MARK: - Instant Non-Blocking Fetch via Flutter Bridge

    private func fetchFullDetail() {
        guard !didFetchDetail else { return }
        didFetchDetail = true

        // 1) Instant metadata + multi-page URLs (0ms from `NativeFeedBridge` memory cache!).
        channel.invokeMethod("fetchDetail", arguments: artworkID) { [weak self] raw in
            guard let self,
                  let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  var decoded = try? JSONDecoder().decode(ArtworkDetailPayload.self, from: data) else {
                return
            }
            if decoded.related == nil {
                decoded.related = self.detail.related
            }
            if decoded.totalComments == nil {
                decoded.totalComments = self.detail.totalComments
            }
            let pagesChanged = decoded.pages != self.detail.pages || decoded.ugoiraFrames != self.detail.ugoiraFrames
            self.detail = decoded
            self.applyLandscapeTopSafeInsetIfNeeded()
            // Start multi-page image downloads FIRST (#11), then render metadata!
            if pagesChanged {
                self.renderMediaPages()
            }
            self.renderDetails()
        }

        // 2) Parallel non-blocking related works (#4 & #5).
        channel.invokeMethod("fetchRelated", arguments: artworkID) { [weak self] raw in
            guard let self,
                  let list = raw as? [[String: Any]],
                  JSONSerialization.isValidJSONObject(list),
                  let data = try? JSONSerialization.data(withJSONObject: list),
                  let items = try? JSONDecoder().decode([ArtworkCardItem].self, from: data) else {
                return
            }
            self.detail.related = items
            self.renderRelatedArtworks()
        }

        // 3) Parallel non-blocking approximate comment count (#6).
        channel.invokeMethod("fetchCommentCount", arguments: artworkID) { [weak self] raw in
            guard let self, let count = raw as? Int else { return }
            self.detail.totalComments = count
            self.commentBarButton.setCount(count)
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
        let profileVC = UserProfileViewController(
            userId: detail.authorId,
            messenger: messenger,
            initialName: detail.authorName,
            initialAvatarPath: detail.authorAvatarPath,
            initialAvatarUrl: detail.authorAvatarUrl,
            initialFollowed: detail.isFollowed
        )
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
        let zoomOriginal = detail.zoomIsOriginal == true
        let viewer = ArtworkZoomViewController(
            pages: detail.pages,
            initialIndex: tappedIndex,
            isBookmarked: detail.isBookmarked,
            preferOriginal: zoomOriginal,
            hideHDToggle: zoomOriginal,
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
        // Even after swiping left/right inside Zoom Viewer, the seamless zoom
        // return flies back to the originally tapped image.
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

// MARK: - Bottom Bar Custom Comment Icon + Rounded Count Badge

private final class CommentCountBarButton: UIControl {
    private let iconView = UIImageView()
    private let countLabel = UILabel()
    private var iconCenterXConstraint: NSLayoutConstraint!

    private static let bubbleIcon: UIImage = {
        let size = CGSize(width: 22, height: 22)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(1.75)
            cg.setLineJoin(.round)
            cg.setLineCap(.round)

            // Balanced rounded speech bubble with subtle bottom-left tail,
            // leaving clean breathing room in the top-right corner for the count!
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 6.2, y: 4.0))
            path.addLine(to: CGPoint(x: 15.8, y: 4.0))
            path.addQuadCurve(to: CGPoint(x: 19.2, y: 7.4), controlPoint: CGPoint(x: 19.2, y: 4.0))
            path.addLine(to: CGPoint(x: 19.2, y: 13.0))
            path.addQuadCurve(to: CGPoint(x: 15.8, y: 16.4), controlPoint: CGPoint(x: 19.2, y: 16.4))
            path.addLine(to: CGPoint(x: 9.2, y: 16.4))
            path.addLine(to: CGPoint(x: 5.2, y: 19.0))
            path.addLine(to: CGPoint(x: 5.8, y: 16.1))
            path.addQuadCurve(to: CGPoint(x: 2.8, y: 13.0), controlPoint: CGPoint(x: 2.8, y: 15.6))
            path.addLine(to: CGPoint(x: 2.8, y: 7.4))
            path.addQuadCurve(to: CGPoint(x: 6.2, y: 4.0), controlPoint: CGPoint(x: 2.8, y: 4.0))
            path.close()
            path.stroke()

            // Two subtle conversation dots inside the bubble
            cg.setFillColor(UIColor.black.cgColor)
            cg.fillEllipse(in: CGRect(x: 7.9, y: 9.2, width: 1.9, height: 1.9))
            cg.fillEllipse(in: CGRect(x: 12.2, y: 9.2, width: 1.9, height: 1.9))
        }.withRenderingMode(.alwaysTemplate)
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        iconView.image = Self.bubbleIcon
        iconView.tintColor = .label
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        let baseFont = UIFont.systemFont(ofSize: 10.5, weight: .bold)
        if let roundedDesc = baseFont.fontDescriptor.withDesign(.rounded) {
            countLabel.font = UIFont(descriptor: roundedDesc, size: 10.5)
        } else {
            countLabel.font = baseFont
        }
        countLabel.textColor = .label
        countLabel.textAlignment = .left
        countLabel.isHidden = true
        countLabel.isUserInteractionEnabled = false
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        iconCenterXConstraint = iconView.centerXAnchor.constraint(equalTo: centerXAnchor)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 52),
            heightAnchor.constraint(equalToConstant: 44),

            iconCenterXConstraint,
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 1),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),

            countLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: -2),
            countLabel.topAnchor.constraint(equalTo: iconView.topAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.55 : 1.0
        }
    }

    func setCount(_ count: Int) {
        guard count > 0 else {
            countLabel.text = nil
            countLabel.isHidden = true
            iconCenterXConstraint.constant = 0
            return
        }
        let formatted: String
        if count <= 100 {
            formatted = "\(count)"
        } else if count < 1000 {
            formatted = "\((count / 100) * 100)+"
        } else if count < 10_000 {
            let tenths = (count % 1000) / 100
            formatted = tenths > 0 ? "\(count / 1000).\(tenths)k" : "\(count / 1000)k"
        } else {
            formatted = "\(count / 1000)k"
        }
        countLabel.text = formatted
        countLabel.isHidden = false
        iconCenterXConstraint.constant = -4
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

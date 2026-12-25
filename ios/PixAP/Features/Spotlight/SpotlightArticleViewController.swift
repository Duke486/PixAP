import Photos
import PixAPCore
import SafariServices
import UIKit

/// Native iOS 26/27 Pixivision (Spotlight) editorial issue reader & issue list.
///
/// - Cleanly separates main headline (`小心大灰狼！`) and subtitle (`小红帽插画特辑`)
///   with zero connecting dashes or stray spaces.
/// - Displays article introduction (`description`) and clickable Pixivision tags
///   inside the issue info card, ensuring zero overlap with the artwork section below.
/// - On iPad: constrains the cover hero image width (red), increases the info card
///   overlap over the cover hero (green), and lays out featured works in a 2-column
///   masonry waterfall (blue). On iPhone: keeps single-column cards.
final class SpotlightArticleViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding {

    struct WorkEntry: Hashable {
        let id: Int
        let title: String
        let authorName: String
        let authorId: Int
        let width: Int?
        let height: Int?
        let imagePath: String?
        let imageUrl: String?
        let avatarPath: String?
        let avatarUrl: String?

        init(
            id: Int,
            title: String,
            authorName: String,
            authorId: Int,
            width: Int?,
            height: Int?,
            imagePath: String?,
            imageUrl: String?,
            avatarPath: String?,
            avatarUrl: String?
        ) {
            self.id = id
            self.title = title
            self.authorName = authorName
            self.authorId = authorId
            self.width = width
            self.height = height
            self.imagePath = imagePath
            self.imageUrl = imageUrl
            self.avatarPath = avatarPath
            self.avatarUrl = avatarUrl
        }

        init(from work: PixivisionWork) {
            self.id = work.id
            self.title = work.title
            self.authorName = work.authorName
            self.authorId = work.authorId
            self.width = work.width
            self.height = work.height
            self.imagePath = work.imagePath
            self.imageUrl = work.imageUrl
            self.avatarPath = work.avatarPath
            self.avatarUrl = work.avatarUrl
        }

        var resolvedWidth: Int { max(width ?? 1000, 1) }
        var resolvedHeight: Int { max(height ?? 1000, 1) }

        func asCardItem(measuredRatio: CGFloat? = nil) -> ArtworkCardItem {
            let finalW: Int
            let finalH: Int
            if let r = measuredRatio, r.isFinite, r > 0.1 {
                finalW = 1000
                finalH = max(1, Int(round(1000.0 * r)))
            } else {
                finalW = resolvedWidth
                finalH = resolvedHeight
            }
            return ArtworkCardItem(
                id: id,
                title: title,
                authorName: authorName,
                authorId: authorId,
                imagePath: imagePath,
                imageUrl: imageUrl,
                width: finalW,
                height: finalH,
                pageCount: 1,
                isBookmarked: false,
                isAI: false,
                isUgoira: false,
                isMuted: false,
                isNsfw: false,
                tags: []
            )
        }
    }

    struct CollectionEntry: Hashable {
        let id: Int
        let title: String
        let articleUrl: String
        let publishDate: String?
        let category: String?
        let subcategoryLabel: String?
        let thumbnailPath: String?
        let thumbnailUrl: String?
        let sectionHeading: String?
        let tags: [String]?

        init(
            id: Int,
            title: String,
            articleUrl: String,
            publishDate: String?,
            category: String?,
            subcategoryLabel: String?,
            thumbnailPath: String?,
            thumbnailUrl: String?,
            sectionHeading: String?,
            tags: [String]?
        ) {
            self.id = id
            self.title = title
            self.articleUrl = articleUrl
            self.publishDate = publishDate
            self.category = category
            self.subcategoryLabel = subcategoryLabel
            self.thumbnailPath = thumbnailPath
            self.thumbnailUrl = thumbnailUrl
            self.sectionHeading = sectionHeading
            self.tags = tags
        }

        init(from entry: PixivisionCollectionEntry) {
            self.id = entry.id
            self.title = entry.title
            self.articleUrl = entry.articleUrl
            self.publishDate = entry.publishDate
            self.category = entry.category
            self.subcategoryLabel = entry.subcategoryLabel
            self.thumbnailPath = entry.thumbnailPath
            self.thumbnailUrl = entry.thumbnailUrl
            self.sectionHeading = entry.sectionHeading
            self.tags = entry.tags
        }

        func asSpotlightItem() -> SpotlightItem {
            SpotlightItem(
                id: id,
                title: title,
                pureTitle: nil,
                publishDate: publishDate,
                category: category ?? "spotlight",
                subcategoryLabel: subcategoryLabel,
                thumbnailPath: thumbnailPath,
                thumbnailUrl: thumbnailUrl,
                articleUrl: articleUrl
            )
        }
    }

    private enum CollectionDisplayItem: Hashable {
        case heading(String)
        case article(CollectionEntry)
    }

    typealias InterviewLink = PixivisionInterviewLink
    typealias InterviewBlock = PixivisionInterviewBlock

    private var spotlight: SpotlightItem

    private let readerLayout = SpotlightReaderLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: readerLayout)

    private let topBar = PassthroughContainerView()
    private let backButton = UIButton(type: .system)
    private let browserButton = UIButton(type: .system)

    private var articleDescription: String = ""
    private var articleTags: [String] = []
    private var rawWorks: [WorkEntry] = []
    private var works: [WorkEntry] = []
    private var collectionArticles: [CollectionEntry] = []
    private var collectionDisplayItems: [CollectionDisplayItem] = []
    private var isInterview = false
    private var interviewBlocks: [InterviewBlock] = []
    private var interviewAspectRatios: [Int: CGFloat] = [:]
    private var measuredRatios: [Int: CGFloat] = [:]
    private var nsfwMode: String = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
    private var isLoading = true
    private var loadFailed = false
    private var fetchGeneration = 0
    private var pendingCoreRefresh = false
    private var pendingLayoutReload = false
    private var pendingMuteRefresh = false
    private var isPad: Bool { UIDevice.current.isPadOrMac }

    // AI Translation state for Spotlight issue header & interview body
    private var translatedHeadline: String?
    private var headlineTranslationCompleted = false
    private var translatedSubtitle: String?
    private var subtitleTranslationCompleted = false
    private var translatedDescription: String?
    private var isDescriptionTranslationComplete = false
    private var translatedTagsMap: [String: String] = [:]
    private var completedTagTranslations: Set<String> = []
    private var interviewTextTranslations: [Int: String] = [:]
    private var completedInterviewTextTranslations: Set<Int> = []
    private var interviewCaptionTranslations: [Int: String] = [:]
    private var completedInterviewCaptionTranslations: Set<Int> = []
    private var interviewTranslationRequested: Set<Int> = []
    private var didDisappearSinceLastAppearance = false
    private var showingOriginalTranslation = false
    private var translationHandles: [String: TranslationHandle] = [:]

    init(spotlight: SpotlightItem) {
        self.spotlight = spotlight
        super.init(nibName: nil, bundle: nil)
    }

    func makeZoomOptions() -> UIViewController.Transition.ZoomOptions {
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { [weak self] context in
            guard context.willBegin else { return false }
            guard let self, self.isViewLoaded else { return true }
            let isLeftEdgeSwipeBack = context.location.x <= 44
                && context.velocity.dx > 0
                && abs(context.velocity.dx) > abs(context.velocity.dy)
            if isLeftEdgeSwipeBack {
                return true
            }
            let isDownwardPull = context.velocity.dy > 0
                && abs(context.velocity.dy) > abs(context.velocity.dx)
            return isDownwardPull
                && self.collectionView.contentOffset.y <= -self.collectionView.adjustedContentInset.top + 2
        }
        return options
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        buildCollectionView()
        buildFloatingTopBar()
        if let nav = navigationController {
            nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: nav.preferredTransition == nil)
        } else if preferredTransition == nil {
            enableModalEdgeSwipeBack()
        }
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleCoreStateDidChange(_:)),
            name: .pixapSettingsDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleCoreStateDidChange(_:)),
            name: .pixapMuteDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationStateDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationCacheDidClear,
            object: nil
        )
        triggerHeadlineTranslations()
        fetchArticle()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let nav = navigationController {
            nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: nav.preferredTransition == nil)
        } else if preferredTransition == nil {
            enableModalEdgeSwipeBack()
        }
        let liveNsfw = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
        if liveNsfw != nsfwMode {
            nsfwMode = liveNsfw
            pendingLayoutReload = true
        }
        updateTopBarAccessibilityLabels()
        if pendingCoreRefresh {
            pendingCoreRefresh = false
            pendingLayoutReload = false
            pendingMuteRefresh = false
            didDisappearSinceLastAppearance = false
            resetTranslationsForRefresh()
            fetchArticle()
            return
        }
        if pendingMuteRefresh {
            pendingMuteRefresh = false
            applyMuteFilterToWorks(reload: true)
        }
        if pendingLayoutReload {
            pendingLayoutReload = false
            applySectionMetrics()
            readerLayout.invalidateLayout()
            collectionView.reloadData()
        }
        if didDisappearSinceLastAppearance {
            didDisappearSinceLastAppearance = false
            resumePendingTranslations()
        }
    }

    deinit {
        translationHandles.values.forEach { $0.cancel() }
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        nsfwMode = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
        updateTopBarAccessibilityLabels()
        if notification.name == .pixapMuteDidChange {
            if isPixAPActivelyVisible {
                pendingMuteRefresh = false
                applyMuteFilterToWorks(reload: true)
            } else {
                pendingMuteRefresh = true
            }
            return
        }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.contains(.language) {
                resetTranslationsForRefresh()
                if isPixAPActivelyVisible {
                    pendingCoreRefresh = false
                    pendingLayoutReload = false
                    fetchArticle()
                } else {
                    pendingCoreRefresh = true
                }
                return
            }
            if category.contains(.network) {
                if isPixAPActivelyVisible {
                    pendingCoreRefresh = false
                    fetchArticle()
                } else {
                    pendingCoreRefresh = true
                }
                return
            }
            if category.requiresLayoutRefresh || category.contains(.contentFilter) {
                if isPixAPActivelyVisible {
                    pendingLayoutReload = false
                    applySectionMetrics()
                    readerLayout.invalidateLayout()
                    collectionView.reloadData()
                } else {
                    pendingLayoutReload = true
                }
            }
        }
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        resetTranslationsForRefresh()
        if isPixAPActivelyVisible {
            pendingLayoutReload = false
            readerLayout.invalidateLayout()
            collectionView.reloadData()
            resumePendingTranslations()
        } else {
            pendingLayoutReload = true
        }
    }

    private func resetTranslationsForRefresh() {
        translationHandles.values.forEach { $0.cancel() }
        translationHandles.removeAll()
        translatedHeadline = nil
        headlineTranslationCompleted = false
        translatedSubtitle = nil
        subtitleTranslationCompleted = false
        translatedDescription = nil
        isDescriptionTranslationComplete = false
        translatedTagsMap.removeAll()
        completedTagTranslations.removeAll()
        interviewTextTranslations.removeAll()
        completedInterviewTextTranslations.removeAll()
        interviewCaptionTranslations.removeAll()
        completedInterviewCaptionTranslations.removeAll()
        interviewTranslationRequested.removeAll()
    }

    private func updateTopBarAccessibilityLabels() {
        let lang = PixAPRuntime.shared.settings.language
        backButton.accessibilityLabel = PixAPL10n.text("back", language: lang, fallback: "返回")
        browserButton.accessibilityLabel = PixAPL10n.text("webview_open_external", language: lang, fallback: "在外部打开")
    }

    private func applyMuteFilterToWorks(reload: Bool) {
        let snapshotWorks = rawWorks
        let gen = fetchGeneration
        Task { @MainActor [weak self] in
            let muteSnap = await PixAPRuntime.shared.makeMuteFilterSnapshot()
            guard let self, self.fetchGeneration == gen else { return }
            let filtered = snapshotWorks.filter { work in
                !muteSnap.muteSnapshot.isMuted(
                    illustId: work.id,
                    userId: work.authorId,
                    tags: [],
                    isAI: false,
                    banAIEnabled: false
                )
            }
            let changed = filtered.map(\.id) != self.works.map(\.id)
            self.works = filtered
            if reload && changed {
                self.readerLayout.invalidateLayout()
                self.collectionView.reloadData()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        didDisappearSinceLastAppearance = true
        translationHandles.values.forEach { $0.cancel() }
        translationHandles.removeAll()
        pruneIncompleteInterviewTranslationRequests()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaInsets
        let targetInset = UIEdgeInsets(top: 0, left: 0, bottom: safe.bottom + 28, right: 0)
        if collectionView.contentInset != targetInset {
            collectionView.contentInset = targetInset
        }
        applySectionMetrics()
    }

    private func applySectionMetrics() {
        let totalW = max(320, collectionView.bounds.width)
        if isPad {
            // Interview mode aligns cleanly with the 700pt editorial header card;
            // works/collections use 740pt 2-column masonry.
            let maxWorksW: CGFloat = isInterview ? 700 : 740
            let side = max(24, floor((totalW - maxWorksW) / 2))
            let insets = UIEdgeInsets(top: 16, left: side, bottom: 24, right: side)
            let rowGap: CGFloat = isInterview ? 14 : 16
            if readerLayout.worksInsets != insets || readerLayout.columnSpacing != 16 || readerLayout.rowSpacing != rowGap {
                readerLayout.worksInsets = insets
                readerLayout.columnSpacing = 16
                readerLayout.rowSpacing = rowGap
                readerLayout.invalidateLayout()
            }
        } else {
            let insets = UIEdgeInsets(top: 14, left: 16, bottom: 24, right: 16)
            let rowGap: CGFloat = isInterview ? 12 : 14
            if readerLayout.worksInsets != insets || readerLayout.columnSpacing != 12 || readerLayout.rowSpacing != rowGap {
                readerLayout.worksInsets = insets
                readerLayout.columnSpacing = 12
                readerLayout.rowSpacing = rowGap
                readerLayout.invalidateLayout()
            }
        }
    }

    private func buildCollectionView() {
        readerLayout.delegate = self
        readerLayout.isFullWidthItem = { [weak self] indexPath in
            guard let self, !self.isInterview, indexPath.section == 2 else {
                return false
            }
            guard self.collectionDisplayItems.indices.contains(indexPath.item) else {
                return false
            }
            if case .heading = self.collectionDisplayItems[indexPath.item] {
                return true
            }
            return false
        }

        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .pixapGroupedBackground
        collectionView.alwaysBounceVertical = true
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            SpotlightIssueHeaderCell.self,
            forCellWithReuseIdentifier: SpotlightIssueHeaderCell.reuseIdentifier
        )
        collectionView.register(
            SpotlightCollectionSectionHeaderCell.self,
            forCellWithReuseIdentifier: SpotlightCollectionSectionHeaderCell.reuseIdentifier
        )
        collectionView.register(
            SpotlightCollectionCardCell.self,
            forCellWithReuseIdentifier: SpotlightCollectionCardCell.reuseIdentifier
        )
        collectionView.register(
            SpotlightWorkCardCell.self,
            forCellWithReuseIdentifier: SpotlightWorkCardCell.reuseIdentifier
        )
        collectionView.register(
            InterviewProfileCell.self,
            forCellWithReuseIdentifier: InterviewProfileCell.reuseIdentifier
        )
        collectionView.register(
            InterviewHeadingCell.self,
            forCellWithReuseIdentifier: InterviewHeadingCell.reuseIdentifier
        )
        collectionView.register(
            InterviewParagraphCell.self,
            forCellWithReuseIdentifier: InterviewParagraphCell.reuseIdentifier
        )
        collectionView.register(
            InterviewQuestionCell.self,
            forCellWithReuseIdentifier: InterviewQuestionCell.reuseIdentifier
        )
        collectionView.register(
            InterviewAnswerCell.self,
            forCellWithReuseIdentifier: InterviewAnswerCell.reuseIdentifier
        )
        collectionView.register(
            InterviewImageCell.self,
            forCellWithReuseIdentifier: InterviewImageCell.reuseIdentifier
        )
        collectionView.register(
            InterviewMovieCell.self,
            forCellWithReuseIdentifier: InterviewMovieCell.reuseIdentifier
        )
        collectionView.register(
            InterviewQuoteCell.self,
            forCellWithReuseIdentifier: InterviewQuoteCell.reuseIdentifier
        )
        collectionView.register(
            InterviewCreditCell.self,
            forCellWithReuseIdentifier: InterviewCreditCell.reuseIdentifier
        )
        collectionView.register(
            InterviewCalloutCell.self,
            forCellWithReuseIdentifier: InterviewCalloutCell.reuseIdentifier
        )
        collectionView.register(
            InterviewActionButtonCell.self,
            forCellWithReuseIdentifier: InterviewActionButtonCell.reuseIdentifier
        )
        view.addSubview(collectionView)
    }

    private var hasInterviewQABlocks: Bool {
        interviewBlocks.contains { $0.type == "question" || $0.type == "answer" }
    }

    private var currentCategoryStyle: SpotlightCategoryStyle {
        let isColl = !isInterview && works.isEmpty && !collectionArticles.isEmpty
        return SpotlightCategoryStyle.resolve(
            for: spotlight,
            isCollection: isColl,
            hasInterviewQA: hasInterviewQABlocks
        )
    }

    private func buildFloatingTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        let lang = PixAPRuntime.shared.settings.language
        backButton.configurePixAPCircleGlass(
            symbol: "chevron.backward",
            label: PixAPL10n.text("back", language: lang, fallback: "返回")
        )
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        let longPressBack = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressBack(_:)))
        longPressBack.minimumPressDuration = 0.45
        backButton.addGestureRecognizer(longPressBack)

        // 用户决策：特辑页右上角外部打开按钮统一使用右上角开口外链矢量图标 PixAPExternalLinkIcon，替代 safari 图标。
        browserButton.configurePixAPCircleGlass(
            image: PixAPExternalLinkIcon.uiImage(size: 18, lineWidth: 1.75),
            label: PixAPL10n.text("webview_open_external", language: lang, fallback: "在外部打开")
        )
        browserButton.addTarget(self, action: #selector(handleOpenBrowser), for: .touchUpInside)

        topBar.addSubview(backButton)
        topBar.addSubview(browserButton)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),
            backButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),

            browserButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            browserButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            browserButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),
            browserButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),
        ])
    }

    private func fetchArticle() {
        fetchGeneration &+= 1
        let gen = fetchGeneration
        isLoading = true
        loadFailed = false
        readerLayout.invalidateLayout()
        collectionView.reloadData()

        let articleUrl = spotlight.articleUrl
        Task { @MainActor [weak self] in
            let decoded = await NativeCoreService.shared.fetchSpotlightArticle(url: articleUrl)
            let muteSnap = await PixAPRuntime.shared.makeMuteFilterSnapshot()
            guard let self, self.fetchGeneration == gen else { return }
            self.isLoading = false
            // Hydrate stub metadata (e.g. when opened directly by Pixivision ID from Search).
            let hydratedTitle = (decoded.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isStubTitle = self.spotlight.title.hasPrefix("Pixivision #") || self.spotlight.title.isEmpty
            let nextTitle = (isStubTitle && !hydratedTitle.isEmpty) ? hydratedTitle : self.spotlight.title
            let nextDate = (self.spotlight.publishDate?.isEmpty == false) ? self.spotlight.publishDate : decoded.publishDate
            let decodedCat = (decoded.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let existingSub = (self.spotlight.subcategoryLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let nextSubcat: String? = {
                if !decodedCat.isEmpty,
                   (existingSub.isEmpty || existingSub.lowercased() == "spotlight" || existingSub == "插画特辑") {
                    return decodedCat
                }
                return existingSub.isEmpty ? (decodedCat.isEmpty ? nil : decodedCat) : existingSub
            }()
            let nextThumbPath = (self.spotlight.thumbnailPath?.isEmpty == false) ? self.spotlight.thumbnailPath : decoded.coverPath
            let nextThumbUrl = (self.spotlight.thumbnailUrl?.isEmpty == false) ? self.spotlight.thumbnailUrl : decoded.coverUrl
            let titleChanged = nextTitle != self.spotlight.title
            if titleChanged
                || nextDate != self.spotlight.publishDate
                || nextSubcat != self.spotlight.subcategoryLabel
                || nextThumbPath != self.spotlight.thumbnailPath
                || nextThumbUrl != self.spotlight.thumbnailUrl {
                self.spotlight = SpotlightItem(
                    id: self.spotlight.id,
                    title: nextTitle,
                    pureTitle: titleChanged ? nil : self.spotlight.pureTitle,
                    publishDate: nextDate,
                    category: self.spotlight.category,
                    subcategoryLabel: nextSubcat,
                    thumbnailPath: nextThumbPath,
                    thumbnailUrl: nextThumbUrl,
                    articleUrl: self.spotlight.articleUrl
                )
                if titleChanged {
                    self.translationHandles.removeValue(forKey: "headline")?.cancel()
                    self.translationHandles.removeValue(forKey: "subtitle")?.cancel()
                    self.translatedHeadline = nil
                    self.headlineTranslationCompleted = false
                    self.translatedSubtitle = nil
                    self.subtitleTranslationCompleted = false
                    if !self.didDisappearSinceLastAppearance {
                        self.triggerHeadlineTranslations()
                    }
                }
            }

            self.articleDescription = decoded.description.trimmingCharacters(in: .whitespacesAndNewlines)
            self.articleTags = decoded.tags.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            self.loadFailed = decoded.loadFailed
            self.nsfwMode = decoded.nsfwMode.isEmpty ? PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue : decoded.nsfwMode
            let mappedWorks = decoded.works.map(WorkEntry.init(from:))
            self.rawWorks = mappedWorks
            self.works = mappedWorks.filter { work in
                !muteSnap.muteSnapshot.isMuted(
                    illustId: work.id,
                    userId: work.authorId,
                    tags: [],
                    isAI: false,
                    banAIEnabled: false
                )
            }
            self.collectionArticles = decoded.collectionArticles.map(CollectionEntry.init(from:))
            let blocks = decoded.interviewBlocks
            self.isInterview = decoded.isInterview && !blocks.isEmpty
            self.interviewBlocks = self.isInterview ? blocks : []
            self.interviewAspectRatios.removeAll()
            for (key, handle) in self.translationHandles where key != "headline" && key != "subtitle" {
                handle.cancel()
                self.translationHandles.removeValue(forKey: key)
            }
            self.translatedDescription = nil
            self.isDescriptionTranslationComplete = false
            self.translatedTagsMap.removeAll()
            self.completedTagTranslations.removeAll()
            self.interviewTextTranslations.removeAll()
            self.completedInterviewTextTranslations.removeAll()
            self.interviewCaptionTranslations.removeAll()
            self.completedInterviewCaptionTranslations.removeAll()
            self.interviewTranslationRequested.removeAll()
            self.rebuildCollectionDisplayItems()
            self.applySectionMetrics()
            if !self.didDisappearSinceLastAppearance {
                self.triggerArticleBodyTranslations()
            }
            self.readerLayout.invalidateLayout()
            UIView.transition(
                with: self.collectionView,
                duration: 0.36,
                options: [.transitionCrossDissolve, .curveEaseInOut, .allowUserInteraction]
            ) {
                self.collectionView.reloadData()
            }
        }
    }

    private func rebuildCollectionDisplayItems() {
        var display: [CollectionDisplayItem] = []
        var lastHeading: String?
        for entry in collectionArticles {
            let heading = entry.sectionHeading?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let heading, !heading.isEmpty, heading != lastHeading {
                display.append(.heading(heading))
                lastHeading = heading
            }
            display.append(.article(entry))
        }
        collectionDisplayItems = display
    }

    private func effectiveHeadline() -> String {
        let orig = spotlight.parsedTitles.headline
        if !showingOriginalTranslation, TranslationService.shared.isFeatureAvailable, let tr = translatedHeadline, !tr.isEmpty {
            return tr
        }
        return orig
    }

    private func effectiveSubtitle() -> String? {
        let orig = spotlight.parsedTitles.subtitle
        if !showingOriginalTranslation, TranslationService.shared.isFeatureAvailable, let tr = translatedSubtitle, !tr.isEmpty {
            return tr
        }
        return orig
    }

    private func effectiveDescription() -> String {
        if !showingOriginalTranslation, TranslationService.shared.isFeatureAvailable, let tr = translatedDescription, !tr.isEmpty {
            return tr
        }
        return articleDescription
    }

    private func effectiveInterviewPrimaryText(at index: Int) -> String {
        guard interviewBlocks.indices.contains(index) else { return "" }
        let block = interviewBlocks[index]
        let original: String
        switch block.type {
        case "profile":
            original = (block.bio ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            original = (block.text ?? block.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !showingOriginalTranslation,
           TranslationService.shared.isFeatureAvailable,
           let tr = interviewTextTranslations[index],
           !tr.isEmpty {
            return tr
        }
        return original
    }

    private func effectiveInterviewCaption(at index: Int) -> String? {
        guard interviewBlocks.indices.contains(index) else { return nil }
        let original = (interviewBlocks[index].caption ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return nil }
        if !showingOriginalTranslation,
           TranslationService.shared.isFeatureAvailable,
           let tr = interviewCaptionTranslations[index],
           !tr.isEmpty {
            return tr
        }
        return original
    }

    private var activeTagDisplayMap: [String: String] {
        (!showingOriginalTranslation && TranslationService.shared.isFeatureAvailable) ? translatedTagsMap : [:]
    }

    private var hasAnyHeaderTranslation: Bool {
        translatedHeadline != nil
            || translatedSubtitle != nil
            || translatedDescription != nil
            || !translatedTagsMap.isEmpty
            || !interviewTextTranslations.isEmpty
            || !interviewCaptionTranslations.isEmpty
    }

    private func interviewPrimarySource(for block: InterviewBlock) -> (text: String, isLongProse: Bool) {
        switch block.type {
        case "profile":
            return ((block.bio ?? "").trimmingCharacters(in: .whitespacesAndNewlines), true)
        case "heading", "subheading", "question", "credit", "button":
            return ((block.text ?? block.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines), false)
        case "answer", "paragraph", "quote", "callout":
            let text = (block.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (text, text.count > 80)
        default:
            return ("", false)
        }
    }

    private func interviewCaptionSource(for block: InterviewBlock) -> String {
        (block.caption ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func pruneIncompleteInterviewTranslationRequests() {
        guard !interviewTranslationRequested.isEmpty else { return }
        let incomplete = interviewTranslationRequested.filter { index in
            guard interviewBlocks.indices.contains(index) else { return true }
            let block = interviewBlocks[index]
            let primary = interviewPrimarySource(for: block).text
            let needsPrimary = !primary.isEmpty && !completedInterviewTextTranslations.contains(index)
            let caption = interviewCaptionSource(for: block)
            let needsCaption = !caption.isEmpty && !completedInterviewCaptionTranslations.contains(index)
            return needsPrimary || needsCaption
        }
        interviewTranslationRequested.subtract(incomplete)
    }

    private func resumePendingTranslations() {
        guard TranslationService.shared.canTranslate else { return }
        triggerHeadlineTranslations()
        guard !isLoading, !loadFailed else { return }
        triggerArticleBodyTranslations()
        if isInterview {
            let visibleIndices = collectionView.indexPathsForVisibleItems
                .filter { $0.section == 1 }
                .map(\.item)
                .sorted()
            for idx in visibleIndices {
                requestInterviewTranslationIfNeeded(at: idx)
            }
        }
    }

    private func triggerHeadlineTranslations() {
        guard TranslationService.shared.canTranslate else { return }
        let parsed = spotlight.parsedTitles
        if !parsed.headline.isEmpty, !headlineTranslationCompleted, translationHandles["headline"] == nil {
            var completedSync = false
            let h = TranslationService.shared.translate(text: parsed.headline, priority: .critical) { [weak self] result in
                completedSync = true
                guard let self else { return }
                self.translationHandles.removeValue(forKey: "headline")
                guard self.spotlight.parsedTitles.headline == parsed.headline else { return }
                switch result {
                case .translated(let out, let fromCache):
                    self.headlineTranslationCompleted = true
                    guard out != parsed.headline else { return }
                    self.translatedHeadline = out
                    self.refreshHeaderTranslation(animated: !fromCache)
                case .skipped:
                    self.headlineTranslationCompleted = true
                case .fallbackOriginal:
                    break
                }
            }
            if !completedSync {
                translationHandles["headline"] = h
            }
        }
        if let sub = parsed.subtitle, !sub.isEmpty, !subtitleTranslationCompleted, translationHandles["subtitle"] == nil {
            var completedSync = false
            let h = TranslationService.shared.translate(text: sub, priority: .critical) { [weak self] result in
                completedSync = true
                guard let self else { return }
                self.translationHandles.removeValue(forKey: "subtitle")
                guard self.spotlight.parsedTitles.subtitle == sub else { return }
                switch result {
                case .translated(let out, let fromCache):
                    self.subtitleTranslationCompleted = true
                    guard out != sub else { return }
                    self.translatedSubtitle = out
                    self.refreshHeaderTranslation(animated: !fromCache)
                case .skipped:
                    self.subtitleTranslationCompleted = true
                case .fallbackOriginal:
                    break
                }
            }
            if !completedSync {
                translationHandles["subtitle"] = h
            }
        }
    }

    private func triggerArticleBodyTranslations() {
        guard TranslationService.shared.canTranslate else { return }
        let gen = fetchGeneration
        let ctx = TranslationContext(artworkTitle: spotlight.title, knownTags: articleTags, isR18: false)
        if !articleDescription.isEmpty, !isDescriptionTranslationComplete, translationHandles["description"] == nil {
            var completedSync = false
            let h = TranslationService.shared.translateLongText(text: articleDescription, context: ctx) { [weak self] out, fromCache, isFinal in
                if isFinal {
                    completedSync = true
                }
                guard let self else { return }
                if isFinal {
                    self.translationHandles.removeValue(forKey: "description")
                }
                guard self.fetchGeneration == gen else { return }
                self.translatedDescription = out
                if isFinal {
                    self.isDescriptionTranslationComplete = true
                }
                self.refreshHeaderTranslation(animated: !fromCache)
            }
            if !completedSync {
                translationHandles["description"] = h
            }
        }
        for tag in articleTags where !completedTagTranslations.contains(tag) {
            let handleKey = "tag:\(tag)"
            guard translationHandles[handleKey] == nil else { continue }
            var completedSync = false
            let h = TranslationService.shared.translate(text: tag, priority: .high, context: ctx) { [weak self] result in
                completedSync = true
                guard let self else { return }
                self.translationHandles.removeValue(forKey: handleKey)
                guard self.fetchGeneration == gen else { return }
                switch result {
                case .translated(let out, _):
                    self.completedTagTranslations.insert(tag)
                    guard !out.isEmpty else { return }
                    self.translatedTagsMap[tag] = out
                    self.refreshHeaderTranslation(animated: false)
                case .skipped:
                    self.completedTagTranslations.insert(tag)
                case .fallbackOriginal:
                    break
                }
            }
            if !completedSync {
                translationHandles[handleKey] = h
            }
        }
    }

    private func requestInterviewTranslationIfNeeded(at index: Int) {
        guard isInterview,
              interviewBlocks.indices.contains(index),
              TranslationService.shared.canTranslate,
              !interviewTranslationRequested.contains(index) else {
            return
        }
        interviewTranslationRequested.insert(index)
        let gen = fetchGeneration
        let block = interviewBlocks[index]
        let ctx = TranslationContext(artworkTitle: spotlight.title, knownTags: articleTags, isR18: false)

        let (primarySource, isLongProse) = interviewPrimarySource(for: block)
        let needsPrimary = !primarySource.isEmpty && !completedInterviewTextTranslations.contains(index)

        if needsPrimary {
            let primaryKey = "interview_primary:\(index)"
            if isLongProse {
                var completedSync = false
                let h = TranslationService.shared.translateLongText(text: primarySource, context: ctx) { [weak self] out, fromCache, isFinal in
                    if isFinal {
                        completedSync = true
                    }
                    guard let self else { return }
                    if isFinal {
                        self.translationHandles.removeValue(forKey: primaryKey)
                    }
                    guard self.fetchGeneration == gen, self.isInterview, self.interviewBlocks.indices.contains(index) else { return }
                    if isFinal {
                        self.completedInterviewTextTranslations.insert(index)
                    }
                    guard out != primarySource else { return }
                    let hadAny = self.hasAnyHeaderTranslation
                    self.interviewTextTranslations[index] = out
                    if !hadAny {
                        self.refreshHeaderTranslation(animated: false)
                    }
                    self.refreshInterviewBlockCell(at: index, animated: !fromCache)
                }
                if !completedSync {
                    translationHandles[primaryKey] = h
                }
            } else {
                var completedSync = false
                let h = TranslationService.shared.translate(text: primarySource, priority: .high, context: ctx, debounceMs: 80) { [weak self] result in
                    completedSync = true
                    guard let self else { return }
                    self.translationHandles.removeValue(forKey: primaryKey)
                    guard self.fetchGeneration == gen, self.isInterview, self.interviewBlocks.indices.contains(index) else { return }
                    switch result {
                    case .translated(let out, let fromCache):
                        self.completedInterviewTextTranslations.insert(index)
                        guard out != primarySource else { return }
                        let hadAny = self.hasAnyHeaderTranslation
                        self.interviewTextTranslations[index] = out
                        if !hadAny {
                            self.refreshHeaderTranslation(animated: false)
                        }
                        self.refreshInterviewBlockCell(at: index, animated: !fromCache)
                    case .skipped:
                        self.completedInterviewTextTranslations.insert(index)
                    case .fallbackOriginal:
                        break
                    }
                }
                if !completedSync {
                    translationHandles[primaryKey] = h
                }
            }
        }

        let cap = interviewCaptionSource(for: block)
        if !cap.isEmpty, !completedInterviewCaptionTranslations.contains(index) {
            let captionKey = "interview_caption:\(index)"
            var completedSync = false
            let h = TranslationService.shared.translate(text: cap, priority: .normal, context: ctx, debounceMs: 100) { [weak self] result in
                completedSync = true
                guard let self else { return }
                self.translationHandles.removeValue(forKey: captionKey)
                guard self.fetchGeneration == gen, self.isInterview, self.interviewBlocks.indices.contains(index) else { return }
                switch result {
                case .translated(let out, let fromCache):
                    self.completedInterviewCaptionTranslations.insert(index)
                    guard out != cap else { return }
                    let hadAny = self.hasAnyHeaderTranslation
                    self.interviewCaptionTranslations[index] = out
                    if !hadAny {
                        self.refreshHeaderTranslation(animated: false)
                    }
                    self.refreshInterviewBlockCell(at: index, animated: !fromCache)
                case .skipped:
                    self.completedInterviewCaptionTranslations.insert(index)
                case .fallbackOriginal:
                    break
                }
            }
            if !completedSync {
                translationHandles[captionKey] = h
            }
        }
    }

    private func refreshInterviewBlockCell(at index: Int, animated: Bool) {
        guard isInterview, interviewBlocks.indices.contains(index) else { return }
        let ip = IndexPath(item: index, section: 1)
        let block = interviewBlocks[index]
        if let cell = collectionView.cellForItem(at: ip) {
            switch cell {
            case let c as InterviewProfileCell:
                c.updateBio(effectiveInterviewPrimaryText(at: index), animated: animated)
            case let c as InterviewHeadingCell:
                c.updateTitle(effectiveInterviewPrimaryText(at: index), animated: animated)
            case let c as InterviewParagraphCell:
                c.updateText(effectiveInterviewPrimaryText(at: index), animated: animated)
            case let c as InterviewQuestionCell:
                c.updateText(effectiveInterviewPrimaryText(at: index), animated: animated)
            case let c as InterviewAnswerCell:
                c.updateText(effectiveInterviewPrimaryText(at: index), animated: animated)
            case let c as InterviewQuoteCell:
                c.updateText(effectiveInterviewPrimaryText(at: index), source: effectiveInterviewCaption(at: index), animated: animated)
            case let c as InterviewCreditCell:
                c.updateText(effectiveInterviewPrimaryText(at: index), animated: animated)
            case let c as InterviewCalloutCell:
                c.updateText(effectiveInterviewPrimaryText(at: index), animated: animated)
            case let c as InterviewActionButtonCell:
                c.updateTitle(effectiveInterviewPrimaryText(at: index), animated: animated)
            case let c as InterviewImageCell:
                c.updateCaption(effectiveInterviewCaption(at: index), animated: animated)
            case let c as SpotlightWorkCardCell where block.type == "pixiv_illust":
                c.updateCaption(effectiveInterviewCaption(at: index), animated: animated)
            default:
                break
            }
        }
        readerLayout.invalidateLayout()
    }

    private func refreshHeaderTranslation(animated: Bool) {
        let indexPath = IndexPath(item: 0, section: 0)
        if let cell = collectionView.cellForItem(at: indexPath) as? SpotlightIssueHeaderCell {
            cell.applyTranslations(
                headline: effectiveHeadline(),
                subtitle: effectiveSubtitle(),
                descriptionText: effectiveDescription(),
                tagDisplayMap: activeTagDisplayMap,
                hasTranslation: hasAnyHeaderTranslation,
                showingOriginal: showingOriginalTranslation,
                animated: animated
            )
        }
        if isInterview {
            for visibleIP in collectionView.indexPathsForVisibleItems where visibleIP.section == 1 {
                refreshInterviewBlockCell(at: visibleIP.item, animated: animated)
            }
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.44, bounce: 0.0, options: [.allowUserInteraction]) {
                self.readerLayout.invalidateLayout()
                self.collectionView.layoutIfNeeded()
            }
        } else {
            readerLayout.invalidateLayout()
        }
    }

    @objc func handleBack() {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleLongPressBack(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        PixAPHaptics.impact(.medium)
        if let root = view.window?.rootViewController, root.presentedViewController != nil {
            root.dismiss(animated: true)
        } else {
            handleBack()
        }
    }

    @objc private func handleOpenBrowser() {
        guard let url = URL(string: spotlight.articleUrl), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        PixAPHaptics.impact(.light)
        UIApplication.shared.open(url)
    }

    private func openExternalURL(_ rawUrl: String) {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return }
        if scheme == "http" || scheme == "https" {
            PixAPHaptics.impact(.light)
            PixAPPlatformCapabilities.openWebURL(url, from: self, modalPresentationStyle: .pageSheet)
        } else if scheme == "mailto" {
            PixAPHaptics.impact(.light)
            UIApplication.shared.open(url)
        }
    }

    private func openInterviewLink(_ link: InterviewLink) {
        let trimmed = link.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let target = PixivLinkParser.parse(trimmed) {
            PixAPHaptics.selection()
            switch target {
            case .user(let uid) where uid > 0:
                openAuthor(uid, name: link.label, avatarPath: nil, avatarUrl: nil)
            case .tag(let tagName):
                handleTagTap(tagName)
            default:
                DeepLinkRouter.route(target)
            }
            return
        }
        if let candidate = PixivLinkParser.extractCandidateURLString(from: trimmed),
           let url = URL(string: candidate),
           let host = url.host?.lowercased(),
           host == "pixiv.me" || host == "www.pixiv.me" {
            PixAPHaptics.selection()
            if DeepLinkRouter.handle(urlString: candidate) {
                return
            }
        }
        openExternalURL(trimmed)
    }

    private func handleTagTap(_ tag: String) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let isModallyPresented = presentingViewController != nil
            || navigationController?.presentingViewController != nil
        if !isModallyPresented {
            if let nav = navigationController {
                let resultVC = SearchResultViewController(word: trimmed)
                nav.pushViewController(resultVC, animated: true)
            } else {
                NativeCoreService.shared.openTag(trimmed)
            }
            return
        }
        if let root = view.window?.rootViewController, root.presentedViewController != nil {
            root.dismiss(animated: true) {
                NativeCoreService.shared.openTag(trimmed)
            }
        } else {
            dismiss(animated: true) {
                NativeCoreService.shared.openTag(trimmed)
            }
        }
    }

    private func openAuthor(_ authorId: Int, name: String, avatarPath: String?, avatarUrl: String?) {
        guard authorId > 0 else { return }
        let profileVC = UserProfileViewController(
            userId: authorId,
            initialName: name,
            initialAvatarPath: avatarPath,
            initialAvatarUrl: avatarUrl,
            entrySourceMode: .illust
        )
        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    private func sourceInterviewImageView(forBlockIndex targetBlockIndex: Int) -> UIView? {
        guard isInterview, interviewBlocks.indices.contains(targetBlockIndex) else { return nil }
        let targetIndexPath = IndexPath(item: targetBlockIndex, section: 1)
        let visibleViewport = collectionView.bounds.inset(
            by: UIEdgeInsets(top: view.safeAreaInsets.top + 52, left: 0, bottom: view.safeAreaInsets.bottom + 12, right: 0)
        )
        if let cell = collectionView.cellForItem(at: targetIndexPath) as? InterviewImageCell {
            let cellFrame = cell.frame
            let overlap = cellFrame.intersection(visibleViewport)
            let isMostlyVisible = !overlap.isNull && overlap.height >= min(cellFrame.height * 0.55, visibleViewport.height * 0.5)
            if isMostlyVisible {
                return cell.transitionImageView
            }
        }
        collectionView.scrollToItem(at: targetIndexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: targetIndexPath) as? InterviewImageCell)?.transitionImageView
    }

    private func openEditorialImageLightbox(startingAtBlockIndex blockIndex: Int) {
        let imageBlocks: [(blockIndex: Int, block: InterviewBlock)] = interviewBlocks.enumerated().compactMap { idx, blk in
            guard blk.type == "image",
                  (blk.imagePath?.isEmpty == false || blk.imageUrl?.isEmpty == false) else {
                return nil
            }
            return (idx, blk)
        }
        guard let initialIdx = imageBlocks.firstIndex(where: { $0.blockIndex == blockIndex }) else { return }
        let pages: [ArtworkDetailPayload.PageImage] = imageBlocks.map { pair in
            let ratio = interviewAspectRatios[pair.blockIndex] ?? 0.72
            return ArtworkDetailPayload.PageImage(
                previewPath: pair.block.imagePath,
                previewUrl: pair.block.imageUrl,
                originalPath: pair.block.imagePath,
                originalUrl: pair.block.imageUrl,
                width: 1000,
                height: max(1, Int(round(1000.0 * ratio)))
            )
        }
        let zoomVC = ArtworkZoomViewController(
            pages: pages,
            initialIndex: initialIdx,
            isBookmarked: false,
            preferOriginal: true,
            hideHDToggle: true,
            callbacks: .init(
                onSavePage: { [weak self] pageIdx in
                    guard let self, imageBlocks.indices.contains(pageIdx) else { return }
                    let blk = imageBlocks[pageIdx].block
                    if let img = NativeArtworkImageLoader.shared.cachedImage(path: blk.imagePath, url: blk.imageUrl) {
                        self.saveEditorialImageToPhotos(img)
                    } else {
                        NativeArtworkImageLoader.shared.loadImage(path: blk.imagePath, url: blk.imageUrl, priority: true) { [weak self] img in
                            guard let self else { return }
                            guard let img else {
                                let lang = PixAPRuntime.shared.settings.language
                                NativeHUD.showError(PixAPL10n.text("save_failed", language: lang, fallback: "保存失败"))
                                return
                            }
                            self.saveEditorialImageToPhotos(img)
                        }
                    }
                },
                onToggleBookmark: { false },
                onSharePage: { [weak self] pageIdx, sourceView in
                    guard let self, imageBlocks.indices.contains(pageIdx) else { return }
                    let blk = imageBlocks[pageIdx].block
                    var items: [Any] = []
                    if let img = NativeArtworkImageLoader.shared.cachedImage(path: blk.imagePath, url: blk.imageUrl) {
                        items.append(img)
                    } else if let raw = blk.imageUrl, let url = URL(string: raw) {
                        items.append(url)
                    }
                    guard !items.isEmpty else { return }
                    let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
                    if let pop = activity.popoverPresentationController {
                        pop.sourceView = sourceView
                        pop.sourceRect = sourceView.bounds
                    }
                    if let presenter = self.presentedViewController {
                        presenter.present(activity, animated: true)
                    } else {
                        self.present(activity, animated: true)
                    }
                }
            )
        )
        zoomVC.modalPresentationStyle = .fullScreen
        zoomVC.onCurrentPageChanged = { [weak self] pageIdx in
            guard let self,
                  self.isInterview,
                  imageBlocks.indices.contains(pageIdx) else { return }
            let targetBlockIndex = imageBlocks[pageIdx].blockIndex
            guard self.interviewBlocks.indices.contains(targetBlockIndex) else { return }
            let ip = IndexPath(item: targetBlockIndex, section: 1)
            self.collectionView.scrollToItem(at: ip, at: .centeredVertically, animated: false)
        }
        let resolveZoomSourceView: () -> UIView? = { [weak self, weak zoomVC] in
            guard let self else { return nil }
            let currentIdx = zoomVC?.currentPageIndex ?? initialIdx
            let targetBlockIndex = imageBlocks.indices.contains(currentIdx)
                ? imageBlocks[currentIdx].blockIndex
                : blockIndex
            return self.sourceInterviewImageView(forBlockIndex: targetBlockIndex)
        }
        zoomVC.zoomSourceViewProvider = resolveZoomSourceView
        let options = zoomVC.makeZoomOptions()
        zoomVC.preferredTransition = .zoom(options: options) { _ in
            resolveZoomSourceView()
        }
        present(zoomVC, animated: true)
    }

    private func saveEditorialImageToPhotos(_ image: UIImage) {
        let lang = PixAPRuntime.shared.settings.language
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    NativeHUD.showError(
                        PixAPL10n.text("stats_photos_denied", language: lang, fallback: "请在系统设置中允许访问相册")
                    )
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.creationRequestForAsset(from: image) }) { success, error in
                DispatchQueue.main.async {
                    if success {
                        PixAPHaptics.notification(.success)
                        NativeHUD.showSuccess(PixAPL10n.text("saved_to_photos", language: lang, fallback: "已保存到相册"))
                    } else {
                        NativeHUD.showError(error?.localizedDescription ?? PixAPL10n.text("save_failed", language: lang, fallback: "保存失败"))
                    }
                }
            }
        }
    }

    // MARK: - UICollectionViewDataSource & WaterfallLayoutDelegate

    func numberOfSections(in collectionView: UICollectionView) -> Int { 3 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch section {
        case 0: return 1
        case 1: return isInterview ? interviewBlocks.count : works.count
        default: return isInterview ? 0 : collectionDisplayItems.count
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if isInterview && indexPath.section == 1 {
            requestInterviewTranslationIfNeeded(at: indexPath.item)
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if indexPath.section == 0 {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SpotlightIssueHeaderCell.reuseIdentifier,
                for: indexPath
            ) as! SpotlightIssueHeaderCell
            let interviewIllustCount = isInterview
                ? interviewBlocks.filter { $0.type == "pixiv_illust" }.count
                : 0
            let style = currentCategoryStyle
            cell.configure(
                spotlight: spotlight,
                categoryStyle: style,
                displayHeadline: effectiveHeadline(),
                displaySubtitle: effectiveSubtitle(),
                descriptionText: effectiveDescription(),
                tags: articleTags,
                tagDisplayMap: activeTagDisplayMap,
                hasTranslation: hasAnyHeaderTranslation,
                showingOriginal: showingOriginalTranslation,
                workCount: isInterview ? interviewIllustCount : works.count,
                collectionCount: isInterview ? 0 : collectionArticles.count,
                isInterview: isInterview,
                interviewBlockCount: interviewBlocks.count,
                isLoading: isLoading,
                loadFailed: loadFailed,
                isPad: isPad,
                topSafeInset: view.safeAreaInsets.top,
                onToggleTranslation: { [weak self] in
                    guard let self else { return }
                    self.showingOriginalTranslation.toggle()
                    self.refreshHeaderTranslation(animated: true)
                },
                onSelectTag: { [weak self] tag in self?.handleTagTap(tag) },
                onRetry: { [weak self] in self?.fetchArticle() }
            )
            return cell
        }

        if indexPath.section == 1 && isInterview {
            let idx = indexPath.item
            let block = interviewBlocks[idx]
            let style = currentCategoryStyle
            switch block.type {
            case "profile":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewProfileCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewProfileCell
                cell.configure(
                    block: block,
                    displayBio: effectiveInterviewPrimaryText(at: idx),
                    onTapPixivAuthor: { [weak self] uid, name in
                        self?.openAuthor(uid, name: name, avatarPath: block.avatarPath, avatarUrl: block.avatarUrl)
                    },
                    onTapLink: { [weak self] link in
                        self?.openInterviewLink(link)
                    }
                )
                return cell

            case "heading", "subheading":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewHeadingCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewHeadingCell
                cell.configure(
                    title: effectiveInterviewPrimaryText(at: idx),
                    isSubheading: block.type == "subheading",
                    accentColor: style.accentColor
                )
                return cell

            case "credit":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewCreditCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewCreditCell
                cell.configure(text: effectiveInterviewPrimaryText(at: idx), accentColor: style.accentColor)
                return cell

            case "quote":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewQuoteCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewQuoteCell
                cell.configure(
                    title: block.title,
                    text: effectiveInterviewPrimaryText(at: idx),
                    source: effectiveInterviewCaption(at: idx),
                    links: block.links ?? [],
                    accentColor: style.accentColor,
                    onTapLink: { [weak self] link in
                        self?.openInterviewLink(link)
                    }
                )
                return cell

            case "callout":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewCalloutCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewCalloutCell
                cell.configure(
                    title: block.title,
                    text: effectiveInterviewPrimaryText(at: idx),
                    links: block.links ?? [],
                    accentColor: style.accentColor,
                    onTapLink: { [weak self] link in
                        self?.openInterviewLink(link)
                    }
                )
                return cell

            case "button":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewActionButtonCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewActionButtonCell
                let targetLink = block.links?.first
                cell.configure(
                    title: effectiveInterviewPrimaryText(at: idx),
                    accentColor: style.accentColor,
                    onTap: { [weak self] in
                        if let link = targetLink {
                            self?.openInterviewLink(link)
                        }
                    }
                )
                return cell

            case "question":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewQuestionCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewQuestionCell
                cell.configure(text: effectiveInterviewPrimaryText(at: idx), accentColor: style.accentColor)
                return cell

            case "answer":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewAnswerCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewAnswerCell
                cell.configure(
                    speakerName: block.speakerName,
                    avatarPath: block.avatarPath,
                    avatarUrl: block.avatarUrl,
                    text: effectiveInterviewPrimaryText(at: idx)
                )
                return cell

            case "image":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewImageCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewImageCell
                cell.configure(
                    imagePath: block.imagePath,
                    imageUrl: block.imageUrl,
                    caption: effectiveInterviewCaption(at: idx),
                    onImageAspectResolved: { [weak self] ratio in
                        guard let self, ratio.isFinite, ratio > 0.2 else { return }
                        let clamped = min(max(ratio, 0.42), 2.2)
                        let old = self.interviewAspectRatios[idx]
                        if old == nil || abs((old ?? 0.72) - clamped) > 0.04 {
                            self.interviewAspectRatios[idx] = clamped
                            self.readerLayout.invalidateLayout()
                        }
                    }
                )
                return cell

            case "pixiv_illust":
                let work = block.asWorkEntry() ?? WorkEntry(
                    id: block.illustId ?? 0,
                    title: block.title ?? "",
                    authorName: block.authorName ?? "",
                    authorId: block.authorId ?? 0,
                    width: block.width,
                    height: block.height,
                    imagePath: block.imagePath,
                    imageUrl: block.imageUrl,
                    avatarPath: block.avatarPath,
                    avatarUrl: block.avatarUrl
                )
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: SpotlightWorkCardCell.reuseIdentifier,
                    for: indexPath
                ) as! SpotlightWorkCardCell
                cell.configure(
                    entry: work,
                    caption: effectiveInterviewCaption(at: idx),
                    onTapAuthor: { [weak self] in
                        self?.openAuthor(
                            work.authorId,
                            name: work.authorName,
                            avatarPath: work.avatarPath,
                            avatarUrl: work.avatarUrl
                        )
                    },
                    onImageAspectResolved: { [weak self] ratio in
                        guard let self, ratio.isFinite, ratio > 0.2 else { return }
                        let clamped = min(max(ratio, 0.45), 2.2)
                        let old = self.interviewAspectRatios[idx]
                        if old == nil || abs((old ?? 0.85) - clamped) > 0.04 {
                            self.interviewAspectRatios[idx] = clamped
                            self.measuredRatios[work.id] = clamped
                            self.readerLayout.invalidateLayout()
                        }
                    }
                )
                return cell

            case "movie":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewMovieCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewMovieCell
                let lang = PixAPRuntime.shared.settings.language
                cell.configure(
                    title: block.title ?? PixAPL10n.text("spotlight_interview_video_fallback", language: lang, fallback: "YouTube 访谈视频"),
                    thumbnailPath: block.imagePath,
                    thumbnailUrl: block.imageUrl,
                    caption: effectiveInterviewCaption(at: idx)
                )
                return cell

            case "article_card":
                let entry = block.asCollectionEntry() ?? CollectionEntry(
                    id: block.articleId ?? 0,
                    title: block.title ?? "",
                    articleUrl: block.articleUrl ?? "",
                    publishDate: block.publishDate,
                    category: block.category,
                    subcategoryLabel: block.subcategoryLabel,
                    thumbnailPath: block.imagePath,
                    thumbnailUrl: block.imageUrl,
                    sectionHeading: nil,
                    tags: block.tags
                )
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: SpotlightCollectionCardCell.reuseIdentifier,
                    for: indexPath
                ) as! SpotlightCollectionCardCell
                cell.configure(with: entry)
                return cell

            default:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewParagraphCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewParagraphCell
                cell.configure(
                    text: effectiveInterviewPrimaryText(at: idx),
                    links: block.links ?? [],
                    onTapLink: { [weak self] link in
                        self?.openInterviewLink(link)
                    }
                )
                return cell
            }
        }

        if indexPath.section == 1 {
            let work = works[indexPath.item]
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SpotlightWorkCardCell.reuseIdentifier,
                for: indexPath
            ) as! SpotlightWorkCardCell
            cell.configure(
                entry: work,
                onTapAuthor: { [weak self] in
                    self?.openAuthor(
                        work.authorId,
                        name: work.authorName,
                        avatarPath: work.avatarPath,
                        avatarUrl: work.avatarUrl
                    )
                },
                onImageAspectResolved: { [weak self] ratio in
                    guard let self, ratio.isFinite, ratio > 0.2 else { return }
                    let clamped = min(max(ratio, 0.45), 2.4)
                    let old = self.measuredRatios[work.id]
                    if old == nil || abs((old ?? 1) - clamped) > 0.04 {
                        self.measuredRatios[work.id] = clamped
                        self.readerLayout.invalidateLayout()
                    }
                }
            )
            return cell
        }

        let displayItem = collectionDisplayItems[indexPath.item]
        switch displayItem {
        case .heading(let text):
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SpotlightCollectionSectionHeaderCell.reuseIdentifier,
                for: indexPath
            ) as! SpotlightCollectionSectionHeaderCell
            cell.configure(title: text, accentColor: currentCategoryStyle.accentColor)
            return cell
        case .article(let entry):
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SpotlightCollectionCardCell.reuseIdentifier,
                for: indexPath
            ) as! SpotlightCollectionCardCell
            cell.configure(with: entry)
            return cell
        }
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        if section == 0 { return 1 }
        if section == 1 && isInterview { return 1 }
        // 2-column grid on iPad, single column on iPhone for both collection spotlight cards and works.
        return isPad ? 2 : 1
    }

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        if indexPath.section == 0 {
            return SpotlightIssueHeaderCell.exactHeight(
                totalWidth: max(320, collectionView.bounds.width),
                spotlight: spotlight,
                categoryStyle: currentCategoryStyle,
                displayHeadline: effectiveHeadline(),
                displaySubtitle: effectiveSubtitle(),
                descriptionText: effectiveDescription(),
                tags: articleTags,
                tagDisplayMap: activeTagDisplayMap,
                workCount: isInterview ? interviewBlocks.filter { $0.type == "pixiv_illust" }.count : works.count,
                collectionCount: isInterview ? 0 : collectionArticles.count,
                isInterview: isInterview,
                isLoading: isLoading,
                loadFailed: loadFailed,
                isPad: isPad,
                topSafeInset: view.safeAreaInsets.top
            )
        }
        if indexPath.section == 1 && isInterview {
            let idx = indexPath.item
            guard interviewBlocks.indices.contains(idx) else { return 60 }
            let block = interviewBlocks[idx]
            switch block.type {
            case "profile":
                return InterviewProfileCell.exactHeight(
                    forWidth: width,
                    block: block,
                    displayBio: effectiveInterviewPrimaryText(at: idx)
                )
            case "heading", "subheading":
                return InterviewHeadingCell.exactHeight(
                    forWidth: width,
                    title: effectiveInterviewPrimaryText(at: idx),
                    isSubheading: block.type == "subheading"
                )
            case "credit":
                return InterviewCreditCell.exactHeight(
                    forWidth: width,
                    text: effectiveInterviewPrimaryText(at: idx)
                )
            case "quote":
                return InterviewQuoteCell.exactHeight(
                    forWidth: width,
                    title: block.title,
                    text: effectiveInterviewPrimaryText(at: idx),
                    source: effectiveInterviewCaption(at: idx),
                    links: block.links ?? []
                )
            case "callout":
                return InterviewCalloutCell.exactHeight(
                    forWidth: width,
                    title: block.title,
                    text: effectiveInterviewPrimaryText(at: idx),
                    links: block.links ?? []
                )
            case "button":
                return InterviewActionButtonCell.exactHeight(forWidth: width)
            case "question":
                return InterviewQuestionCell.exactHeight(
                    forWidth: width,
                    text: effectiveInterviewPrimaryText(at: idx)
                )
            case "answer":
                return InterviewAnswerCell.exactHeight(
                    forWidth: width,
                    speakerName: block.speakerName,
                    text: effectiveInterviewPrimaryText(at: idx)
                )
            case "image":
                let ratio = interviewAspectRatios[idx] ?? 0.72
                return InterviewImageCell.exactHeight(
                    forWidth: width,
                    aspectRatio: ratio,
                    caption: effectiveInterviewCaption(at: idx)
                )
            case "pixiv_illust":
                let defaultRatio: CGFloat
                if let w = block.width, let h = block.height, w > 0, h > 0 {
                    defaultRatio = min(max(CGFloat(h) / CGFloat(w), 0.55), 1.85)
                } else {
                    defaultRatio = 0.85
                }
                let ratio = interviewAspectRatios[idx] ?? defaultRatio
                return SpotlightWorkCardCell.preferredHeight(
                    forWidth: width,
                    aspectRatio: ratio,
                    caption: effectiveInterviewCaption(at: idx)
                )
            case "movie":
                return InterviewMovieCell.exactHeight(
                    forWidth: width,
                    caption: effectiveInterviewCaption(at: idx)
                )
            case "article_card":
                let entry = block.asCollectionEntry() ?? CollectionEntry(
                    id: block.articleId ?? 0,
                    title: block.title ?? "",
                    articleUrl: block.articleUrl ?? "",
                    publishDate: block.publishDate,
                    category: block.category,
                    subcategoryLabel: block.subcategoryLabel,
                    thumbnailPath: block.imagePath,
                    thumbnailUrl: block.imageUrl,
                    sectionHeading: nil,
                    tags: block.tags
                )
                return SpotlightCollectionCardCell.preferredHeight(forWidth: width, entry: entry)
            default:
                return InterviewParagraphCell.exactHeight(
                    forWidth: width,
                    text: effectiveInterviewPrimaryText(at: idx),
                    links: block.links ?? []
                )
            }
        }
        if indexPath.section == 1 {
            guard works.indices.contains(indexPath.item) else { return 300 }
            let entry = works[indexPath.item]
            let ratio = measuredRatios[entry.id]
                ?? min(max(CGFloat(entry.resolvedHeight) / CGFloat(entry.resolvedWidth), 0.55), 1.85)
            return SpotlightWorkCardCell.preferredHeight(forWidth: width, aspectRatio: ratio)
        }
        guard collectionDisplayItems.indices.contains(indexPath.item) else { return 220 }
        switch collectionDisplayItems[indexPath.item] {
        case .heading:
            return 34
        case .article(let entry):
            return SpotlightCollectionCardCell.preferredHeight(forWidth: width, entry: entry)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if indexPath.section == 1 && isInterview {
            guard interviewBlocks.indices.contains(indexPath.item) else { return }
            let block = interviewBlocks[indexPath.item]
            switch block.type {
            case "pixiv_illust":
                guard let tappedWork = block.asWorkEntry() else { return }
                let interviewWorks: [WorkEntry] = interviewBlocks.compactMap { blk in
                    blk.type == "pixiv_illust" ? blk.asWorkEntry() : nil
                }
                let cards = interviewWorks.map { work in
                    work.asCardItem(measuredRatio: measuredRatios[work.id])
                }
                guard let initialIndex = interviewWorks.firstIndex(where: { $0.id == tappedWork.id }) else { return }
                let pager = ArtworkPagerViewController(
                    items: cards,
                    initialIndex: initialIndex,
                    nsfwMode: nsfwMode,
                    zoomSource: self
                )
                pager.modalPresentationStyle = .fullScreen
                let options = pager.makeZoomOptions()
                pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
                    guard let self, let pager else { return nil }
                    return self.sourceImageView(forArtworkID: pager.currentArtworkID)
                }
                present(pager, animated: true)

            case "image":
                openEditorialImageLightbox(startingAtBlockIndex: indexPath.item)

            case "movie":
                if let url = block.videoUrl, !url.isEmpty {
                    openExternalURL(url)
                }

            case "article_card":
                guard let entry = block.asCollectionEntry() else { return }
                PixAPHaptics.selection()
                let childItem = entry.asSpotlightItem()
                let childReader = SpotlightArticleViewController(spotlight: childItem)
                childReader.modalPresentationStyle = .fullScreen
                let options = childReader.makeZoomOptions()
                childReader.preferredTransition = .zoom(options: options) { [weak self] _ in
                    self?.sourceCollectionCoverView(forSpotlightID: childItem.id)
                }
                present(childReader, animated: true)

            default:
                break
            }
            return
        }

        if indexPath.section == 1 {
            guard works.indices.contains(indexPath.item) else { return }
            let cards = works.map { work in
                work.asCardItem(measuredRatio: measuredRatios[work.id])
            }
            let pager = ArtworkPagerViewController(
                items: cards,
                initialIndex: indexPath.item,
                nsfwMode: nsfwMode,
                zoomSource: self
            )
            pager.modalPresentationStyle = .fullScreen
            let options = pager.makeZoomOptions()
            pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
                guard let self, let pager else { return nil }
                return self.sourceImageView(forArtworkID: pager.currentArtworkID)
            }
            present(pager, animated: true)
            return
        }

        guard indexPath.section == 2,
              collectionDisplayItems.indices.contains(indexPath.item),
              case .article(let entry) = collectionDisplayItems[indexPath.item] else {
            return
        }
        PixAPHaptics.selection()
        let childItem = entry.asSpotlightItem()
        let childReader = SpotlightArticleViewController(spotlight: childItem)
        childReader.modalPresentationStyle = .fullScreen
        let options = childReader.makeZoomOptions()
        childReader.preferredTransition = .zoom(options: options) { [weak self] _ in
            self?.sourceCollectionCoverView(forSpotlightID: childItem.id)
        }
        present(childReader, animated: true)
    }

    private func sourceCollectionCoverView(forSpotlightID id: Int) -> UIView? {
        if isInterview {
            guard let idx = interviewBlocks.firstIndex(where: {
                $0.type == "article_card" && $0.articleId == id
            }) else { return nil }
            let indexPath = IndexPath(item: idx, section: 1)
            if let cell = collectionView.cellForItem(at: indexPath) as? SpotlightCollectionCardCell {
                return cell.transitionImageView
            }
            collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
            collectionView.layoutIfNeeded()
            return (collectionView.cellForItem(at: indexPath) as? SpotlightCollectionCardCell)?.transitionImageView
        }
        guard let idx = collectionDisplayItems.firstIndex(where: { item in
            if case .article(let entry) = item { return entry.id == id }
            return false
        }) else { return nil }
        let indexPath = IndexPath(item: idx, section: 2)
        if let cell = collectionView.cellForItem(at: indexPath) as? SpotlightCollectionCardCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? SpotlightCollectionCardCell)?.transitionImageView
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        if isInterview {
            guard let idx = interviewBlocks.firstIndex(where: {
                $0.type == "pixiv_illust" && $0.illustId == id
            }) else { return nil }
            let indexPath = IndexPath(item: idx, section: 1)
            if let cell = collectionView.cellForItem(at: indexPath) as? SpotlightWorkCardCell {
                return cell.transitionImageView
            }
            collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
            collectionView.layoutIfNeeded()
            return (collectionView.cellForItem(at: indexPath) as? SpotlightWorkCardCell)?.transitionImageView
        }
        guard let idx = works.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: idx, section: 1)
        if let cell = collectionView.cellForItem(at: indexPath) as? SpotlightWorkCardCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? SpotlightWorkCardCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {}
}

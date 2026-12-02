import Flutter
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

    struct WorkEntry: Codable, Hashable {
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

    struct CollectionEntry: Decodable, Hashable {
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

    struct InterviewLink: Decodable, Hashable {
        let label: String
        let url: String
    }

    struct InterviewBlock: Decodable, Hashable {
        let type: String
        let text: String?
        let title: String?
        let caption: String?
        let imagePath: String?
        let imageUrl: String?
        let avatarPath: String?
        let avatarUrl: String?
        let speakerName: String?
        let bio: String?
        let userId: Int?
        let links: [InterviewLink]?
        let illustId: Int?
        let authorName: String?
        let authorId: Int?
        let width: Int?
        let height: Int?
        let articleId: Int?
        let articleUrl: String?
        let publishDate: String?
        let category: String?
        let subcategoryLabel: String?
        let tags: [String]?
        let videoUrl: String?

        func asWorkEntry() -> WorkEntry? {
            guard let id = illustId, id > 0 else { return nil }
            return WorkEntry(
                id: id,
                title: title ?? "#\(id)",
                authorName: authorName ?? "",
                authorId: authorId ?? 0,
                width: width,
                height: height,
                imagePath: imagePath,
                imageUrl: imageUrl,
                avatarPath: avatarPath,
                avatarUrl: avatarUrl
            )
        }

        func asCollectionEntry() -> CollectionEntry? {
            guard let id = articleId, id > 0, let url = articleUrl, !url.isEmpty else { return nil }
            return CollectionEntry(
                id: id,
                title: title ?? "Pixivision #\(id)",
                articleUrl: url,
                publishDate: publishDate,
                category: category,
                subcategoryLabel: subcategoryLabel,
                thumbnailPath: imagePath,
                thumbnailUrl: imageUrl,
                sectionHeading: nil,
                tags: tags
            )
        }
    }

    private struct ArticlePayload: Decodable {
        let title: String?
        let publishDate: String?
        let category: String?
        let coverPath: String?
        let coverUrl: String?
        let description: String?
        let tags: [String]?
        let loadFailed: Bool?
        let nsfwMode: String?
        let isInterview: Bool?
        let interviewBlocks: [InterviewBlock]?
        let works: [WorkEntry]?
        let collectionArticles: [CollectionEntry]?
    }

    private var spotlight: SpotlightItem
    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel

    private let readerLayout = SpotlightReaderLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: readerLayout)

    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let browserButton = UIButton(type: .system)

    private var articleDescription: String = ""
    private var articleTags: [String] = []
    private var works: [WorkEntry] = []
    private var collectionArticles: [CollectionEntry] = []
    private var collectionDisplayItems: [CollectionDisplayItem] = []
    private var isInterview = false
    private var interviewBlocks: [InterviewBlock] = []
    private var interviewAspectRatios: [Int: CGFloat] = [:]
    private var measuredRatios: [Int: CGFloat] = [:]
    private var nsfwMode: String = "mask"
    private var isLoading = true
    private var loadFailed = false
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    // AI Translation state for Spotlight issue header & interview body
    private var translatedHeadline: String?
    private var translatedSubtitle: String?
    private var translatedDescription: String?
    private var translatedTagsMap: [String: String] = [:]
    private var interviewTextTranslations: [Int: String] = [:]
    private var interviewCaptionTranslations: [Int: String] = [:]
    private var interviewTranslationRequested: Set<Int> = []
    private var showingOriginalTranslation = false
    private var translationHandles: [TranslationHandle] = []

    init(spotlight: SpotlightItem, messenger: FlutterBinaryMessenger) {
        self.spotlight = spotlight
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        buildCollectionView()
        buildFloatingTopBar()
        triggerHeadlineTranslations()
        fetchArticle()
    }

    deinit {
        translationHandles.forEach { $0.cancel() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        translationHandles.forEach { $0.cancel() }
        translationHandles.removeAll()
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
            guard let self, indexPath.section == 1 else {
                return false
            }
            if self.isInterview {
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
        collectionView.backgroundColor = .systemGroupedBackground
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
        view.addSubview(collectionView)
    }

    private func buildFloatingTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        configureCircleGlassButton(backButton, symbol: "chevron.backward", label: "返回")
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        let longPressBack = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressBack(_:)))
        longPressBack.minimumPressDuration = 0.45
        backButton.addGestureRecognizer(longPressBack)

        configureCircleGlassButton(browserButton, symbol: "safari", label: "在浏览器中打开")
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
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            browserButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            browserButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            browserButton.widthAnchor.constraint(equalToConstant: 44),
            browserButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    private func configureCircleGlassButton(_ button: UIButton, symbol: String, label: String) {
        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        cfg.baseForegroundColor = .label
        cfg.contentInsets = .zero
        button.configuration = cfg
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
    }

    private func fetchArticle() {
        isLoading = true
        loadFailed = false
        readerLayout.invalidateLayout()
        collectionView.reloadData()

        channel.invokeMethod("fetchSpotlightArticle", arguments: ["url": spotlight.articleUrl]) { [weak self] raw in
            guard let self else { return }
            self.isLoading = false
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(ArticlePayload.self, from: data) else {
                self.loadFailed = true
                self.readerLayout.invalidateLayout()
                self.collectionView.reloadData()
                return
            }
            // Hydrate stub metadata (e.g. when opened directly by Pixivision ID from Search).
            let hydratedTitle = (decoded.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isStubTitle = self.spotlight.title.hasPrefix("Pixivision #") || self.spotlight.title.isEmpty
            let nextTitle = (isStubTitle && !hydratedTitle.isEmpty) ? hydratedTitle : self.spotlight.title
            let nextDate = (self.spotlight.publishDate?.isEmpty == false) ? self.spotlight.publishDate : decoded.publishDate
            let nextSubcat = (self.spotlight.subcategoryLabel?.isEmpty == false) ? self.spotlight.subcategoryLabel : decoded.category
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
                    self.translatedHeadline = nil
                    self.translatedSubtitle = nil
                    self.triggerHeadlineTranslations()
                }
            }

            self.articleDescription = (decoded.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            self.articleTags = (decoded.tags ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            self.loadFailed = decoded.loadFailed ?? false
            self.nsfwMode = decoded.nsfwMode ?? "mask"
            self.works = decoded.works ?? []
            self.collectionArticles = decoded.collectionArticles ?? []
            let blocks = decoded.interviewBlocks ?? []
            self.isInterview = (decoded.isInterview == true) && !blocks.isEmpty
            self.interviewBlocks = self.isInterview ? blocks : []
            self.interviewAspectRatios.removeAll()
            self.interviewTextTranslations.removeAll()
            self.interviewCaptionTranslations.removeAll()
            self.interviewTranslationRequested.removeAll()
            self.rebuildCollectionDisplayItems()
            self.applySectionMetrics()
            self.triggerArticleBodyTranslations()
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

    private var hasAnyHeaderTranslation: Bool {
        translatedHeadline != nil
            || translatedSubtitle != nil
            || translatedDescription != nil
            || !translatedTagsMap.isEmpty
            || !interviewTextTranslations.isEmpty
            || !interviewCaptionTranslations.isEmpty
    }

    private func triggerHeadlineTranslations() {
        guard TranslationService.shared.canTranslate else { return }
        let parsed = spotlight.parsedTitles
        if !parsed.headline.isEmpty {
            let h = TranslationService.shared.translate(text: parsed.headline, priority: .critical) { [weak self] result in
                guard let self, case .translated(let out, let fromCache) = result, out != parsed.headline else { return }
                self.translatedHeadline = out
                self.refreshHeaderTranslation(animated: !fromCache)
            }
            translationHandles.append(h)
        }
        if let sub = parsed.subtitle, !sub.isEmpty {
            let h = TranslationService.shared.translate(text: sub, priority: .critical) { [weak self] result in
                guard let self, case .translated(let out, let fromCache) = result, out != sub else { return }
                self.translatedSubtitle = out
                self.refreshHeaderTranslation(animated: !fromCache)
            }
            translationHandles.append(h)
        }
    }

    private func triggerArticleBodyTranslations() {
        guard TranslationService.shared.canTranslate else { return }
        let ctx = TranslationContext(artworkTitle: spotlight.title, knownTags: articleTags, isR18: false)
        if !articleDescription.isEmpty {
            let h = TranslationService.shared.translateLongText(text: articleDescription, context: ctx) { [weak self] out, fromCache, _ in
                guard let self else { return }
                self.translatedDescription = out
                self.refreshHeaderTranslation(animated: !fromCache)
            }
            translationHandles.append(h)
        }
        for tag in articleTags {
            let h = TranslationService.shared.translate(text: tag, priority: .high, context: ctx) { [weak self] result in
                guard let self, case .translated(let out, _) = result, !out.isEmpty else { return }
                self.translatedTagsMap[tag] = out
                self.refreshHeaderTranslation(animated: false)
            }
            translationHandles.append(h)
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
        let block = interviewBlocks[index]
        let ctx = TranslationContext(artworkTitle: spotlight.title, knownTags: articleTags, isR18: false)

        let primarySource: String
        let isLongProse: Bool
        switch block.type {
        case "profile":
            primarySource = (block.bio ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            isLongProse = true
        case "heading", "subheading", "question":
            primarySource = (block.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            isLongProse = false
        case "answer", "paragraph":
            primarySource = (block.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            isLongProse = primarySource.count > 80
        default:
            primarySource = ""
            isLongProse = false
        }

        if !primarySource.isEmpty {
            if isLongProse {
                let h = TranslationService.shared.translateLongText(text: primarySource, context: ctx) { [weak self] out, fromCache, _ in
                    guard let self, self.isInterview, self.interviewBlocks.indices.contains(index), out != primarySource else { return }
                    let hadAny = self.hasAnyHeaderTranslation
                    self.interviewTextTranslations[index] = out
                    if !hadAny {
                        self.refreshHeaderTranslation(animated: false)
                    }
                    self.refreshInterviewBlockCell(at: index, animated: !fromCache)
                }
                translationHandles.append(h)
            } else {
                let h = TranslationService.shared.translate(text: primarySource, priority: .high, context: ctx, debounceMs: 80) { [weak self] result in
                    guard let self, self.isInterview, self.interviewBlocks.indices.contains(index),
                          case .translated(let out, let fromCache) = result, out != primarySource else {
                        return
                    }
                    let hadAny = self.hasAnyHeaderTranslation
                    self.interviewTextTranslations[index] = out
                    if !hadAny {
                        self.refreshHeaderTranslation(animated: false)
                    }
                    self.refreshInterviewBlockCell(at: index, animated: !fromCache)
                }
                translationHandles.append(h)
            }
        }

        if let cap = block.caption?.trimmingCharacters(in: .whitespacesAndNewlines), !cap.isEmpty {
            let h = TranslationService.shared.translate(text: cap, priority: .normal, context: ctx, debounceMs: 100) { [weak self] result in
                guard let self, self.isInterview, self.interviewBlocks.indices.contains(index),
                      case .translated(let out, let fromCache) = result, out != cap else {
                    return
                }
                let hadAny = self.hasAnyHeaderTranslation
                self.interviewCaptionTranslations[index] = out
                if !hadAny {
                    self.refreshHeaderTranslation(animated: false)
                }
                self.refreshInterviewBlockCell(at: index, animated: !fromCache)
            }
            translationHandles.append(h)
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
                tagDisplayMap: (!showingOriginalTranslation && TranslationService.shared.isFeatureAvailable) ? translatedTagsMap : [:],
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

    @objc private func handleBack() {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleLongPressBack(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if let root = view.window?.rootViewController, root.presentedViewController != nil {
            root.dismiss(animated: true)
        } else {
            handleBack()
        }
    }

    @objc private func handleOpenBrowser() {
        guard let url = URL(string: spotlight.articleUrl) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIApplication.shared.open(url)
    }

    private func openExternalURL(_ rawUrl: String) {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let scheme = url.scheme?.lowercased()
        if scheme == "http" || scheme == "https" {
            let safari = SFSafariViewController(url: url)
            safari.preferredControlTintColor = .systemBlue
            safari.modalPresentationStyle = .pageSheet
            present(safari, animated: true)
        } else {
            UIApplication.shared.open(url)
        }
    }

    private func openInterviewLink(_ link: InterviewLink) {
        if let match = link.url.range(of: #"/users/(\d+)"#, options: .regularExpression) {
            let matched = String(link.url[match])
            let digits = matched.replacingOccurrences(of: "/users/", with: "")
            if let uid = Int(digits), uid > 0 {
                openAuthor(uid, name: link.label, avatarPath: nil, avatarUrl: nil)
                return
            }
        }
        openExternalURL(link.url)
    }

    private func handleTagTap(_ tag: String) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let ch = self.channel
        if let root = view.window?.rootViewController {
            root.dismiss(animated: true) {
                ch.invokeMethod("openTag", arguments: trimmed)
            }
        } else {
            dismiss(animated: true) {
                ch.invokeMethod("openTag", arguments: trimmed)
            }
        }
    }

    private func openAuthor(_ authorId: Int, name: String, avatarPath: String?, avatarUrl: String?) {
        guard authorId > 0 else { return }
        let profileVC = UserProfileViewController(
            userId: authorId,
            messenger: messenger,
            initialName: name,
            initialAvatarPath: avatarPath,
            initialAvatarUrl: avatarUrl
        )
        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        present(nav, animated: true)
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
        let tappedIndexPath = IndexPath(item: blockIndex, section: 1)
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
                        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } else {
                        NativeArtworkImageLoader.shared.loadImage(path: blk.imagePath, url: blk.imageUrl, priority: true) { img in
                            guard let img else { return }
                            UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        }
                    }
                    _ = self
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
        let options = UIViewController.Transition.ZoomOptions()
        zoomVC.preferredTransition = .zoom(options: options) { [weak self] _ in
            guard let self else { return nil }
            return (self.collectionView.cellForItem(at: tappedIndexPath) as? InterviewImageCell)?.transitionImageView
        }
        present(zoomVC, animated: true)
    }

    // MARK: - UICollectionViewDataSource & WaterfallLayoutDelegate

    func numberOfSections(in collectionView: UICollectionView) -> Int { 3 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch section {
        case 0: return 1
        case 1: return isInterview ? interviewBlocks.count : collectionDisplayItems.count
        default: return isInterview ? 0 : works.count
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
            cell.configure(
                spotlight: spotlight,
                displayHeadline: effectiveHeadline(),
                displaySubtitle: effectiveSubtitle(),
                descriptionText: effectiveDescription(),
                tags: articleTags,
                tagDisplayMap: (!showingOriginalTranslation && TranslationService.shared.isFeatureAvailable) ? translatedTagsMap : [:],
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
                    isSubheading: block.type == "subheading"
                )
                return cell

            case "question":
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InterviewQuestionCell.reuseIdentifier,
                    for: indexPath
                ) as! InterviewQuestionCell
                cell.configure(text: effectiveInterviewPrimaryText(at: idx))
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
                cell.configure(
                    title: block.title ?? "YouTube 访谈视频",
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
            let displayItem = collectionDisplayItems[indexPath.item]
            switch displayItem {
            case .heading(let text):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: SpotlightCollectionSectionHeaderCell.reuseIdentifier,
                    for: indexPath
                ) as! SpotlightCollectionSectionHeaderCell
                cell.configure(title: text)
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
                displayHeadline: effectiveHeadline(),
                displaySubtitle: effectiveSubtitle(),
                descriptionText: effectiveDescription(),
                tags: articleTags,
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
            guard collectionDisplayItems.indices.contains(indexPath.item) else { return 220 }
            switch collectionDisplayItems[indexPath.item] {
            case .heading:
                return 34
            case .article(let entry):
                return SpotlightCollectionCardCell.preferredHeight(forWidth: width, entry: entry)
            }
        }
        guard works.indices.contains(indexPath.item) else { return 300 }
        let entry = works[indexPath.item]
        let ratio = measuredRatios[entry.id]
            ?? min(max(CGFloat(entry.resolvedHeight) / CGFloat(entry.resolvedWidth), 0.55), 1.85)
        return SpotlightWorkCardCell.preferredHeight(forWidth: width, aspectRatio: ratio)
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
                    messenger: messenger,
                    zoomSource: self
                )
                pager.modalPresentationStyle = .fullScreen
                let options = UIViewController.Transition.ZoomOptions()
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
                UISelectionFeedbackGenerator().selectionChanged()
                let childItem = entry.asSpotlightItem()
                let childReader = SpotlightArticleViewController(spotlight: childItem, messenger: messenger)
                childReader.modalPresentationStyle = .fullScreen
                let options = UIViewController.Transition.ZoomOptions()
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
            guard collectionDisplayItems.indices.contains(indexPath.item),
                  case .article(let entry) = collectionDisplayItems[indexPath.item] else {
                return
            }
            UISelectionFeedbackGenerator().selectionChanged()
            let childItem = entry.asSpotlightItem()
            let childReader = SpotlightArticleViewController(spotlight: childItem, messenger: messenger)
            childReader.modalPresentationStyle = .fullScreen
            let options = UIViewController.Transition.ZoomOptions()
            childReader.preferredTransition = .zoom(options: options) { [weak self] _ in
                self?.sourceCollectionCoverView(forSpotlightID: childItem.id)
            }
            present(childReader, animated: true)
            return
        }

        guard indexPath.section == 2, works.indices.contains(indexPath.item) else { return }
        let cards = works.map { work in
            work.asCardItem(measuredRatio: measuredRatios[work.id])
        }
        let pager = ArtworkPagerViewController(
            items: cards,
            initialIndex: indexPath.item,
            nsfwMode: nsfwMode,
            messenger: messenger,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        present(pager, animated: true)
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
        let indexPath = IndexPath(item: idx, section: 1)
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
        let indexPath = IndexPath(item: idx, section: 2)
        if let cell = collectionView.cellForItem(at: indexPath) as? SpotlightWorkCardCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? SpotlightWorkCardCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {}
}

// MARK: - Dedicated Reader Layout (Full-Bleed Section 0 + Collection Section 1 + Masonry Works Section 2)

private final class SpotlightReaderLayout: UICollectionViewLayout {
    weak var delegate: WaterfallLayoutDelegate?
    var isFullWidthItem: ((IndexPath) -> Bool)?
    var worksInsets: UIEdgeInsets = UIEdgeInsets(top: 14, left: 16, bottom: 24, right: 16)
    var columnSpacing: CGFloat = 16
    var rowSpacing: CGFloat = 16

    private var cachedAttributes: [UICollectionViewLayoutAttributes] = []
    private var attributesByIndexPath: [IndexPath: UICollectionViewLayoutAttributes] = [:]
    private var contentSize: CGSize = .zero
    private let dummyWaterfall = WaterfallLayout()

    override var collectionViewContentSize: CGSize { contentSize }

    override func prepare() {
        super.prepare()
        cachedAttributes.removeAll(keepingCapacity: true)
        attributesByIndexPath.removeAll(keepingCapacity: true)
        guard let cv = collectionView, cv.bounds.width > 0 else {
            contentSize = .zero
            return
        }

        let totalW = cv.bounds.width
        var currentY: CGFloat = 0

        // Section 0: Issue Header (always full width so cover + centered info card render cleanly)
        if cv.numberOfSections > 0 && cv.numberOfItems(inSection: 0) > 0 {
            let ip = IndexPath(item: 0, section: 0)
            let h = delegate?.waterfallLayout(dummyWaterfall, heightForItemAt: ip, width: totalW) ?? 380
            let attr = UICollectionViewLayoutAttributes(forCellWith: ip)
            attr.frame = CGRect(x: 0, y: 0, width: totalW, height: ceil(h))
            attr.zIndex = 2
            cachedAttributes.append(attr)
            attributesByIndexPath[ip] = attr
            currentY = attr.frame.maxY
        }

        // Section 1 (Collection Spotlights with full-width section headings) & Section 2 (Featured Works)
        let availW = max(120, totalW - worksInsets.left - worksInsets.right)
        for sec in 1..<cv.numberOfSections {
            let count = cv.numberOfItems(inSection: sec)
            guard count > 0 else { continue }
            let cols = max(1, delegate?.waterfallLayout(dummyWaterfall, columnCountForSection: sec) ?? 1)
            let itemW = floor((availW - CGFloat(cols - 1) * columnSpacing) / CGFloat(cols))
            let startY = currentY + worksInsets.top
            var colHeights = Array(repeating: startY, count: cols)
            var hasPlacedAnyItemInSection = false

            for i in 0..<count {
                let ip = IndexPath(item: i, section: sec)
                let fullWidth = isFullWidthItem?(ip) ?? false
                if fullWidth {
                    let baseY = hasPlacedAnyItemInSection
                        ? ((colHeights.max() ?? startY) - rowSpacing + 20)
                        : startY
                    let h = ceil(delegate?.waterfallLayout(dummyWaterfall, heightForItemAt: ip, width: availW) ?? 34)
                    let attr = UICollectionViewLayoutAttributes(forCellWith: ip)
                    attr.frame = CGRect(x: worksInsets.left, y: baseY, width: availW, height: h)
                    attr.zIndex = 1
                    cachedAttributes.append(attr)
                    attributesByIndexPath[ip] = attr
                    let nextY = attr.frame.maxY + 10
                    colHeights = Array(repeating: nextY, count: cols)
                    hasPlacedAnyItemInSection = true
                } else {
                    let col = colHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
                    let h = ceil(delegate?.waterfallLayout(dummyWaterfall, heightForItemAt: ip, width: itemW) ?? 300)
                    let x = worksInsets.left + CGFloat(col) * (itemW + columnSpacing)
                    let y = colHeights[col]
                    let attr = UICollectionViewLayoutAttributes(forCellWith: ip)
                    attr.frame = CGRect(x: x, y: y, width: itemW, height: h)
                    attr.zIndex = 1
                    cachedAttributes.append(attr)
                    attributesByIndexPath[ip] = attr
                    colHeights[col] = y + h + rowSpacing
                    hasPlacedAnyItemInSection = true
                }
            }
            currentY = (colHeights.max() ?? currentY) - rowSpacing + worksInsets.bottom
        }

        contentSize = CGSize(width: totalW, height: max(currentY, cv.bounds.height + 1))
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        cachedAttributes.filter { $0.frame.intersects(rect) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        attributesByIndexPath[indexPath]
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let cv = collectionView else { return false }
        return abs(newBounds.width - cv.bounds.width) > 0.5
    }
}

// MARK: - Editorial Header Cell (Constrained iPad Cover + Info Card + Intro + Tags)

private final class SpotlightIssueHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightIssueHeaderCell"

    private let coverContainer = UIView()
    private let coverImageView = UIImageView()
    private let bottomFadeView = UIImageView()

    private let infoCard = UIView()
    private let badgeRow = UIStackView()
    private let brandPill = UILabel()
    private let categoryLabel = UILabel()
    private let dateLabel = UILabel()
    private let headlineLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let introContainer = UIView()
    private let introLabel = UILabel()
    private let tagsWrap = SpotlightTagWrapView()
    private let countLabel = UILabel()
    private let loadingProgressBar = NonLinearHorizontalProgressBar(style: .spotlight)
    private let retryButton = UIButton(type: .system)

    private var imageToken: UUID?
    private var onRetry: (() -> Void)?

    private static let fadeImage: UIImage = {
        let size = CGSize(width: 4, height: 96)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor.black.withAlphaComponent(0.0).cgColor,
                UIColor.black.withAlphaComponent(0.32).cgColor,
            ] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        onRetry = nil
        loadingProgressBar.stopAnimating(animated: false)
    }

    private func buildView() {
        contentView.backgroundColor = .systemGroupedBackground
        contentView.clipsToBounds = false

        coverContainer.backgroundColor = .tertiarySystemFill
        coverContainer.clipsToBounds = true
        coverContainer.layer.cornerCurve = .continuous
        contentView.addSubview(coverContainer)

        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverContainer.addSubview(coverImageView)

        bottomFadeView.image = Self.fadeImage
        bottomFadeView.contentMode = .scaleToFill
        coverContainer.addSubview(bottomFadeView)

        infoCard.backgroundColor = .secondarySystemGroupedBackground
        infoCard.layer.cornerRadius = 24
        infoCard.layer.cornerCurve = .continuous
        infoCard.layer.borderWidth = 0.5
        infoCard.layer.borderColor = UIColor.separator.withAlphaComponent(0.22).cgColor
        infoCard.layer.shadowColor = UIColor.black.cgColor
        infoCard.layer.shadowOpacity = 0.08
        infoCard.layer.shadowRadius = 18
        infoCard.layer.shadowOffset = CGSize(width: 0, height: 6)
        contentView.addSubview(infoCard)

        brandPill.text = "  PIXIVISION  "
        brandPill.font = .systemFont(ofSize: 11, weight: .bold)
        brandPill.textColor = .white
        brandPill.backgroundColor = .systemBlue
        brandPill.layer.cornerRadius = 9
        brandPill.layer.masksToBounds = true
        brandPill.setContentHuggingPriority(.required, for: .horizontal)

        categoryLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        categoryLabel.textColor = .systemBlue

        dateLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        dateLabel.textColor = .secondaryLabel

        translateToggleButton.isHidden = true
        translateToggleButton.setContentHuggingPriority(.required, for: .horizontal)
        translateToggleButton.addTarget(self, action: #selector(handleToggleTranslation), for: .touchUpInside)

        badgeRow.axis = .horizontal
        badgeRow.alignment = .center
        badgeRow.spacing = 8
        [brandPill, categoryLabel, dateLabel, UIView(), translateToggleButton].forEach { badgeRow.addArrangedSubview($0) }
        brandPill.translatesAutoresizingMaskIntoConstraints = false
        brandPill.heightAnchor.constraint(equalToConstant: 18).isActive = true

        headlineLabel.font = .systemFont(ofSize: 22, weight: .bold)
        headlineLabel.textColor = .label
        headlineLabel.numberOfLines = 0

        subtitleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0

        introContainer.backgroundColor = .tertiarySystemGroupedBackground
        introContainer.layer.cornerRadius = 14
        introContainer.layer.cornerCurve = .continuous

        introLabel.font = .systemFont(ofSize: 14.5, weight: .regular)
        introLabel.textColor = .secondaryLabel
        introLabel.numberOfLines = 0
        introContainer.addSubview(introLabel)

        countLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        countLabel.textColor = .secondaryLabel

        var retryCfg = UIButton.Configuration.filled()
        retryCfg.cornerStyle = .capsule
        retryCfg.title = "重新加载本期内容"
        retryCfg.baseBackgroundColor = .systemBlue
        retryCfg.baseForegroundColor = .white
        retryButton.configuration = retryCfg
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)

        [badgeRow, headlineLabel, subtitleLabel, introContainer, tagsWrap, countLabel, loadingProgressBar, retryButton].forEach {
            infoCard.addSubview($0)
        }
        loadingProgressBar.isHidden = true
    }

    @objc private func handleRetry() {
        onRetry?()
    }

    @objc private func handleToggleTranslation() {
        onToggleTranslation?()
    }

    func applyTranslations(
        headline: String,
        subtitle: String?,
        descriptionText: String,
        tagDisplayMap: [String: String],
        hasTranslation: Bool,
        showingOriginal: Bool,
        animated: Bool
    ) {
        currentHeadline = headline
        currentSubtitle = subtitle
        currentDescription = descriptionText
        translateToggleButton.isHidden = !(hasTranslation && TranslationService.shared.isFeatureAvailable)
        TranslationRevealAnimator.updateToggleButton(translateToggleButton, showingOriginal: showingOriginal)

        TranslationRevealAnimator.applyMagicSweep(to: headlineLabel, newText: headline, animated: animated)
        if let sub = subtitle, !sub.isEmpty {
            subtitleLabel.isHidden = false
            TranslationRevealAnimator.applyMagicSweep(to: subtitleLabel, newText: sub, animated: animated)
        }
        if let spotlight = currentSpotlight {
            let intro = Self.resolvedIntroText(
                spotlight: spotlight,
                descriptionText: descriptionText,
                collectionCount: currentCollectionCount,
                isInterview: currentIsInterview,
                isLoading: currentIsLoading,
                loadFailed: currentLoadFailed
            )
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 4
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 14.5, weight: .regular),
                .foregroundColor: UIColor.secondaryLabel,
                .paragraphStyle: paragraph,
            ]
            if animated && !UIAccessibility.isReduceMotionEnabled {
                TranslationRevealAnimator.applyMagicSweep(to: introLabel, newText: intro, animated: true)
                introLabel.attributedText = NSAttributedString(string: intro, attributes: attrs)
            } else {
                introLabel.attributedText = NSAttributedString(string: intro, attributes: attrs)
            }
        }
        tagsWrap.configure(tags: currentTags, displayMap: tagDisplayMap)
        setNeedsLayout()
    }

    private let translateToggleButton = TranslationRevealAnimator.makeToggleButton(accessibilityLabel: "切换特辑原文与译文")
    private var onToggleTranslation: (() -> Void)?

    private var currentSpotlight: SpotlightItem?
    private var currentHeadline: String = ""
    private var currentSubtitle: String?
    private var currentDescription: String = ""
    private var currentTags: [String] = []
    private var currentCollectionCount: Int = 0
    private var currentIsInterview = false
    private var currentIsLoading = false
    private var currentLoadFailed = false
    private var currentIsPad = false
    private var currentTopSafe: CGFloat = 0

    func configure(
        spotlight: SpotlightItem,
        displayHeadline: String,
        displaySubtitle: String?,
        descriptionText: String,
        tags: [String],
        tagDisplayMap: [String: String],
        hasTranslation: Bool,
        showingOriginal: Bool,
        workCount: Int,
        collectionCount: Int,
        isInterview: Bool = false,
        interviewBlockCount: Int = 0,
        isLoading: Bool,
        loadFailed: Bool,
        isPad: Bool,
        topSafeInset: CGFloat,
        onToggleTranslation: @escaping () -> Void,
        onSelectTag: @escaping (String) -> Void,
        onRetry: @escaping () -> Void
    ) {
        self.currentSpotlight = spotlight
        self.currentHeadline = displayHeadline
        self.currentSubtitle = displaySubtitle
        self.currentDescription = descriptionText
        self.currentTags = tags
        self.currentCollectionCount = collectionCount
        self.currentIsInterview = isInterview
        self.currentIsLoading = isLoading
        self.currentLoadFailed = loadFailed
        self.currentIsPad = isPad
        self.currentTopSafe = topSafeInset
        self.onToggleTranslation = onToggleTranslation
        self.onRetry = onRetry

        let isCollection = !isInterview && collectionCount > 0
        if isInterview {
            brandPill.text = "  PIXIVISION 专访  "
            brandPill.backgroundColor = .systemTeal
        } else if isCollection {
            brandPill.text = "  PIXIVISION 合集  "
            brandPill.backgroundColor = .systemIndigo
        } else {
            brandPill.text = "  PIXIVISION  "
            brandPill.backgroundColor = .systemBlue
        }

        let cat = [spotlight.subcategoryLabel, spotlight.category]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? (isInterview ? "专访" : (isCollection ? "特辑合集" : "特集"))
        categoryLabel.text = cat
        categoryLabel.textColor = isInterview ? .systemTeal : (isCollection ? .systemIndigo : .systemBlue)

        let pub = spotlight.publishDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        dateLabel.text = pub.isEmpty ? "#\(spotlight.id)" : "\(pub) · #\(spotlight.id)"

        headlineLabel.text = displayHeadline
        if let sub = displaySubtitle, !sub.isEmpty {
            subtitleLabel.text = sub
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
        }

        let intro = Self.resolvedIntroText(
            spotlight: spotlight,
            descriptionText: descriptionText,
            collectionCount: collectionCount,
            isInterview: isInterview,
            isLoading: isLoading,
            loadFailed: loadFailed
        )
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        introLabel.attributedText = NSAttributedString(
            string: intro,
            attributes: [
                .font: UIFont.systemFont(ofSize: 14.5, weight: .regular),
                .foregroundColor: UIColor.secondaryLabel,
                .paragraphStyle: paragraph,
            ]
        )

        translateToggleButton.isHidden = !(hasTranslation && TranslationService.shared.isFeatureAvailable)
        TranslationRevealAnimator.updateToggleButton(translateToggleButton, showingOriginal: showingOriginal)

        tagsWrap.onSelectTag = onSelectTag
        tagsWrap.configure(tags: tags, displayMap: tagDisplayMap)
        tagsWrap.isHidden = tags.isEmpty

        if isLoading {
            countLabel.text = "正在整理本期内容…"
            loadingProgressBar.startAnimating()
        } else if isInterview {
            if workCount > 0 {
                countLabel.text = "创作者专访 · 收录 \(workCount) 件关联作品 · 共 \(interviewBlockCount) 节图文"
            } else {
                countLabel.text = "创作者专访 · 共 \(interviewBlockCount) 节图文内容"
            }
            loadingProgressBar.stopAnimating(animated: true)
        } else if collectionCount > 0 && workCount > 0 {
            countLabel.text = "本合集共收录 \(collectionCount) 篇亮点特辑 · \(workCount) 件作品"
            loadingProgressBar.stopAnimating(animated: true)
        } else if collectionCount > 0 {
            countLabel.text = "本合集共收录 \(collectionCount) 篇亮点特辑"
            loadingProgressBar.stopAnimating(animated: true)
        } else if workCount > 0 {
            countLabel.text = "本期共收录 \(workCount) 件作品"
            loadingProgressBar.stopAnimating(animated: true)
        } else {
            countLabel.text = loadFailed ? "加载失败" : "暂无收录作品"
            loadingProgressBar.stopAnimating(animated: true)
        }
        retryButton.isHidden = !loadFailed

        setNeedsLayout()

        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: spotlight.thumbnailPath,
            url: spotlight.thumbnailUrl
        ) {
            coverImageView.setArtworkImage(cached, animated: false)
        } else {
            coverImageView.image = nil
            coverImageView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: spotlight.thumbnailPath,
                url: spotlight.thumbnailUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.coverImageView.setArtworkImage(img, animated: true)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let spotlight = currentSpotlight else { return }
        let geo = Self.computeGeometry(
            totalWidth: max(320, contentView.bounds.width),
            spotlight: spotlight,
            displayHeadline: currentHeadline.isEmpty ? spotlight.parsedTitles.headline : currentHeadline,
            displaySubtitle: currentSubtitle,
            descriptionText: currentDescription,
            tags: currentTags,
            collectionCount: currentCollectionCount,
            isInterview: currentIsInterview,
            isLoading: currentIsLoading,
            loadFailed: currentLoadFailed,
            isPad: currentIsPad,
            topSafeInset: currentTopSafe
        )

        // Requirement #3: Constrain cover hero width on iPad with rounded bottom corners
        // (matching Figure 1 red box) and overlap green infoCard deeply into the cover!
        coverContainer.frame = geo.coverFrame
        if currentIsPad && geo.coverFrame.width < contentView.bounds.width - 4 {
            coverContainer.layer.cornerRadius = 26
            coverContainer.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        } else {
            coverContainer.layer.cornerRadius = 0
        }
        coverImageView.frame = coverContainer.bounds
        bottomFadeView.frame = CGRect(
            x: 0,
            y: max(0, coverContainer.bounds.height - 96),
            width: coverContainer.bounds.width,
            height: min(96, coverContainer.bounds.height)
        )

        infoCard.frame = geo.cardFrame
        badgeRow.frame = geo.badgeFrame
        headlineLabel.frame = geo.headlineFrame
        subtitleLabel.frame = geo.subtitleFrame
        introContainer.frame = geo.introContainerFrame
        introLabel.frame = geo.introLabelFrame
        tagsWrap.frame = geo.tagsFrame
        tagsWrap.layoutIfNeeded()
        countLabel.frame = geo.countFrame
        loadingProgressBar.frame = geo.loadingBarFrame
        retryButton.frame = geo.retryFrame
    }

    private struct HeaderGeometry {
        let coverFrame: CGRect
        let cardFrame: CGRect
        let badgeFrame: CGRect
        let headlineFrame: CGRect
        let subtitleFrame: CGRect
        let introContainerFrame: CGRect
        let introLabelFrame: CGRect
        let tagsFrame: CGRect
        let countFrame: CGRect
        let loadingBarFrame: CGRect
        let retryFrame: CGRect
        let totalHeight: CGFloat
    }

    private static func resolvedIntroText(
        spotlight: SpotlightItem,
        descriptionText: String,
        collectionCount: Int,
        isInterview: Bool,
        isLoading: Bool,
        loadFailed: Bool
    ) -> String {
        if !descriptionText.isEmpty {
            return descriptionText
        } else if isLoading {
            return "正在载入本期 Pixivision 导语与收录内容…"
        } else if loadFailed {
            return "本期文章内容暂时未能载入，可点击下方按钮重试或点击右上角浏览器图标查看原网页。"
        } else if isInterview {
            return "本期为 Pixivision 创作者深度专访（#\(spotlight.id)），下滑阅读完整访谈内容、创作过程与关联作品。"
        } else if collectionCount > 0 {
            return "本期为 Pixivision 亮点特辑合集（#\(spotlight.id)）。点击下方任意亮点卡片即可进入对应阅读界面。"
        } else {
            return "本期 Pixivision 精选插画特辑（#\(spotlight.id)）。点击任意作品即可进入全屏详情并左右翻阅。"
        }
    }

    private static func computeGeometry(
        totalWidth: CGFloat,
        spotlight: SpotlightItem,
        displayHeadline: String,
        displaySubtitle: String?,
        descriptionText: String,
        tags: [String],
        collectionCount: Int,
        isInterview: Bool,
        isLoading: Bool,
        loadFailed: Bool,
        isPad: Bool,
        topSafeInset: CGFloat
    ) -> HeaderGeometry {
        // Red Cover Hero: constrained width on iPad (wider than info card, leaving clean side margins like Fig 1).
        let cardMaxW: CGFloat = isPad ? 700 : 700
        let cardW = min(max(288, totalWidth - (isPad ? 88 : 32)), cardMaxW)
        let coverW: CGFloat = isPad ? min(totalWidth - 48, cardW + 132) : totalWidth
        let coverH: CGFloat = isPad ? 300 : 232
        let overlap: CGFloat = isPad ? 92 : 34
        let coverFrame = CGRect(
            x: floor((totalWidth - coverW) / 2),
            y: 0,
            width: coverW,
            height: coverH
        )

        let pad: CGFloat = isPad ? 22 : 16
        let innerW = cardW - pad * 2
        var y = pad

        let badgeFrame = CGRect(x: pad, y: y, width: innerW, height: 20)
        y = badgeFrame.maxY + 10

        let headlineText = displayHeadline.isEmpty ? spotlight.parsedTitles.headline : displayHeadline
        let headlineH = ceil((headlineText as NSString).boundingRect(
            with: CGSize(width: innerW, height: 600),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: UIFont.systemFont(ofSize: 22, weight: .bold)],
            context: nil
        ).height)
        let headlineFrame = CGRect(x: pad, y: y, width: innerW, height: max(26, headlineH))
        y = headlineFrame.maxY

        var subtitleFrame: CGRect = .zero
        if let sub = displaySubtitle, !sub.isEmpty {
            y += 5
            let subH = ceil((sub as NSString).boundingRect(
                with: CGSize(width: innerW, height: 300),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: UIFont.systemFont(ofSize: 15.5, weight: .semibold)],
                context: nil
            ).height)
            subtitleFrame = CGRect(x: pad, y: y, width: innerW, height: max(20, subH))
            y = subtitleFrame.maxY
        }

        y += 12
        let intro = resolvedIntroText(
            spotlight: spotlight,
            descriptionText: descriptionText,
            collectionCount: collectionCount,
            isInterview: isInterview,
            isLoading: isLoading,
            loadFailed: loadFailed
        )
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let introTextW = max(120, innerW - 24)
        let introTextH = ceil((intro as NSString).boundingRect(
            with: CGSize(width: introTextW, height: 2400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [
                .font: UIFont.systemFont(ofSize: 14.5, weight: .regular),
                .paragraphStyle: paragraph,
            ],
            context: nil
        ).height)
        let introLabelFrame = CGRect(x: 12, y: 12, width: introTextW, height: max(20, introTextH))
        let introContainerFrame = CGRect(x: pad, y: y, width: innerW, height: introLabelFrame.height + 24)
        y = introContainerFrame.maxY

        var tagsFrame: CGRect = .zero
        if !tags.isEmpty {
            y += 12
            let tagsH = SpotlightTagWrapView.measuredHeight(tags: tags, maxWidth: innerW)
            tagsFrame = CGRect(x: pad, y: y, width: innerW, height: tagsH)
            y = tagsFrame.maxY
        }

        y += 12
        let countFrame = CGRect(x: pad, y: y, width: innerW, height: 18)
        y = countFrame.maxY

        var loadingBarFrame: CGRect = .zero
        if isLoading {
            y += 10
            loadingBarFrame = CGRect(x: pad, y: y, width: innerW, height: 4)
            y = loadingBarFrame.maxY
        }

        var retryFrame: CGRect = .zero
        if loadFailed {
            y += 12
            let btnW: CGFloat = 176
            retryFrame = CGRect(x: floor((cardW - btnW) / 2), y: y, width: btnW, height: 36)
            y = retryFrame.maxY
        }

        let cardH = y + pad
        let cardFrame = CGRect(
            x: floor((totalWidth - cardW) / 2),
            y: coverFrame.maxY - overlap,
            width: cardW,
            height: cardH
        )
        return HeaderGeometry(
            coverFrame: coverFrame,
            cardFrame: cardFrame,
            badgeFrame: badgeFrame,
            headlineFrame: headlineFrame,
            subtitleFrame: subtitleFrame,
            introContainerFrame: introContainerFrame,
            introLabelFrame: introLabelFrame,
            tagsFrame: tagsFrame,
            countFrame: countFrame,
            loadingBarFrame: loadingBarFrame,
            retryFrame: retryFrame,
            totalHeight: cardFrame.maxY + 4
        )
    }

    static func exactHeight(
        totalWidth: CGFloat,
        spotlight: SpotlightItem,
        displayHeadline: String,
        displaySubtitle: String?,
        descriptionText: String,
        tags: [String],
        collectionCount: Int,
        isInterview: Bool = false,
        isLoading: Bool,
        loadFailed: Bool,
        isPad: Bool,
        topSafeInset: CGFloat
    ) -> CGFloat {
        computeGeometry(
            totalWidth: totalWidth,
            spotlight: spotlight,
            displayHeadline: displayHeadline,
            displaySubtitle: displaySubtitle,
            descriptionText: descriptionText,
            tags: tags,
            collectionCount: collectionCount,
            isInterview: isInterview,
            isLoading: isLoading,
            loadFailed: loadFailed,
            isPad: isPad,
            topSafeInset: topSafeInset
        ).totalHeight
    }
}

// MARK: - Collection Section Heading Cell

private final class SpotlightCollectionSectionHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightCollectionSectionHeaderCell"

    private let accentBar = UIView()
    private let titleLabel = UILabel()
    private var translationHandle: TranslationHandle?
    private var representedTitle: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear

        accentBar.backgroundColor = .systemIndigo
        accentBar.layer.cornerRadius = 2
        accentBar.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(accentBar)

        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            accentBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            accentBar.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            accentBar.widthAnchor.constraint(equalToConstant: 4),
            accentBar.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: accentBar.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        translationHandle?.cancel()
        translationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: titleLabel)
        representedTitle = nil
    }

    func configure(title: String) {
        representedTitle = title
        titleLabel.text = title
        translationHandle?.cancel()
        translationHandle = nil
        if !title.isEmpty && TranslationService.shared.canTranslate {
            let expected = title
            translationHandle = TranslationService.shared.translate(
                text: title,
                priority: .high,
                debounceMs: 120
            ) { [weak self] result in
                guard let self, self.representedTitle == expected else { return }
                if case .translated(let out, let fromCache) = result, out != title {
                    TranslationRevealAnimator.applyMagicSweep(to: self.titleLabel, newText: out, animated: !fromCache)
                }
            }
        }
    }
}

// MARK: - Collection Child Spotlight Card Cell

private final class SpotlightCollectionCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightCollectionCardCell"

    private let coverView = UIImageView()
    private let categoryPill = UILabel()
    private let metaLabel = UILabel()
    private let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))
    private let headlineLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let tagsLabel = UILabel()
    private var coverHeightConstraint: NSLayoutConstraint!
    private var imageToken: UUID?
    private var headlineTranslationHandle: TranslationHandle?
    private var subtitleTranslationHandle: TranslationHandle?
    private var representedId: Int?

    var transitionImageView: UIImageView { coverView }

    static func preferredHeight(
        forWidth width: CGFloat,
        entry: SpotlightArticleViewController.CollectionEntry
    ) -> CGFloat {
        let coverH = round(width * 0.54)
        let hasTags = !(entry.tags ?? []).isEmpty
        return coverH + (hasTags ? 122 : 102)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: headlineLabel)
        TranslationRevealAnimator.cancelAnimations(on: subtitleLabel)
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        representedId = nil
        coverView.image = nil
        coverView.alpha = 1
    }

    private func buildView() {
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.20).cgColor
        contentView.clipsToBounds = true

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = .tertiarySystemFill
        coverView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverView)

        categoryPill.font = .systemFont(ofSize: 10.5, weight: .semibold)
        categoryPill.textColor = .white
        categoryPill.backgroundColor = UIColor.black.withAlphaComponent(0.54)
        categoryPill.layer.cornerRadius = 9
        categoryPill.layer.cornerCurve = .continuous
        categoryPill.clipsToBounds = true
        categoryPill.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(categoryPill)

        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 1
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        chevronView.tintColor = .tertiaryLabel
        chevronView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(chevronView)

        headlineLabel.font = .systemFont(ofSize: 15, weight: .bold)
        headlineLabel.textColor = .label
        headlineLabel.numberOfLines = 2
        headlineLabel.lineBreakMode = .byTruncatingTail
        headlineLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(headlineLabel)

        subtitleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(subtitleLabel)

        tagsLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        tagsLabel.textColor = .systemBlue
        tagsLabel.numberOfLines = 1
        tagsLabel.lineBreakMode = .byTruncatingTail
        tagsLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(tagsLabel)

        coverHeightConstraint = coverView.heightAnchor.constraint(equalToConstant: 140)
        NSLayoutConstraint.activate([
            coverView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverHeightConstraint,

            categoryPill.topAnchor.constraint(equalTo: coverView.topAnchor, constant: 10),
            categoryPill.leadingAnchor.constraint(equalTo: coverView.leadingAnchor, constant: 10),
            categoryPill.heightAnchor.constraint(equalToConstant: 20),

            metaLabel.topAnchor.constraint(equalTo: coverView.bottomAnchor, constant: 10),
            metaLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -8),

            chevronView.centerYAnchor.constraint(equalTo: metaLabel.centerYAnchor),
            chevronView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),

            headlineLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 4),
            headlineLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            headlineLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),

            subtitleLabel.topAnchor.constraint(equalTo: headlineLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            subtitleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),

            tagsLabel.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 4),
            tagsLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            tagsLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let desiredH = round(bounds.width * 0.54)
        if abs(coverHeightConstraint.constant - desiredH) > 0.5 {
            coverHeightConstraint.constant = desiredH
        }
    }

    func configure(with entry: SpotlightArticleViewController.CollectionEntry) {
        representedId = entry.id
        let item = entry.asSpotlightItem()
        let parsed = item.parsedTitles

        let catText = (entry.subcategoryLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !catText.isEmpty {
            categoryPill.text = "  \(catText)  "
            categoryPill.isHidden = false
        } else {
            categoryPill.isHidden = true
        }

        let pub = (entry.publishDate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        metaLabel.text = pub.isEmpty ? "Pixivision · #\(entry.id)" : "\(pub) · #\(entry.id)"

        headlineLabel.text = parsed.headline
        subtitleLabel.text = parsed.subtitle
        subtitleLabel.isHidden = (parsed.subtitle ?? "").isEmpty

        let tags = (entry.tags ?? []).prefix(3)
        if tags.isEmpty {
            tagsLabel.text = nil
            tagsLabel.isHidden = true
        } else {
            tagsLabel.text = tags.map { "#\($0)" }.joined(separator: "  ")
            tagsLabel.isHidden = false
        }

        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        if TranslationService.shared.canTranslate {
            let expectedID = entry.id
            if !parsed.headline.isEmpty {
                headlineTranslationHandle = TranslationService.shared.translate(
                    text: parsed.headline,
                    priority: .high,
                    debounceMs: 160
                ) { [weak self] result in
                    guard let self, self.representedId == expectedID else { return }
                    if case .translated(let out, let fromCache) = result, out != parsed.headline {
                        TranslationRevealAnimator.applyMagicSweep(to: self.headlineLabel, newText: out, animated: !fromCache)
                    }
                }
            }
            if let sub = parsed.subtitle, !sub.isEmpty {
                subtitleTranslationHandle = TranslationService.shared.translate(
                    text: sub,
                    priority: .high,
                    debounceMs: 160
                ) { [weak self] result in
                    guard let self, self.representedId == expectedID else { return }
                    if case .translated(let out, let fromCache) = result, out != sub {
                        TranslationRevealAnimator.applyMagicSweep(to: self.subtitleLabel, newText: out, animated: !fromCache)
                    }
                }
            }
        }

        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: entry.thumbnailPath, url: entry.thumbnailUrl) {
            coverView.setArtworkImage(cached, animated: false)
        } else {
            coverView.image = nil
            coverView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: entry.thumbnailPath,
                url: entry.thumbnailUrl,
                priority: true
            ) { [weak self] img in
                guard let self, self.representedId == entry.id, let img else { return }
                self.coverView.setArtworkImage(img, animated: true)
            }
        }
    }
}

// MARK: - Wrapping Pixivision Tag Chips

private final class SpotlightTagWrapView: UIView {
    var onSelectTag: ((String) -> Void)?
    private var buttons: [UIButton] = []

    private static let chipFont = UIFont.systemFont(ofSize: 12.5, weight: .medium)
    private static let hSpacing: CGFloat = 8
    private static let vSpacing: CGFloat = 8

    func configure(tags: [String], displayMap: [String: String] = [:]) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        for tag in tags {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.filled()
            cfg.cornerStyle = .capsule
            cfg.baseBackgroundColor = .tertiarySystemFill
            cfg.baseForegroundColor = .systemBlue
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
            let display = displayMap[tag]?.trimmingCharacters(in: .whitespacesAndNewlines)
            cfg.title = "#\((display?.isEmpty == false) ? display! : tag)"
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = Self.chipFont
                return out
            }
            btn.configuration = cfg
            btn.addAction(UIAction { [weak self] _ in
                self?.onSelectTag?(tag)
            }, for: .touchUpInside)
            addSubview(btn)
            buttons.append(btn)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxW = bounds.width
        guard maxW > 0 else { return }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for btn in buttons {
            let size = btn.sizeThatFits(CGSize(width: maxW, height: 32))
            let w = min(ceil(size.width), maxW)
            let h = max(26, ceil(size.height))
            if x > 0 && x + w > maxW {
                x = 0
                y += rowH + Self.vSpacing
                rowH = 0
            }
            btn.frame = CGRect(x: x, y: y, width: w, height: h)
            x += w + Self.hSpacing
            rowH = max(rowH, h)
        }
    }

    static func measuredHeight(tags: [String], maxWidth: CGFloat) -> CGFloat {
        guard !tags.isEmpty, maxWidth > 0 else { return 0 }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        let chipH: CGFloat = 27
        for tag in tags {
            let text = "#\(tag)" as NSString
            let textW = ceil(text.size(withAttributes: [.font: chipFont]).width) + 24
            let w = min(textW, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowH + vSpacing
                rowH = 0
            }
            x += w + hSpacing
            rowH = max(rowH, chipH)
        }
        return y + rowH
    }
}

// MARK: - Editorial Work Card Cell

private final class SpotlightWorkCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightWorkCardCell"

    private let headerControl = UIControl()
    private let avatarView = UIImageView()
    private let workTitleLabel = UILabel()
    private let authorNameLabel = UILabel()
    private let chevronView = UIImageView(image: UIImage(systemName: "chevron.right"))
    private let artworkPlaceholder = UIView()
    private let artworkImageView = UIImageView()
    private let captionContainer = UIView()
    private let captionLabel = UILabel()
    private var artworkBottomConstraint: NSLayoutConstraint!
    private var placeholderBottomConstraint: NSLayoutConstraint!
    private var captionHeightConstraint: NSLayoutConstraint!

    private var artworkToken: UUID?
    private var avatarToken: UUID?
    private var titleTranslationHandle: TranslationHandle?
    private var representedId: Int?
    private var onTapAuthor: (() -> Void)?
    private var currentCaption: String?

    var transitionImageView: UIImageView { artworkImageView }

    private static let captionFont = UIFont.systemFont(ofSize: 13, weight: .regular)

    private static func captionBarHeight(forWidth width: CGFloat, caption: String?) -> CGFloat {
        guard let cap = caption?.trimmingCharacters(in: .whitespacesAndNewlines), !cap.isEmpty else {
            return 0
        }
        let textW = max(80, width - 28)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        let h = ceil((cap as NSString).boundingRect(
            with: CGSize(width: textW, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: captionFont, .paragraphStyle: p],
            context: nil
        ).height)
        return max(34, h + 18)
    }

    static func preferredHeight(
        forWidth width: CGFloat,
        aspectRatio: CGFloat,
        caption: String? = nil
    ) -> CGFloat {
        60 + (width * aspectRatio).rounded(.up) + captionBarHeight(forWidth: width, caption: caption)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: workTitleLabel)
        TranslationRevealAnimator.cancelAnimations(on: captionLabel)
        NativeArtworkImageLoader.shared.cancel(artworkToken)
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        artworkToken = nil
        avatarToken = nil
        representedId = nil
        onTapAuthor = nil
        currentCaption = nil
        artworkImageView.image = nil
        artworkImageView.alpha = 1
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        captionContainer.isHidden = true
        captionLabel.attributedText = nil
        captionHeightConstraint.constant = 0
        artworkBottomConstraint.constant = 0
        placeholderBottomConstraint.constant = 0
    }

    private func buildView() {
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.20).cgColor
        contentView.clipsToBounds = true

        headerControl.translatesAutoresizingMaskIntoConstraints = false
        headerControl.addTarget(self, action: #selector(handleAuthorTap), for: .touchUpInside)
        contentView.addSubview(headerControl)

        avatarView.contentMode = .scaleAspectFill
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.layer.cornerRadius = 18
        avatarView.clipsToBounds = true
        avatarView.isUserInteractionEnabled = false
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        workTitleLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
        workTitleLabel.textColor = .label
        workTitleLabel.numberOfLines = 1
        workTitleLabel.lineBreakMode = .byTruncatingTail
        workTitleLabel.isUserInteractionEnabled = false
        workTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        authorNameLabel.font = .systemFont(ofSize: 12, weight: .regular)
        authorNameLabel.textColor = .secondaryLabel
        authorNameLabel.numberOfLines = 1
        authorNameLabel.lineBreakMode = .byTruncatingTail
        authorNameLabel.isUserInteractionEnabled = false
        authorNameLabel.translatesAutoresizingMaskIntoConstraints = false

        chevronView.tintColor = .tertiaryLabel
        chevronView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        chevronView.isUserInteractionEnabled = false
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        headerControl.addSubview(avatarView)
        headerControl.addSubview(workTitleLabel)
        headerControl.addSubview(authorNameLabel)
        headerControl.addSubview(chevronView)

        artworkPlaceholder.backgroundColor = .tertiarySystemFill
        artworkPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkPlaceholder)

        artworkImageView.contentMode = .scaleAspectFill
        artworkImageView.clipsToBounds = true
        artworkImageView.backgroundColor = .clear
        artworkImageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkImageView)

        captionContainer.backgroundColor = .secondarySystemGroupedBackground
        captionContainer.isHidden = true
        captionContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(captionContainer)

        captionLabel.font = Self.captionFont
        captionLabel.textColor = .secondaryLabel
        captionLabel.numberOfLines = 0
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        captionContainer.addSubview(captionLabel)

        placeholderBottomConstraint = artworkPlaceholder.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        artworkBottomConstraint = artworkImageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        captionHeightConstraint = captionContainer.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            headerControl.topAnchor.constraint(equalTo: contentView.topAnchor),
            headerControl.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            headerControl.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            headerControl.heightAnchor.constraint(equalToConstant: 60),

            avatarView.leadingAnchor.constraint(equalTo: headerControl.leadingAnchor, constant: 12),
            avatarView.centerYAnchor.constraint(equalTo: headerControl.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 36),
            avatarView.heightAnchor.constraint(equalToConstant: 36),

            chevronView.trailingAnchor.constraint(equalTo: headerControl.trailingAnchor, constant: -12),
            chevronView.centerYAnchor.constraint(equalTo: headerControl.centerYAnchor),

            workTitleLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 10),
            workTitleLabel.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -8),
            workTitleLabel.topAnchor.constraint(equalTo: headerControl.topAnchor, constant: 11),

            authorNameLabel.leadingAnchor.constraint(equalTo: workTitleLabel.leadingAnchor),
            authorNameLabel.trailingAnchor.constraint(equalTo: workTitleLabel.trailingAnchor),
            authorNameLabel.topAnchor.constraint(equalTo: workTitleLabel.bottomAnchor, constant: 2),

            artworkPlaceholder.topAnchor.constraint(equalTo: headerControl.bottomAnchor),
            artworkPlaceholder.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkPlaceholder.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            placeholderBottomConstraint,

            artworkImageView.topAnchor.constraint(equalTo: headerControl.bottomAnchor),
            artworkImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkImageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            artworkBottomConstraint,

            captionContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            captionContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            captionContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            captionHeightConstraint,

            captionLabel.topAnchor.constraint(equalTo: captionContainer.topAnchor, constant: 9),
            captionLabel.leadingAnchor.constraint(equalTo: captionContainer.leadingAnchor, constant: 14),
            captionLabel.trailingAnchor.constraint(equalTo: captionContainer.trailingAnchor, constant: -14),
            captionLabel.bottomAnchor.constraint(lessThanOrEqualTo: captionContainer.bottomAnchor, constant: -8),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = Self.captionBarHeight(forWidth: max(120, contentView.bounds.width), caption: currentCaption)
        if abs(captionHeightConstraint.constant - h) > 0.5 {
            captionHeightConstraint.constant = h
            artworkBottomConstraint.constant = -h
            placeholderBottomConstraint.constant = -h
        }
    }

    @objc private func handleAuthorTap() {
        onTapAuthor?()
    }

    func updateCaption(_ caption: String?, animated: Bool) {
        let trimmed = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentCaption = (trimmed?.isEmpty == false) ? trimmed : nil
        guard let text = currentCaption else {
            captionContainer.isHidden = true
            captionLabel.attributedText = nil
            setNeedsLayout()
            return
        }
        captionContainer.isHidden = false
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.captionFont,
            .foregroundColor: UIColor.secondaryLabel,
            .paragraphStyle: p,
        ]
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: captionLabel, newText: text, animated: true)
        }
        captionLabel.attributedText = NSAttributedString(string: text, attributes: attrs)
        setNeedsLayout()
    }

    func configure(
        entry: SpotlightArticleViewController.WorkEntry,
        caption: String? = nil,
        onTapAuthor: @escaping () -> Void,
        onImageAspectResolved: @escaping (CGFloat) -> Void
    ) {
        representedId = entry.id
        self.onTapAuthor = onTapAuthor
        let rawTitle = entry.title.isEmpty ? "#\(entry.id)" : entry.title
        workTitleLabel.text = rawTitle
        authorNameLabel.text = entry.authorName
        updateCaption(caption, animated: false)

        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        if !entry.title.isEmpty && TranslationService.shared.canTranslate {
            let expectedID = entry.id
            titleTranslationHandle = TranslationService.shared.translate(
                text: entry.title,
                priority: .normal,
                debounceMs: 180
            ) { [weak self] result in
                guard let self, self.representedId == expectedID else { return }
                if case .translated(let out, let fromCache) = result, out != entry.title {
                    TranslationRevealAnimator.applyMagicSweep(to: self.workTitleLabel, newText: out, animated: !fromCache)
                }
            }
        }

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(path: entry.avatarPath, url: entry.avatarUrl) {
            avatarView.setArtworkImage(cachedAvatar, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(path: entry.avatarPath, url: entry.avatarUrl) { [weak self] img in
                guard let self, self.representedId == entry.id, let img else { return }
                self.avatarView.setArtworkImage(img, animated: true)
            }
        }

        NativeArtworkImageLoader.shared.cancel(artworkToken)
        artworkToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: entry.imagePath, url: entry.imageUrl) {
            artworkImageView.setArtworkImage(cached, animated: false)
            if cached.size.width > 0 {
                onImageAspectResolved(cached.size.height / cached.size.width)
            }
        } else {
            artworkImageView.image = nil
            artworkImageView.alpha = 0
            artworkToken = NativeArtworkImageLoader.shared.loadImage(
                path: entry.imagePath,
                url: entry.imageUrl,
                priority: true
            ) { [weak self] img in
                guard let self, self.representedId == entry.id, let img else { return }
                self.artworkImageView.setArtworkImage(img, animated: true)
                if img.size.width > 0 {
                    onImageAspectResolved(img.size.height / img.size.width)
                }
            }
        }
    }
}

// MARK: - Editorial Interview Cells

private final class InterviewLinkPillWrapView: UIView {
    private var buttons: [UIButton] = []
    private static let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
    private static let hSpacing: CGFloat = 8
    private static let vSpacing: CGFloat = 8

    struct ActionChip {
        let title: String
        let symbol: String
        let isPrimary: Bool
        let handler: () -> Void
    }

    func configure(chips: [ActionChip]) {
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        for chip in chips {
            let btn = UIButton(type: .system)
            var cfg = chip.isPrimary ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
            cfg.cornerStyle = .capsule
            cfg.baseBackgroundColor = chip.isPrimary ? .systemBlue : .tertiarySystemFill
            cfg.baseForegroundColor = chip.isPrimary ? .white : .label
            cfg.image = UIImage(
                systemName: chip.symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            )
            cfg.imagePadding = 5
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            cfg.title = chip.title
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = Self.font
                return out
            }
            btn.configuration = cfg
            let action = chip.handler
            btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
            addSubview(btn)
            buttons.append(btn)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxW = bounds.width
        guard maxW > 0 else { return }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        for btn in buttons {
            let size = btn.sizeThatFits(CGSize(width: maxW, height: 34))
            let w = min(ceil(size.width), maxW)
            let h = max(30, ceil(size.height))
            if x > 0 && x + w > maxW {
                x = 0
                y += rowH + Self.vSpacing
                rowH = 0
            }
            btn.frame = CGRect(x: x, y: y, width: w, height: h)
            x += w + Self.hSpacing
            rowH = max(rowH, h)
        }
    }

    static func measuredHeight(titles: [String], maxWidth: CGFloat) -> CGFloat {
        guard !titles.isEmpty, maxWidth > 0 else { return 0 }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        let chipH: CGFloat = 31
        for title in titles {
            let textW = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 44
            let w = min(textW, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowH + vSpacing
                rowH = 0
            }
            x += w + hSpacing
            rowH = max(rowH, chipH)
        }
        return y + rowH
    }
}

private final class InterviewProfileCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewProfileCell"

    private let portraitView = UIImageView()
    private let badgeLabel = UILabel()
    private let nameLabel = UILabel()
    private let bioLabel = UILabel()
    private let linksWrap = InterviewLinkPillWrapView()

    private var avatarToken: UUID?
    private var currentBlock: SpotlightArticleViewController.InterviewBlock?
    private var currentBio: String = ""

    private static let bioFont = UIFont.systemFont(ofSize: 14.5, weight: .regular)
    private static let nameFont = UIFont.systemFont(ofSize: 19, weight: .bold)

    private static func externalLinks(for block: SpotlightArticleViewController.InterviewBlock) -> [SpotlightArticleViewController.InterviewLink] {
        let uid = block.userId ?? 0
        return (block.links ?? []).filter { link in
            if uid > 0 && link.url.contains("/users/\(uid)") {
                return false
            }
            return !link.url.isEmpty
        }
    }

    private static func chipTitles(for block: SpotlightArticleViewController.InterviewBlock) -> [String] {
        var titles: [String] = []
        if (block.userId ?? 0) > 0 {
            titles.append("Pixiv 主页")
        }
        for link in externalLinks(for: block) {
            titles.append(link.label.isEmpty ? "外部链接" : link.label)
        }
        return titles
    }

    static func exactHeight(
        forWidth width: CGFloat,
        block: SpotlightArticleViewController.InterviewBlock,
        displayBio: String
    ) -> CGFloat {
        let pad: CGFloat = 18
        let innerW = max(120, width - pad * 2)
        var y: CGFloat = pad + 72 // Portrait + name header row
        let bioText = displayBio.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bioText.isEmpty {
            y += 14
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5
            let bioH = ceil((bioText as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: bioFont, .paragraphStyle: p],
                context: nil
            ).height)
            y += bioH
        }
        let titles = chipTitles(for: block)
        if !titles.isEmpty {
            y += 14
            y += InterviewLinkPillWrapView.measuredHeight(titles: titles, maxWidth: innerW)
        }
        return y + pad + 2
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 20
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.22).cgColor
        contentView.clipsToBounds = true

        portraitView.contentMode = .scaleAspectFill
        portraitView.backgroundColor = .tertiarySystemFill
        portraitView.tintColor = .tertiaryLabel
        portraitView.image = UIImage(systemName: "person.crop.square.fill")
        portraitView.layer.cornerRadius = 16
        portraitView.layer.cornerCurve = .continuous
        portraitView.layer.borderWidth = 0.5
        portraitView.layer.borderColor = UIColor.separator.withAlphaComponent(0.25).cgColor
        portraitView.clipsToBounds = true
        contentView.addSubview(portraitView)

        badgeLabel.text = "受访创作者"
        badgeLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        badgeLabel.textColor = .systemTeal
        contentView.addSubview(badgeLabel)

        nameLabel.font = Self.nameFont
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 2
        contentView.addSubview(nameLabel)

        bioLabel.font = Self.bioFont
        bioLabel.textColor = .secondaryLabel
        bioLabel.numberOfLines = 0
        contentView.addSubview(bioLabel)

        contentView.addSubview(linksWrap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        TranslationRevealAnimator.cancelAnimations(on: bioLabel)
        portraitView.image = UIImage(systemName: "person.crop.square.fill")
        currentBlock = nil
        currentBio = ""
    }

    func updateBio(_ bio: String, animated: Bool) {
        currentBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentBio.isEmpty {
            bioLabel.attributedText = nil
            bioLabel.isHidden = true
        } else {
            bioLabel.isHidden = false
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5
            let attrs: [NSAttributedString.Key: Any] = [
                .font: Self.bioFont,
                .foregroundColor: UIColor.secondaryLabel,
                .paragraphStyle: p,
            ]
            if animated && !UIAccessibility.isReduceMotionEnabled {
                TranslationRevealAnimator.applyMagicSweep(to: bioLabel, newText: currentBio, animated: true)
            }
            bioLabel.attributedText = NSAttributedString(string: currentBio, attributes: attrs)
        }
        setNeedsLayout()
    }

    func configure(
        block: SpotlightArticleViewController.InterviewBlock,
        displayBio: String,
        onTapPixivAuthor: @escaping (Int, String) -> Void,
        onTapLink: @escaping (SpotlightArticleViewController.InterviewLink) -> Void
    ) {
        currentBlock = block
        let artistName = (block.speakerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        nameLabel.text = artistName.isEmpty ? "Pixiv 创作者" : artistName
        updateBio(displayBio, animated: false)

        var chips: [InterviewLinkPillWrapView.ActionChip] = []
        if let uid = block.userId, uid > 0 {
            let resolvedName = artistName.isEmpty ? "#\(uid)" : artistName
            chips.append(.init(
                title: "Pixiv 主页",
                symbol: "person.crop.circle.fill",
                isPrimary: true,
                handler: { onTapPixivAuthor(uid, resolvedName) }
            ))
        }
        for link in Self.externalLinks(for: block) {
            chips.append(.init(
                title: link.label.isEmpty ? "外部链接" : link.label,
                symbol: "arrow.up.right",
                isPrimary: false,
                handler: { onTapLink(link) }
            ))
        }
        linksWrap.configure(chips: chips)
        linksWrap.isHidden = chips.isEmpty

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: block.avatarPath, url: block.avatarUrl) {
            portraitView.setArtworkImage(cached, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: block.avatarPath,
                url: block.avatarUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.portraitView.setArtworkImage(img, animated: true)
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 18
        let innerW = max(120, contentView.bounds.width - pad * 2)
        portraitView.frame = CGRect(x: pad, y: pad, width: 72, height: 72)

        let textX = portraitView.frame.maxX + 14
        let textW = max(80, contentView.bounds.width - pad - textX)
        badgeLabel.frame = CGRect(x: textX, y: pad + 10, width: textW, height: 16)
        let nameH = min(46, ceil(nameLabel.sizeThatFits(CGSize(width: textW, height: 60)).height))
        nameLabel.frame = CGRect(x: textX, y: badgeLabel.frame.maxY + 4, width: textW, height: max(24, nameH))

        var y = portraitView.frame.maxY
        if !currentBio.isEmpty {
            y += 14
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5
            let bioH = ceil((currentBio as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: Self.bioFont, .paragraphStyle: p],
                context: nil
            ).height)
            bioLabel.frame = CGRect(x: pad, y: y, width: innerW, height: bioH)
            y = bioLabel.frame.maxY
        }
        if !linksWrap.isHidden, let block = currentBlock {
            y += 14
            let linksH = InterviewLinkPillWrapView.measuredHeight(
                titles: Self.chipTitles(for: block),
                maxWidth: innerW
            )
            linksWrap.frame = CGRect(x: pad, y: y, width: innerW, height: linksH)
            linksWrap.layoutIfNeeded()
        }
    }
}

private final class InterviewHeadingCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewHeadingCell"

    private let accentBar = UIView()
    private let titleLabel = UILabel()
    private var isSubheading = false

    private static let headingFont = UIFont.systemFont(ofSize: 19, weight: .bold)
    private static let subheadingFont = UIFont.systemFont(ofSize: 16, weight: .semibold)

    static func exactHeight(forWidth width: CGFloat, title: String, isSubheading: Bool) -> CGFloat {
        let font = isSubheading ? subheadingFont : headingFont
        let topPad: CGFloat = isSubheading ? 8 : 16
        let bottomPad: CGFloat = isSubheading ? 2 : 4
        let innerW = max(100, width - 18)
        let h = ceil((title as NSString).boundingRect(
            with: CGSize(width: innerW, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).height)
        return topPad + max(22, h) + bottomPad
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        accentBar.layer.cornerRadius = 2
        contentView.addSubview(accentBar)

        titleLabel.numberOfLines = 0
        contentView.addSubview(titleLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: titleLabel)
    }

    func updateTitle(_ title: String, animated: Bool) {
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: titleLabel, newText: title, animated: true)
        } else {
            titleLabel.text = title
        }
        setNeedsLayout()
    }

    func configure(title: String, isSubheading: Bool) {
        self.isSubheading = isSubheading
        accentBar.backgroundColor = isSubheading ? .systemTeal : .systemBlue
        titleLabel.font = isSubheading ? Self.subheadingFont : Self.headingFont
        titleLabel.textColor = isSubheading ? .secondaryLabel : .label
        titleLabel.text = title
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let topPad: CGFloat = isSubheading ? 8 : 16
        let bottomPad: CGFloat = isSubheading ? 2 : 4
        let barW: CGFloat = isSubheading ? 3 : 4
        let textX: CGFloat = barW + 10
        let textW = max(100, contentView.bounds.width - textX - 2)
        let textH = max(22, contentView.bounds.height - topPad - bottomPad)
        titleLabel.frame = CGRect(x: textX, y: topPad, width: textW, height: textH)
        let barH = min(isSubheading ? 16 : 22, textH)
        accentBar.frame = CGRect(x: 2, y: topPad + 2, width: barW, height: barH)
    }
}

private final class InterviewParagraphCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewParagraphCell"

    private let bodyLabel = UILabel()
    private let linksWrap = InterviewLinkPillWrapView()
    private var currentText = ""
    private var currentLinks: [SpotlightArticleViewController.InterviewLink] = []

    private static let bodyFont = UIFont.systemFont(ofSize: 15, weight: .regular)

    static func exactHeight(
        forWidth width: CGFloat,
        text: String,
        links: [SpotlightArticleViewController.InterviewLink]
    ) -> CGFloat {
        let pad: CGFloat = 16
        let innerW = max(100, width - pad * 2)
        var y = pad
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5.5
            let h = ceil((trimmed as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: bodyFont, .paragraphStyle: p],
                context: nil
            ).height)
            y += max(20, h)
        }
        if !links.isEmpty {
            if !trimmed.isEmpty { y += 12 }
            let titles = links.map { $0.label.isEmpty ? "查看链接" : $0.label }
            y += InterviewLinkPillWrapView.measuredHeight(titles: titles, maxWidth: innerW)
        }
        return y + pad + 2
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor

        bodyLabel.font = Self.bodyFont
        bodyLabel.textColor = .label
        bodyLabel.numberOfLines = 0
        contentView.addSubview(bodyLabel)
        contentView.addSubview(linksWrap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: bodyLabel)
        currentText = ""
        currentLinks = []
    }

    func updateText(_ text: String, animated: Bool) {
        currentText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentText.isEmpty {
            bodyLabel.attributedText = nil
            bodyLabel.isHidden = true
        } else {
            bodyLabel.isHidden = false
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5.5
            let attrs: [NSAttributedString.Key: Any] = [
                .font: Self.bodyFont,
                .foregroundColor: UIColor.label,
                .paragraphStyle: p,
            ]
            if animated && !UIAccessibility.isReduceMotionEnabled {
                TranslationRevealAnimator.applyMagicSweep(to: bodyLabel, newText: currentText, animated: true)
            }
            bodyLabel.attributedText = NSAttributedString(string: currentText, attributes: attrs)
        }
        setNeedsLayout()
    }

    func configure(
        text: String,
        links: [SpotlightArticleViewController.InterviewLink],
        onTapLink: @escaping (SpotlightArticleViewController.InterviewLink) -> Void
    ) {
        currentLinks = links
        updateText(text, animated: false)
        let chips: [InterviewLinkPillWrapView.ActionChip] = links.map { link in
            let isPixivUser = link.url.contains("/users/")
            return .init(
                title: link.label.isEmpty ? "查看链接" : link.label,
                symbol: isPixivUser ? "person.crop.circle.fill" : "arrow.up.right",
                isPrimary: isPixivUser,
                handler: { onTapLink(link) }
            )
        }
        linksWrap.configure(chips: chips)
        linksWrap.isHidden = chips.isEmpty
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 16
        let innerW = max(100, contentView.bounds.width - pad * 2)
        var y = pad
        if !currentText.isEmpty {
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 5.5
            let h = ceil((currentText as NSString).boundingRect(
                with: CGSize(width: innerW, height: 3200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: Self.bodyFont, .paragraphStyle: p],
                context: nil
            ).height)
            bodyLabel.frame = CGRect(x: pad, y: y, width: innerW, height: max(20, h))
            y = bodyLabel.frame.maxY
        }
        if !currentLinks.isEmpty {
            if !currentText.isEmpty { y += 12 }
            let titles = currentLinks.map { $0.label.isEmpty ? "查看链接" : $0.label }
            let lh = InterviewLinkPillWrapView.measuredHeight(titles: titles, maxWidth: innerW)
            linksWrap.frame = CGRect(x: pad, y: y, width: innerW, height: lh)
            linksWrap.layoutIfNeeded()
        }
    }
}

private final class InterviewQuestionCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewQuestionCell"

    private let accentBar = UIView()
    private let qBadge = UILabel()
    private let questionLabel = UILabel()
    private var currentText = ""

    private static let font = UIFont.systemFont(ofSize: 15.5, weight: .semibold)
    private static let tintFill = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemBlue.withAlphaComponent(0.16)
            : UIColor.systemBlue.withAlphaComponent(0.08)
    }

    static func exactHeight(forWidth width: CGFloat, text: String) -> CGFloat {
        let textW = max(100, width - 54 - 16)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4.5
        let h = ceil((text as NSString).boundingRect(
            with: CGSize(width: textW, height: 1200),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: p],
            context: nil
        ).height)
        return max(48, h + 28)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = Self.tintFill
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true

        accentBar.backgroundColor = .systemBlue
        contentView.addSubview(accentBar)

        qBadge.text = "Q"
        qBadge.font = .systemFont(ofSize: 12, weight: .heavy)
        qBadge.textAlignment = .center
        qBadge.textColor = .white
        qBadge.backgroundColor = .systemBlue
        qBadge.layer.cornerRadius = 11
        qBadge.clipsToBounds = true
        contentView.addSubview(qBadge)

        questionLabel.font = Self.font
        questionLabel.textColor = .label
        questionLabel.numberOfLines = 0
        contentView.addSubview(questionLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: questionLabel)
        currentText = ""
    }

    func updateText(_ text: String, animated: Bool) {
        currentText = text
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4.5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.font,
            .foregroundColor: UIColor.label,
            .paragraphStyle: p,
        ]
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: questionLabel, newText: text, animated: true)
        }
        questionLabel.attributedText = NSAttributedString(string: text, attributes: attrs)
        setNeedsLayout()
    }

    func configure(text: String) {
        updateText(text, animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        accentBar.frame = CGRect(x: 0, y: 0, width: 4, height: contentView.bounds.height)
        qBadge.frame = CGRect(x: 16, y: 14, width: 22, height: 22)
        let textX: CGFloat = 50
        let textW = max(100, contentView.bounds.width - textX - 16)
        questionLabel.frame = CGRect(x: textX, y: 14, width: textW, height: max(20, contentView.bounds.height - 28))
    }
}

private final class InterviewAnswerCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewAnswerCell"

    private let avatarView = UIImageView()
    private let speakerLabel = UILabel()
    private let answerLabel = UILabel()
    private var avatarToken: UUID?
    private var currentSpeaker: String?
    private var currentText = ""

    private static let bodyFont = UIFont.systemFont(ofSize: 15, weight: .regular)

    static func exactHeight(forWidth width: CGFloat, speakerName: String?, text: String) -> CGFloat {
        let pad: CGFloat = 16
        let hasSpeaker = !(speakerName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let textX: CGFloat = pad + 40 + 12
        let textW = max(100, width - textX - pad)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 6
        let bodyH = ceil((text as NSString).boundingRect(
            with: CGSize(width: textW, height: 5000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: bodyFont, .paragraphStyle: p],
            context: nil
        ).height)
        let contentH = (hasSpeaker ? 22 : 0) + bodyH
        return pad + max(42, contentH) + pad + 2
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor

        avatarView.contentMode = .scaleAspectFill
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.layer.cornerRadius = 20
        avatarView.clipsToBounds = true
        contentView.addSubview(avatarView)

        speakerLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        speakerLabel.textColor = .secondaryLabel
        speakerLabel.numberOfLines = 1
        contentView.addSubview(speakerLabel)

        answerLabel.font = Self.bodyFont
        answerLabel.textColor = .label
        answerLabel.numberOfLines = 0
        contentView.addSubview(answerLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        TranslationRevealAnimator.cancelAnimations(on: answerLabel)
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        currentSpeaker = nil
        currentText = ""
    }

    func updateText(_ text: String, animated: Bool) {
        currentText = text
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 6
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.bodyFont,
            .foregroundColor: UIColor.label,
            .paragraphStyle: p,
        ]
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: answerLabel, newText: text, animated: true)
        }
        answerLabel.attributedText = NSAttributedString(string: text, attributes: attrs)
        setNeedsLayout()
    }

    func configure(
        speakerName: String?,
        avatarPath: String?,
        avatarUrl: String?,
        text: String
    ) {
        let cleanedSpeaker = speakerName?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentSpeaker = (cleanedSpeaker?.isEmpty == false) ? cleanedSpeaker : nil
        speakerLabel.text = currentSpeaker
        speakerLabel.isHidden = currentSpeaker == nil
        updateText(text, animated: false)

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: avatarPath, url: avatarUrl) {
            avatarView.setArtworkImage(cached, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: avatarPath,
                url: avatarUrl
            ) { [weak self] img in
                guard let self, let img else { return }
                self.avatarView.setArtworkImage(img, animated: true)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 16
        avatarView.frame = CGRect(x: pad, y: pad, width: 40, height: 40)
        let textX = avatarView.frame.maxX + 12
        let textW = max(100, contentView.bounds.width - textX - pad)
        var y = pad
        if currentSpeaker != nil {
            speakerLabel.frame = CGRect(x: textX, y: y, width: textW, height: 18)
            y = speakerLabel.frame.maxY + 4
        }
        answerLabel.frame = CGRect(x: textX, y: y, width: textW, height: max(20, contentView.bounds.height - y - pad))
    }
}

private final class InterviewImageCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewImageCell"

    private let imagePlaceholder = UIView()
    private let photoView = UIImageView()
    private let captionContainer = UIView()
    private let captionLabel = UILabel()
    private var imageToken: UUID?
    private var currentCaption: String?

    var transitionImageView: UIImageView { photoView }

    private static let captionFont = UIFont.systemFont(ofSize: 13, weight: .regular)

    private static func captionHeight(forWidth width: CGFloat, caption: String?) -> CGFloat {
        guard let cap = caption?.trimmingCharacters(in: .whitespacesAndNewlines), !cap.isEmpty else {
            return 0
        }
        let textW = max(80, width - 28)
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        let h = ceil((cap as NSString).boundingRect(
            with: CGSize(width: textW, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: captionFont, .paragraphStyle: p],
            context: nil
        ).height)
        return max(34, h + 18)
    }

    static func exactHeight(forWidth width: CGFloat, aspectRatio: CGFloat, caption: String?) -> CGFloat {
        (width * aspectRatio).rounded(.up) + captionHeight(forWidth: width, caption: caption)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.20).cgColor
        contentView.clipsToBounds = true

        imagePlaceholder.backgroundColor = .tertiarySystemFill
        contentView.addSubview(imagePlaceholder)

        photoView.contentMode = .scaleAspectFit
        photoView.clipsToBounds = true
        photoView.backgroundColor = .clear
        contentView.addSubview(photoView)

        captionContainer.backgroundColor = .secondarySystemGroupedBackground
        captionContainer.isHidden = true
        contentView.addSubview(captionContainer)

        captionLabel.font = Self.captionFont
        captionLabel.textColor = .secondaryLabel
        captionLabel.numberOfLines = 0
        captionContainer.addSubview(captionLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        TranslationRevealAnimator.cancelAnimations(on: captionLabel)
        photoView.image = nil
        photoView.alpha = 1
        currentCaption = nil
        captionContainer.isHidden = true
        captionLabel.attributedText = nil
    }

    func updateCaption(_ caption: String?, animated: Bool) {
        let trimmed = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        currentCaption = (trimmed?.isEmpty == false) ? trimmed : nil
        guard let text = currentCaption else {
            captionContainer.isHidden = true
            captionLabel.attributedText = nil
            setNeedsLayout()
            return
        }
        captionContainer.isHidden = false
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.captionFont,
            .foregroundColor: UIColor.secondaryLabel,
            .paragraphStyle: p,
        ]
        if animated && !UIAccessibility.isReduceMotionEnabled {
            TranslationRevealAnimator.applyMagicSweep(to: captionLabel, newText: text, animated: true)
        }
        captionLabel.attributedText = NSAttributedString(string: text, attributes: attrs)
        setNeedsLayout()
    }

    func configure(
        imagePath: String?,
        imageUrl: String?,
        caption: String?,
        onImageAspectResolved: @escaping (CGFloat) -> Void
    ) {
        updateCaption(caption, animated: false)
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: imagePath, url: imageUrl) {
            photoView.setArtworkImage(cached, animated: false)
            if cached.size.width > 0 {
                onImageAspectResolved(cached.size.height / cached.size.width)
            }
        } else {
            photoView.image = nil
            photoView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: imagePath,
                url: imageUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.photoView.setArtworkImage(img, animated: true)
                if img.size.width > 0 {
                    onImageAspectResolved(img.size.height / img.size.width)
                }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        let capH = Self.captionHeight(forWidth: max(120, w), caption: currentCaption)
        let imgH = max(40, contentView.bounds.height - capH)
        imagePlaceholder.frame = CGRect(x: 0, y: 0, width: w, height: imgH)
        photoView.frame = imagePlaceholder.frame
        if capH > 0 {
            captionContainer.frame = CGRect(x: 0, y: imgH, width: w, height: capH)
            captionLabel.frame = CGRect(x: 14, y: 9, width: max(80, w - 28), height: max(16, capH - 18))
        }
    }
}

private final class InterviewMovieCell: UICollectionViewCell {
    static let reuseIdentifier = "InterviewMovieCell"

    private let thumbView = UIImageView()
    private let scrimView = UIView()
    private let playGlassView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let playIcon = UIImageView(image: UIImage(systemName: "play.fill"))
    private let badgeView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let badgeLabel = UILabel()
    private var imageToken: UUID?

    static func exactHeight(forWidth width: CGFloat, caption: String?) -> CGFloat {
        round(width * 9.0 / 16.0)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .tertiarySystemFill
        contentView.layer.cornerRadius = 18
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.20).cgColor
        contentView.clipsToBounds = true

        thumbView.contentMode = .scaleAspectFill
        thumbView.clipsToBounds = true
        thumbView.backgroundColor = .black
        contentView.addSubview(thumbView)

        scrimView.backgroundColor = UIColor.black.withAlphaComponent(0.24)
        scrimView.isUserInteractionEnabled = false
        contentView.addSubview(scrimView)

        playGlassView.layer.cornerRadius = 30
        playGlassView.clipsToBounds = true
        playGlassView.isUserInteractionEnabled = false
        contentView.addSubview(playGlassView)

        playIcon.tintColor = .white
        playIcon.contentMode = .scaleAspectFit
        playIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .bold)
        playGlassView.contentView.addSubview(playIcon)

        badgeView.layer.cornerRadius = 13
        badgeView.clipsToBounds = true
        badgeView.isUserInteractionEnabled = false
        contentView.addSubview(badgeView)

        badgeLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        badgeLabel.textColor = .white
        badgeView.contentView.addSubview(badgeLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        thumbView.image = nil
        thumbView.alpha = 1
    }

    func configure(
        title: String,
        thumbnailPath: String?,
        thumbnailUrl: String?,
        caption: String?
    ) {
        let labelText = (caption?.isEmpty == false) ? caption! : "\(title) · 点击播放 ↗"
        badgeLabel.text = "  \(labelText)  "

        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: thumbnailPath, url: thumbnailUrl) {
            thumbView.setArtworkImage(cached, animated: false)
        } else {
            thumbView.image = nil
            thumbView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: thumbnailPath,
                url: thumbnailUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.thumbView.setArtworkImage(img, animated: true)
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        thumbView.frame = contentView.bounds
        scrimView.frame = contentView.bounds

        playGlassView.frame = CGRect(
            x: floor((contentView.bounds.width - 60) / 2),
            y: floor((contentView.bounds.height - 60) / 2),
            width: 60,
            height: 60
        )
        playIcon.frame = CGRect(x: 19, y: 17, width: 24, height: 26)

        let badgeSize = badgeLabel.sizeThatFits(CGSize(width: contentView.bounds.width - 28, height: 26))
        let bw = min(contentView.bounds.width - 24, ceil(badgeSize.width) + 8)
        badgeView.frame = CGRect(x: 12, y: contentView.bounds.height - 38, width: bw, height: 26)
        badgeLabel.frame = badgeView.bounds
    }
}

// MARK: - Native Pixivision Issue List ("更多" from Home Spotlight)

final class SpotlightListViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout {

    private struct ListPayload: Decodable {
        let nextUrl: String?
        let articles: [SpotlightItem]?
    }

    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    private let refreshControl = UIRefreshControl()

    private var articles: [SpotlightItem] = []
    private var nextUrl: String?
    private var isLoadingMore = false

    init(initialArticles: [SpotlightItem], messenger: FlutterBinaryMessenger) {
        self.articles = initialArticles
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "亮点特辑"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "xmark"),
            primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
        )

        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        flowLayout.minimumLineSpacing = isPad ? 14 : 12
        flowLayout.minimumInteritemSpacing = isPad ? 14 : 10

        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            SpotlightListCardCell.self,
            forCellWithReuseIdentifier: SpotlightListCardCell.reuseIdentifier
        )
        refreshControl.addTarget(self, action: #selector(reloadList), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

        reloadList()
    }

    @objc private func reloadList() {
        channel.invokeMethod("fetchSpotlightList", arguments: nil) { [weak self] raw in
            guard let self else { return }
            self.refreshControl.endRefreshing()
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let payload = try? JSONDecoder().decode(ListPayload.self, from: data) else {
                return
            }
            self.nextUrl = payload.nextUrl
            if let list = payload.articles, !list.isEmpty {
                self.articles = list
                self.collectionView.reloadData()
            }
        }
    }

    private func loadMoreIfNeeded() {
        guard !isLoadingMore, let next = nextUrl, !next.isEmpty else { return }
        isLoadingMore = true
        channel.invokeMethod("fetchSpotlightList", arguments: next) { [weak self] raw in
            guard let self else { return }
            self.isLoadingMore = false
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let payload = try? JSONDecoder().decode(ListPayload.self, from: data) else {
                return
            }
            self.nextUrl = payload.nextUrl
            if let more = payload.articles, !more.isEmpty {
                self.articles.append(contentsOf: more)
                self.collectionView.reloadData()
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        articles.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: SpotlightListCardCell.reuseIdentifier,
            for: indexPath
        ) as! SpotlightListCardCell
        cell.configure(with: articles[indexPath.item])
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if indexPath.item >= max(0, articles.count - 4) {
            loadMoreIfNeeded()
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        insetForSectionAt section: Int
    ) -> UIEdgeInsets {
        let hPad: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 16 : 12
        return UIEdgeInsets(top: 12, left: hPad, bottom: 28, right: hPad)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let hPad: CGFloat = isPad ? 16 : 12
        let gap: CGFloat = isPad ? 14 : 10
        // Requirement #6: This popup ALWAYS displays 2 columns!
        let cols: CGFloat = 2
        let totalW = max(260, collectionView.bounds.width - hPad * 2)
        let w = floor((totalW - (cols - 1) * gap) / cols)
        let coverH = round(w * 0.56)
        let textAreaH: CGFloat = isPad ? 92 : 96
        return CGSize(width: w, height: coverH + textAreaH)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard articles.indices.contains(indexPath.item) else { return }
        let article = articles[indexPath.item]
        let reader = SpotlightArticleViewController(spotlight: article, messenger: messenger)
        reader.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
        reader.preferredTransition = .zoom(options: options) { [weak collectionView] _ in
            (collectionView?.cellForItem(at: indexPath) as? SpotlightListCardCell)?.transitionImageView
        }
        present(reader, animated: true)
    }
}

private final class SpotlightListCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightListCardCell"

    private let coverView = UIImageView()
    private let metaLabel = UILabel()
    private let headlineLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var coverHeightConstraint: NSLayoutConstraint!
    private var token: UUID?
    private var representedId: Int?

    var transitionImageView: UIImageView { coverView }

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = 16
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor
        contentView.clipsToBounds = true

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = .tertiarySystemFill
        coverView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(coverView)

        metaLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        metaLabel.textColor = .systemBlue
        metaLabel.numberOfLines = 1
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        headlineLabel.font = .systemFont(ofSize: 14.5, weight: .bold)
        headlineLabel.textColor = .label
        headlineLabel.numberOfLines = 2
        headlineLabel.lineBreakMode = .byTruncatingTail
        headlineLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(headlineLabel)

        subtitleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(subtitleLabel)

        coverHeightConstraint = coverView.heightAnchor.constraint(equalToConstant: 120)
        NSLayoutConstraint.activate([
            coverView.topAnchor.constraint(equalTo: contentView.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            coverHeightConstraint,

            metaLabel.topAnchor.constraint(equalTo: coverView.bottomAnchor, constant: 8),
            metaLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 11),
            metaLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -11),

            headlineLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 3),
            headlineLabel.leadingAnchor.constraint(equalTo: metaLabel.leadingAnchor),
            headlineLabel.trailingAnchor.constraint(equalTo: metaLabel.trailingAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: headlineLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: metaLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: metaLabel.trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = round(contentView.bounds.width * 0.56)
        if abs(coverHeightConstraint.constant - h) > 0.5 {
            coverHeightConstraint.constant = h
        }
    }

    private var headlineTranslationHandle: TranslationHandle?
    private var subtitleTranslationHandle: TranslationHandle?

    override func prepareForReuse() {
        super.prepareForReuse()
        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: headlineLabel)
        TranslationRevealAnimator.cancelAnimations(on: subtitleLabel)
        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        representedId = nil
        coverView.image = nil
        coverView.alpha = 1
        headlineLabel.text = nil
        subtitleLabel.text = nil
        subtitleLabel.isHidden = true
    }

    func configure(with item: SpotlightItem) {
        representedId = item.id
        let cat = [item.subcategoryLabel, item.category]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "PIXIVISION"
        let pub = item.publishDate ?? ""
        metaLabel.text = pub.isEmpty ? cat : "\(cat) · \(pub)"

        // Requirement #1: Cleanly split headline (`小心大灰狼！`) and subtitle (`小红帽插画特辑`),
        // free of connecting `-` or spaces!
        let parsed = item.parsedTitles
        headlineLabel.text = parsed.headline
        if let sub = parsed.subtitle, !sub.isEmpty {
            subtitleLabel.text = sub
            subtitleLabel.isHidden = false
            headlineLabel.numberOfLines = 2
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
            headlineLabel.numberOfLines = 2
        }

        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        if TranslationService.shared.canTranslate {
            let expectedID = item.id
            if !parsed.headline.isEmpty {
                headlineTranslationHandle = TranslationService.shared.translate(
                    text: parsed.headline,
                    priority: .high,
                    debounceMs: 180
                ) { [weak self] result in
                    guard let self, self.representedId == expectedID else { return }
                    if case .translated(let out, let fromCache) = result, out != parsed.headline {
                        TranslationRevealAnimator.applyMagicSweep(to: self.headlineLabel, newText: out, animated: !fromCache)
                    }
                }
            }
            if let sub = parsed.subtitle, !sub.isEmpty {
                subtitleTranslationHandle = TranslationService.shared.translate(
                    text: sub,
                    priority: .high,
                    debounceMs: 180
                ) { [weak self] result in
                    guard let self, self.representedId == expectedID else { return }
                    if case .translated(let out, let fromCache) = result, out != sub {
                        TranslationRevealAnimator.applyMagicSweep(to: self.subtitleLabel, newText: out, animated: !fromCache)
                    }
                }
            }
        }

        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: item.thumbnailPath, url: item.thumbnailUrl) {
            coverView.setArtworkImage(cached, animated: false)
        } else {
            coverView.image = nil
            coverView.alpha = 0
            token = NativeArtworkImageLoader.shared.loadImage(path: item.thumbnailPath, url: item.thumbnailUrl) { [weak self] img in
                guard let self, self.representedId == item.id, let img else { return }
                self.coverView.setArtworkImage(img, animated: true)
            }
        }
    }
}

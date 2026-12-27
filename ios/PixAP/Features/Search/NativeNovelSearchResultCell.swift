import PixAPCore
import UIKit

// MARK: - Native Novel Search Result Cell

final class NativeNovelSearchResultCell: UICollectionViewCell {
    static let reuseIdentifier = "NativeNovelSearchResultCell"
    static let preferredHeight: CGFloat = 188

    private let cardView = UIView()
    private let coverContainer = UIView()
    private let coverView = UIImageView()
    private let spineHighlight = UIView()
    private let nsfwOverlay = NsfwStarMaskView()
    private let badgeStack = UIStackView()
    private let r18Badge = UILabel()
    private let aiBadge = UILabel()
    private let titleLabel = UILabel()
    private let bookmarkButton = UIButton(type: .system)
    private let authorRow = UIStackView()
    private let avatarView = UIImageView()
    private let authorLabel = UILabel()
    private let metaLabel = UILabel()
    private let excerptLabel = UILabel()
    private let tagsLabel = UILabel()

    private var coverToken: UUID?
    private var avatarToken: UUID?
    private var translationHandles: [TranslationHandle] = []
    private var translatedTags: [String: String] = [:]
    private var currentTags: [PixivTag] = []
    private var currentNovel: PixivNovel?
    private var currentExcerpt: String = ""
    private var hasDispatchedTranslation = false
    private var generation = 0

    var onToggleBookmark: (() -> Void)?

    deinit {
        NativeArtworkImageLoader.shared.cancel(coverToken)
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        for h in translationHandles { h.cancel() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorder()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        generation += 1
        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        cancelTranslation()
        translatedTags.removeAll()
        currentTags.removeAll()
        currentNovel = nil
        currentExcerpt = ""
        titleLabel.text = nil
        authorLabel.text = nil
        metaLabel.text = nil
        excerptLabel.text = nil
        excerptLabel.isHidden = true
        tagsLabel.text = nil
        tagsLabel.isHidden = true
        r18Badge.isHidden = true
        aiBadge.isHidden = true
        coverView.image = nil
        coverView.isHidden = false
        coverView.alpha = 1
        nsfwOverlay.reset()
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        onToggleBookmark = nil
    }

    func cancelTranslation() {
        for h in translationHandles { h.cancel() }
        translationHandles.removeAll()
        hasDispatchedTranslation = false
    }

    func ensureTranslationIfNeeded() {
        guard !hasDispatchedTranslation, let novel = currentNovel, TranslationService.shared.canTranslate else { return }
        startTranslations(for: novel, excerpt: currentExcerpt, gen: generation)
    }

    private func updateBorder() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        cardView.layer.borderColor = UIColor.separator.withAlphaComponent(isDark ? 0.36 : 0.22).cgColor
    }

    private func buildView() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardView.backgroundColor = .pixapCardBackground
        cardView.layer.cornerRadius = 18
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 0.5
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        coverContainer.clipsToBounds = true
        coverContainer.layer.cornerRadius = 12
        coverContainer.layer.cornerCurve = .continuous
        coverContainer.backgroundColor = .tertiarySystemFill
        coverContainer.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(coverContainer)

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = .clear
        coverView.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(coverView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(nsfwOverlay)

        spineHighlight.backgroundColor = UIColor.white.withAlphaComponent(0.24)
        spineHighlight.isUserInteractionEnabled = false
        spineHighlight.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(spineHighlight)

        badgeStack.axis = .horizontal
        badgeStack.spacing = 3
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(badgeStack)

        r18Badge.text = " R-18 "
        r18Badge.font = .systemFont(ofSize: 9, weight: .bold)
        r18Badge.textColor = .white
        r18Badge.textAlignment = .center
        r18Badge.backgroundColor = UIColor.systemRed.withAlphaComponent(0.88)
        r18Badge.layer.cornerRadius = 6
        r18Badge.clipsToBounds = true
        r18Badge.isHidden = true
        r18Badge.translatesAutoresizingMaskIntoConstraints = false

        aiBadge.text = "AI"
        aiBadge.font = .systemFont(ofSize: 9, weight: .bold)
        aiBadge.textColor = .white
        aiBadge.textAlignment = .center
        aiBadge.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        aiBadge.layer.cornerRadius = 6
        aiBadge.clipsToBounds = true
        aiBadge.isHidden = true
        aiBadge.translatesAutoresizingMaskIntoConstraints = false

        badgeStack.addArrangedSubview(r18Badge)
        badgeStack.addArrangedSubview(aiBadge)

        titleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(titleLabel)

        bookmarkButton.translatesAutoresizingMaskIntoConstraints = false
        bookmarkButton.addTarget(self, action: #selector(handleBookmarkTap), for: .touchUpInside)
        cardView.addSubview(bookmarkButton)

        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = 9
        avatarView.tintColor = .tertiaryLabel
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        authorLabel.font = .systemFont(ofSize: 13, weight: .medium)
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.translatesAutoresizingMaskIntoConstraints = false

        authorRow.axis = .horizontal
        authorRow.alignment = .center
        authorRow.spacing = 6
        authorRow.translatesAutoresizingMaskIntoConstraints = false
        authorRow.addArrangedSubview(avatarView)
        authorRow.addArrangedSubview(authorLabel)
        cardView.addSubview(authorRow)

        metaLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        metaLabel.textColor = .tertiaryLabel
        metaLabel.numberOfLines = 1
        metaLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(metaLabel)

        excerptLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        excerptLabel.textColor = .secondaryLabel
        excerptLabel.numberOfLines = 2
        excerptLabel.lineBreakMode = .byTruncatingTail
        excerptLabel.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        excerptLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(excerptLabel)

        tagsLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        tagsLabel.textColor = .secondaryLabel
        tagsLabel.numberOfLines = 2
        tagsLabel.lineBreakMode = .byTruncatingTail
        tagsLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        tagsLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(tagsLabel)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            coverContainer.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            coverContainer.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            coverContainer.widthAnchor.constraint(equalToConstant: 82),
            coverContainer.heightAnchor.constraint(equalToConstant: 116),

            coverView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            coverView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            nsfwOverlay.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            nsfwOverlay.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            nsfwOverlay.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            spineHighlight.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            spineHighlight.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor, constant: 4),
            spineHighlight.widthAnchor.constraint(equalToConstant: 1),
            spineHighlight.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            badgeStack.topAnchor.constraint(equalTo: coverContainer.topAnchor, constant: 5),
            badgeStack.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor, constant: 5),
            r18Badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            r18Badge.heightAnchor.constraint(equalToConstant: 15),
            aiBadge.widthAnchor.constraint(equalToConstant: 20),
            aiBadge.heightAnchor.constraint(equalToConstant: 15),

            bookmarkButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 8),
            bookmarkButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -8),
            bookmarkButton.widthAnchor.constraint(equalToConstant: 34),
            bookmarkButton.heightAnchor.constraint(equalToConstant: 34),

            titleLabel.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: coverContainer.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: bookmarkButton.leadingAnchor, constant: -4),

            avatarView.widthAnchor.constraint(equalToConstant: 18),
            avatarView.heightAnchor.constraint(equalToConstant: 18),

            authorRow.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            authorRow.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            authorRow.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            metaLabel.topAnchor.constraint(equalTo: authorRow.bottomAnchor, constant: 5),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            excerptLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 5),
            excerptLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            excerptLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            tagsLabel.topAnchor.constraint(equalTo: excerptLabel.bottomAnchor, constant: 5),
            tagsLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            tagsLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            tagsLabel.bottomAnchor.constraint(lessThanOrEqualTo: cardView.bottomAnchor, constant: -10),
        ])

        updateBorder()
    }

    func configure(with novel: PixivNovel, nsfwMode: String = "show") {
        titleLabel.text = novel.title
        authorLabel.text = novel.user.name
        let isNsfw = novel.isR18 || novel.xRestrict > 0 || novel.isXRestricted
        if PixAPRuntime.shared.isDemoMode {
            r18Badge.text = nil
            r18Badge.isHidden = true
        } else {
            r18Badge.text = novel.xRestrict >= 2 ? " R-18G " : " R-18 "
            r18Badge.isHidden = !isNsfw
        }
        aiBadge.isHidden = !novel.isAI

        let lang = PixAPRuntime.shared.settings.language
        let wordsText = "\(novel.textLength) \(PixAPL10n.text("novel_word_unit", language: lang, fallback: "字"))"
        let readMin = NovelTextMetadataHelper.estimatedReadMinutes(textLength: novel.textLength)
        let readText = String(format: PixAPL10n.text("novel_read_minutes_format", language: lang, fallback: "%d 分钟"), readMin)
        let likesText = "♥ \(NovelTextMetadataHelper.formattedCount(novel.totalBookmarks))"
        if novel.pageCount > 1 {
            let pagesText = "\(novel.pageCount) \(PixAPL10n.text("novel_page_unit", language: lang, fallback: "页"))"
            metaLabel.text = "\(wordsText) · \(readText) · \(likesText) · \(pagesText)"
        } else {
            metaLabel.text = "\(wordsText) · \(readText) · \(likesText)"
        }

        let excerpt = NovelTextMetadataHelper.cleanExcerpt(from: novel.caption)
        excerptLabel.text = excerpt.isEmpty ? nil : excerpt
        excerptLabel.isHidden = excerpt.isEmpty

        cancelTranslation()
        translatedTags.removeAll()
        currentNovel = novel
        currentExcerpt = excerpt
        currentTags = Array(novel.tags.prefix(8))
        refreshTagsLabel()

        let heartSymbol = novel.isBookmarked ? "heart.fill" : "heart"
        bookmarkButton.setImage(
            UIImage(systemName: heartSymbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)),
            for: .normal
        )
        bookmarkButton.tintColor = novel.isBookmarked ? .systemPink : .secondaryLabel

        // `nsfwMode` is evaluated per-novel via `NovelContentFilter.coverMaskMode` (covering R-18/R-18G/Spoiler/AI).
        let effectiveMode = nsfwMode
        let replaces = effectiveMode == "replace"
        let blurred = effectiveMode == "mask"
        coverView.isHidden = replaces
        nsfwOverlay.apply(mode: effectiveMode, seed: novel.id)

        generation += 1
        let gen = generation

        if TranslationService.shared.canTranslate {
            startTranslations(for: novel, excerpt: excerpt, gen: gen)
        }

        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        if replaces {
            coverView.image = nil
        } else {
            let covRaw = novel.imageUrls.medium
            if let cached = NativeArtworkImageLoader.shared.cachedImage(
                path: nil,
                url: covRaw,
                blurred: blurred,
                maxPixelDimension: 512
            ) {
                coverView.setArtworkImage(cached, animated: false)
            } else {
                coverView.image = nil
                coverView.alpha = 0
                coverToken = NativeArtworkImageLoader.shared.loadImage(
                    path: nil,
                    url: covRaw,
                    blurred: blurred,
                    maxPixelDimension: 512
                ) { [weak self] img in
                    guard let self, self.generation == gen, let img else { return }
                    self.coverView.setArtworkImage(img, animated: true)
                }
            }
        }

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        let avRaw = novel.user.profileImageUrls.medium
        if let cachedAv = NativeArtworkImageLoader.shared.cachedImage(
            path: nil,
            url: avRaw,
            maxPixelDimension: 128
        ) {
            avatarView.image = cachedAv
        } else {
            avatarView.image = UIImage(systemName: "person.crop.circle.fill")
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: nil,
                url: avRaw,
                maxPixelDimension: 128
            ) { [weak self] img in
                guard let self, self.generation == gen, let img else { return }
                self.avatarView.image = img
            }
        }
    }

    private func startTranslations(for novel: PixivNovel, excerpt: String, gen: Int) {
        hasDispatchedTranslation = true
        let isNsfw = novel.isR18 || novel.xRestrict > 0 || novel.isXRestricted
        let targetLang = TranslationSettingsStore.shared.snapshot.targetLanguage
        let origTitle = novel.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = TranslationContext(
            artworkTitle: origTitle.isEmpty ? nil : origTitle,
            knownTags: novel.tags.map(\.name),
            isR18: isNsfw
        )
        if !origTitle.isEmpty {
            let h = TranslationService.shared.translate(text: origTitle, priority: .normal, context: ctx, debounceMs: 30) { [weak self] result in
                guard let self, self.generation == gen else { return }
                if case .translated(let out, _) = result, out != origTitle {
                    self.titleLabel.text = out
                }
            }
            translationHandles.append(h)
        }
        if !excerpt.isEmpty {
            let snippet = String(excerpt.prefix(260))
            let h = TranslationService.shared.translate(text: snippet, priority: .normal, context: ctx, debounceMs: 40) { [weak self] result in
                guard let self, self.generation == gen else { return }
                if case .translated(let out, _) = result, out != snippet {
                    self.excerptLabel.text = out
                }
            }
            translationHandles.append(h)
        }
        var seen = Set<String>()
        for tag in currentTags {
            let raw = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty, seen.insert(raw).inserted else { continue }
            if let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !official.isEmpty,
               !LocalTextFilter.shouldTranslate(official, targetLanguage: targetLang) {
                continue
            }
            let h = TranslationService.shared.translate(text: raw, priority: .normal, context: ctx, debounceMs: 40) { [weak self] result in
                guard let self, self.generation == gen else { return }
                if case .translated(let out, _) = result, out != raw {
                    self.translatedTags[raw] = out
                    self.refreshTagsLabel()
                }
            }
            translationHandles.append(h)
        }
    }

    private func refreshTagsLabel() {
        let showTranslated = TranslationService.shared.isFeatureAvailable
        let tagStrings = currentTags.map { tag -> String in
            let raw = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if showTranslated {
                if let ai = translatedTags[raw], !ai.isEmpty {
                    return "#\(ai)"
                }
                if let tr = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
                    return "#\(tr)"
                }
            }
            return "#\(tag.name)"
        }
        tagsLabel.text = tagStrings.joined(separator: "  ")
        tagsLabel.isHidden = tagStrings.isEmpty
    }

    @objc private func handleBookmarkTap() {
        PixAPHaptics.impact(.light)
        onToggleBookmark?()
    }
}

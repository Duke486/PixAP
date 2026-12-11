import PixAPCore
import UIKit

// MARK: - Profile Detail Modal Sheet

/// Native Liquid Glass modal sheet displaying full artist details (identity, stats,
/// translated bio with original/translated toggle, and external links).
final class ProfileDetailSheetViewController: UIViewController {
    private struct BioLinkItem {
        let symbol: String
        let title: String
        let url: String
    }

    private var profile: UserProfileSnapshot
    private var translatedBio: String?
    private var showingOriginal: Bool
    private let onToggleTranslation: () -> Void
    private let onTapFollowing: () -> Void
    private let onOpenURL: (String, UIViewController) -> Void

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()

    // Identity card
    private let identityCard = UIView()
    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let metaLabel = UILabel()
    private let copyIdButton = UIButton(type: .system)
    private var avatarToken: UUID?

    // Stats card
    private let statsCard = UIView()
    private let statsStack = UIStackView()

    // Bio card
    private let bioCard = UIView()
    private let bioTitleLabel = UILabel()
    private let translateToggleButton = TranslationRevealAnimator.makeToggleButton(
        accessibilityLabel: PixAPL10n.text("profile_toggle_bio_translation", language: PixAPRuntime.shared.settings.language, fallback: "切换简介原文与译文")
    )
    private let bioLabel = UILabel()

    // Links card
    private let linksCard = UIView()
    private let linksTitleLabel = UILabel()
    private let linksStack = UIStackView()

    init(
        profile: UserProfileSnapshot,
        translatedBio: String?,
        showingOriginal: Bool,
        onToggleTranslation: @escaping () -> Void,
        onTapFollowing: @escaping () -> Void,
        onOpenURL: @escaping (String, UIViewController) -> Void
    ) {
        self.profile = profile
        self.translatedBio = translatedBio
        self.showingOriginal = showingOriginal
        self.onToggleTranslation = onToggleTranslation
        self.onTapFollowing = onTapFollowing
        self.onOpenURL = onOpenURL
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NativeArtworkImageLoader.shared.cancel(avatarToken)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        let lang = PixAPRuntime.shared.settings.language
        title = PixAPL10n.text("profile_detail_title", language: lang, fallback: "画师详情")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleClose)
        )

        buildLayout()
        render(animated: false)
    }

    func updateProfile(
        _ profile: UserProfileSnapshot,
        translatedBio: String?,
        showingOriginal: Bool,
        animated: Bool
    ) {
        self.profile = profile
        self.translatedBio = translatedBio
        self.showingOriginal = showingOriginal
        guard isViewLoaded else { return }
        render(animated: animated)
    }

    private func buildLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        // 1. Identity Card
        styleCard(identityCard)
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = 26
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 18, weight: .bold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 2

        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 0

        let nameStack = UIStackView(arrangedSubviews: [nameLabel, metaLabel])
        nameStack.axis = .vertical
        nameStack.spacing = 3
        nameStack.translatesAutoresizingMaskIntoConstraints = false

        copyIdButton.translatesAutoresizingMaskIntoConstraints = false
        copyIdButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        copyIdButton.setContentHuggingPriority(.required, for: .horizontal)
        copyIdButton.addTarget(self, action: #selector(handleCopyID), for: .touchUpInside)

        identityCard.addSubview(avatarView)
        identityCard.addSubview(nameStack)
        identityCard.addSubview(copyIdButton)

        NSLayoutConstraint.activate([
            avatarView.leadingAnchor.constraint(equalTo: identityCard.leadingAnchor, constant: 16),
            avatarView.topAnchor.constraint(equalTo: identityCard.topAnchor, constant: 16),
            avatarView.bottomAnchor.constraint(lessThanOrEqualTo: identityCard.bottomAnchor, constant: -16),
            avatarView.widthAnchor.constraint(equalToConstant: 52),
            avatarView.heightAnchor.constraint(equalToConstant: 52),

            nameStack.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            nameStack.topAnchor.constraint(equalTo: identityCard.topAnchor, constant: 16),
            nameStack.bottomAnchor.constraint(lessThanOrEqualTo: identityCard.bottomAnchor, constant: -16),
            nameStack.trailingAnchor.constraint(lessThanOrEqualTo: copyIdButton.leadingAnchor, constant: -10),

            copyIdButton.trailingAnchor.constraint(equalTo: identityCard.trailingAnchor, constant: -14),
            copyIdButton.centerYAnchor.constraint(equalTo: identityCard.centerYAnchor),
        ])

        // 2. Stats Card
        styleCard(statsCard)
        statsStack.axis = .horizontal
        statsStack.distribution = .fillEqually
        statsStack.alignment = .center
        statsStack.translatesAutoresizingMaskIntoConstraints = false
        statsCard.addSubview(statsStack)
        NSLayoutConstraint.activate([
            statsStack.topAnchor.constraint(equalTo: statsCard.topAnchor, constant: 12),
            statsStack.bottomAnchor.constraint(equalTo: statsCard.bottomAnchor, constant: -12),
            statsStack.leadingAnchor.constraint(equalTo: statsCard.leadingAnchor, constant: 8),
            statsStack.trailingAnchor.constraint(equalTo: statsCard.trailingAnchor, constant: -8),
        ])

        // 3. Bio Card
        styleCard(bioCard)
        bioTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        bioTitleLabel.textColor = .secondaryLabel
        bioTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        translateToggleButton.isHidden = true
        translateToggleButton.addTarget(self, action: #selector(handleToggleTranslation), for: .touchUpInside)

        bioLabel.font = .preferredFont(forTextStyle: .body)
        bioLabel.textColor = .label
        bioLabel.numberOfLines = 0
        bioLabel.translatesAutoresizingMaskIntoConstraints = false

        bioCard.addSubview(bioTitleLabel)
        bioCard.addSubview(translateToggleButton)
        bioCard.addSubview(bioLabel)

        NSLayoutConstraint.activate([
            bioTitleLabel.topAnchor.constraint(equalTo: bioCard.topAnchor, constant: 14),
            bioTitleLabel.leadingAnchor.constraint(equalTo: bioCard.leadingAnchor, constant: 16),
            bioTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: translateToggleButton.leadingAnchor, constant: -8),

            translateToggleButton.centerYAnchor.constraint(equalTo: bioTitleLabel.centerYAnchor),
            translateToggleButton.trailingAnchor.constraint(equalTo: bioCard.trailingAnchor, constant: -12),
            translateToggleButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            translateToggleButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),

            bioLabel.topAnchor.constraint(equalTo: bioTitleLabel.bottomAnchor, constant: 10),
            bioLabel.leadingAnchor.constraint(equalTo: bioCard.leadingAnchor, constant: 16),
            bioLabel.trailingAnchor.constraint(equalTo: bioCard.trailingAnchor, constant: -16),
            bioLabel.bottomAnchor.constraint(equalTo: bioCard.bottomAnchor, constant: -16),
        ])

        // 4. Links Card
        styleCard(linksCard)
        linksTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        linksTitleLabel.textColor = .secondaryLabel
        linksTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        linksStack.axis = .vertical
        linksStack.alignment = .leading
        linksStack.spacing = 8
        linksStack.translatesAutoresizingMaskIntoConstraints = false

        linksCard.addSubview(linksTitleLabel)
        linksCard.addSubview(linksStack)

        NSLayoutConstraint.activate([
            linksTitleLabel.topAnchor.constraint(equalTo: linksCard.topAnchor, constant: 14),
            linksTitleLabel.leadingAnchor.constraint(equalTo: linksCard.leadingAnchor, constant: 16),
            linksTitleLabel.trailingAnchor.constraint(equalTo: linksCard.trailingAnchor, constant: -16),

            linksStack.topAnchor.constraint(equalTo: linksTitleLabel.bottomAnchor, constant: 10),
            linksStack.leadingAnchor.constraint(equalTo: linksCard.leadingAnchor, constant: 16),
            linksStack.trailingAnchor.constraint(lessThanOrEqualTo: linksCard.trailingAnchor, constant: -16),
            linksStack.bottomAnchor.constraint(equalTo: linksCard.bottomAnchor, constant: -16),
        ])

        [identityCard, statsCard, bioCard, linksCard].forEach { contentStack.addArrangedSubview($0) }

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
        ])
    }

    private func styleCard(_ card: UIView) {
        card.backgroundColor = .pixapCardBackground
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
    }

    private func render(animated: Bool) {
        let lang = PixAPRuntime.shared.settings.language
        nameLabel.text = profile.name

        var metaParts: [String] = ["ID \(profile.id)"]
        if !profile.account.isEmpty {
            metaParts.append("@\(profile.account)")
        }
        if let region = profile.region?.trimmingCharacters(in: .whitespacesAndNewlines), !region.isEmpty {
            metaParts.append(region)
        }
        metaLabel.text = metaParts.joined(separator: " · ")

        var copyCfg = UIButton.Configuration.glass()
        copyCfg.cornerStyle = .capsule
        copyCfg.image = UIImage(
            systemName: "doc.on.doc",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        copyCfg.title = "ID"
        copyCfg.imagePadding = 4
        copyCfg.baseForegroundColor = .secondaryLabel
        copyCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        copyCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12, weight: .semibold)
            return out
        }
        copyIdButton.configuration = copyCfg
        copyIdButton.applyLiquidGlassButtonStyle()

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        let avatarUrl = profile.avatarUrl.isEmpty ? nil : profile.avatarUrl
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: profile.avatarPath, url: avatarUrl) {
            avatarView.setArtworkImage(cached, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(path: profile.avatarPath, url: avatarUrl, priority: true) { [weak self] img in
                guard let self, let img else { return }
                self.avatarView.setArtworkImage(img, animated: true)
            }
        }

        // Stats row
        statsStack.arrangedSubviews.forEach {
            statsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let statItems: [(String, Int, Bool)] = [
            (PixAPL10n.text("illust", language: lang, fallback: "插画"), profile.totalIllusts, false),
            (PixAPL10n.text("manga", language: lang, fallback: "漫画"), profile.totalManga, false),
            (PixAPL10n.text("novel", language: lang, fallback: "小说"), profile.totalNovels, false),
            (PixAPL10n.text("quick_view_following", language: lang, fallback: "关注"), profile.totalFollowUsers, true),
        ]
        for (label, count, isFollowing) in statItems {
            let col = UIStackView()
            col.axis = .vertical
            col.alignment = .center
            col.spacing = 2
            let valLabel = UILabel()
            valLabel.text = "\(count)"
            valLabel.font = .monospacedDigitSystemFont(ofSize: 17, weight: .bold)
            valLabel.textColor = isFollowing ? .tintColor : .label
            let capLabel = UILabel()
            capLabel.text = isFollowing ? "\(label) ›" : label
            capLabel.font = .preferredFont(forTextStyle: .caption1)
            capLabel.textColor = isFollowing ? .tintColor : .secondaryLabel
            col.addArrangedSubview(valLabel)
            col.addArrangedSubview(capLabel)
            if isFollowing {
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTapFollowing))
                col.isUserInteractionEnabled = true
                col.addGestureRecognizer(tap)
            }
            statsStack.addArrangedSubview(col)
        }

        // Bio
        bioTitleLabel.text = PixAPL10n.text("profile_detail_bio_section", language: lang, fallback: "个人简介")
        let emptyBio = PixAPL10n.text("profile_empty_bio", language: lang, fallback: "暂无个人简介")
        let rawBio = profile.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalText = rawBio.isEmpty ? emptyBio : rawBio
        let hasTranslation = !rawBio.isEmpty
            && TranslationService.shared.isFeatureAvailable
            && (translatedBio?.isEmpty == false)
            && translatedBio != rawBio
        translateToggleButton.isHidden = !hasTranslation
        TranslationRevealAnimator.updateToggleButton(translateToggleButton, showingOriginal: showingOriginal)
        let displayBio = (hasTranslation && !showingOriginal) ? (translatedBio ?? originalText) : originalText
        TranslationRevealAnimator.applyMagicSweep(to: bioLabel, newText: displayBio, animated: animated)

        // Links
        linksTitleLabel.text = PixAPL10n.text("profile_detail_links_section", language: lang, fallback: "相关链接")
        linksStack.arrangedSubviews.forEach {
            linksStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let items = Self.linkItems(for: profile)
        linksCard.isHidden = items.isEmpty
        for item in items {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.glass()
            cfg.cornerStyle = .capsule
            cfg.image = UIImage(
                systemName: item.symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            )
            cfg.title = item.title
            cfg.titleLineBreakMode = .byTruncatingTail
            cfg.imagePadding = 6
            cfg.baseForegroundColor = .tintColor
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 13, bottom: 7, trailing: 13)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 13.5, weight: .medium)
                return out
            }
            btn.configuration = cfg
            btn.applyLiquidGlassButtonStyle()
            btn.heightAnchor.constraint(equalToConstant: 36).isActive = true
            let targetURL = item.url
            btn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.onOpenURL(targetURL, self)
            }, for: .touchUpInside)
            linksStack.addArrangedSubview(btn)
        }
    }

    private static func linkItems(for profile: UserProfileSnapshot) -> [BioLinkItem] {
        var result: [BioLinkItem] = []
        if let web = profile.webpage?.trimmingCharacters(in: .whitespacesAndNewlines), !web.isEmpty {
            let display = web
                .replacingOccurrences(of: "https://", with: "")
                .replacingOccurrences(of: "http://", with: "")
                .replacingOccurrences(of: "www.", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            result.append(BioLinkItem(symbol: "globe", title: display.isEmpty ? web : display, url: web))
        }
        if let tw = profile.twitterUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !tw.isEmpty {
            let display = tw
                .replacingOccurrences(of: "https://twitter.com/", with: "@")
                .replacingOccurrences(of: "https://x.com/", with: "@")
                .replacingOccurrences(of: "http://twitter.com/", with: "@")
                .replacingOccurrences(of: "https://", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            result.append(BioLinkItem(symbol: "at", title: display.isEmpty ? tw : display, url: tw))
        }
        return result
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleCopyID() {
        UIPasteboard.general.string = "\(profile.id)"
        PixAPHaptics.notification(.success)
        let lang = PixAPRuntime.shared.settings.language
        NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
    }

    @objc private func handleTapFollowing() {
        onTapFollowing()
    }

    @objc private func handleToggleTranslation() {
        onToggleTranslation()
    }
}

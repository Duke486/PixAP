import PixAPCore
import UIKit

// MARK: - Watchlist Series Cell

final class WatchlistSeriesCell: UICollectionViewCell {
    static let reuseIdentifier = "WatchlistSeriesCell"

    private let card = UIView()
    private let coverContainer = UIView()
    private let coverView = UIImageView()
    private let nsfwOverlay = NsfwStarMaskView()
    private let countPill = UILabel()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private let updatedLabel = UILabel()
    private let viewLatestButton = UIButton(type: .system)
    private var coverToken: UUID?
    private var translationHandle: TranslationHandle?
    private var generation = 0

    var onViewLatest: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NativeArtworkImageLoader.shared.cancel(coverToken)
        translationHandle?.cancel()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        generation += 1
        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        translationHandle?.cancel()
        translationHandle = nil
        coverView.image = nil
        coverView.isHidden = false
        coverView.alpha = 1
        nsfwOverlay.reset()
        onViewLatest = nil
    }

    private func buildView() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        card.backgroundColor = .pixapCardBackground
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        coverContainer.clipsToBounds = true
        coverContainer.layer.cornerRadius = 12
        coverContainer.layer.cornerCurve = .continuous
        coverContainer.backgroundColor = .tertiarySystemFill
        coverContainer.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(coverContainer)

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = .clear
        coverView.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(coverView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(nsfwOverlay)

        countPill.font = .systemFont(ofSize: 11, weight: .semibold)
        countPill.textColor = .white
        countPill.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        countPill.textAlignment = .center
        countPill.layer.cornerRadius = 9
        countPill.clipsToBounds = true
        countPill.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(countPill)

        titleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        authorLabel.font = .systemFont(ofSize: 13, weight: .medium)
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.translatesAutoresizingMaskIntoConstraints = false

        updatedLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        updatedLabel.textColor = .tertiaryLabel
        updatedLabel.numberOfLines = 1
        updatedLabel.translatesAutoresizingMaskIntoConstraints = false

        var latestCfg = UIButton.Configuration.filled()
        latestCfg.cornerStyle = .capsule
        latestCfg.title = PixAPL10n.text("watchlist_view_latest", language: PixAPRuntime.shared.settings.language, fallback: "查看最新")
        latestCfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12)
        latestCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12.5, weight: .semibold)
            return out
        }
        viewLatestButton.configuration = latestCfg
        viewLatestButton.translatesAutoresizingMaskIntoConstraints = false
        viewLatestButton.addTarget(self, action: #selector(handleViewLatest), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, authorLabel, updatedLabel])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        card.addSubview(viewLatestButton)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            coverContainer.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            coverContainer.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            coverContainer.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            coverContainer.widthAnchor.constraint(equalToConstant: 96),

            coverView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            coverView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            nsfwOverlay.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            nsfwOverlay.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            nsfwOverlay.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            countPill.topAnchor.constraint(equalTo: coverContainer.topAnchor, constant: 5),
            countPill.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor, constant: -5),
            countPill.widthAnchor.constraint(greaterThanOrEqualToConstant: 24),
            countPill.heightAnchor.constraint(equalToConstant: 18),

            stack.leadingAnchor.constraint(equalTo: coverContainer.trailingAnchor, constant: 12),
            stack.topAnchor.constraint(equalTo: coverContainer.topAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            viewLatestButton.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            viewLatestButton.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),
        ])
    }

    func configure(with item: WatchlistSeriesItem, nsfwMode: String = "show", isNsfw: Bool = false) {
        generation += 1
        let gen = generation
        titleLabel.text = item.title
        authorLabel.text = item.authorName
        authorLabel.isHidden = item.authorName.isEmpty
        if !item.updatedAt.isEmpty {
            updatedLabel.text = String(item.updatedAt.prefix(10))
            updatedLabel.isHidden = false
        } else {
            updatedLabel.isHidden = true
        }
        if item.count > 0 {
            countPill.text = " \(item.count) "
            countPill.isHidden = false
        } else {
            countPill.isHidden = true
        }
        if var latestCfg = viewLatestButton.configuration {
            latestCfg.title = PixAPL10n.text(
                "watchlist_view_latest",
                language: PixAPRuntime.shared.settings.language,
                fallback: "查看最新"
            )
            viewLatestButton.configuration = latestCfg
        }
        viewLatestButton.isHidden = item.latestContentId <= 0

        let effectiveMode = isNsfw ? nsfwMode : "show"
        let replaces = effectiveMode == "replace"
        let blurred = effectiveMode == "mask"
        coverView.isHidden = replaces
        nsfwOverlay.apply(mode: effectiveMode, seed: item.id)

        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        if replaces {
            coverView.image = nil
        } else if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.coverPath,
            url: item.coverUrl,
            blurred: blurred,
            maxPixelDimension: 512
        ) {
            coverView.setArtworkImage(cached, animated: false)
        } else {
            coverView.image = nil
            coverView.alpha = 0
            coverToken = NativeArtworkImageLoader.shared.loadImage(
                path: item.coverPath,
                url: item.coverUrl,
                blurred: blurred,
                maxPixelDimension: 512
            ) { [weak self] image in
                guard let self, self.generation == gen else { return }
                self.coverView.setArtworkImage(image, animated: true)
            }
        }

        translationHandle?.cancel()
        if !item.title.isEmpty && TranslationService.shared.canTranslate {
            let orig = item.title
            translationHandle = TranslationService.shared.translate(
                text: orig,
                priority: .normal,
                context: .none,
                debounceMs: 200
            ) { [weak self] result in
                guard let self, self.generation == gen else { return }
                if case .translated(let translated, let fromCache) = result, translated != orig {
                    TranslationRevealAnimator.applyMagicSweep(
                        to: self.titleLabel,
                        newText: translated,
                        animated: !fromCache
                    )
                }
            }
        }
    }

    @objc private func handleViewLatest() {
        onViewLatest?()
    }
}

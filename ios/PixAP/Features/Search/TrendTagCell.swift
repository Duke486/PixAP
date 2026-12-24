import PixAPCore
import UIKit

// MARK: - Trend tag card

final class TrendTagCell: UICollectionViewCell {
    static let reuseIdentifier = "TrendTagCell"

    private let artworkView = UIImageView()
    private let holidayOverlay = HolidayCardOverlayView()
    private let scrimView = UIImageView()
    private let textStack = UIStackView()
    private let tagLabel = UILabel()
    private let translatedLabel = UILabel()

    private static let scrimImage: UIImage = {
        let size = CGSize(width: 16, height: 240)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cgContext = context.cgContext
            let colors = [
                UIColor(white: 0, alpha: 0).cgColor,
                UIColor(white: 0, alpha: 0.72).cgColor,
            ] as CFArray
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0, 1]
            ) else { return }
            cgContext.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: size.height),
                options: []
            )
        }
    }()

    private var imageToken: UUID?
    private var tagTranslationHandle: TranslationHandle?
    private var pendingTagToTranslate: String?
    private var hasResolvedTagTranslation = false
    private var loadGeneration = 0
    private var representedTag: String?

    var currentArtworkImage: UIImage? {
        artworkView.image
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
        loadGeneration += 1
        pendingTagToTranslate = nil
        hasResolvedTagTranslation = false
        cancelTranslation()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        representedTag = nil
        artworkView.image = nil
        artworkView.alpha = 1
        holidayOverlay.reset()
        tagLabel.text = nil
        translatedLabel.text = nil
        translatedLabel.isHidden = false
    }

    func cancelTranslation() {
        tagTranslationHandle?.cancel()
        tagTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: tagLabel)
    }

    func ensureTranslationIfNeeded() {
        guard !hasResolvedTagTranslation,
              tagTranslationHandle == nil,
              let expectedTag = pendingTagToTranslate,
              representedTag == expectedTag,
              TranslationService.shared.canTranslate else {
            return
        }
        var completedSync = false
        let h = TranslationService.shared.translate(
            text: expectedTag,
            priority: .normal,
            debounceMs: 180
        ) { [weak self] result in
            completedSync = true
            guard let self, self.representedTag == expectedTag else { return }
            self.tagTranslationHandle = nil
            switch result {
            case .translated(let out, let fromCache):
                self.hasResolvedTagTranslation = true
                if !out.isEmpty, out != expectedTag {
                    TranslationRevealAnimator.applyMagicSweep(
                        to: self.tagLabel,
                        newText: "#" + out,
                        animated: !fromCache
                    )
                }
            case .skipped:
                self.hasResolvedTagTranslation = true
            case .fallbackOriginal:
                break
            }
        }
        if !completedSync { tagTranslationHandle = h }
    }

    func configure(
        with item: TrendTagItem,
        illustId: Int? = nil,
        isR18Artwork: Bool = false,
        crossfadeInPlace: Bool = false
    ) {
        let sameTag = representedTag == item.tag
        representedTag = item.tag
        let cacheSeed = (item.imageUrl?.isEmpty == false ? item.imageUrl! : nil)
            ?? (item.imagePath?.isEmpty == false ? item.imagePath! : nil)
            ?? item.tag
        let resolvedIllustId = illustId ?? Self.stableCacheId(for: cacheSeed)
        let activeHoliday = PixAPRuntime.shared.settings.activeHoliday()
        let isDemoMode = PixAPRuntime.shared.isDemoMode
        let officialTranslated = item.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let useTranslatedOnly = TranslationService.shared.isFeatureAvailable
        accessibilityLabel = officialTranslated.isEmpty
            ? "#" + item.tag
            : "#" + item.tag + "，" + officialTranslated
        accessibilityIdentifier = "trend-tag-" + item.tag
        isAccessibilityElement = true

        let updateLabels = {
            if useTranslatedOnly && !officialTranslated.isEmpty {
                self.tagLabel.text = "#" + officialTranslated
                self.translatedLabel.text = nil
                self.translatedLabel.isHidden = true
            } else {
                self.tagLabel.text = "#" + item.tag
                self.translatedLabel.text = nil
                self.translatedLabel.isHidden = true
            }
        }
        if crossfadeInPlace && !sameTag {
            UIView.transition(
                with: textStack,
                duration: 0.24,
                options: [.transitionCrossDissolve, .allowUserInteraction],
                animations: updateLabels,
                completion: nil
            )
        } else {
            updateLabels()
        }

        cancelTranslation()
        hasResolvedTagTranslation = false
        pendingTagToTranslate = (useTranslatedOnly && officialTranslated.isEmpty) ? item.tag : nil
        ensureTranslationIfNeeded()

        loadGeneration += 1
        let generation = loadGeneration
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil

        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: item.imagePath, url: item.imageUrl) {
            if crossfadeInPlace && artworkView.image !== cached {
                artworkView.alpha = 1
                UIView.transition(
                    with: artworkView,
                    duration: 0.26,
                    options: [.transitionCrossDissolve, .allowUserInteraction],
                    animations: {
                        self.artworkView.image = cached
                        self.artworkView.alpha = 1
                    },
                    completion: nil
                )
            } else {
                artworkView.setArtworkImage(cached, animated: false)
            }
            holidayOverlay.configure(
                image: cached,
                illustId: resolvedIllustId,
                isR18Artwork: isR18Artwork,
                festival: activeHoliday,
                isDemoMode: isDemoMode
            )
            return
        }

        if !crossfadeInPlace {
            artworkView.image = nil
            artworkView.alpha = 0
        }
        holidayOverlay.reset()

        imageToken = NativeArtworkImageLoader.shared.loadImage(
            path: item.imagePath,
            url: item.imageUrl
        ) { [weak self] image in
            guard let self,
                  self.loadGeneration == generation,
                  self.representedTag == item.tag,
                  let image else {
                return
            }
            self.artworkView.setArtworkImage(image, animated: true, duration: 0.24)
            self.holidayOverlay.configure(
                image: image,
                illustId: resolvedIllustId,
                isR18Artwork: isR18Artwork,
                festival: PixAPRuntime.shared.settings.activeHoliday(),
                isDemoMode: PixAPRuntime.shared.isDemoMode
            )
        }
    }

    private static func stableCacheId(for tag: String) -> Int {
        var hash: UInt64 = 14695981039346656037
        for byte in tag.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Int(hash & 0x3FFF_FFFF) + 900_000_000
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let targetCornerRadius: CGFloat = PixAPLayoutTokens.cardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        if contentView.layer.cornerRadius != targetCornerRadius {
            contentView.layer.cornerRadius = targetCornerRadius
        }
    }

    private func buildView() {
        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = PixAPLayoutTokens.cardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.backgroundColor = .tertiarySystemFill
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkView)

        holidayOverlay.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(holidayOverlay)

        scrimView.image = Self.scrimImage
        scrimView.contentMode = .scaleToFill
        scrimView.isUserInteractionEnabled = false
        scrimView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(scrimView)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        tagLabel.font = .preferredFont(forTextStyle: .headline)
        tagLabel.adjustsFontForContentSizeCategory = true
        tagLabel.textColor = .white
        tagLabel.numberOfLines = 1
        tagLabel.lineBreakMode = .byTruncatingTail
        tagLabel.minimumScaleFactor = 0.8
        tagLabel.adjustsFontSizeToFitWidth = true

        translatedLabel.font = .preferredFont(forTextStyle: .caption1)
        translatedLabel.adjustsFontForContentSizeCategory = true
        translatedLabel.textColor = UIColor.white.withAlphaComponent(0.82)
        translatedLabel.numberOfLines = 1
        translatedLabel.lineBreakMode = .byTruncatingTail

        textStack.addArrangedSubview(tagLabel)
        textStack.addArrangedSubview(translatedLabel)
        contentView.addSubview(textStack)

        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            holidayOverlay.topAnchor.constraint(equalTo: contentView.topAnchor),
            holidayOverlay.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            holidayOverlay.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            holidayOverlay.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            scrimView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrimView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            scrimView.heightAnchor.constraint(equalTo: contentView.heightAnchor, multiplier: 0.6),

            textStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])

    }

}

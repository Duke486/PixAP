import PixAPCore
import UIKit

// MARK: - Trend tag card

final class TrendTagCell: UICollectionViewCell {
    static let reuseIdentifier = "TrendTagCell"

    private let artworkView = UIImageView()
    private let scrimView = UIImageView()
    private let textStack = UIStackView()
    private let tagLabel = UILabel()
    private let translatedLabel = UILabel()
    #if targetEnvironment(macCatalyst)
    private let macHoverOverlay = UIView()
    #endif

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
        tagLabel.text = nil
        translatedLabel.text = nil
        translatedLabel.isHidden = false
        #if targetEnvironment(macCatalyst)
        macHoverOverlay.alpha = 0
        #endif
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

    func configure(with item: TrendTagItem, crossfadeInPlace: Bool = false) {
        let sameTag = representedTag == item.tag
        representedTag = item.tag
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
            return
        }

        if !crossfadeInPlace {
            artworkView.image = nil
            artworkView.alpha = 0
        }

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
        }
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

            scrimView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrimView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            scrimView.heightAnchor.constraint(equalTo: contentView.heightAnchor, multiplier: 0.6),

            textStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])

        #if targetEnvironment(macCatalyst)
        macHoverOverlay.backgroundColor = UIColor.white.withAlphaComponent(0.10)
        macHoverOverlay.alpha = 0
        macHoverOverlay.isUserInteractionEnabled = false
        macHoverOverlay.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(macHoverOverlay)
        NSLayoutConstraint.activate([
            macHoverOverlay.topAnchor.constraint(equalTo: contentView.topAnchor),
            macHoverOverlay.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            macHoverOverlay.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            macHoverOverlay.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        contentView.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleMacHover(_:))))
        contentView.addInteraction(UIPointerInteraction(delegate: self))
        #endif
    }

    #if targetEnvironment(macCatalyst)
    @objc private func handleMacHover(_ gesture: UIHoverGestureRecognizer) {
        let active = (gesture.state == .began || gesture.state == .changed)
        UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.macHoverOverlay.alpha = active ? 1 : 0
        }
    }
    #endif
}

#if targetEnvironment(macCatalyst)
extension TrendTagCell: UIPointerInteractionDelegate {
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        let params = UIPreviewParameters()
        params.visiblePath = UIBezierPath(
            roundedRect: contentView.bounds,
            cornerRadius: contentView.layer.cornerRadius
        )
        let preview = UITargetedPreview(view: contentView, parameters: params)
        return UIPointerStyle(effect: .hover(preview, preferredTintMode: .none, prefersShadow: true, prefersScaledContent: false))
    }
}
#endif

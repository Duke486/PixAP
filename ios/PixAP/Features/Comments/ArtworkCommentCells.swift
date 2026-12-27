import PixAPCore
import UIKit

final class CommentTableCell: UITableViewCell {
    static let reuseIdentifier = "CommentTableCell"

    private let replyGuideLine = UIView()
    private let avatarView = UIImageView()
    private let headerStack = UIStackView()
    private let headerRow = UIStackView()
    private let nameLabel = UILabel()
    private let dateLabel = UILabel()
    private let headerSpacer = UIView()
    private let bodyStack = UIStackView()
    private let bodyLabel = UILabel()
    private let stampContainer = UIView()
    private let stampImageView = UIImageView()
    private let stampEmojiFallbackLabel = UILabel()
    private let repliesToggleContainer = UIView()
    private let repliesToggleButton = UIButton(type: .system)
    private let translateToggleButton = TranslationRevealAnimator.makeToggleButton(accessibilityLabel: "切换评论原文与译文")
    private let replyButton = UIButton(type: .system)

    private var avatarLeadingConstraint: NSLayoutConstraint!
    private var avatarWidthConstraint: NSLayoutConstraint!
    private var avatarHeightConstraint: NSLayoutConstraint!

    private(set) var displayedCommentID: Int?
    private var displayedUserID: Int = 0
    private var displayedUserName: String = ""
    private var avatarToken: UUID?
    private var stampToken: UUID?
    private var onTapUser: ((Int, String, UIView) -> Void)?
    private var onReply: (() -> Void)?
    private var onToggleTranslation: (() -> Void)?
    private var onToggleReplies: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        displayedCommentID = nil
        displayedUserID = 0
        displayedUserName = ""
        TranslationRevealAnimator.cancelAnimations(on: bodyLabel)
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        NativeArtworkImageLoader.shared.cancel(stampToken)
        avatarToken = nil
        stampToken = nil
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        stampImageView.image = nil
        stampEmojiFallbackLabel.text = nil
        stampEmojiFallbackLabel.isHidden = true
        stampContainer.isHidden = true
        repliesToggleContainer.isHidden = true
        translateToggleButton.isHidden = true
        replyGuideLine.isHidden = true
        onTapUser = nil
        onReply = nil
        onToggleTranslation = nil
        onToggleReplies = nil
    }

    func configure(
        with item: CommentDisplayItem,
        isReply: Bool,
        isExpandedReplies: Bool,
        isLoadingReplies: Bool,
        loadedReplyCount: Int,
        translatedText: String?,
        showingOriginal: Bool,
        onTapUser: ((Int, String, UIView) -> Void)? = nil,
        onToggleTranslation: @escaping () -> Void,
        onReply: @escaping () -> Void,
        onToggleReplies: @escaping () -> Void
    ) {
        let lang = PixAPRuntime.shared.settings.language
        self.displayedCommentID = item.id
        self.displayedUserID = item.userId
        self.displayedUserName = item.userName
        self.onTapUser = onTapUser
        self.onReply = onReply
        self.onToggleTranslation = onToggleTranslation
        self.onToggleReplies = onToggleReplies

        avatarLeadingConstraint.constant = isReply ? 54 : 16
        let avatarSide: CGFloat = isReply ? 28 : 36
        avatarWidthConstraint.constant = avatarSide
        avatarHeightConstraint.constant = avatarSide
        avatarView.layer.cornerRadius = avatarSide / 2
        replyGuideLine.isHidden = !isReply

        var replyCfg = replyButton.configuration ?? UIButton.Configuration.plain()
        replyCfg.title = PixAPL10n.text("reply_comment", language: lang, fallback: "回复")
        replyButton.configuration = replyCfg

        nameLabel.text = item.userName
        dateLabel.text = item.date
        dateLabel.isHidden = item.date.isEmpty
        let hasTranslation = (translatedText != nil) && TranslationService.shared.isFeatureAvailable
        let displayText = (hasTranslation && !showingOriginal) ? (translatedText ?? item.comment) : item.comment
        bodyLabel.text = displayText
        bodyLabel.isHidden = displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        setHasTranslation(hasTranslation, showingOriginal: showingOriginal)

        let expectedCommentID = item.id
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.avatarPath,
            url: item.avatarUrl,
            maxPixelDimension: 256
        ) {
            avatarView.image = cached
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: item.avatarPath,
                url: item.avatarUrl,
                maxPixelDimension: 256
            ) { [weak self] img in
                guard let self, self.displayedCommentID == expectedCommentID, let img else { return }
                UIView.transition(with: self.avatarView, duration: 0.2, options: .transitionCrossDissolve) {
                    self.avatarView.image = img
                }
            }
        }

        if let stampUrl = item.stampUrl, !stampUrl.isEmpty {
            stampContainer.isHidden = false
            let fallbackEmoji = PixivOfficialStamp.catalog.first { $0.urlString == stampUrl }?.label ?? "✨"
            stampEmojiFallbackLabel.text = fallbackEmoji
            stampEmojiFallbackLabel.isHidden = false
            if !PixAPRuntime.shared.isDemoMode {
                if let cached = NativeArtworkImageLoader.shared.cachedImage(
                    path: nil,
                    url: stampUrl,
                    maxPixelDimension: 256
                ) {
                    stampImageView.image = cached
                    stampEmojiFallbackLabel.isHidden = true
                } else {
                    stampToken = NativeArtworkImageLoader.shared.loadImage(
                        path: nil,
                        url: stampUrl,
                        maxPixelDimension: 256
                    ) { [weak self] img in
                        guard let self, self.displayedCommentID == expectedCommentID, let img else { return }
                        self.stampImageView.image = img
                        self.stampEmojiFallbackLabel.isHidden = true
                    }
                }
            }
        } else {
            stampContainer.isHidden = true
        }

        if !isReply && item.hasReplies {
            repliesToggleContainer.isHidden = false
            var toggleCfg = UIButton.Configuration.plain()
            toggleCfg.cornerStyle = .capsule
            toggleCfg.background.backgroundColor = UIColor.secondarySystemFill.withAlphaComponent(0.7)
            toggleCfg.baseForegroundColor = .secondaryLabel
            toggleCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
            toggleCfg.imagePadding = 5
            if isLoadingReplies {
                toggleCfg.showsActivityIndicator = true
                toggleCfg.title = PixAPL10n.text("loading_replies", language: lang, fallback: "加载回复中…")
            } else if isExpandedReplies {
                toggleCfg.image = UIImage(
                    systemName: "chevron.up",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
                )
                let collapseText = PixAPL10n.text("collapse_replies", language: lang, fallback: "收起回复")
                toggleCfg.title = loadedReplyCount > 0 ? "\(collapseText) (\(loadedReplyCount))" : collapseText
            } else {
                toggleCfg.image = UIImage(
                    systemName: "chevron.down",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
                )
                let expandText = PixAPL10n.text("expand_replies", language: lang, fallback: "展开回复")
                toggleCfg.title = loadedReplyCount > 0 ? "\(expandText) (\(loadedReplyCount))" : expandText
            }
            toggleCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 12, weight: .semibold)
                return out
            }
            repliesToggleButton.configuration = toggleCfg
            repliesToggleButton.isEnabled = !isLoadingReplies
        } else {
            repliesToggleContainer.isHidden = true
        }
    }

    func setHasTranslation(_ available: Bool, showingOriginal: Bool) {
        translateToggleButton.isHidden = !(available && TranslationService.shared.isFeatureAvailable)
        TranslationRevealAnimator.updateToggleButton(translateToggleButton, showingOriginal: showingOriginal)
    }

    func applyTranslatedText(_ text: String, showingOriginal: Bool, animated: Bool) {
        TranslationRevealAnimator.updateToggleButton(translateToggleButton, showingOriginal: showingOriginal)
        TranslationRevealAnimator.applyMagicSweep(to: bodyLabel, newText: text, animated: animated)
    }

    func measuredContentHeight() -> CGFloat {
        let width = contentView.bounds.width > 1 ? contentView.bounds.width : bounds.width
        guard width > 1 else { return bounds.height }
        return contentView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
    }

    private func buildView() {
        backgroundColor = .clear
        selectionStyle = .none

        replyGuideLine.translatesAutoresizingMaskIntoConstraints = false
        replyGuideLine.backgroundColor = UIColor.separator.withAlphaComponent(0.45)
        replyGuideLine.layer.cornerRadius = 1
        replyGuideLine.isHidden = true
        contentView.addSubview(replyGuideLine)

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .scaleAspectFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.layer.cornerRadius = 18
        avatarView.clipsToBounds = true
        avatarView.isUserInteractionEnabled = true
        avatarView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTapUser)))
        contentView.addSubview(avatarView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isUserInteractionEnabled = true
        nameLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTapUser)))
        nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        dateLabel.font = .preferredFont(forTextStyle: .caption2)
        dateLabel.adjustsFontForContentSizeCategory = true
        dateLabel.textColor = .secondaryLabel
        dateLabel.numberOfLines = 1
        dateLabel.lineBreakMode = .byTruncatingTail

        headerSpacer.translatesAutoresizingMaskIntoConstraints = false
        headerSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        translateToggleButton.isHidden = true
        translateToggleButton.setContentHuggingPriority(.required, for: .horizontal)
        translateToggleButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        translateToggleButton.addTarget(self, action: #selector(handleToggleTranslation), for: .touchUpInside)

        var replyCfg = UIButton.Configuration.plain()
        replyCfg.title = PixAPL10n.text("reply_comment", language: PixAPRuntime.shared.settings.language, fallback: "回复")
        replyCfg.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 2)
        replyCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12, weight: .medium)
            return out
        }
        replyButton.configuration = replyCfg
        replyButton.translatesAutoresizingMaskIntoConstraints = false
        replyButton.setContentHuggingPriority(.required, for: .horizontal)
        replyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        replyButton.addTarget(self, action: #selector(handleReply), for: .touchUpInside)

        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.distribution = .fill
        headerRow.spacing = 6
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addArrangedSubview(nameLabel)
        headerRow.addArrangedSubview(headerSpacer)
        headerRow.addArrangedSubview(translateToggleButton)
        headerRow.addArrangedSubview(replyButton)

        // Move timestamp onto a clean secondary line beneath the username so narrow screens
        // preserve full horizontal space for long artist/user names.
        headerStack.axis = .vertical
        headerStack.alignment = .fill
        headerStack.spacing = 1
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerStack.addArrangedSubview(headerRow)
        headerStack.addArrangedSubview(dateLabel)
        contentView.addSubview(headerStack)

        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        bodyLabel.font = .preferredFont(forTextStyle: .subheadline)
        bodyLabel.textColor = .label
        bodyLabel.numberOfLines = 0
        bodyLabel.lineBreakMode = .byWordWrapping
        bodyLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        stampImageView.translatesAutoresizingMaskIntoConstraints = false
        stampImageView.contentMode = .scaleAspectFit
        stampImageView.layer.cornerRadius = 10
        stampImageView.clipsToBounds = true

        stampEmojiFallbackLabel.translatesAutoresizingMaskIntoConstraints = false
        stampEmojiFallbackLabel.font = .systemFont(ofSize: 40)
        stampEmojiFallbackLabel.textAlignment = .center
        stampEmojiFallbackLabel.backgroundColor = UIColor.tertiarySystemFill.withAlphaComponent(0.55)
        stampEmojiFallbackLabel.layer.cornerRadius = 12
        stampEmojiFallbackLabel.layer.cornerCurve = .continuous
        stampEmojiFallbackLabel.clipsToBounds = true
        stampEmojiFallbackLabel.isHidden = true

        stampContainer.translatesAutoresizingMaskIntoConstraints = false
        stampContainer.isHidden = true
        stampContainer.addSubview(stampEmojiFallbackLabel)
        stampContainer.addSubview(stampImageView)

        repliesToggleButton.translatesAutoresizingMaskIntoConstraints = false
        repliesToggleButton.addTarget(self, action: #selector(handleToggleReplies), for: .touchUpInside)
        repliesToggleContainer.translatesAutoresizingMaskIntoConstraints = false
        repliesToggleContainer.isHidden = true
        repliesToggleContainer.addSubview(repliesToggleButton)

        bodyStack.axis = .vertical
        bodyStack.alignment = .fill
        bodyStack.spacing = 6
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        bodyStack.addArrangedSubview(bodyLabel)
        bodyStack.addArrangedSubview(stampContainer)
        bodyStack.addArrangedSubview(repliesToggleContainer)
        contentView.addSubview(bodyStack)

        avatarLeadingConstraint = avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16)
        avatarWidthConstraint = avatarView.widthAnchor.constraint(equalToConstant: 36)
        avatarHeightConstraint = avatarView.heightAnchor.constraint(equalToConstant: 36)

        let bodyBottom = bodyStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12)
        bodyBottom.priority = .defaultHigh

        NSLayoutConstraint.activate([
            replyGuideLine.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 34),
            replyGuideLine.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            replyGuideLine.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            replyGuideLine.widthAnchor.constraint(equalToConstant: 2),

            avatarLeadingConstraint,
            avatarView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            avatarWidthConstraint,
            avatarHeightConstraint,
            contentView.bottomAnchor.constraint(greaterThanOrEqualTo: avatarView.bottomAnchor, constant: 12),

            headerStack.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            headerStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            headerStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            headerRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),

            translateToggleButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            translateToggleButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),
            replyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),

            bodyStack.leadingAnchor.constraint(equalTo: headerStack.leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            bodyStack.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 5),
            bodyStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -12),
            bodyBottom,

            stampImageView.topAnchor.constraint(equalTo: stampContainer.topAnchor),
            stampImageView.leadingAnchor.constraint(equalTo: stampContainer.leadingAnchor),
            stampImageView.bottomAnchor.constraint(equalTo: stampContainer.bottomAnchor),
            stampImageView.widthAnchor.constraint(equalToConstant: 72),
            stampImageView.heightAnchor.constraint(equalToConstant: 72),

            stampEmojiFallbackLabel.topAnchor.constraint(equalTo: stampImageView.topAnchor),
            stampEmojiFallbackLabel.leadingAnchor.constraint(equalTo: stampImageView.leadingAnchor),
            stampEmojiFallbackLabel.trailingAnchor.constraint(equalTo: stampImageView.trailingAnchor),
            stampEmojiFallbackLabel.bottomAnchor.constraint(equalTo: stampImageView.bottomAnchor),

            repliesToggleButton.topAnchor.constraint(equalTo: repliesToggleContainer.topAnchor, constant: 2),
            repliesToggleButton.leadingAnchor.constraint(equalTo: repliesToggleContainer.leadingAnchor),
            repliesToggleButton.bottomAnchor.constraint(equalTo: repliesToggleContainer.bottomAnchor),
            repliesToggleButton.trailingAnchor.constraint(lessThanOrEqualTo: repliesToggleContainer.trailingAnchor),
        ])
    }

    @objc private func handleTapUser() {
        guard displayedUserID > 0 else { return }
        onTapUser?(displayedUserID, displayedUserName, avatarView)
    }

    @objc private func handleToggleTranslation() {
        onToggleTranslation?()
    }

    @objc private func handleReply() {
        onReply?()
    }

    @objc private func handleToggleReplies() {
        onToggleReplies?()
    }
}

final class LoadMoreRepliesCell: UITableViewCell {
    static let reuseIdentifier = "LoadMoreRepliesCell"

    private let guideLine = UIView()
    private let titleLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none

        guideLine.translatesAutoresizingMaskIntoConstraints = false
        guideLine.backgroundColor = UIColor.separator.withAlphaComponent(0.45)
        guideLine.layer.cornerRadius = 1
        contentView.addSubview(guideLine)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .tintColor
        contentView.addSubview(titleLabel)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        contentView.addSubview(spinner)

        NSLayoutConstraint.activate([
            guideLine.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 34),
            guideLine.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            guideLine.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            guideLine.widthAnchor.constraint(equalToConstant: 2),

            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 54),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            titleLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),

            spinner.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 8),
            spinner.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, isLoading: Bool) {
        titleLabel.text = title
        if isLoading {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
    }
}

final class CommentStampCell: UICollectionViewCell {
    static let reuseIdentifier = "CommentStampCell"

    private let tileView = UIView()
    private let emojiLabel = UILabel()
    private let imageView = UIImageView()
    private var token: UUID?
    private var representedStampID: Int?

    override init(frame: CGRect) {
        super.init(frame: frame)
        tileView.translatesAutoresizingMaskIntoConstraints = false
        tileView.backgroundColor = UIColor.tertiarySystemFill.withAlphaComponent(0.55)
        tileView.layer.cornerRadius = 14
        tileView.layer.cornerCurve = .continuous
        tileView.clipsToBounds = true
        contentView.addSubview(tileView)

        emojiLabel.translatesAutoresizingMaskIntoConstraints = false
        emojiLabel.font = .systemFont(ofSize: 28)
        emojiLabel.textAlignment = .center
        tileView.addSubview(emojiLabel)

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFit
        tileView.addSubview(imageView)

        NSLayoutConstraint.activate([
            tileView.topAnchor.constraint(equalTo: contentView.topAnchor),
            tileView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            tileView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            tileView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            emojiLabel.centerXAnchor.constraint(equalTo: tileView.centerXAnchor),
            emojiLabel.centerYAnchor.constraint(equalTo: tileView.centerYAnchor),

            imageView.topAnchor.constraint(equalTo: tileView.topAnchor, constant: 4),
            imageView.leadingAnchor.constraint(equalTo: tileView.leadingAnchor, constant: 4),
            imageView.trailingAnchor.constraint(equalTo: tileView.trailingAnchor, constant: -4),
            imageView.bottomAnchor.constraint(equalTo: tileView.bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            let scale: CGFloat = isHighlighted ? 0.90 : 1.0
            UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.tileView.transform = CGAffineTransform(scaleX: scale, y: scale)
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(token)
        token = nil
        representedStampID = nil
        imageView.image = nil
        emojiLabel.isHidden = false
    }

    func configure(with stamp: PixivOfficialStamp) {
        representedStampID = stamp.id
        emojiLabel.text = stamp.label
        emojiLabel.isHidden = false
        imageView.image = nil
        accessibilityLabel = stamp.label

        guard !PixAPRuntime.shared.isDemoMode else { return }
        let expectedID = stamp.id
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: nil,
            url: stamp.urlString,
            maxPixelDimension: 256
        ) {
            imageView.image = cached
            emojiLabel.isHidden = true
        } else {
            token = NativeArtworkImageLoader.shared.loadImage(
                path: nil,
                url: stamp.urlString,
                maxPixelDimension: 256
            ) { [weak self] img in
                guard let self, self.representedStampID == expectedID, let img else { return }
                self.imageView.image = img
                self.emojiLabel.isHidden = true
            }
        }
    }
}

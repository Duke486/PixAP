import Flutter
import UIKit

/// Native iOS sheet controller for viewing and posting artwork comments.
///
/// Presented directly over `ArtworkDetailViewController` (or any native screen)
/// with `.medium()` and `.large()` sheet detents and native pull-to-dismiss,
/// eliminating the bug where Flutter's comment dialog opened underneath the
/// native detail modal.
final class ArtworkCommentsSheetController: UIViewController,
    UITableViewDataSource,
    UITableViewDelegate,
    UITextFieldDelegate {

    struct CommentItem: Decodable {
        let id: Int
        let userName: String
        let userId: Int
        let avatarPath: String?
        let avatarUrl: String?
        let date: String
        let comment: String
        let stampUrl: String?
        let hasReplies: Bool?
    }

    private let artworkID: Int
    private let channel: FlutterMethodChannel
    private let translationContext: TranslationContext

    private let glassBackdrop = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)

    private let inputBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let replyBanner = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let replyLabel = UILabel()
    private let clearReplyButton = UIButton(type: .system)
    private let textField = UITextField()
    private let sendButton = UIButton(type: .system)

    private var comments: [CommentItem] = []
    private var translatedComments: [Int: String] = [:]
    private var showingOriginalIDs: Set<Int> = []
    private var activeTranslationHandles: [Int: TranslationHandle] = [:]
    private var replyingToID: Int?
    private var replyingToName: String?
    private var replyBannerHeightConstraint: NSLayoutConstraint!

    init(
        artworkID: Int,
        channel: FlutterMethodChannel,
        translationContext: TranslationContext = .none
    ) {
        self.artworkID = artworkID
        self.channel = channel
        self.translationContext = translationContext
        super.init(nibName: nil, bundle: nil)
    }

    deinit {
        activeTranslationHandles.values.forEach { $0.cancel() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        activeTranslationHandles.values.forEach { $0.cancel() }
        activeTranslationHandles.removeAll()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        title = "评论"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleClose)
        )

        configureGlassChrome()
        buildTableView()
        buildInputBar()
        fetchComments()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.view.backgroundColor = .clear
    }

    var isTableAtTop: Bool {
        tableView.contentOffset.y <= -tableView.adjustedContentInset.top + 1.5
    }

    private func configureGlassChrome() {
        glassBackdrop.translatesAutoresizingMaskIntoConstraints = false
        glassBackdrop.isUserInteractionEnabled = false
        view.addSubview(glassBackdrop)
        NSLayoutConstraint.activate([
            glassBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
            glassBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            glassBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            glassBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        navigationController?.navigationBar.isTranslucent = true
        navigationController?.view.backgroundColor = .clear
    }

    private func buildTableView() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 72
        tableView.keyboardDismissMode = .interactive
        tableView.separatorColor = UIColor.separator.withAlphaComponent(0.32)
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 64, bottom: 0, right: 16)
        tableView.register(CommentTableCell.self, forCellReuseIdentifier: CommentTableCell.reuseIdentifier)
        view.addSubview(tableView)

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = "暂无评论"
        emptyLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.isHidden = true
        view.addSubview(emptyLabel)

        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.hidesWhenStopped = true
        view.addSubview(loadingIndicator)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -20),

            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -20),
        ])
    }

    private func buildInputBar() {
        replyBanner.translatesAutoresizingMaskIntoConstraints = false
        replyBanner.cornerConfiguration = .corners(radius: 12)
        replyBanner.isHidden = true

        replyLabel.translatesAutoresizingMaskIntoConstraints = false
        replyLabel.font = .preferredFont(forTextStyle: .caption1)
        replyLabel.textColor = .secondaryLabel
        replyBanner.contentView.addSubview(replyLabel)

        clearReplyButton.translatesAutoresizingMaskIntoConstraints = false
        clearReplyButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearReplyButton.tintColor = .tertiaryLabel
        clearReplyButton.addTarget(self, action: #selector(clearReplyTarget), for: .touchUpInside)
        replyBanner.contentView.addSubview(clearReplyButton)

        inputBar.translatesAutoresizingMaskIntoConstraints = false
        inputBar.cornerConfiguration = .capsule()

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.placeholder = "添加评论…"
        textField.font = .preferredFont(forTextStyle: .body)
        textField.returnKeyType = .send
        textField.delegate = self
        textField.addTarget(self, action: #selector(handleTextChanged), for: .editingChanged)

        var sendCfg = UIButton.Configuration.filled()
        sendCfg.cornerStyle = .capsule
        sendCfg.image = UIImage(
            systemName: "arrow.up",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        )
        sendCfg.contentInsets = .zero
        sendButton.configuration = sendCfg
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.isEnabled = false
        sendButton.addTarget(self, action: #selector(handleSend), for: .touchUpInside)

        inputBar.contentView.addSubview(textField)
        inputBar.contentView.addSubview(sendButton)

        view.addSubview(replyBanner)
        view.addSubview(inputBar)

        replyBannerHeightConstraint = replyBanner.heightAnchor.constraint(equalToConstant: 0)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            inputBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 14),
            inputBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -14),
            inputBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -10),
            inputBar.heightAnchor.constraint(equalToConstant: 46),

            textField.leadingAnchor.constraint(equalTo: inputBar.contentView.leadingAnchor, constant: 16),
            textField.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),
            textField.topAnchor.constraint(equalTo: inputBar.contentView.topAnchor),
            textField.bottomAnchor.constraint(equalTo: inputBar.contentView.bottomAnchor),

            sendButton.trailingAnchor.constraint(equalTo: inputBar.contentView.trailingAnchor, constant: -6),
            sendButton.centerYAnchor.constraint(equalTo: inputBar.contentView.centerYAnchor),
            sendButton.widthAnchor.constraint(equalToConstant: 34),
            sendButton.heightAnchor.constraint(equalToConstant: 34),

            replyBanner.leadingAnchor.constraint(equalTo: inputBar.leadingAnchor, constant: 6),
            replyBanner.trailingAnchor.constraint(equalTo: inputBar.trailingAnchor, constant: -6),
            replyBanner.bottomAnchor.constraint(equalTo: inputBar.topAnchor, constant: -6),
            replyBannerHeightConstraint,

            replyLabel.leadingAnchor.constraint(equalTo: replyBanner.contentView.leadingAnchor, constant: 12),
            replyLabel.centerYAnchor.constraint(equalTo: replyBanner.contentView.centerYAnchor),
            replyLabel.trailingAnchor.constraint(lessThanOrEqualTo: clearReplyButton.leadingAnchor, constant: -6),

            clearReplyButton.trailingAnchor.constraint(equalTo: replyBanner.contentView.trailingAnchor, constant: -8),
            clearReplyButton.centerYAnchor.constraint(equalTo: replyBanner.contentView.centerYAnchor),
            clearReplyButton.widthAnchor.constraint(equalToConstant: 28),
            clearReplyButton.heightAnchor.constraint(equalToConstant: 28),
        ])

        tableView.contentInset.bottom = 76
        tableView.verticalScrollIndicatorInsets.bottom = 76
    }

    private func fetchComments() {
        if comments.isEmpty {
            loadingIndicator.startAnimating()
        }
        channel.invokeMethod("fetchComments", arguments: artworkID) { [weak self] raw in
            guard let self else { return }
            self.loadingIndicator.stopAnimating()
            if let array = raw as? [[String: Any]],
               JSONSerialization.isValidJSONObject(array),
               let data = try? JSONSerialization.data(withJSONObject: array),
               let decoded = try? JSONDecoder().decode([CommentItem].self, from: data) {
                self.comments = decoded
            }
            self.emptyLabel.isHidden = !self.comments.isEmpty
            self.tableView.reloadData()
        }
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleTextChanged() {
        let hasText = !(textField.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        sendButton.isEnabled = hasText
    }

    @objc private func clearReplyTarget() {
        replyingToID = nil
        replyingToName = nil
        replyBanner.isHidden = true
        replyBannerHeightConstraint.constant = 0
        textField.placeholder = "添加评论…"
    }

    @objc private func handleSend() {
        let trimmed = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return }
        sendButton.isEnabled = false
        var payload: [String: Any] = [
            "id": artworkID,
            "comment": trimmed,
        ]
        if let parentID = replyingToID {
            payload["parentCommentId"] = parentID
        }
        channel.invokeMethod("postComment", arguments: payload) { [weak self] _ in
            guard let self else { return }
            self.textField.text = ""
            self.textField.resignFirstResponder()
            self.clearReplyTarget()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            self.fetchComments()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        handleSend()
        return false
    }

    // MARK: - UITableViewDataSource & Delegate

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        comments.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: CommentTableCell.reuseIdentifier,
            for: indexPath
        ) as! CommentTableCell
        let item = comments[indexPath.row]
        let translated = translatedComments[item.id]
        let showingOriginal = showingOriginalIDs.contains(item.id)
        cell.configure(
            with: item,
            translatedText: translated,
            showingOriginal: showingOriginal,
            onToggleTranslation: { [weak self, weak cell] in
                guard let self else { return }
                if self.showingOriginalIDs.contains(item.id) {
                    self.showingOriginalIDs.remove(item.id)
                } else {
                    self.showingOriginalIDs.insert(item.id)
                }
                let nowOriginal = self.showingOriginalIDs.contains(item.id)
                let targetText = nowOriginal ? item.comment : (self.translatedComments[item.id] ?? item.comment)
                cell?.applyTranslatedText(targetText, showingOriginal: nowOriginal, animated: true)
                self.tableView.beginUpdates()
                self.tableView.endUpdates()
            },
            onReply: { [weak self] in
                guard let self else { return }
                self.replyingToID = item.id
                self.replyingToName = item.userName
                self.replyLabel.text = "回复 @\(item.userName)"
                self.replyBanner.isHidden = false
                self.replyBannerHeightConstraint.constant = 30
                self.textField.placeholder = "回复 @\(item.userName)…"
                self.textField.becomeFirstResponder()
            }
        )

        if translated == nil,
           TranslationService.shared.canTranslateComments,
           !item.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            activeTranslationHandles[item.id]?.cancel()
            activeTranslationHandles[item.id] = TranslationService.shared.translate(
                text: item.comment,
                priority: .high,
                context: translationContext,
                debounceMs: 120
            ) { [weak self] result in
                guard let self else { return }
                self.activeTranslationHandles.removeValue(forKey: item.id)
                guard case .translated(let out, let fromCache) = result, out != item.comment else { return }
                self.translatedComments[item.id] = out
                guard let row = self.comments.firstIndex(where: { $0.id == item.id }),
                      let visibleCell = self.tableView.cellForRow(at: IndexPath(row: row, section: 0)) as? CommentTableCell else {
                    return
                }
                let showOrig = self.showingOriginalIDs.contains(item.id)
                visibleCell.setHasTranslation(true, showingOriginal: showOrig)
                if !showOrig {
                    visibleCell.applyTranslatedText(out, showingOriginal: false, animated: !fromCache)
                    self.tableView.beginUpdates()
                    self.tableView.endUpdates()
                }
            }
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard comments.indices.contains(indexPath.row) else { return }
        let id = comments[indexPath.row].id
        activeTranslationHandles[id]?.cancel()
        activeTranslationHandles.removeValue(forKey: id)
    }
}

private final class CommentTableCell: UITableViewCell {
    static let reuseIdentifier = "CommentTableCell"

    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let dateLabel = UILabel()
    private let bodyLabel = UILabel()
    private let stampImageView = UIImageView()
    private let translateToggleButton = TranslationRevealAnimator.makeToggleButton(accessibilityLabel: "切换评论原文与译文")
    private let replyButton = UIButton(type: .system)
    private var stampHeightConstraint: NSLayoutConstraint!
    private var avatarToken: UUID?
    private var stampToken: UUID?
    private var onReply: (() -> Void)?
    private var onToggleTranslation: (() -> Void)?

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
        TranslationRevealAnimator.cancelAnimations(on: bodyLabel)
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        NativeArtworkImageLoader.shared.cancel(stampToken)
        avatarToken = nil
        stampToken = nil
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        stampImageView.image = nil
        stampImageView.isHidden = true
        stampHeightConstraint.constant = 0
        translateToggleButton.isHidden = true
        onReply = nil
        onToggleTranslation = nil
    }

    func configure(
        with item: ArtworkCommentsSheetController.CommentItem,
        translatedText: String?,
        showingOriginal: Bool,
        onToggleTranslation: @escaping () -> Void,
        onReply: @escaping () -> Void
    ) {
        self.onReply = onReply
        self.onToggleTranslation = onToggleTranslation
        nameLabel.text = item.userName
        dateLabel.text = item.date
        let hasTranslation = (translatedText != nil) && TranslationService.shared.isFeatureAvailable
        let displayText = (hasTranslation && !showingOriginal) ? (translatedText ?? item.comment) : item.comment
        bodyLabel.text = displayText
        bodyLabel.isHidden = item.comment.isEmpty
        setHasTranslation(hasTranslation, showingOriginal: showingOriginal)

        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: item.avatarPath, url: item.avatarUrl) {
            avatarView.image = cached
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(path: item.avatarPath, url: item.avatarUrl) { [weak self] img in
                guard let self, let img else { return }
                UIView.transition(with: self.avatarView, duration: 0.2, options: .transitionCrossDissolve) {
                    self.avatarView.image = img
                }
            }
        }

        if let stampUrl = item.stampUrl, !stampUrl.isEmpty {
            stampImageView.isHidden = false
            stampHeightConstraint.constant = 72
            stampToken = NativeArtworkImageLoader.shared.loadImage(path: nil, url: stampUrl) { [weak self] img in
                guard let self, let img else { return }
                self.stampImageView.image = img
            }
        } else {
            stampImageView.isHidden = true
            stampHeightConstraint.constant = 0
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

    private func buildView() {
        backgroundColor = .clear
        selectionStyle = .none

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .scaleAspectFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.layer.cornerRadius = 18
        avatarView.clipsToBounds = true
        contentView.addSubview(avatarView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        nameLabel.textColor = .label

        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        dateLabel.font = .preferredFont(forTextStyle: .caption2)
        dateLabel.textColor = .secondaryLabel

        translateToggleButton.isHidden = true
        translateToggleButton.addTarget(self, action: #selector(handleToggleTranslation), for: .touchUpInside)

        replyButton.translatesAutoresizingMaskIntoConstraints = false
        replyButton.setTitle("回复", for: .normal)
        replyButton.titleLabel?.font = .systemFont(ofSize: 12, weight: .medium)
        replyButton.addTarget(self, action: #selector(handleReply), for: .touchUpInside)

        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        bodyLabel.font = .preferredFont(forTextStyle: .subheadline)
        bodyLabel.textColor = .label
        bodyLabel.numberOfLines = 0

        stampImageView.translatesAutoresizingMaskIntoConstraints = false
        stampImageView.contentMode = .scaleAspectFit
        stampImageView.isHidden = true
        stampHeightConstraint = stampImageView.heightAnchor.constraint(equalToConstant: 0)

        let stack = UIStackView(arrangedSubviews: [bodyLabel, stampImageView])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(nameLabel)
        contentView.addSubview(dateLabel)
        contentView.addSubview(translateToggleButton)
        contentView.addSubview(replyButton)
        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            avatarView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            avatarView.widthAnchor.constraint(equalToConstant: 36),
            avatarView.heightAnchor.constraint(equalToConstant: 36),

            nameLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            nameLabel.topAnchor.constraint(equalTo: avatarView.topAnchor),

            dateLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 8),
            dateLabel.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            dateLabel.trailingAnchor.constraint(lessThanOrEqualTo: translateToggleButton.leadingAnchor, constant: -4),

            translateToggleButton.trailingAnchor.constraint(equalTo: replyButton.leadingAnchor, constant: -4),
            translateToggleButton.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),

            replyButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            replyButton.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),

            stack.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),

            stampImageView.widthAnchor.constraint(equalToConstant: 72),
            stampHeightConstraint,
        ])
    }

    @objc private func handleToggleTranslation() {
        onToggleTranslation?()
    }

    @objc private func handleReply() {
        onReply?()
    }
}

// MARK: - iPad Bottom-Edge-Attached Liquid Glass Sheet Presentation

/// Presents a phone-style bottom-edge-attached Liquid Glass sheet on iPad:
/// emerges directly from the bottom screen edge, slightly wider than a narrow
/// form sheet (`520pt`), with top 28pt continuous corners, grabber pill,
/// tap-outside dismissal, and interactive medium/large detent dragging.
final class PadBottomGlassSheetTransition: NSObject, UIViewControllerTransitioningDelegate {
    private let preferredWidth: CGFloat

    init(preferredWidth: CGFloat = 520) {
        self.preferredWidth = preferredWidth
        super.init()
    }

    func presentationController(
        forPresented presented: UIViewController,
        presenting: UIViewController?,
        source: UIViewController
    ) -> UIPresentationController? {
        PadBottomGlassSheetPresentationController(
            presentedViewController: presented,
            presenting: presenting,
            preferredWidth: preferredWidth
        )
    }

    func animationController(
        forPresented presented: UIViewController,
        presenting: UIViewController,
        source: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        PadBottomSheetAnimator(isPresenting: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        PadBottomSheetAnimator(isPresenting: false)
    }
}

private final class PadBottomGlassSheetPresentationController: UIPresentationController, UIGestureRecognizerDelegate {
    private enum Detent {
        case medium
        case large
    }

    private let preferredWidth: CGFloat
    private var currentDetent: Detent = .medium
    private let dimmingView = UIView()
    private let grabberView = UIView()
    private var panGesture: UIPanGestureRecognizer?
    private var dragStartHeight: CGFloat = 0

    init(
        presentedViewController: UIViewController,
        presenting: UIViewController?,
        preferredWidth: CGFloat
    ) {
        self.preferredWidth = preferredWidth
        super.init(presentedViewController: presentedViewController, presenting: presenting)
    }

    private func sheetWidth(in bounds: CGRect) -> CGFloat {
        min(max(bounds.width - 32, 320), preferredWidth)
    }

    private func height(for detent: Detent, in bounds: CGRect) -> CGFloat {
        let maxH = max(360, bounds.height - (containerView?.safeAreaInsets.top ?? 24) - 24)
        switch detent {
        case .medium:
            return min(maxH, max(540, round(bounds.height * 0.62)))
        case .large:
            return min(maxH, round(bounds.height * 0.90))
        }
    }

    override var frameOfPresentedViewInContainerView: CGRect {
        guard let container = containerView else { return .zero }
        let bounds = container.bounds
        let width = sheetWidth(in: bounds)
        let h = height(for: currentDetent, in: bounds)
        let x = floor((bounds.width - width) / 2.0)
        return CGRect(x: x, y: bounds.height - h, width: width, height: h)
    }

    override func presentationTransitionWillBegin() {
        guard let container = containerView, let presentedView = presentedView else { return }

        dimmingView.backgroundColor = UIColor.black.withAlphaComponent(0.24)
        dimmingView.alpha = 0
        dimmingView.frame = container.bounds
        dimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap))
        dimmingView.addGestureRecognizer(tap)
        container.insertSubview(dimmingView, at: 0)

        presentedView.clipsToBounds = true
        presentedView.layer.cornerRadius = 28
        presentedView.layer.cornerCurve = .continuous
        presentedView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        presentedView.layer.borderWidth = 0.5
        presentedView.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor

        grabberView.backgroundColor = UIColor.label.withAlphaComponent(0.24)
        grabberView.layer.cornerRadius = 2.5
        grabberView.isUserInteractionEnabled = false
        grabberView.translatesAutoresizingMaskIntoConstraints = false
        presentedView.addSubview(grabberView)
        NSLayoutConstraint.activate([
            grabberView.topAnchor.constraint(equalTo: presentedView.topAnchor, constant: 8),
            grabberView.centerXAnchor.constraint(equalTo: presentedView.centerXAnchor),
            grabberView.widthAnchor.constraint(equalToConstant: 38),
            grabberView.heightAnchor.constraint(equalToConstant: 5),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSheetPan(_:)))
        pan.delegate = self
        presentedView.addGestureRecognizer(pan)
        panGesture = pan

        if let coordinator = presentedViewController.transitionCoordinator {
            coordinator.animate(alongsideTransition: { _ in
                self.dimmingView.alpha = 1
            })
        } else {
            dimmingView.alpha = 1
        }
    }

    override func presentationTransitionDidEnd(_ completed: Bool) {
        if !completed {
            dimmingView.removeFromSuperview()
        }
    }

    override func dismissalTransitionWillBegin() {
        if let coordinator = presentedViewController.transitionCoordinator {
            coordinator.animate(alongsideTransition: { _ in
                self.dimmingView.alpha = 0
            })
        } else {
            dimmingView.alpha = 0
        }
    }

    override func containerViewWillLayoutSubviews() {
        super.containerViewWillLayoutSubviews()
        guard let container = containerView, let presentedView = presentedView else { return }
        dimmingView.frame = container.bounds
        if panGesture?.state != .began && panGesture?.state != .changed {
            presentedView.frame = frameOfPresentedViewInContainerView
        }
    }

    @objc private func handleBackdropTap() {
        presentedViewController.dismiss(animated: true)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGesture,
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let presentedView = presentedView else { return true }
        let location = pan.location(in: presentedView)
        let vel = pan.velocity(in: presentedView)
        let tr = pan.translation(in: presentedView)
        let dy = abs(vel.y) > 1 ? vel.y : tr.y
        let dx = abs(vel.x) > 1 ? vel.x : tr.x
        guard abs(dy) > abs(dx) else { return false }

        // Always allow dragging from the top grabber/navigation bar area.
        if location.y <= 76 {
            return true
        }
        // Elsewhere, when the comment table is at the top (or hasn't scrolled down),
        // pulling downward immediately shrinks/dismisses the sheet instead of bouncing the list.
        if dy > 0,
           let nav = presentedViewController as? UINavigationController,
           let commentsVC = nav.topViewController as? ArtworkCommentsSheetController {
            return commentsVC.isTableAtTop
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === panGesture else { return false }
        return otherGestureRecognizer is UIPanGestureRecognizer
    }

    @objc private func handleSheetPan(_ pan: UIPanGestureRecognizer) {
        guard let container = containerView, let presentedView = presentedView else { return }
        let bounds = container.bounds
        let mediumH = height(for: .medium, in: bounds)
        let largeH = height(for: .large, in: bounds)
        let translationY = pan.translation(in: container).y
        let velocityY = pan.velocity(in: container).y

        switch pan.state {
        case .began:
            dragStartHeight = presentedView.frame.height
        case .changed:
            let proposedH = dragStartHeight - translationY
            if proposedH >= mediumH {
                // Smoothly stretch between medium and large detents with rubber-band above large.
                let clampedH: CGFloat
                if proposedH <= largeH {
                    clampedH = proposedH
                } else {
                    clampedH = largeH + (proposedH - largeH) * 0.22
                }
                presentedView.frame = CGRect(
                    x: presentedView.frame.minX,
                    y: bounds.height - clampedH,
                    width: presentedView.frame.width,
                    height: clampedH
                )
                presentedView.transform = .identity
            } else {
                // Keep medium height and slide downward toward bottom edge to dismiss.
                let drop = mediumH - proposedH
                presentedView.frame = CGRect(
                    x: presentedView.frame.minX,
                    y: bounds.height - mediumH,
                    width: presentedView.frame.width,
                    height: mediumH
                )
                presentedView.transform = CGAffineTransform(translationX: 0, y: max(0, drop))
                let fadeProgress = min(1, max(0, drop / (mediumH * 0.65)))
                dimmingView.alpha = 1 - fadeProgress * 0.8
            }
        case .ended, .cancelled:
            let currentDrop = presentedView.transform.ty
            let currentH = presentedView.frame.height
            if currentDrop > 100 || (currentDrop > 16 && velocityY > 550) || (currentDetent == .medium && velocityY > 900) {
                presentedViewController.dismiss(animated: true)
                return
            }
            if velocityY > 420 && currentDetent == .large {
                currentDetent = .medium
            } else if velocityY < -420 || currentH > (mediumH + largeH) * 0.5 {
                currentDetent = .large
            } else {
                currentDetent = .medium
            }
            let targetFrame = frameOfPresentedViewInContainerView
            UIView.animate(springDuration: 0.36, bounce: 0.08) {
                presentedView.transform = .identity
                presentedView.frame = targetFrame
                self.dimmingView.alpha = 1
            }
        default:
            break
        }
    }
}

private final class PadBottomSheetAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let isPresenting: Bool

    init(isPresenting: Bool) {
        self.isPresenting = isPresenting
        super.init()
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        isPresenting ? 0.42 : 0.30
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        if isPresenting {
            guard let toVC = transitionContext.viewController(forKey: .to),
                  let toView = transitionContext.view(forKey: .to) else {
                transitionContext.completeTransition(false)
                return
            }
            let finalFrame = transitionContext.finalFrame(for: toVC)
            toView.frame = finalFrame
            toView.transform = CGAffineTransform(translationX: 0, y: finalFrame.height + 24)
            container.addSubview(toView)

            UIView.animate(
                springDuration: 0.42,
                bounce: 0.08,
                initialSpringVelocity: 0,
                delay: 0,
                options: [.allowUserInteraction],
                animations: {
                    toView.transform = .identity
                },
                completion: { finished in
                    transitionContext.completeTransition(finished && !transitionContext.transitionWasCancelled)
                }
            )
        } else {
            guard let fromView = transitionContext.view(forKey: .from) else {
                transitionContext.completeTransition(false)
                return
            }
            let offscreenY = fromView.frame.height + 24
            UIView.animate(
                springDuration: 0.30,
                bounce: 0.0,
                initialSpringVelocity: 0,
                delay: 0,
                options: [.curveEaseIn],
                animations: {
                    fromView.transform = CGAffineTransform(translationX: 0, y: offscreenY)
                },
                completion: { finished in
                    if !transitionContext.transitionWasCancelled {
                        fromView.removeFromSuperview()
                    }
                    transitionContext.completeTransition(finished && !transitionContext.transitionWasCancelled)
                }
            )
        }
    }
}

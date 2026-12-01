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

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)

    private let inputBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let replyBanner = UIView()
    private let replyLabel = UILabel()
    private let clearReplyButton = UIButton(type: .system)
    private let textField = UITextField()
    private let sendButton = UIButton(type: .system)

    private var comments: [CommentItem] = []
    private var replyingToID: Int?
    private var replyingToName: String?
    private var replyBannerHeightConstraint: NSLayoutConstraint!

    init(artworkID: Int, channel: FlutterMethodChannel) {
        self.artworkID = artworkID
        self.channel = channel
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = "评论"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleClose)
        )

        buildTableView()
        buildInputBar()
        fetchComments()
    }

    private func buildTableView() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 72
        tableView.keyboardDismissMode = .interactive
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
        replyBanner.backgroundColor = .secondarySystemGroupedBackground
        replyBanner.layer.cornerRadius = 12
        replyBanner.layer.cornerCurve = .continuous
        replyBanner.clipsToBounds = true
        replyBanner.isHidden = true

        replyLabel.translatesAutoresizingMaskIntoConstraints = false
        replyLabel.font = .preferredFont(forTextStyle: .caption1)
        replyLabel.textColor = .secondaryLabel
        replyBanner.addSubview(replyLabel)

        clearReplyButton.translatesAutoresizingMaskIntoConstraints = false
        clearReplyButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearReplyButton.tintColor = .tertiaryLabel
        clearReplyButton.addTarget(self, action: #selector(clearReplyTarget), for: .touchUpInside)
        replyBanner.addSubview(clearReplyButton)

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

            replyLabel.leadingAnchor.constraint(equalTo: replyBanner.leadingAnchor, constant: 12),
            replyLabel.centerYAnchor.constraint(equalTo: replyBanner.centerYAnchor),
            replyLabel.trailingAnchor.constraint(lessThanOrEqualTo: clearReplyButton.leadingAnchor, constant: -6),

            clearReplyButton.trailingAnchor.constraint(equalTo: replyBanner.trailingAnchor, constant: -8),
            clearReplyButton.centerYAnchor.constraint(equalTo: replyBanner.centerYAnchor),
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
        cell.configure(with: item) { [weak self] in
            guard let self else { return }
            self.replyingToID = item.id
            self.replyingToName = item.userName
            self.replyLabel.text = "回复 @\(item.userName)"
            self.replyBanner.isHidden = false
            self.replyBannerHeightConstraint.constant = 30
            self.textField.placeholder = "回复 @\(item.userName)…"
            self.textField.becomeFirstResponder()
        }
        return cell
    }
}

private final class CommentTableCell: UITableViewCell {
    static let reuseIdentifier = "CommentTableCell"

    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let dateLabel = UILabel()
    private let bodyLabel = UILabel()
    private let stampImageView = UIImageView()
    private let replyButton = UIButton(type: .system)
    private var stampHeightConstraint: NSLayoutConstraint!
    private var avatarToken: UUID?
    private var stampToken: UUID?
    private var onReply: (() -> Void)?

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
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        NativeArtworkImageLoader.shared.cancel(stampToken)
        avatarToken = nil
        stampToken = nil
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        stampImageView.image = nil
        stampImageView.isHidden = true
        stampHeightConstraint.constant = 0
        onReply = nil
    }

    func configure(with item: ArtworkCommentsSheetController.CommentItem, onReply: @escaping () -> Void) {
        self.onReply = onReply
        nameLabel.text = item.userName
        dateLabel.text = item.date
        bodyLabel.text = item.comment
        bodyLabel.isHidden = item.comment.isEmpty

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
            dateLabel.trailingAnchor.constraint(lessThanOrEqualTo: replyButton.leadingAnchor, constant: -8),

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

    @objc private func handleReply() {
        onReply?()
    }
}

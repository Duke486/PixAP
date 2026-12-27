import PixAPCore
import UIKit

extension Notification.Name {
}

/// Native iOS sheet controller for viewing and posting artwork comments.
///
/// Supports cursor pagination, `NativeErrorStateView` retry, expandable threaded replies,
/// official Pixiv stamp picker (`PixivOfficialStamp.catalog`), AI comment translation,
/// and long-press context menus (reply, copy, mute).
final class ArtworkCommentsSheetController: UIViewController,
    UITableViewDataSource,
    UITableViewDelegate,
    UITextViewDelegate,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout {

    private enum CommentRow {
        case comment(item: CommentDisplayItem, isReply: Bool, parentId: Int?)
        case loadMoreReplies(parentId: Int)
    }

    private let artworkID: Int
    private let isNovel: Bool
    private let translationContext: TranslationContext
    var onCommentCountChanged: ((Int) -> Void)?

    private let glassBackdrop = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let headerSeparator = UIView()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let emptyLabel = UILabel()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let errorStateView = NativeErrorStateView()
    private let footerSpinnerContainer = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 48))
    private let footerSpinner = UIActivityIndicatorView(style: .medium)

    private let bottomDockStack = UIStackView()
    private let inputBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let replyBanner = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let replyLabel = UILabel()
    private let clearReplyButton = UIButton(type: .system)
    private let stampButton = UIButton(type: .system)
    let inputTextView = UITextView()
    private let placeholderLabel = UILabel()
    private let sendButton = UIButton(type: .system)
    private var inputBarHeightConstraint: NSLayoutConstraint?
    private var lastInputTextWidth: CGFloat = 0
    private static let inputBarMinHeight: CGFloat = 46
    private static let inputBarMaxLines: Int = 4

    private let stampTray = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private lazy var stampCollectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.backgroundColor = .clear
        cv.showsVerticalScrollIndicator = false
        cv.dataSource = self
        cv.delegate = self
        cv.register(CommentStampCell.self, forCellWithReuseIdentifier: CommentStampCell.reuseIdentifier)
        cv.translatesAutoresizingMaskIntoConstraints = false
        return cv
    }()
    private var lastStampCollectionWidth: CGFloat = 0

    // Pagination & threaded replies state
    private var parentComments: [CommentDisplayItem] = []
    private var displayRows: [CommentRow] = []
    private var nextUrl: String?
    private var totalCommentsCount: Int?
    private var isLoadingInitial = false
    private var isLoadingMore = false
    private var isSendingComment = false
    private var isSendingStamp = false
    private var pendingTableHeightUpdateWorkItem: DispatchWorkItem?

    private var repliesByParentID: [Int: [CommentDisplayItem]] = [:]
    private var repliesNextUrlByParentID: [Int: String] = [:]
    private var expandedParentIDs: Set<Int> = []
    private var loadingReplyParentIDs: Set<Int> = []
    private var fetchGeneration: Int = 0
    private var fetchCommentsTask: Task<Void, Never>?
    private var loadMoreCommentsTask: Task<Void, Never>?
    private var replyGenerationByParentID: [Int: Int] = [:]
    private var replyTasksByParentID: [Int: Task<Void, Never>] = [:]
    private var aiFilterPendingIDs: Set<Int> = []
    private let aiFilterTasks = SmartWorkAIFilterTaskBag()
    private var keyboardObservers: [NSObjectProtocol] = []
    private var muteObserver: NSObjectProtocol?
    /// Guards against server cursor cycles and runaway pagination when entire pages are filtered out.
    private var autoContinueCursors: Set<String> = []

    // Translation & reply composition state
    private var translatedComments: [Int: String] = [:]
    private var showingOriginalIDs: Set<Int> = []
    private var activeTranslationHandles: [Int: TranslationHandle] = [:]
    private var replyingToID: Int?
    private var replyingParentThreadID: Int?

    init(
        artworkID: Int,
        translationContext: TranslationContext = .none,
        isNovel: Bool = false,
        onCommentCountChanged: ((Int) -> Void)? = nil
    ) {
        self.artworkID = artworkID
        self.isNovel = isNovel
        self.translationContext = translationContext
        self.onCommentCountChanged = onCommentCountChanged
        super.init(nibName: nil, bundle: nil)
    }

    deinit {
        keyboardObservers.forEach { NotificationCenter.default.removeObserver($0) }
        if let muteObserver { NotificationCenter.default.removeObserver(muteObserver) }
        pendingTableHeightUpdateWorkItem?.cancel()
        fetchCommentsTask?.cancel()
        loadMoreCommentsTask?.cancel()
        replyTasksByParentID.values.forEach { $0.cancel() }
        aiFilterTasks.cancelAll()
        activeTranslationHandles.values.forEach { $0.cancel() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pendingTableHeightUpdateWorkItem?.cancel()
        pendingTableHeightUpdateWorkItem = nil
        activeTranslationHandles.values.forEach { $0.cancel() }
        activeTranslationHandles.removeAll()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        updateTitle()
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleClose)
        )

        configureGlassChrome()
        buildTableView()
        buildInputBar()
        registerKeyboardObservers()
        muteObserver = NotificationCenter.default.addObserver(
            forName: .pixapMuteDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.pruneBlockedComments()
        }
        updateBottomTableInset()
        fetchComments(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.view.backgroundColor = .clear
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        resumeVisibleCommentTranslations()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateBottomTableInset()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = stampCollectionView.bounds.width
        if w > 10 && abs(w - lastStampCollectionWidth) > 0.5 {
            lastStampCollectionWidth = w
            stampCollectionView.collectionViewLayout.invalidateLayout()
        }
        let textW = inputTextView.bounds.width
        if textW > 10 && abs(textW - lastInputTextWidth) > 0.5 {
            lastInputTextWidth = textW
            updateInputBarHeight(animated: false)
        }
        updateBottomTableInset()
    }

    private func updateTitle() {
        let base = l10n("comments", fallback: "评论")
        if let total = totalCommentsCount, total > 0 {
            title = "\(base) (\(total))"
        } else {
            title = base
        }
    }

    private func notifyCommentCountChanged(count: Int, delta: Int) {
        let clamped = max(0, count)
        onCommentCountChanged?(clamped)
    }

    private func resumeVisibleCommentTranslations() {
        guard TranslationService.shared.canTranslateComments,
              let visiblePaths = tableView.indexPathsForVisibleRows else { return }
        for indexPath in visiblePaths where displayRows.indices.contains(indexPath.row) {
            if case .comment(let item, _, _) = displayRows[indexPath.row] {
                let cell = tableView.cellForRow(at: indexPath) as? CommentTableCell
                requestTranslationIfNeeded(for: item, cell: cell, isDuringCellForRow: false)
            }
        }
    }

    var isTableAtTop: Bool {
        tableView.contentOffset.y <= -tableView.adjustedContentInset.top + 1.5
    }

    func isPointInsideStampTray(_ point: CGPoint, in referenceView: UIView) -> Bool {
        guard isViewLoaded, !stampTray.isHidden, stampTray.window != nil else { return false }
        let localPoint = stampTray.convert(point, from: referenceView)
        return stampTray.bounds.contains(localPoint)
    }

    func isGestureInsideStampTray(_ gesture: UIGestureRecognizer) -> Bool {
        guard isViewLoaded, !stampTray.isHidden, let targetView = gesture.view else { return false }
        return targetView === stampTray || targetView.isDescendant(of: stampTray)
    }

    private func expandSheetToLargeDetentIfNeeded() {
        if let padPresentation = navigationController?.presentationController as? PadBottomGlassSheetPresentationController
            ?? presentationController as? PadBottomGlassSheetPresentationController {
            padPresentation.expandToLargeDetentIfNeeded(animated: true)
        } else if let sheet = navigationController?.sheetPresentationController ?? sheetPresentationController,
                  sheet.selectedDetentIdentifier != .large {
            if UIAccessibility.isReduceMotionEnabled {
                sheet.selectedDetentIdentifier = .large
            } else {
                sheet.animateChanges {
                    sheet.selectedDetentIdentifier = .large
                }
            }
        }
    }

    private func configureGlassChrome() {
        // On iPad, PadBottomGlassSheetPresentationController uses a `.custom` modal container
        // that needs an explicit Liquid Glass backdrop. Under standard `.pageSheet` (iPhone or iPad),
        // iOS 26/27 already provides the native Liquid Glass sheet surface — adding a second
        // full-screen UIGlassEffect causes double-wrapped glass washout.
        let presentationStyle = navigationController?.modalPresentationStyle ?? modalPresentationStyle
        let needsCustomBackdrop = (presentationStyle == .custom)
        glassBackdrop.translatesAutoresizingMaskIntoConstraints = false
        glassBackdrop.isUserInteractionEnabled = false
        glassBackdrop.isHidden = !needsCustomBackdrop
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
        headerSeparator.translatesAutoresizingMaskIntoConstraints = false
        headerSeparator.backgroundColor = UIColor.separator.withAlphaComponent(0.24)
        view.addSubview(headerSeparator)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.clipsToBounds = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 84
        tableView.keyboardDismissMode = .interactive
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.contentInset = UIEdgeInsets(top: 4, left: 0, bottom: 76, right: 0)
        tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 4, left: 0, bottom: 76, right: 0)
        tableView.separatorColor = UIColor.separator.withAlphaComponent(0.28)
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 64, bottom: 0, right: 16)
        tableView.register(CommentTableCell.self, forCellReuseIdentifier: CommentTableCell.reuseIdentifier)
        tableView.register(LoadMoreRepliesCell.self, forCellReuseIdentifier: LoadMoreRepliesCell.reuseIdentifier)
        view.addSubview(tableView)

        footerSpinner.hidesWhenStopped = true
        footerSpinner.translatesAutoresizingMaskIntoConstraints = false
        footerSpinnerContainer.addSubview(footerSpinner)
        NSLayoutConstraint.activate([
            footerSpinner.centerXAnchor.constraint(equalTo: footerSpinnerContainer.centerXAnchor),
            footerSpinner.centerYAnchor.constraint(equalTo: footerSpinnerContainer.centerYAnchor),
        ])

        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.text = l10n("no_comments_yet", fallback: "暂无评论")
        emptyLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.isHidden = true
        view.addSubview(emptyLabel)

        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.hidesWhenStopped = true
        view.addSubview(loadingIndicator)

        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerSeparator.topAnchor.constraint(equalTo: safe.topAnchor),
            headerSeparator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerSeparator.heightAnchor.constraint(equalToConstant: 0.5),

            tableView.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -20),

            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -20),

            errorStateView.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor),
            errorStateView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -80),
        ])
    }

    private func buildInputBar() {
        replyBanner.translatesAutoresizingMaskIntoConstraints = false
        replyBanner.cornerConfiguration = .corners(radius: 12)
        replyBanner.isHidden = true

        replyLabel.translatesAutoresizingMaskIntoConstraints = false
        replyLabel.font = .preferredFont(forTextStyle: .caption1)
        replyLabel.textColor = .secondaryLabel
        replyLabel.numberOfLines = 1
        replyLabel.lineBreakMode = .byTruncatingTail
        replyBanner.contentView.addSubview(replyLabel)

        clearReplyButton.translatesAutoresizingMaskIntoConstraints = false
        clearReplyButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearReplyButton.tintColor = .tertiaryLabel
        clearReplyButton.addTarget(self, action: #selector(clearReplyTarget), for: .touchUpInside)
        replyBanner.contentView.addSubview(clearReplyButton)

        inputBar.translatesAutoresizingMaskIntoConstraints = false
        inputBar.cornerConfiguration = .corners(radius: 23)

        var stampCfg = UIButton.Configuration.plain()
        stampCfg.image = UIImage(
            systemName: "face.smiling",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        )
        stampCfg.baseForegroundColor = .secondaryLabel
        stampCfg.contentInsets = .zero
        stampButton.configuration = stampCfg
        stampButton.translatesAutoresizingMaskIntoConstraints = false
        stampButton.accessibilityLabel = l10n("comment_stamps", fallback: "贴纸表情")
        stampButton.addTarget(self, action: #selector(handleToggleStampTray), for: .touchUpInside)

        inputTextView.translatesAutoresizingMaskIntoConstraints = false
        inputTextView.backgroundColor = .clear
        inputTextView.font = .preferredFont(forTextStyle: .body)
        inputTextView.adjustsFontForContentSizeCategory = true
        inputTextView.textColor = .label
        inputTextView.textContainerInset = UIEdgeInsets(top: 11, left: 2, bottom: 11, right: 2)
        inputTextView.textContainer.lineFragmentPadding = 0
        inputTextView.isScrollEnabled = false
        inputTextView.showsVerticalScrollIndicator = true
        inputTextView.returnKeyType = .default
        inputTextView.delegate = self
        inputTextView.accessibilityLabel = l10n("add_comment_placeholder", fallback: "添加评论…")

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.text = l10n("add_comment_placeholder", fallback: "添加评论…")
        placeholderLabel.font = .preferredFont(forTextStyle: .body)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.numberOfLines = 1
        placeholderLabel.lineBreakMode = .byTruncatingTail
        placeholderLabel.isUserInteractionEnabled = false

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

        inputBar.contentView.addSubview(stampButton)
        inputBar.contentView.addSubview(placeholderLabel)
        inputBar.contentView.addSubview(inputTextView)
        inputBar.contentView.addSubview(sendButton)

        stampTray.translatesAutoresizingMaskIntoConstraints = false
        stampTray.cornerConfiguration = .corners(radius: 20)
        stampTray.isHidden = true
        stampTray.contentView.addSubview(stampCollectionView)

        bottomDockStack.axis = .vertical
        bottomDockStack.alignment = .fill
        bottomDockStack.spacing = 6
        bottomDockStack.translatesAutoresizingMaskIntoConstraints = false
        bottomDockStack.addArrangedSubview(replyBanner)
        bottomDockStack.addArrangedSubview(inputBar)
        bottomDockStack.addArrangedSubview(stampTray)
        view.addSubview(bottomDockStack)

        let safe = view.safeAreaLayoutGuide
        let barHeight = inputBar.heightAnchor.constraint(equalToConstant: Self.inputBarMinHeight)
        inputBarHeightConstraint = barHeight
        NSLayoutConstraint.activate([
            bottomDockStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 14),
            bottomDockStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -14),
            bottomDockStack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -10),

            replyBanner.heightAnchor.constraint(equalToConstant: 32),

            barHeight,

            stampButton.leadingAnchor.constraint(equalTo: inputBar.contentView.leadingAnchor, constant: 6),
            stampButton.bottomAnchor.constraint(equalTo: inputBar.contentView.bottomAnchor, constant: -5),
            stampButton.widthAnchor.constraint(equalToConstant: 36),
            stampButton.heightAnchor.constraint(equalToConstant: 36),

            inputTextView.leadingAnchor.constraint(equalTo: stampButton.trailingAnchor, constant: 4),
            inputTextView.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),
            inputTextView.topAnchor.constraint(equalTo: inputBar.contentView.topAnchor),
            inputTextView.bottomAnchor.constraint(equalTo: inputBar.contentView.bottomAnchor),

            placeholderLabel.leadingAnchor.constraint(equalTo: inputTextView.leadingAnchor, constant: 2),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: sendButton.leadingAnchor, constant: -8),
            placeholderLabel.topAnchor.constraint(equalTo: inputTextView.topAnchor, constant: 11),

            sendButton.trailingAnchor.constraint(equalTo: inputBar.contentView.trailingAnchor, constant: -6),
            sendButton.bottomAnchor.constraint(equalTo: inputBar.contentView.bottomAnchor, constant: -6),
            sendButton.widthAnchor.constraint(equalToConstant: 34),
            sendButton.heightAnchor.constraint(equalToConstant: 34),

            replyLabel.leadingAnchor.constraint(equalTo: replyBanner.contentView.leadingAnchor, constant: 12),
            replyLabel.centerYAnchor.constraint(equalTo: replyBanner.contentView.centerYAnchor),
            replyLabel.trailingAnchor.constraint(lessThanOrEqualTo: clearReplyButton.leadingAnchor, constant: -6),

            clearReplyButton.trailingAnchor.constraint(equalTo: replyBanner.contentView.trailingAnchor, constant: -8),
            clearReplyButton.centerYAnchor.constraint(equalTo: replyBanner.contentView.centerYAnchor),
            clearReplyButton.widthAnchor.constraint(equalToConstant: 24),
            clearReplyButton.heightAnchor.constraint(equalToConstant: 24),

            stampTray.heightAnchor.constraint(equalToConstant: 196),
            stampCollectionView.topAnchor.constraint(equalTo: stampTray.contentView.topAnchor),
            stampCollectionView.leadingAnchor.constraint(equalTo: stampTray.contentView.leadingAnchor),
            stampCollectionView.trailingAnchor.constraint(equalTo: stampTray.contentView.trailingAnchor),
            stampCollectionView.bottomAnchor.constraint(equalTo: stampTray.contentView.bottomAnchor),
        ])
    }

    private func registerKeyboardObservers() {
        let center = NotificationCenter.default
        let willChange = center.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleKeyboardNotification(notification, isHiding: false)
        }
        let willHide = center.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleKeyboardNotification(notification, isHiding: true)
        }
        keyboardObservers = [willChange, willHide]
    }

    private func handleKeyboardNotification(_ notification: Notification, isHiding: Bool) {
        guard isViewLoaded, view.window != nil else { return }
        let userInfo = notification.userInfo
        let duration = (userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval) ?? 0.25
        let curveRaw = (userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? UInt(UIView.AnimationCurve.easeInOut.rawValue)

        let keyboardOverlap: CGFloat
        var endFrameHeight: CGFloat = 0
        if isHiding {
            keyboardOverlap = 0
        } else if let endFrameScreen = (userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue {
            endFrameHeight = endFrameScreen.height
            let endFrameInView: CGRect
            if let window = view.window {
                let frameInWindow = window.convert(endFrameScreen, from: nil)
                endFrameInView = view.convert(frameInWindow, from: window)
            } else {
                endFrameInView = view.convert(endFrameScreen, from: nil)
            }
            let intersection = view.bounds.intersection(endFrameInView)
            let isBottomDocked = !intersection.isNull && intersection.height > 0 && endFrameInView.maxY >= view.bounds.maxY - 2
            keyboardOverlap = isBottomDocked ? max(0, view.bounds.maxY - intersection.minY) : 0
        } else {
            keyboardOverlap = 0
        }

        if !isHiding && inputTextView.isFirstResponder && (keyboardOverlap > 0 || endFrameHeight > 80) {
            expandSheetToLargeDetentIfNeeded()
        }

        let applyInset = {
            self.updateBottomTableInset(keyboardOverlapOverride: keyboardOverlap)
        }

        if duration > 0 && !UIAccessibility.isReduceMotionEnabled {
            let options = UIView.AnimationOptions(rawValue: curveRaw << 16).union(.beginFromCurrentState)
            UIView.animate(withDuration: duration, delay: 0, options: options, animations: applyInset)
        } else {
            applyInset()
        }
    }

    private func estimatedDockHeight() -> CGFloat {
        var height: CGFloat = inputBarHeightConstraint?.constant ?? Self.inputBarMinHeight
        if !replyBanner.isHidden { height += 32 + 6 }
        if !stampTray.isHidden { height += 196 + 6 }
        return height
    }

    private func updateInputBarHeight(animated: Bool) {
        guard let barHeightConstraint = inputBarHeightConstraint else { return }
        let availableWidth = inputTextView.bounds.width
        guard availableWidth > 10 else { return }
        let font = inputTextView.font ?? .preferredFont(forTextStyle: .body)
        let verticalInset = inputTextView.textContainerInset.top + inputTextView.textContainerInset.bottom
        let maxHeight = ceil(font.lineHeight * CGFloat(Self.inputBarMaxLines) + verticalInset)
        let fitted = inputTextView.sizeThatFits(CGSize(width: availableWidth, height: .greatestFiniteMagnitude)).height
        let targetHeight = min(max(Self.inputBarMinHeight, ceil(fitted)), maxHeight)
        let shouldScroll = ceil(fitted) > maxHeight + 1.0

        if inputTextView.isScrollEnabled != shouldScroll {
            inputTextView.isScrollEnabled = shouldScroll
        }
        guard abs(barHeightConstraint.constant - targetHeight) > 0.5 else { return }
        barHeightConstraint.constant = targetHeight
        let apply = {
            self.bottomDockStack.layoutIfNeeded()
            self.view.layoutIfNeeded()
            self.updateBottomTableInset()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.16,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction],
                animations: apply
            )
        } else {
            apply()
        }
        if shouldScroll {
            inputTextView.scrollRangeToVisible(inputTextView.selectedRange)
        }
    }

    private func desiredBottomTableInset(keyboardOverlapOverride: CGFloat? = nil) -> CGFloat {
        let dockHeight = bottomDockStack.bounds.height > 1
            ? bottomDockStack.bounds.height
            : estimatedDockHeight()
        let safeFallback = view.safeAreaInsets.bottom + 10 + dockHeight + 12

        if let keyboardOverlapOverride {
            let base = max(view.safeAreaInsets.bottom, keyboardOverlapOverride)
            return max(safeFallback, base + 10 + dockHeight + 12)
        }

        if view.bounds.height > 1,
           bottomDockStack.bounds.height > 1,
           bottomDockStack.frame.minY >= 0,
           bottomDockStack.frame.minY <= view.bounds.maxY {
            let actualOccupied = view.bounds.maxY - bottomDockStack.frame.minY + 12
            return max(actualOccupied, safeFallback)
        }
        return safeFallback
    }

    private func updateBottomTableInset(keyboardOverlapOverride: CGFloat? = nil) {
        let bottom = desiredBottomTableInset(keyboardOverlapOverride: keyboardOverlapOverride)
        if abs(tableView.contentInset.bottom - bottom) > 0.5 {
            tableView.contentInset.bottom = bottom
        }
        if abs(tableView.verticalScrollIndicatorInsets.bottom - bottom) > 0.5 {
            tableView.verticalScrollIndicatorInsets.bottom = bottom
        }
    }

    private func setStampTrayVisible(_ visible: Bool, animated: Bool = true) {
        guard stampTray.isHidden == visible else { return }
        if visible {
            inputTextView.resignFirstResponder()
        }
        var cfg = stampButton.configuration
        cfg?.image = UIImage(
            systemName: visible ? "face.smiling.fill" : "face.smiling",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        )
        cfg?.baseForegroundColor = visible ? .tintColor : .secondaryLabel
        stampButton.configuration = cfg

        let changes = {
            self.stampTray.isHidden = !visible
            self.bottomDockStack.layoutIfNeeded()
            self.view.layoutIfNeeded()
            self.updateBottomTableInset()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.30, bounce: 0.08, animations: changes)
        } else {
            changes()
        }
    }

    private func rebuildDisplayRows() {
        var rows: [CommentRow] = []
        for parent in parentComments {
            rows.append(.comment(item: parent, isReply: false, parentId: nil))
            if expandedParentIDs.contains(parent.id) {
                let replies = repliesByParentID[parent.id] ?? []
                for reply in replies {
                    rows.append(.comment(item: reply, isReply: true, parentId: parent.id))
                }
                if let next = repliesNextUrlByParentID[parent.id], !next.isEmpty {
                    rows.append(.loadMoreReplies(parentId: parent.id))
                }
            }
        }
        displayRows = rows
    }

    private func updatePaginationFooter(loading: Bool) {
        if loading {
            footerSpinner.startAnimating()
            tableView.tableFooterView = footerSpinnerContainer
        } else {
            footerSpinner.stopAnimating()
            tableView.tableFooterView = nil
        }
    }

    // MARK: - Networking (Pagination & Replies)

    private func fetchComments(reset: Bool) {
        if reset {
            fetchGeneration += 1
            autoContinueCursors.removeAll()
            let gen = fetchGeneration
            fetchCommentsTask?.cancel()
            loadMoreCommentsTask?.cancel()
            loadMoreCommentsTask = nil
            isLoadingInitial = true
            isLoadingMore = false
            updatePaginationFooter(loading: false)
            errorStateView.hide()
            pendingTableHeightUpdateWorkItem?.cancel()
            pendingTableHeightUpdateWorkItem = nil
            aiFilterTasks.cancelAll()
            aiFilterPendingIDs.removeAll()
            activeTranslationHandles.values.forEach { $0.cancel() }
            activeTranslationHandles.removeAll()
            if parentComments.isEmpty {
                emptyLabel.isHidden = true
                loadingIndicator.startAnimating()
            }
            let targetID = artworkID
            let novel = isNovel
            fetchCommentsTask = Task { @MainActor [weak self] in
                let snapshot = await NativeCoreService.shared.fetchCommentsPage(
                    illustId: targetID,
                    isNovel: novel,
                    nextUrl: nil
                )
                guard let self, self.fetchGeneration == gen else { return }
                self.fetchCommentsTask = nil
                self.isLoadingInitial = false
                self.loadingIndicator.stopAnimating()

                if let error = snapshot.error, snapshot.items.isEmpty {
                    if self.parentComments.isEmpty {
                        self.emptyLabel.isHidden = true
                        self.errorStateView.show(message: error) { [weak self] in
                            self?.fetchComments(reset: true)
                        }
                    } else {
                        NativeHUD.showError(error)
                    }
                    return
                }

                self.errorStateView.hide()
                self.parentComments = self.filteringBlocked(snapshot.items)
                self.nextUrl = snapshot.nextUrl
                if let total = snapshot.totalComments {
                    let changed = self.totalCommentsCount != total
                    self.totalCommentsCount = total
                    if changed {
                        self.notifyCommentCountChanged(count: total, delta: 0)
                    }
                }
                self.updateTitle()
                self.rebuildDisplayRows()
                self.emptyLabel.isHidden = !self.parentComments.isEmpty
                self.tableView.reloadData()
                self.scheduleAIFilterForComments(self.parentComments, parentText: nil, generation: gen)
                if self.parentComments.isEmpty {
                    self.autoContinuePagingIfNeeded()
                }
            }
        } else {
            loadMoreCommentsIfNeeded()
        }
    }

    private func loadMoreCommentsIfNeeded() {
        guard !isLoadingInitial, !isLoadingMore,
              let cursor = nextUrl, !cursor.isEmpty else { return }
        let gen = fetchGeneration
        autoContinueCursors.insert(cursor)
        isLoadingMore = true
        updatePaginationFooter(loading: true)

        let targetID = artworkID
        let novel = isNovel
        loadMoreCommentsTask?.cancel()
        loadMoreCommentsTask = Task { @MainActor [weak self] in
            let snapshot = await NativeCoreService.shared.fetchCommentsPage(
                illustId: targetID,
                isNovel: novel,
                nextUrl: cursor
            )
            guard let self, self.fetchGeneration == gen else { return }
            self.loadMoreCommentsTask = nil
            self.isLoadingMore = false
            self.updatePaginationFooter(loading: false)
            if let error = snapshot.error {
                if self.parentComments.isEmpty {
                    self.emptyLabel.isHidden = false
                }
                NativeHUD.showError(error)
                return
            }
            self.nextUrl = snapshot.nextUrl
            if let total = snapshot.totalComments {
                let changed = self.totalCommentsCount != total
                self.totalCommentsCount = total
                self.updateTitle()
                if changed {
                    self.notifyCommentCountChanged(count: total, delta: 0)
                }
            }
            let existingIDs = Set(self.parentComments.map(\.id))
            let deduped = self.filteringBlocked(snapshot.items.filter { !existingIDs.contains($0.id) })
            if !deduped.isEmpty {
                self.autoContinueCursors.removeAll()
                self.parentComments.append(contentsOf: deduped)
                self.rebuildDisplayRows()
                self.emptyLabel.isHidden = true
                self.tableView.reloadData()
                self.scheduleAIFilterForComments(deduped, parentText: nil, generation: gen)
            } else {
                if !self.autoContinuePagingIfNeeded(), self.parentComments.isEmpty {
                    self.emptyLabel.isHidden = false
                }
            }
        }
    }

    private func toggleReplies(for parent: CommentDisplayItem) {
        PixAPHaptics.selection()
        let parentId = parent.id
        if expandedParentIDs.contains(parentId) {
            expandedParentIDs.remove(parentId)
            rebuildDisplayRows()
            tableView.reloadData()
            return
        }

        expandedParentIDs.insert(parentId)
        if repliesByParentID[parentId] != nil {
            rebuildDisplayRows()
            tableView.reloadData()
            return
        }

        fetchReplies(for: parentId, nextUrl: nil)
    }

    private func fetchReplies(for parentId: Int, nextUrl cursor: String?) {
        if cursor != nil {
            guard !loadingReplyParentIDs.contains(parentId) else { return }
        }
        let gen = (replyGenerationByParentID[parentId] ?? 0) + 1
        replyGenerationByParentID[parentId] = gen
        replyTasksByParentID[parentId]?.cancel()
        loadingReplyParentIDs.insert(parentId)
        tableView.reloadData()

        let novel = isNovel
        replyTasksByParentID[parentId] = Task { @MainActor [weak self] in
            let snapshot = await NativeCoreService.shared.fetchCommentReplies(
                commentId: parentId,
                isNovel: novel,
                nextUrl: cursor
            )
            guard let self, self.replyGenerationByParentID[parentId] == gen else { return }
            self.replyTasksByParentID.removeValue(forKey: parentId)
            self.loadingReplyParentIDs.remove(parentId)

            if let error = snapshot.error {
                if cursor == nil && self.repliesByParentID[parentId] == nil {
                    self.expandedParentIDs.remove(parentId)
                }
                NativeHUD.showError(error)
                self.rebuildDisplayRows()
                self.tableView.reloadData()
                return
            }

            let freshReplies: [CommentDisplayItem]
            if cursor == nil {
                freshReplies = self.filteringBlocked(snapshot.items)
                self.repliesByParentID[parentId] = freshReplies
            } else {
                var existing = self.repliesByParentID[parentId] ?? []
                let seen = Set(existing.map(\.id))
                freshReplies = self.filteringBlocked(snapshot.items.filter { !seen.contains($0.id) })
                existing.append(contentsOf: freshReplies)
                self.repliesByParentID[parentId] = existing
            }
            if let next = snapshot.nextUrl, !next.isEmpty {
                self.repliesNextUrlByParentID[parentId] = next
            } else {
                self.repliesNextUrlByParentID.removeValue(forKey: parentId)
            }
            self.rebuildDisplayRows()
            self.tableView.reloadData()
            let parentText = self.parentComments.first(where: { $0.id == parentId })?.comment
            self.scheduleAIFilterForComments(freshReplies, parentText: parentText, generation: self.fetchGeneration)
        }
    }

    // MARK: - User Actions

    @objc func handleClose() {
        dismiss(animated: true)
    }

    private func openUserProfile(
        userId: Int,
        userName: String,
        avatarPath: String?,
        avatarUrl: String?,
        sourceView: UIView
    ) {
        guard userId > 0 else { return }
        PixAPHaptics.selection()
        inputTextView.resignFirstResponder()
        let profileVC = UserProfileViewController(
            userId: userId,
            initialName: userName,
            initialAvatarPath: avatarPath,
            initialAvatarUrl: avatarUrl,
            entrySourceMode: isNovel ? .novel : .illust
        )
        PixAPProfileZoomPresenter.present(profileVC, userId: userId, from: self) { [weak sourceView] in
            sourceView
        }
    }

    @objc private func handleToggleStampTray() {
        PixAPHaptics.selection()
        setStampTrayVisible(stampTray.isHidden, animated: true)
    }

    private func handleTextChanged() {
        let rawText = inputTextView.text ?? ""
        placeholderLabel.isHidden = !rawText.isEmpty
        let hasText = !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        sendButton.isEnabled = hasText && !isSendingComment
        isModalInPresentation = hasText
        navigationController?.isModalInPresentation = hasText
    }

    private func beginReply(to item: CommentDisplayItem, parentThreadId: Int?) {
        PixAPHaptics.selection()
        replyingToID = item.id
        replyingParentThreadID = parentThreadId ?? item.id
        let prefix = l10n("replying_to_prefix", fallback: "回复")
        replyLabel.text = "\(prefix) @\(item.userName)"
        replyBanner.isHidden = false
        placeholderLabel.text = "\(prefix) @\(item.userName)…"
        setStampTrayVisible(false, animated: true)
        view.layoutIfNeeded()
        updateBottomTableInset()
        inputTextView.becomeFirstResponder()
    }

    @objc private func clearReplyTarget() {
        replyingToID = nil
        replyingParentThreadID = nil
        replyBanner.isHidden = true
        placeholderLabel.text = l10n("add_comment_placeholder", fallback: "添加评论…")
        view.layoutIfNeeded()
        updateBottomTableInset()
    }

    @objc func handleSend() {
        guard !isSendingComment else { return }
        let trimmed = inputTextView.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return }
        isSendingComment = true
        sendButton.isEnabled = false
        let parentId = replyingToID
        let threadId = replyingParentThreadID
        let targetID = artworkID
        let novel = isNovel

        Task { @MainActor [weak self] in
            let ok = await NativeCoreService.shared.postComment(
                illustId: targetID,
                isNovel: novel,
                comment: trimmed,
                parentCommentId: parentId,
                stampId: nil
            )
            guard let self else { return }
            self.isSendingComment = false
            if ok {
                self.inputTextView.text = ""
                self.handleTextChanged()
                self.updateInputBarHeight(animated: true)
                self.inputTextView.resignFirstResponder()
                self.clearReplyTarget()
                let nextCount = (self.totalCommentsCount ?? self.parentComments.count) + 1
                self.totalCommentsCount = nextCount
                self.updateTitle()
                self.notifyCommentCountChanged(count: nextCount, delta: 1)
                PixAPHaptics.notification(.success)
                self.refreshAfterPosting(threadId: threadId)
            } else {
                self.handleTextChanged()
                NativeHUD.showError(self.l10n("comment_send_failed", fallback: "发送评论失败"))
            }
        }
    }

    private func handleSendStamp(_ stamp: PixivOfficialStamp) {
        guard !isSendingStamp else { return }
        isSendingStamp = true
        PixAPHaptics.impact(.light)
        let parentId = replyingToID
        let threadId = replyingParentThreadID
        let targetID = artworkID
        let novel = isNovel

        Task { @MainActor [weak self] in
            let ok = await NativeCoreService.shared.postComment(
                illustId: targetID,
                isNovel: novel,
                comment: "",
                parentCommentId: parentId,
                stampId: stamp.id
            )
            guard let self else { return }
            self.isSendingStamp = false
            if ok {
                self.setStampTrayVisible(false, animated: true)
                self.clearReplyTarget()
                let nextCount = (self.totalCommentsCount ?? self.parentComments.count) + 1
                self.totalCommentsCount = nextCount
                self.updateTitle()
                self.notifyCommentCountChanged(count: nextCount, delta: 1)
                PixAPHaptics.notification(.success)
                self.refreshAfterPosting(threadId: threadId)
            } else {
                NativeHUD.showError(self.l10n("comment_send_failed", fallback: "发送评论失败"))
            }
        }
    }

    private func refreshAfterPosting(threadId: Int?) {
        fetchComments(reset: true)
        if let threadId {
            // Unconditionally clear cached replies for the target thread so re-expanding a
            // collapsed thread always fetches fresh replies including the newly posted one.
            repliesByParentID.removeValue(forKey: threadId)
            repliesNextUrlByParentID.removeValue(forKey: threadId)
            if expandedParentIDs.contains(threadId) {
                fetchReplies(for: threadId, nextUrl: nil)
            } else {
                replyGenerationByParentID[threadId] = (replyGenerationByParentID[threadId] ?? 0) + 1
                replyTasksByParentID.removeValue(forKey: threadId)?.cancel()
                loadingReplyParentIDs.remove(threadId)
            }
        }
    }

    // MARK: - Comment Blocking

    private func isOwnComment(_ item: CommentDisplayItem) -> Bool {
        guard let selfId = PixAPRuntime.shared.auth.activeScopeSnapshot.userId,
              !selfId.isEmpty else { return false }
        return String(item.userId) == selfId
    }

    private func blockCommentUser(_ item: CommentDisplayItem) {
        guard item.userId > 0 else { return }
        guard NativeCoreService.shared.blockCommentUser(userId: item.userId, name: item.userName) else {
            NativeHUD.showError(l10n("comment_block_failed", fallback: "屏蔽失败，请重试"))
            return
        }
        pruneBlockedComments()
        NativeHUD.showSuccess(l10n("comment_user_blocked", fallback: "已屏蔽此用户，其评论将不再显示"))
    }

    private func presentBlockKeywordPrompt() {
        let alert = UIAlertController(
            title: l10n("block_comment_keyword", fallback: "屏蔽关键词"),
            message: l10n(
                "block_comment_keyword_hint",
                fallback: "命中关键词或正则的评论将整条隐藏。可在「设置 → 内容过滤与屏蔽 → 评论屏蔽」中管理。"
            ),
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = self.l10n("block_comment_keyword_placeholder", fallback: "输入关键词或正则")
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(
            title: l10n("add_keyword_rule", fallback: "添加关键词"),
            style: .default
        ) { [weak self, weak alert] _ in
            self?.addKeywordRule(pattern: alert?.textFields?.first?.text ?? "", isRegex: false)
        })
        alert.addAction(UIAlertAction(
            title: l10n("add_regex_rule", fallback: "添加正则"),
            style: .default
        ) { [weak self, weak alert] _ in
            self?.addKeywordRule(pattern: alert?.textFields?.first?.text ?? "", isRegex: true)
        })
        alert.addAction(UIAlertAction(title: l10n("cancel", fallback: "取消"), style: .cancel))
        present(alert, animated: true)
    }

    private func addKeywordRule(pattern: String, isRegex: Bool) {
        if let validation = NativeCoreService.shared.addCommentKeywordRule(pattern: pattern, isRegex: isRegex) {
            NativeHUD.showError(Self.keywordRuleValidationMessage(validation, l10n: l10n))
            return
        }
        pruneBlockedComments()
        NativeHUD.showSuccess(l10n("comment_keyword_blocked", fallback: "已添加屏蔽规则，命中的评论将不再显示"))
    }

    static func keywordRuleValidationMessage(
        _ validation: CommentKeywordRuleValidation,
        l10n: (String, String) -> String
    ) -> String {
        switch validation {
        case .valid:
            return ""
        case .empty:
            return l10n("comment_rule_empty", "规则不能为空")
        case .tooLong(let limit):
            return String(format: l10n("comment_rule_too_long_format", "规则过长，最多 %d 字"), limit)
        case .invalidRegex:
            return l10n("comment_rule_invalid_regex", "正则表达式不合法")
        case .riskyRegex:
            return l10n("comment_rule_risky_regex", "该正则可能导致卡死（嵌套量词、被量化的分支组、反向引用或过多的可变长片段组合），已被拒绝")
        case .duplicate:
            return l10n("comment_rule_duplicate", "已有相同规则")
        }
    }

    private func filteringBlocked(_ items: [CommentDisplayItem]) -> [CommentDisplayItem] {
        let snap = PixAPRuntime.shared.makeCommentBlockSnapshot(isSensitiveWork: translationContext.isR18)
        guard !snap.isEmpty else { return items }
        return items.filter { !snap.isBlocked(commentId: $0.id, userId: $0.userId, commentText: $0.comment) }
    }

    private func pruneBlockedComments() {
        guard isViewLoaded else { return }
        let snap = PixAPRuntime.shared.makeCommentBlockSnapshot(isSensitiveWork: translationContext.isR18)
        guard !snap.isEmpty else { return }
        let isBlocked: (CommentDisplayItem) -> Bool = {
            snap.isBlocked(commentId: $0.id, userId: $0.userId, commentText: $0.comment)
        }

        var removedIds = Set<Int>()
        let removedParents = parentComments.filter(isBlocked)
        for parent in removedParents {
            removedIds.insert(parent.id)
            if let orphanedReplies = repliesByParentID.removeValue(forKey: parent.id) {
                for reply in orphanedReplies { removedIds.insert(reply.id) }
            }
            repliesNextUrlByParentID.removeValue(forKey: parent.id)
            expandedParentIDs.remove(parent.id)
            loadingReplyParentIDs.remove(parent.id)
            replyGenerationByParentID[parent.id] = (replyGenerationByParentID[parent.id] ?? 0) + 1
            replyTasksByParentID.removeValue(forKey: parent.id)?.cancel()
        }
        parentComments.removeAll(where: isBlocked)
        for key in Array(repliesByParentID.keys) {
            let before = repliesByParentID[key] ?? []
            let kept = before.filter { !isBlocked($0) }
            if kept.count != before.count {
                for reply in before where isBlocked(reply) { removedIds.insert(reply.id) }
                repliesByParentID[key] = kept
            }
        }
        guard !removedIds.isEmpty else { return }

        for id in removedIds {
            activeTranslationHandles.removeValue(forKey: id)?.cancel()
            translatedComments.removeValue(forKey: id)
            showingOriginalIDs.remove(id)
        }
        if let replyingToID, removedIds.contains(replyingToID) {
            clearReplyTarget()
        } else if let replyingParentThreadID, removedIds.contains(replyingParentThreadID) {
            clearReplyTarget()
        }
        if !removedParents.isEmpty, let current = totalCommentsCount {
            let nextCount = max(0, current - removedParents.count)
            totalCommentsCount = nextCount
            updateTitle()
            notifyCommentCountChanged(count: nextCount, delta: -removedParents.count)
        }
        rebuildDisplayRows()
        emptyLabel.isHidden = !parentComments.isEmpty || isLoadingInitial
        tableView.reloadData()
        if parentComments.isEmpty {
            autoContinuePagingIfNeeded()
        }
    }

    @discardableResult
    private func autoContinuePagingIfNeeded() -> Bool {
        guard !isLoadingInitial, !isLoadingMore,
              let next = nextUrl, !next.isEmpty,
              autoContinueCursors.count < 50,
              !autoContinueCursors.contains(next) else { return false }
        autoContinueCursors.insert(next)
        emptyLabel.isHidden = true
        loadMoreCommentsIfNeeded()
        return true
    }

    // MARK: - UITextViewDelegate

    func textViewDidBeginEditing(_ textView: UITextView) {
        if !stampTray.isHidden {
            setStampTrayVisible(false, animated: true)
        }
        expandSheetToLargeDetentIfNeeded()
    }

    func textViewDidChange(_ textView: UITextView) {
        handleTextChanged()
        updateInputBarHeight(animated: true)
    }

    // MARK: - UITableViewDataSource & Delegate

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        displayRows.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard displayRows.indices.contains(indexPath.row) else {
            return UITableViewCell()
        }
        switch displayRows[indexPath.row] {
        case .loadMoreReplies(let parentId):
            let cell = tableView.dequeueReusableCell(
                withIdentifier: LoadMoreRepliesCell.reuseIdentifier,
                for: indexPath
            ) as! LoadMoreRepliesCell
            let isLoading = loadingReplyParentIDs.contains(parentId)
            cell.configure(
                title: l10n("load_more_replies", fallback: "加载更多回复"),
                isLoading: isLoading
            )
            return cell

        case .comment(let item, let isReply, let parentId):
            let cell = tableView.dequeueReusableCell(
                withIdentifier: CommentTableCell.reuseIdentifier,
                for: indexPath
            ) as! CommentTableCell
            let translated = translatedComments[item.id]
            let showingOriginal = showingOriginalIDs.contains(item.id)
            let isExpanded = !isReply && expandedParentIDs.contains(item.id)
            let isLoadingReplies = !isReply && loadingReplyParentIDs.contains(item.id)
            let loadedReplyCount = !isReply ? (repliesByParentID[item.id]?.count ?? 0) : 0

            cell.configure(
                with: item,
                isReply: isReply,
                isExpandedReplies: isExpanded,
                isLoadingReplies: isLoadingReplies,
                loadedReplyCount: loadedReplyCount,
                translatedText: translated,
                showingOriginal: showingOriginal,
                onTapUser: { [weak self] userId, userName, sourceView in
                    self?.openUserProfile(
                        userId: userId,
                        userName: userName,
                        avatarPath: item.avatarPath,
                        avatarUrl: item.avatarUrl,
                        sourceView: sourceView
                    )
                },
                onToggleTranslation: { [weak self, weak cell] in
                    guard let self else { return }
                    if self.showingOriginalIDs.contains(item.id) {
                        self.showingOriginalIDs.remove(item.id)
                    } else {
                        self.showingOriginalIDs.insert(item.id)
                    }
                    let nowOriginal = self.showingOriginalIDs.contains(item.id)
                    let targetText = nowOriginal ? item.comment : (self.translatedComments[item.id] ?? item.comment)
                    let beforeHeight = cell?.measuredContentHeight() ?? 0
                    cell?.applyTranslatedText(targetText, showingOriginal: nowOriginal, animated: true)
                    let afterHeight = cell?.measuredContentHeight() ?? beforeHeight
                    if abs(afterHeight - beforeHeight) > 0.5 {
                        self.tableView.beginUpdates()
                        self.tableView.endUpdates()
                    }
                },
                onReply: { [weak self] in
                    self?.beginReply(to: item, parentThreadId: parentId)
                },
                onToggleReplies: { [weak self] in
                    self?.toggleReplies(for: item)
                }
            )

            requestTranslationIfNeeded(for: item, cell: cell, isDuringCellForRow: true)
            return cell
        }
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if indexPath.row >= max(0, displayRows.count - 3) {
            loadMoreCommentsIfNeeded()
        }
    }

    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        let commentID: Int?
        if let commentCell = cell as? CommentTableCell, let id = commentCell.displayedCommentID {
            commentID = id
        } else if displayRows.indices.contains(indexPath.row),
                  case .comment(let item, _, _) = displayRows[indexPath.row] {
            commentID = item.id
        } else {
            commentID = nil
        }
        guard let commentID else { return }
        let stillVisible = tableView.visibleCells
            .compactMap { $0 as? CommentTableCell }
            .contains { $0 !== cell && $0.displayedCommentID == commentID }
        if !stillVisible {
            activeTranslationHandles.removeValue(forKey: commentID)?.cancel()
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard displayRows.indices.contains(indexPath.row) else { return }
        switch displayRows[indexPath.row] {
        case .loadMoreReplies(let parentId):
            if let cursor = repliesNextUrlByParentID[parentId] {
                PixAPHaptics.selection()
                fetchReplies(for: parentId, nextUrl: cursor)
            }
        case .comment(let item, let isReply, let parentId):
            if isReply {
                beginReply(to: item, parentThreadId: parentId)
            }
        }
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard displayRows.indices.contains(indexPath.row),
              case .comment(let item, _, let parentId) = displayRows[indexPath.row] else {
            return nil
        }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            var actions: [UIMenuElement] = [
                UIAction(
                    title: self.l10n("reply_comment", fallback: "回复"),
                    image: UIImage(systemName: "arrowshape.turn.up.left")
                ) { [weak self] _ in
                    self?.beginReply(to: item, parentThreadId: parentId)
                }
            ]
            if !item.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                actions.append(
                    UIAction(
                        title: self.l10n("copy_comment", fallback: "复制评论"),
                        image: UIImage(systemName: "doc.on.doc")
                    ) { [weak self] _ in
                        guard let self else { return }
                        UIPasteboard.general.string = item.comment
                        NativeHUD.showSuccess(self.l10n("comment_copied", fallback: "已复制评论"))
                    }
                )
            }
            var blockActions: [UIAction] = []
            if item.userId > 0, !self.isOwnComment(item) {
                blockActions.append(
                    UIAction(
                        title: self.l10n("block_comment_user", fallback: "屏蔽此用户"),
                        image: UIImage(systemName: "person.slash"),
                        attributes: .destructive
                    ) { [weak self] _ in
                        self?.blockCommentUser(item)
                    }
                )
            }
            blockActions.append(
                UIAction(
                    title: self.l10n("block_comment_keyword", fallback: "屏蔽关键词"),
                    image: UIImage(systemName: "eye.slash")
                ) { [weak self] _ in
                    self?.presentBlockKeywordPrompt()
                }
            )
            actions.append(UIMenu(title: "", options: .displayInline, children: blockActions))
            return UIMenu(title: "", children: actions)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === tableView, !isLoadingInitial, !isLoadingMore, nextUrl != nil else { return }
        let remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + scrollView.bounds.height)
        if remaining < 280 {
            loadMoreCommentsIfNeeded()
        }
    }

    // MARK: - Stamp Picker CollectionView DataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        PixivOfficialStamp.catalog.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CommentStampCell.reuseIdentifier,
            for: indexPath
        ) as! CommentStampCell
        let stamp = PixivOfficialStamp.catalog[indexPath.item]
        cell.configure(with: stamp)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard PixivOfficialStamp.catalog.indices.contains(indexPath.item) else { return }
        handleSendStamp(PixivOfficialStamp.catalog[indexPath.item])
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let cols: CGFloat = 5
        let inset: CGFloat = 12
        let spacing: CGFloat = 8
        let available = max(200, collectionView.bounds.width - inset * 2 - spacing * (cols - 1))
        let side = floor(available / cols)
        return CGSize(width: side, height: side)
    }

    // MARK: - AI Comment Translation

    private func requestTranslationIfNeeded(
        for item: CommentDisplayItem,
        cell: CommentTableCell?,
        isDuringCellForRow: Bool
    ) {
        guard translatedComments[item.id] == nil,
              activeTranslationHandles[item.id] == nil,
              !aiFilterPendingIDs.contains(item.id),
              TranslationService.shared.canTranslateComments,
              !item.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        var isSyncCall = true
        var completedSynchronously = false
        let handle = TranslationService.shared.translate(
            text: item.comment,
            priority: .high,
            context: translationContext,
            debounceMs: 80
        ) { [weak self, weak cell] result in
            let ranSynchronously = isSyncCall
            if ranSynchronously {
                completedSynchronously = true
            }
            guard let self else { return }
            self.activeTranslationHandles.removeValue(forKey: item.id)
            guard case .translated(let out, let fromCache) = result, out != item.comment else { return }
            self.translatedComments[item.id] = out

            let showOrig = self.showingOriginalIDs.contains(item.id)
            if ranSynchronously && isDuringCellForRow, let cell {
                cell.setHasTranslation(true, showingOriginal: showOrig)
                if !showOrig {
                    cell.applyTranslatedText(out, showingOriginal: false, animated: false)
                }
                return
            }

            guard let row = self.displayRows.firstIndex(where: {
                if case .comment(let rowItem, _, _) = $0 { return rowItem.id == item.id }
                return false
            }),
                  let visibleCell = self.tableView.cellForRow(at: IndexPath(row: row, section: 0)) as? CommentTableCell else {
                return
            }
            visibleCell.setHasTranslation(true, showingOriginal: showOrig)
            if !showOrig {
                let beforeHeight = visibleCell.measuredContentHeight()
                visibleCell.applyTranslatedText(out, showingOriginal: false, animated: !fromCache)
                let afterHeight = visibleCell.measuredContentHeight()
                if abs(afterHeight - beforeHeight) > 0.5 {
                    self.scheduleCoalescedTableHeightUpdate()
                }
            }
        }
        isSyncCall = false
        if !completedSynchronously {
            activeTranslationHandles[item.id] = handle
        }
    }

    private func scheduleCoalescedTableHeightUpdate() {
        guard pendingTableHeightUpdateWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingTableHeightUpdateWorkItem = nil
            guard self.isViewLoaded, self.view.window != nil else { return }
            UIView.performWithoutAnimation {
                self.tableView.beginUpdates()
                self.tableView.endUpdates()
            }
        }
        pendingTableHeightUpdateWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    // MARK: - Fused AI Filter + Translation & 3-Zone Viewport-Safe Removal

    private func scheduleAIFilterForComments(
        _ items: [CommentDisplayItem],
        parentText: String?,
        generation: Int
    ) {
        let settings = PixAPRuntime.shared.settings
        let transSnap = TranslationSettingsStore.shared.snapshot
        let filterJunk = settings.filterJunkContentEnabled
        let filterOffensive = settings.filterOffensiveContentEnabled
        guard (filterJunk || filterOffensive),
              settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: transSnap) else {
            return
        }

        let candidates: [AIFilterCommentCandidate] = items.compactMap { item in
            let text = item.comment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !isOwnComment(item) else { return nil }
            return AIFilterCommentCandidate(
                id: item.id,
                userId: item.userId,
                authorName: item.userName,
                text: text,
                artworkTitle: translationContext.artworkTitle,
                parentText: parentText,
                isSensitive: translationContext.isR18
            )
        }
        guard !candidates.isEmpty else { return }

        let candidateIDs = Set(candidates.map(\.id))
        aiFilterPendingIDs.formUnion(candidateIDs)
        let wantTranslation = TranslationService.shared.canTranslateComments

        let task = Task { [weak self] in
            let outcome = await AIContentFilterEngine.shared.evaluateComments(
                candidates,
                filterJunk: filterJunk,
                filterOffensive: filterOffensive,
                wantTranslation: wantTranslation,
                config: transSnap
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.fetchGeneration == generation else { return }
                self.aiFilterPendingIDs.subtract(candidateIDs)
                self.applyFusedAITranslations(outcome.translationsByID)
                let blockedIDs = outcome.blockedIDs
                if !blockedIDs.isEmpty {
                    self.applyViewportSafeAICommentRemoval(blockedIDs: blockedIDs)
                }
                // For any surviving comments that still need translation (e.g. cached/fallback),
                // let standard TranslationService pick them up cleanly.
                self.resumeVisibleCommentTranslations()
            }
        }
        aiFilterTasks.track(task)
    }

    private func applyFusedAITranslations(_ translations: [Int: String]) {
        guard !translations.isEmpty else { return }
        var needsHeightUpdate = false
        for (commentID, translated) in translations {
            translatedComments[commentID] = translated
            activeTranslationHandles.removeValue(forKey: commentID)?.cancel()
            guard let row = displayRows.firstIndex(where: {
                if case .comment(let rowItem, _, _) = $0 { return rowItem.id == commentID }
                return false
            }),
                  let visibleCell = tableView.cellForRow(at: IndexPath(row: row, section: 0)) as? CommentTableCell else {
                continue
            }
            let showOrig = showingOriginalIDs.contains(commentID)
            visibleCell.setHasTranslation(true, showingOriginal: showOrig)
            if !showOrig {
                let beforeHeight = visibleCell.measuredContentHeight()
                visibleCell.applyTranslatedText(translated, showingOriginal: false, animated: true)
                let afterHeight = visibleCell.measuredContentHeight()
                if abs(afterHeight - beforeHeight) > 0.5 {
                    needsHeightUpdate = true
                }
            }
        }
        if needsHeightUpdate {
            scheduleCoalescedTableHeightUpdate()
        }
    }

    /// Enforces 3-zone viewport-safe removal for async AI verdicts:
    /// 1. Already scrolled past above viewport (`rect.maxY <= visibleTopY`) -> NEVER remove (no scroll jump).
    /// 2. Inside viewport -> smooth `.fade` batch removal with refill animation.
    /// 3. Below viewport -> silent direct removal without animation.
    private func applyViewportSafeAICommentRemoval(blockedIDs: Set<Int>) {
        guard isViewLoaded, !blockedIDs.isEmpty, !displayRows.isEmpty else { return }
        let oldRowCount = displayRows.count
        let canBatch = tableView.window != nil
            && tableView.bounds.height > 1
            && tableView.numberOfSections > 0
            && tableView.numberOfRows(inSection: 0) == oldRowCount

        var visibleBlockedIDs: Set<Int> = []
        var belowBlockedIDs: Set<Int> = []

        if canBatch {
            let visibleTopY = tableView.contentOffset.y + tableView.adjustedContentInset.top
            let visibleBottomY = tableView.contentOffset.y + tableView.bounds.height

            for (rowIdx, row) in displayRows.enumerated() {
                guard case .comment(let item, _, _) = row, blockedIDs.contains(item.id) else { continue }
                let rect = tableView.rectForRow(at: IndexPath(row: rowIdx, section: 0))
                if rect.height <= 0.5 {
                    belowBlockedIDs.insert(item.id)
                } else if rect.maxY <= visibleTopY + 1.0 {
                    // Already scrolled past above top edge -> do not kill.
                    continue
                } else if rect.minY < visibleBottomY {
                    visibleBlockedIDs.insert(item.id)
                } else {
                    belowBlockedIDs.insert(item.id)
                }
            }
        } else {
            // Off-window or unlaid-out table -> safely remove all blocked entries and reloadData.
            for row in displayRows {
                if case .comment(let item, _, _) = row, blockedIDs.contains(item.id) {
                    belowBlockedIDs.insert(item.id)
                }
            }
        }

        let removableIDs = visibleBlockedIDs.union(belowBlockedIDs)
        guard !removableIDs.isEmpty else { return }

        // Collect all affected row indices BEFORE mutating data source (including replies of removed parents)
        var removedParentIDs: Set<Int> = []
        for parent in parentComments where removableIDs.contains(parent.id) {
            removedParentIDs.insert(parent.id)
        }
        var deleteRowIndices: [Int] = []
        for (rowIdx, row) in displayRows.enumerated() {
            switch row {
            case .comment(let item, _, let parentId):
                if removableIDs.contains(item.id) || (parentId.map { removedParentIDs.contains($0) } ?? false) {
                    deleteRowIndices.append(rowIdx)
                }
            case .loadMoreReplies(let parentId):
                if removedParentIDs.contains(parentId) {
                    deleteRowIndices.append(rowIdx)
                }
            }
        }
        guard !deleteRowIndices.isEmpty else { return }

        // Mutate underlying data stores
        var allClearedIDs = removableIDs
        for pid in removedParentIDs {
            if let orphaned = repliesByParentID.removeValue(forKey: pid) {
                for r in orphaned { allClearedIDs.insert(r.id) }
            }
            repliesNextUrlByParentID.removeValue(forKey: pid)
            expandedParentIDs.remove(pid)
            loadingReplyParentIDs.remove(pid)
            replyGenerationByParentID[pid] = (replyGenerationByParentID[pid] ?? 0) + 1
            replyTasksByParentID.removeValue(forKey: pid)?.cancel()
        }
        parentComments.removeAll { removedParentIDs.contains($0.id) }
        for key in Array(repliesByParentID.keys) {
            repliesByParentID[key]?.removeAll { removableIDs.contains($0.id) }
        }
        for id in allClearedIDs {
            activeTranslationHandles.removeValue(forKey: id)?.cancel()
            translatedComments.removeValue(forKey: id)
            showingOriginalIDs.remove(id)
        }
        if let replyingToID, allClearedIDs.contains(replyingToID) {
            clearReplyTarget()
        } else if let replyingParentThreadID, allClearedIDs.contains(replyingParentThreadID) {
            clearReplyTarget()
        }

        rebuildDisplayRows()
        emptyLabel.isHidden = !parentComments.isEmpty || isLoadingInitial

        if !canBatch || (oldRowCount - deleteRowIndices.count != displayRows.count) {
            tableView.reloadData()
        } else {
            let deleteIndexPaths = deleteRowIndices.map { IndexPath(row: $0, section: 0) }
            let savedOffset = tableView.contentOffset
            let hasVisible = !visibleBlockedIDs.isEmpty

            if hasVisible && !UIAccessibility.isReduceMotionEnabled {
                tableView.performBatchUpdates({
                    tableView.deleteRows(at: deleteIndexPaths, with: .fade)
                }, completion: { [weak self] _ in
                    guard let self else { return }
                    let minY = -self.tableView.adjustedContentInset.top
                    let maxY = max(minY, self.tableView.contentSize.height + self.tableView.adjustedContentInset.bottom - self.tableView.bounds.height)
                    let clampedY = min(max(savedOffset.y, minY), maxY)
                    if abs(self.tableView.contentOffset.y - clampedY) > 1.0 && !self.tableView.isDragging && !self.tableView.isDecelerating {
                        self.tableView.setContentOffset(CGPoint(x: savedOffset.x, y: clampedY), animated: false)
                    }
                })
            } else {
                UIView.performWithoutAnimation {
                    tableView.performBatchUpdates({
                        tableView.deleteRows(at: deleteIndexPaths, with: .none)
                    }, completion: nil)
                }
            }
        }

        if parentComments.isEmpty {
            autoContinuePagingIfNeeded()
        }
    }
}

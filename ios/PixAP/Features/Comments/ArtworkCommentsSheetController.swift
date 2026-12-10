import PixAPCore
import UIKit

/// Native iOS sheet controller for viewing and posting artwork comments.
///
/// Supports cursor pagination, `NativeErrorStateView` retry, expandable threaded replies,
/// official Pixiv stamp picker (`PixivOfficialStamp.catalog`), AI comment translation,
/// and long-press context menus (reply, copy, mute).
final class ArtworkCommentsSheetController: UIViewController,
    UITableViewDataSource,
    UITableViewDelegate,
    UITextFieldDelegate,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout {

    private enum CommentRow {
        case comment(item: CommentDisplayItem, isReply: Bool, parentId: Int?)
        case loadMoreReplies(parentId: Int)
    }

    private let artworkID: Int
    private let isNovel: Bool
    private let translationContext: TranslationContext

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
    private let textField = UITextField()
    private let sendButton = UIButton(type: .system)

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
    private var keyboardObservers: [NSObjectProtocol] = []

    // Translation & reply composition state
    private var translatedComments: [Int: String] = [:]
    private var showingOriginalIDs: Set<Int> = []
    private var activeTranslationHandles: [Int: TranslationHandle] = [:]
    private var replyingToID: Int?
    private var replyingToName: String?
    private var replyingParentThreadID: Int?

    init(
        artworkID: Int,
        translationContext: TranslationContext = .none,
        isNovel: Bool = false
    ) {
        self.artworkID = artworkID
        self.isNovel = isNovel
        self.translationContext = translationContext
        super.init(nibName: nil, bundle: nil)
    }

    deinit {
        keyboardObservers.forEach { NotificationCenter.default.removeObserver($0) }
        pendingTableHeightUpdateWorkItem?.cancel()
        fetchCommentsTask?.cancel()
        loadMoreCommentsTask?.cancel()
        replyTasksByParentID.values.forEach { $0.cancel() }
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

    private func l10n(_ key: String, fallback: String) -> String {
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
        // that needs an explicit Liquid Glass backdrop. On iPhone `.pageSheet`, iOS 26/27
        // already provides the native Liquid Glass sheet surface — adding a second full-screen
        // UIGlassEffect causes double-wrapped glass washout.
        let needsCustomBackdrop = (navigationController?.modalPresentationStyle == .custom)
            || (UIDevice.current.isPadOrMac)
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
        inputBar.cornerConfiguration = .capsule()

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

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.placeholder = l10n("add_comment_placeholder", fallback: "添加评论…")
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

        inputBar.contentView.addSubview(stampButton)
        inputBar.contentView.addSubview(textField)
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
        NSLayoutConstraint.activate([
            bottomDockStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 14),
            bottomDockStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -14),
            bottomDockStack.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -10),

            replyBanner.heightAnchor.constraint(equalToConstant: 32),

            inputBar.heightAnchor.constraint(equalToConstant: 46),

            stampButton.leadingAnchor.constraint(equalTo: inputBar.contentView.leadingAnchor, constant: 6),
            stampButton.centerYAnchor.constraint(equalTo: inputBar.contentView.centerYAnchor),
            stampButton.widthAnchor.constraint(equalToConstant: 36),
            stampButton.heightAnchor.constraint(equalToConstant: 36),

            textField.leadingAnchor.constraint(equalTo: stampButton.trailingAnchor, constant: 4),
            textField.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),
            textField.topAnchor.constraint(equalTo: inputBar.contentView.topAnchor),
            textField.bottomAnchor.constraint(equalTo: inputBar.contentView.bottomAnchor),

            sendButton.trailingAnchor.constraint(equalTo: inputBar.contentView.trailingAnchor, constant: -6),
            sendButton.centerYAnchor.constraint(equalTo: inputBar.contentView.centerYAnchor),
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

        if !isHiding && textField.isFirstResponder && (keyboardOverlap > 0 || endFrameHeight > 80) {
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
        var height: CGFloat = 46
        if !replyBanner.isHidden { height += 32 + 6 }
        if !stampTray.isHidden { height += 196 + 6 }
        return height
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
            textField.resignFirstResponder()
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
                self.parentComments = snapshot.items
                self.nextUrl = snapshot.nextUrl
                if let total = snapshot.totalComments {
                    self.totalCommentsCount = total
                }
                self.updateTitle()
                self.rebuildDisplayRows()
                self.emptyLabel.isHidden = !self.parentComments.isEmpty
                self.tableView.reloadData()
            }
        } else {
            loadMoreCommentsIfNeeded()
        }
    }

    private func loadMoreCommentsIfNeeded() {
        guard !isLoadingInitial, !isLoadingMore,
              let cursor = nextUrl, !cursor.isEmpty else { return }
        let gen = fetchGeneration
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
                NativeHUD.showError(error)
                return
            }
            self.nextUrl = snapshot.nextUrl
            if let total = snapshot.totalComments {
                self.totalCommentsCount = total
                self.updateTitle()
            }
            let existingIDs = Set(self.parentComments.map(\.id))
            let deduped = snapshot.items.filter { !existingIDs.contains($0.id) }
            if !deduped.isEmpty {
                self.parentComments.append(contentsOf: deduped)
                self.rebuildDisplayRows()
                self.tableView.reloadData()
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

            if cursor == nil {
                self.repliesByParentID[parentId] = snapshot.items
            } else {
                var existing = self.repliesByParentID[parentId] ?? []
                let seen = Set(existing.map(\.id))
                existing.append(contentsOf: snapshot.items.filter { !seen.contains($0.id) })
                self.repliesByParentID[parentId] = existing
            }
            if let next = snapshot.nextUrl, !next.isEmpty {
                self.repliesNextUrlByParentID[parentId] = next
            } else {
                self.repliesNextUrlByParentID.removeValue(forKey: parentId)
            }
            self.rebuildDisplayRows()
            self.tableView.reloadData()
        }
    }

    // MARK: - User Actions

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleToggleStampTray() {
        PixAPHaptics.selection()
        setStampTrayVisible(stampTray.isHidden, animated: true)
    }

    @objc private func handleTextChanged() {
        let hasText = !(textField.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        sendButton.isEnabled = hasText && !isSendingComment
    }

    private func beginReply(to item: CommentDisplayItem, parentThreadId: Int?) {
        PixAPHaptics.selection()
        replyingToID = item.id
        replyingToName = item.userName
        replyingParentThreadID = parentThreadId ?? item.id
        let prefix = l10n("replying_to_prefix", fallback: "回复")
        replyLabel.text = "\(prefix) @\(item.userName)"
        replyBanner.isHidden = false
        textField.placeholder = "\(prefix) @\(item.userName)…"
        setStampTrayVisible(false, animated: true)
        view.layoutIfNeeded()
        updateBottomTableInset()
        textField.becomeFirstResponder()
    }

    @objc private func clearReplyTarget() {
        replyingToID = nil
        replyingToName = nil
        replyingParentThreadID = nil
        replyBanner.isHidden = true
        textField.placeholder = l10n("add_comment_placeholder", fallback: "添加评论…")
        view.layoutIfNeeded()
        updateBottomTableInset()
    }

    @objc private func handleSend() {
        guard !isSendingComment else { return }
        let trimmed = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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
                self.textField.text = ""
                self.handleTextChanged()
                self.textField.resignFirstResponder()
                self.clearReplyTarget()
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

    private func muteComment(_ item: CommentDisplayItem) {
        let summary = item.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        let summaryText = summary.isEmpty ? item.userName : String(summary.prefix(40))
        NativeCoreService.shared.muteComment(commentId: item.id, summary: summaryText)

        activeTranslationHandles.removeValue(forKey: item.id)?.cancel()
        parentComments.removeAll { $0.id == item.id }
        for key in Array(repliesByParentID.keys) {
            repliesByParentID[key]?.removeAll { $0.id == item.id }
        }
        rebuildDisplayRows()
        emptyLabel.isHidden = !parentComments.isEmpty
        tableView.reloadData()
        NativeHUD.showSuccess(l10n("comment_muted", fallback: "已屏蔽此评论"))
    }

    // MARK: - UITextFieldDelegate

    func textFieldDidBeginEditing(_ textField: UITextField) {
        if !stampTray.isHidden {
            setStampTrayVisible(false, animated: true)
        }
        expandSheetToLargeDetentIfNeeded()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        handleSend()
        return false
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
            var actions: [UIAction] = [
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
            actions.append(
                UIAction(
                    title: self.l10n("mute_comment", fallback: "屏蔽此评论"),
                    image: UIImage(systemName: "eye.slash"),
                    attributes: .destructive
                ) { [weak self] _ in
                    self?.muteComment(item)
                }
            )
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
}

private final class CommentTableCell: UITableViewCell {
    static let reuseIdentifier = "CommentTableCell"

    private let replyGuideLine = UIView()
    private let avatarView = UIImageView()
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
    private var avatarToken: UUID?
    private var stampToken: UUID?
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
        onToggleTranslation: @escaping () -> Void,
        onReply: @escaping () -> Void,
        onToggleReplies: @escaping () -> Void
    ) {
        let lang = PixAPRuntime.shared.settings.language
        self.displayedCommentID = item.id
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
            stampContainer.isHidden = false
            let fallbackEmoji = PixivOfficialStamp.catalog.first { $0.urlString == stampUrl }?.label ?? "✨"
            stampEmojiFallbackLabel.text = fallbackEmoji
            stampEmojiFallbackLabel.isHidden = false
            if !PixAPRuntime.shared.isDemoMode {
                if let cached = NativeArtworkImageLoader.shared.cachedImage(path: nil, url: stampUrl) {
                    stampImageView.image = cached
                    stampEmojiFallbackLabel.isHidden = true
                } else {
                    stampToken = NativeArtworkImageLoader.shared.loadImage(path: nil, url: stampUrl) { [weak self] img in
                        guard let self, let img else { return }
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
        contentView.addSubview(avatarView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        dateLabel.font = .preferredFont(forTextStyle: .caption2)
        dateLabel.textColor = .secondaryLabel
        dateLabel.numberOfLines = 1
        dateLabel.lineBreakMode = .byClipping
        dateLabel.setContentHuggingPriority(.required, for: .horizontal)
        dateLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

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
        headerRow.addArrangedSubview(dateLabel)
        headerRow.addArrangedSubview(headerSpacer)
        headerRow.addArrangedSubview(translateToggleButton)
        headerRow.addArrangedSubview(replyButton)
        contentView.addSubview(headerRow)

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

            headerRow.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            headerRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            headerRow.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            headerRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 24),

            translateToggleButton.widthAnchor.constraint(equalToConstant: 24),
            translateToggleButton.heightAnchor.constraint(equalToConstant: 24),
            replyButton.heightAnchor.constraint(equalToConstant: 24),

            bodyStack.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            bodyStack.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 4),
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

private final class LoadMoreRepliesCell: UITableViewCell {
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

private final class CommentStampCell: UICollectionViewCell {
    static let reuseIdentifier = "CommentStampCell"

    private let tileView = UIView()
    private let emojiLabel = UILabel()
    private let imageView = UIImageView()
    private var token: UUID?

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
        imageView.image = nil
        emojiLabel.isHidden = false
    }

    func configure(with stamp: PixivOfficialStamp) {
        emojiLabel.text = stamp.label
        emojiLabel.isHidden = false
        imageView.image = nil
        accessibilityLabel = stamp.label

        guard !PixAPRuntime.shared.isDemoMode else { return }
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: nil, url: stamp.urlString) {
            imageView.image = cached
            emojiLabel.isHidden = true
        } else {
            token = NativeArtworkImageLoader.shared.loadImage(path: nil, url: stamp.urlString) { [weak self] img in
                guard let self, let img else { return }
                self.imageView.image = img
                self.emojiLabel.isHidden = true
            }
        }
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

        presentedViewController.additionalSafeAreaInsets.top = 14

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

    func expandToLargeDetentIfNeeded(animated: Bool = true) {
        guard currentDetent != .large else { return }
        currentDetent = .large
        guard let presentedView else { return }
        let targetFrame = frameOfPresentedViewInContainerView
        guard targetFrame.height > 1 else { return }
        let apply = {
            presentedView.transform = .identity
            presentedView.frame = targetFrame
            presentedView.layoutIfNeeded()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.34, bounce: 0.06, animations: apply)
        } else {
            apply()
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGesture,
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let presentedView = presentedView else { return true }
        let location = pan.location(in: presentedView)
        if let nav = presentedViewController as? UINavigationController,
           let commentsVC = nav.topViewController as? ArtworkCommentsSheetController,
           commentsVC.isPointInsideStampTray(location, in: presentedView) {
            return false
        }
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
        if let nav = presentedViewController as? UINavigationController,
           let commentsVC = nav.topViewController as? ArtworkCommentsSheetController,
           commentsVC.isGestureInsideStampTray(otherGestureRecognizer) {
            return false
        }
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
        case .ended, .cancelled, .failed:
            let currentDrop = presentedView.transform.ty
            let currentH = presentedView.frame.height
            let shouldDismiss = pan.state == .ended
                && (currentDrop > 100 || (currentDrop > 16 && velocityY > 550) || (currentDetent == .medium && velocityY > 900))
            if shouldDismiss {
                presentedViewController.dismiss(animated: true)
                return
            }
            if pan.state == .ended {
                if velocityY > 420 && currentDetent == .large {
                    currentDetent = .medium
                } else if velocityY < -420 || currentH > (mediumH + largeH) * 0.5 {
                    currentDetent = .large
                } else {
                    currentDetent = .medium
                }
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

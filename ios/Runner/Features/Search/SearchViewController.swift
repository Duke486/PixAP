import Flutter
import UIKit

/// Native search screen hosted by the iOS 27 shell.
///
/// The controller owns the whole search experience: an idle masonry of trend
/// tags (Apple Music / App Store style) and a focused `.insetGrouped` list for
/// history, live suggestions and numeric Pixiv ID shortcuts. Flutter drives the
/// content through the `pixez/searchFeed` method channel; the controller never
/// talks to the network itself and only reports user intent back to Dart.
final class SearchViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    UITableViewDataSource,
    UITableViewDelegate,
    UISearchResultsUpdating,
    UISearchBarDelegate,
    UISearchControllerDelegate
{
    // MARK: - Method channel

    private let channel: FlutterMethodChannel

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "pixez/searchFeed", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else {
                result(nil)
                return
            }
            self.handle(call, result: result)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("Use init(messenger:)")
    }

    // MARK: - Wire model

    private struct SearchUpdate: Decodable {
        let title: String?
        let placeholder: String?
        let trendTags: [TrendTagItem]?
        let history: [String]?
        let suggestions: [SearchSuggestionItem]?
        let historyTitle: String?
        let clearHistoryTitle: String?
        let idArtworkLabel: String?
        let idArtistLabel: String?
        let idPixivisionLabel: String?
        let photosTitle: String?
        let filesTitle: String?
    }

    /// A single live-search suggestion. Decodes both the current object form
    /// (`{ "tag": ..., "translatedName": ... }`) and the legacy bare string
    /// form (`"tag"`) so older Flutter payloads keep working.
    struct SearchSuggestionItem: Decodable, Hashable {
        let tag: String
        let translatedName: String?

        init(tag: String, translatedName: String?) {
            self.tag = tag
            self.translatedName = translatedName
        }

        private enum CodingKeys: String, CodingKey {
            case tag
            case translatedName
        }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(),
               let legacyTag = try? single.decode(String.self) {
                self.tag = legacyTag
                self.translatedName = nil
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.tag = try container.decode(String.self, forKey: .tag)
            self.translatedName = try container.decodeIfPresent(String.self, forKey: .translatedName)
        }
    }

    private enum SearchSection: Equatable {
        case idEntries
        case history
        case suggestions
    }

    private var pageTitle = "搜索"
    private var placeholderText = "搜索"
    private var trendTags: [TrendTagItem] = []
    private var history: [String] = []
    private var suggestions: [SearchSuggestionItem] = []
    private var historyTitle = "搜索历史"
    private var clearHistoryTitle = "清除"
    private var idArtworkLabel = "作品 ID"
    private var idArtistLabel = "画师 ID"
    private var idPixivisionLabel = "Pixivision ID"
    private var photosTitle = "相册"
    private var filesTitle = "文件"

    private var sections: [SearchSection] = []
    private var currentQuery = ""
    private var lastNotifiedQuery: String?
    private var refreshTimeout: DispatchWorkItem?
    private var isSearching = false
    private(set) var hasContent = false
    var onContentReady: (() -> Void)?

    // MARK: - Views

    private let waterfall = WaterfallLayout()
    private let searchController = UISearchController(searchResultsController: nil)
    private let refreshControl = UIRefreshControl()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    // iPad floating search capsule & dropdown popover
    private let padSearchCapsule = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let padSearchField = UITextField()
    private let padCameraButton = UIButton(type: .system)
    private let padDismissBackdrop = UIControl()
    private let padPopoverCard = UIView()
    private let phoneCameraButton = UIButton(type: .system)

    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)

    /// iPad shell sets this so content clears the floating glass navigation rail.
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: railInset, bottom: 0, right: 0)
            view.setNeedsLayout()
        }
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        if isPad {
            buildPadSearchUI()
        } else {
            configureNavigation()
            configureSearchController()
        }
        buildViews()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isPad {
            navigationController?.setNavigationBarHidden(true, animated: false)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !isPad {
            updateTableContentInsets()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if !isPad {
            updateTableContentInsets()
        }
    }

    private func configureNavigation() {
        title = pageTitle
        navigationItem.title = pageTitle
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.rightBarButtonItem = nil
    }

    private func configureCameraButton(_ button: UIButton) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "camera.viewfinder")
        config.baseForegroundColor = .secondaryLabel
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        button.configuration = config
        button.menu = makeImageSearchMenu()
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = "以图搜图"
        button.accessibilityIdentifier = "search-image-search"
    }

    private func makeImageSearchMenu() -> UIMenu {
        let photos = UIAction(
            title: photosTitle,
            image: UIImage(systemName: "photo.on.rectangle")
        ) { [weak self] _ in
            self?.performImageSearch("photos")
        }
        let files = UIAction(
            title: filesTitle,
            image: UIImage(systemName: "folder")
        ) { [weak self] _ in
            self?.performImageSearch("files")
        }
        return UIMenu(title: "", children: [photos, files])
    }

    private func refreshImageSearchMenu() {
        guard isViewLoaded else { return }
        if isPad {
            padCameraButton.menu = makeImageSearchMenu()
        } else {
            phoneCameraButton.menu = makeImageSearchMenu()
        }
    }

    private func configureSearchController() {
        searchController.searchResultsUpdater = self
        searchController.delegate = self
        searchController.searchBar.delegate = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.hidesNavigationBarDuringPresentation = true
        searchController.searchBar.placeholder = placeholderText
        searchController.searchBar.returnKeyType = .search
        searchController.searchBar.autocorrectionType = .no
        searchController.searchBar.spellCheckingType = .no
        configureCameraButton(phoneCameraButton)
        phoneCameraButton.frame = CGRect(x: 0, y: 0, width: 34, height: 30)
        searchController.searchBar.searchTextField.rightView = phoneCameraButton
        searchController.searchBar.searchTextField.rightViewMode = .always
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
    }

    private func buildPadSearchUI() {
        padSearchCapsule.translatesAutoresizingMaskIntoConstraints = false
        padSearchCapsule.cornerConfiguration = .capsule()

        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        icon.tintColor = .secondaryLabel
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false

        padSearchField.translatesAutoresizingMaskIntoConstraints = false
        padSearchField.placeholder = placeholderText
        padSearchField.font = .preferredFont(forTextStyle: .body)
        padSearchField.returnKeyType = .search
        padSearchField.clearButtonMode = .whileEditing
        padSearchField.autocorrectionType = .no
        padSearchField.spellCheckingType = .no
        padSearchField.addTarget(self, action: #selector(handlePadQueryChanged), for: .editingChanged)
        padSearchField.addTarget(self, action: #selector(handlePadEditingDidBegin), for: .editingDidBegin)
        padSearchField.addTarget(self, action: #selector(handlePadSubmit), for: .editingDidEndOnExit)

        configureCameraButton(padCameraButton)
        padCameraButton.translatesAutoresizingMaskIntoConstraints = false

        padSearchCapsule.contentView.addSubview(icon)
        padSearchCapsule.contentView.addSubview(padSearchField)
        padSearchCapsule.contentView.addSubview(padCameraButton)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: padSearchCapsule.contentView.leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: padSearchCapsule.contentView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),

            padSearchField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            padSearchField.trailingAnchor.constraint(equalTo: padCameraButton.leadingAnchor, constant: -6),
            padSearchField.topAnchor.constraint(equalTo: padSearchCapsule.contentView.topAnchor),
            padSearchField.bottomAnchor.constraint(equalTo: padSearchCapsule.contentView.bottomAnchor),

            padCameraButton.trailingAnchor.constraint(equalTo: padSearchCapsule.contentView.trailingAnchor, constant: -10),
            padCameraButton.centerYAnchor.constraint(equalTo: padSearchCapsule.contentView.centerYAnchor),
            padCameraButton.widthAnchor.constraint(equalToConstant: 36),
            padCameraButton.heightAnchor.constraint(equalToConstant: 36),
        ])

        padDismissBackdrop.translatesAutoresizingMaskIntoConstraints = false
        padDismissBackdrop.backgroundColor = UIColor.black.withAlphaComponent(0.12)
        padDismissBackdrop.alpha = 0
        padDismissBackdrop.isHidden = true
        padDismissBackdrop.addTarget(self, action: #selector(dismissPadSearch), for: .touchUpInside)

        padPopoverCard.translatesAutoresizingMaskIntoConstraints = false
        padPopoverCard.backgroundColor = .systemGroupedBackground
        padPopoverCard.layer.cornerRadius = 22
        padPopoverCard.layer.cornerCurve = .continuous
        padPopoverCard.layer.shadowColor = UIColor.black.cgColor
        padPopoverCard.layer.shadowOpacity = 0.16
        padPopoverCard.layer.shadowRadius = 24
        padPopoverCard.layer.shadowOffset = CGSize(width: 0, height: 10)
        padPopoverCard.alpha = 0
        padPopoverCard.isHidden = true
    }

    @objc private func handlePadEditingDidBegin() {
        setSearching(true)
        rebuildSections()
    }

    @objc private func handlePadQueryChanged() {
        handleQueryChange(padSearchField.text ?? "")
    }

    @objc private func handlePadSubmit() {
        submitQuery(padSearchField.text ?? "")
        dismissPadSearch()
    }

    @objc private func dismissPadSearch() {
        padSearchField.resignFirstResponder()
        setSearching(false)
        lastNotifiedQuery = nil
    }

    private func buildViews() {
        waterfall.delegate = self
        let spacing: CGFloat = isPad ? 12 : 8
        waterfall.columnSpacing = spacing
        waterfall.rowSpacing = spacing

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            TrendTagCell.self,
            forCellWithReuseIdentifier: TrendTagCell.reuseIdentifier
        )

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .systemGroupedBackground
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 48
        tableView.keyboardDismissMode = .onDrag
        tableView.contentInsetAdjustmentBehavior = .never

        view.addSubview(collectionView)
        let safe = view.safeAreaLayoutGuide

        if isPad {
            collectionView.contentInset.top = 68
            tableView.layer.cornerRadius = 22
            tableView.layer.cornerCurve = .continuous
            tableView.clipsToBounds = true
            padPopoverCard.addSubview(tableView)
            view.addSubview(padDismissBackdrop)
            view.addSubview(padPopoverCard)
            view.addSubview(padSearchCapsule)

            let preferredWidth = padSearchCapsule.widthAnchor.constraint(equalToConstant: 520)
            preferredWidth.priority = .defaultHigh
            NSLayoutConstraint.activate([
                collectionView.topAnchor.constraint(equalTo: view.topAnchor),
                collectionView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
                collectionView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
                collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                padSearchCapsule.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
                padSearchCapsule.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                padSearchCapsule.heightAnchor.constraint(equalToConstant: 48),
                preferredWidth,
                padSearchCapsule.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),

                padDismissBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
                padDismissBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                padDismissBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                padDismissBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                padPopoverCard.topAnchor.constraint(equalTo: padSearchCapsule.bottomAnchor, constant: 10),
                padPopoverCard.centerXAnchor.constraint(equalTo: padSearchCapsule.centerXAnchor),
                padPopoverCard.widthAnchor.constraint(equalTo: padSearchCapsule.widthAnchor),
                padPopoverCard.heightAnchor.constraint(lessThanOrEqualToConstant: 420),
                padPopoverCard.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -16),

                tableView.topAnchor.constraint(equalTo: padPopoverCard.topAnchor),
                tableView.leadingAnchor.constraint(equalTo: padPopoverCard.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: padPopoverCard.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: padPopoverCard.bottomAnchor),
                tableView.heightAnchor.constraint(equalToConstant: 360),
            ])
        } else {
            tableView.isHidden = true
            tableView.alpha = 0
            view.addSubview(tableView)
            NSLayoutConstraint.activate([
                collectionView.topAnchor.constraint(equalTo: view.topAnchor),
                collectionView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
                collectionView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
                collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                tableView.topAnchor.constraint(equalTo: view.topAnchor),
                tableView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            ])
        }
    }

    // MARK: - Channel handling

    private func handle(_ call: FlutterMethodCall, result: FlutterResult) {
        switch call.method {
        case "update":
            guard let update = decodeUpdate(call.arguments) else {
                result(FlutterError(code: "invalid_search_update", message: nil, details: nil))
                return
            }
            apply(update)
            result(nil)
        case "focusSearch":
            focusSearch()
            result(nil)
        case "scrollToTop":
            DispatchQueue.main.async { [weak self] in self?.scrollToTop() }
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func decodeUpdate(_ arguments: Any?) -> SearchUpdate? {
        let data: Data?
        if let dictionary = arguments as? [String: Any] {
            data = try? JSONSerialization.data(withJSONObject: dictionary)
        } else if let string = arguments as? String {
            data = string.data(using: .utf8)
        } else {
            data = nil
        }
        guard let data else { return nil }
        return try? JSONDecoder().decode(SearchUpdate.self, from: data)
    }

    private func apply(_ update: SearchUpdate) {
        if let title = update.title, !title.isEmpty {
            pageTitle = title
        }
        self.title = pageTitle
        navigationItem.title = pageTitle

        if let placeholder = update.placeholder {
            placeholderText = placeholder
        }
        searchController.searchBar.placeholder = placeholderText
        padSearchField.placeholder = placeholderText

        if let trendTags = update.trendTags { self.trendTags = trendTags }
        if let history = update.history { self.history = history }
        if let suggestions = update.suggestions { self.suggestions = suggestions }
        if let value = update.historyTitle { historyTitle = value }
        if let value = update.clearHistoryTitle { clearHistoryTitle = value }
        if let value = update.idArtworkLabel { idArtworkLabel = value }
        if let value = update.idArtistLabel { idArtistLabel = value }
        if let value = update.idPixivisionLabel { idPixivisionLabel = value }
        var menuNeedsUpdate = false
        if let value = update.photosTitle, value != photosTitle {
            photosTitle = value
            menuNeedsUpdate = true
        }
        if let value = update.filesTitle, value != filesTitle {
            filesTitle = value
            menuNeedsUpdate = true
        }
        if menuNeedsUpdate {
            refreshImageSearchMenu()
        }

        collectionView.reloadData()
        if isSearching {
            rebuildSections()
        }

        refreshTimeout?.cancel()
        refreshTimeout = nil
        collectionView.refreshControl?.endRefreshing()
        if !hasContent {
            hasContent = true
            onContentReady?()
        }
    }

    // MARK: - Search state

    private func focusSearch() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.isPad {
                self.setSearching(true)
                self.rebuildSections()
                self.padSearchField.becomeFirstResponder()
            } else {
                self.searchController.isActive = true
                self.setSearching(true)
                self.rebuildSections()
                self.searchController.searchBar.becomeFirstResponder()
                DispatchQueue.main.async { self.updateTableContentInsets() }
            }
        }
    }

    private func scrollToTop() {
        if isSearching {
            tableView.setContentOffset(
                CGPoint(x: 0, y: -tableView.adjustedContentInset.top),
                animated: true
            )
        } else {
            collectionView.setContentOffset(
                CGPoint(x: 0, y: -collectionView.adjustedContentInset.top),
                animated: true
            )
        }
    }

    private func setSearching(_ searching: Bool) {
        isSearching = searching
        guard isViewLoaded else { return }
        if isPad {
            if searching {
                padDismissBackdrop.isHidden = false
                padPopoverCard.isHidden = false
                padPopoverCard.transform = CGAffineTransform(translationX: 0, y: -8).scaledBy(x: 0.98, y: 0.98)
            }
            UIView.animate(springDuration: 0.30, bounce: 0.12, initialSpringVelocity: 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.padDismissBackdrop.alpha = searching ? 1 : 0
                self.padPopoverCard.alpha = searching ? 1 : 0
                self.padPopoverCard.transform = searching ? .identity : CGAffineTransform(translationX: 0, y: -8).scaledBy(x: 0.98, y: 0.98)
            } completion: { _ in
                if !self.isSearching {
                    self.padDismissBackdrop.isHidden = true
                    self.padPopoverCard.isHidden = true
                }
            }
            return
        }
        if searching {
            tableView.isHidden = false
            updateTableContentInsets()
        } else {
            collectionView.isHidden = false
        }
        UIView.animate(springDuration: 0.28, bounce: 0.05, initialSpringVelocity: 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.tableView.alpha = searching ? 1 : 0
            self.collectionView.alpha = searching ? 0 : 1
        } completion: { _ in
            self.tableView.isHidden = !self.isSearching
            self.collectionView.isHidden = self.isSearching
        }
    }

    private func updateTableContentInsets() {
        guard isViewLoaded else { return }

        // The table is pinned to the view's top edge, so its top inset must be
        // the search bar's bottom edge in view coordinates. During the
        // presentation animation the bar may not be laid out yet; fall back to
        // the safe area plus the standard bar height.
        let barFrame = searchController.searchBar.convert(searchController.searchBar.bounds, to: view)
        var top = barFrame.maxY
        if !top.isFinite || top < 1 {
            top = view.safeAreaInsets.top + 52
        }
        let target = UIEdgeInsets(
            top: top,
            left: 0,
            bottom: tableView.safeAreaInsets.bottom,
            right: 0
        )
        if tableView.contentInset != target {
            tableView.contentInset = target
        }
        if tableView.scrollIndicatorInsets != target {
            tableView.scrollIndicatorInsets = target
        }
    }

    private var parsedID: Int? {
        let trimmed = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isNumber }) else { return nil }
        return Int(trimmed)
    }

    private func handleQueryChange(_ text: String) {
        currentQuery = text
        if text != lastNotifiedQuery {
            lastNotifiedQuery = text
            channel.invokeMethod("queryChanged", arguments: text)
        }
        setSearching(true)
        rebuildSections()
    }

    private func rebuildSections() {
        guard isViewLoaded else { return }
        let trimmed = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var next: [SearchSection] = []

        if isSearching {
            if parsedID != nil {
                next = [.idEntries]
            } else if trimmed.isEmpty {
                if !history.isEmpty { next = [.history] }
            } else if !suggestions.isEmpty {
                next = [.suggestions]
            }
        }

        sections = next
        tableView.reloadData()
    }

    private func submitQuery(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isPad {
            if padSearchField.text != trimmed { padSearchField.text = trimmed }
            padSearchField.resignFirstResponder()
            setSearching(false)
        } else {
            if searchController.searchBar.text != trimmed {
                searchController.searchBar.text = trimmed
            }
            searchController.searchBar.resignFirstResponder()
        }
        currentQuery = trimmed
        lastNotifiedQuery = trimmed
        channel.invokeMethod("submit", arguments: trimmed)
    }

    // MARK: - Actions

    private func performImageSearch(_ source: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        channel.invokeMethod("imageSearch", arguments: source)
    }

    @objc private func handleRefresh() {
        channel.invokeMethod("refresh", arguments: nil)
        refreshTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            self?.collectionView.refreshControl?.endRefreshing()
        }
        refreshTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: timeout)
    }

    @objc private func clearAllHistory() {
        history.removeAll()
        rebuildSections()
        channel.invokeMethod("clearHistory", arguments: nil)
    }

    // MARK: - UISearchResultsUpdating

    func updateSearchResults(for searchController: UISearchController) {
        guard searchController.isActive else { return }
        handleQueryChange(searchController.searchBar.text ?? "")
    }

    // MARK: - UISearchBarDelegate

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        submitQuery(searchBar.text ?? "")
    }

    // MARK: - UISearchControllerDelegate

    func willPresentSearchController(_ searchController: UISearchController) {
        setSearching(true)
        rebuildSections()
        DispatchQueue.main.async { [weak self] in self?.updateTableContentInsets() }
    }

    func didPresentSearchController(_ searchController: UISearchController) {
        updateTableContentInsets()
    }

    func didDismissSearchController(_ searchController: UISearchController) {
        setSearching(false)
        lastNotifiedQuery = nil
        rebuildSections()
        refreshControl.endRefreshing()
    }

    // MARK: - UICollectionViewDataSource

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        trendTags.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: TrendTagCell.reuseIdentifier,
            for: indexPath
        )
        if let cell = cell as? TrendTagCell, trendTags.indices.contains(indexPath.item) {
            cell.configure(with: trendTags[indexPath.item])
        }
        return cell
    }

    // MARK: - UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard trendTags.indices.contains(indexPath.item) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        channel.invokeMethod("selectTag", arguments: trendTags[indexPath.item].tag)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard trendTags.indices.contains(indexPath.item) else { return nil }
        let item = trendTags[indexPath.item]

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let copy = UIAction(
                title: "复制标签",
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                UIPasteboard.general.string = item.tag
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            let mute = UIAction(
                title: "屏蔽标签",
                image: UIImage(systemName: "eye.slash"),
                attributes: .destructive
            ) { _ in
                self?.channel.invokeMethod("muteTag", arguments: item.tag)
            }
            return UIMenu(title: "", children: [copy, mute])
        }
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(
        _ layout: WaterfallLayout,
        heightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat {
        min(max(width * 1.15, 140), 300)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        preferredColumnCount()
    }

    private func preferredColumnCount() -> Int {
        let width = view.bounds.width
        if width >= 900 { return 5 }
        let isPad = traitCollection.userInterfaceIdiom == .pad
            || UIDevice.current.userInterfaceIdiom == .pad
        return isPad ? 4 : 3
    }

    // MARK: - UITableViewDataSource

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard sections.indices.contains(section) else { return 0 }
        switch sections[section] {
        case .idEntries:
            return 3
        case .history:
            return history.count
        case .suggestions:
            return suggestions.count
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let identifier = "SearchResultCell"
        let cell = tableView.dequeueReusableCell(withIdentifier: identifier)
            ?? UITableViewCell(style: .default, reuseIdentifier: identifier)
        cell.backgroundColor = .secondarySystemGroupedBackground
        cell.accessoryType = .none

        guard sections.indices.contains(indexPath.section) else {
            cell.contentConfiguration = nil
            return cell
        }

        var content: UIListContentConfiguration
        var symbol: String

        switch sections[indexPath.section] {
        case .idEntries:
            let entry = idEntry(at: indexPath.row)
            content = .valueCell()
            content.text = entry.label
            content.secondaryText = parsedID.map { String($0) }
            symbol = entry.symbol
            cell.accessoryType = .disclosureIndicator

        case .history:
            content = .cell()
            content.text = history.indices.contains(indexPath.row) ? history[indexPath.row] : nil
            symbol = "clock.arrow.circlepath"

        case .suggestions:
            content = .cell()
            let item = suggestions.indices.contains(indexPath.row) ? suggestions[indexPath.row] : nil
            content.text = item?.tag
            let translated = (item?.translatedName ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !translated.isEmpty, translated != item?.tag {
                content.secondaryText = translated
            }
            symbol = "magnifyingglass"
        }

        content.image = UIImage(systemName: symbol)
        content.imageProperties.tintColor = .secondaryLabel
        content.imageProperties.maximumSize = CGSize(width: 22, height: 22)
        content.textProperties.color = .label
        content.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = content
        return cell
    }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard sections.indices.contains(indexPath.section) else { return }

        switch sections[indexPath.section] {
        case .idEntries:
            guard let id = parsedID else { return }
            let entry = idEntry(at: indexPath.row)
            channel.invokeMethod("openId", arguments: ["kind": entry.kind, "id": id])

        case .history:
            guard history.indices.contains(indexPath.row) else { return }
            submitQuery(history[indexPath.row])

        case .suggestions:
            guard suggestions.indices.contains(indexPath.row) else { return }
            submitQuery(suggestions[indexPath.row].tag)
        }
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard sections.indices.contains(indexPath.section),
              sections[indexPath.section] == .history,
              history.indices.contains(indexPath.row) else {
            return nil
        }
        let item = history[indexPath.row]
        let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }
            if let index = self.history.firstIndex(of: item) {
                self.history.remove(at: index)
            }
            self.channel.invokeMethod("deleteHistory", arguments: item)
            completion(true)
            DispatchQueue.main.async { self.rebuildSections() }
        }
        delete.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [delete])
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard sections.indices.contains(section), sections[section] == .history else {
            return nil
        }
        return makeHistoryHeader()
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard sections.indices.contains(section), sections[section] == .history else {
            return 0
        }
        return 40
    }

    // MARK: - Helpers

    private func idEntry(at row: Int) -> (label: String, kind: String, symbol: String) {
        switch row {
        case 0:
            return (idArtworkLabel, "artwork", "photo")
        case 1:
            return (idArtistLabel, "artist", "person.crop.circle")
        default:
            return (idPixivisionLabel, "pixivision", "newspaper")
        }
    }

    private func makeHistoryHeader() -> UIView {
        let container = UIView()
        container.backgroundColor = .clear

        let titleLabel = UILabel()
        titleLabel.text = historyTitle
        titleLabel.font = .preferredFont(forTextStyle: .subheadline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .secondaryLabel
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(titleLabel)

        let clearButton = UIButton(type: .system)
        clearButton.setTitle(clearHistoryTitle, for: .normal)
        clearButton.setTitleColor(.systemBlue, for: .normal)
        clearButton.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
        clearButton.titleLabel?.adjustsFontForContentSizeCategory = true
        clearButton.isHidden = clearHistoryTitle.isEmpty
        clearButton.accessibilityIdentifier = "search-clear-history"
        clearButton.addTarget(self, action: #selector(clearAllHistory), for: .touchUpInside)
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(clearButton)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            titleLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            clearButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            clearButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            clearButton.leadingAnchor.constraint(
                greaterThanOrEqualTo: titleLabel.trailingAnchor,
                constant: 8
            ),
            clearButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
        ])
        return container
    }
}

// MARK: - Trend tag card

/// Visual trend-tag card placed on the idle masonry. The card is a plain
/// content layer — no glass or reflection over artwork — with a bottom scrim
/// that keeps `#tag` and its translation legible over any image.
private final class TrendTagCell: UICollectionViewCell {
    static let reuseIdentifier = "TrendTagCell"

    private let artworkView = UIImageView()
    private let scrimView = UIImageView()
    private let textStack = UIStackView()
    private let tagLabel = UILabel()
    private let translatedLabel = UILabel()

    /// One-shot, smoothly ramping bottom scrim rendered with `CGGradient`.
    /// Drawn once and reused by every card: transparent at the top, `black`
    /// at 0.72 opacity at the bottom, so captions float cleanly over artwork
    /// instead of sitting on a hard blur band.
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
    private var loadGeneration = 0
    private var representedTag: String?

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
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        representedTag = nil
        artworkView.image = nil
        tagLabel.text = nil
        translatedLabel.text = nil
        translatedLabel.isHidden = false
    }

    func configure(with item: TrendTagItem) {
        representedTag = item.tag
        let translated = item.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        accessibilityLabel = translated.isEmpty
            ? "#" + item.tag
            : "#" + item.tag + "，" + translated
        accessibilityIdentifier = "trend-tag-" + item.tag
        isAccessibilityElement = true

        tagLabel.text = "#" + item.tag
        translatedLabel.text = translated
        translatedLabel.isHidden = translated.isEmpty

        loadGeneration += 1
        let generation = loadGeneration
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        artworkView.image = nil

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
            self.artworkView.image = image
        }
    }

    private func buildView() {
        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = UIDevice.current.userInterfaceIdiom == .pad ? 18 : 14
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
    }
}

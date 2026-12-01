import Flutter
import LocalAuthentication
import SwiftUI
import UIKit

/// Redesigned modern native Apple browsing history screen (Requirement #14).
///
/// - Clean search bar filtering by title, artist, or artwork ID.
/// - Chronological grouping (今天 / 昨天 / 更早) with modern luminous cards,
///   smooth `0.22s` image fade-in, context-menu delete & author jump, and a
///   navigation-bar Clear All confirmation action (zero floating trash FAB!).
/// - Tapping any history item opens Native `ArtworkPagerViewController` with
///   physics-driven `UIViewController.Transition.zoom` ("一镜到底").
final class HistoryViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UISearchResultsUpdating,
    ArtworkZoomSourceProviding {

    private struct RawHistoryItem: Decodable, Hashable {
        let id: Int
        let title: String
        let authorName: String
        let authorId: Int
        let imagePath: String?
        let imageUrl: String?
        let visitedAtMs: Int64

        var asCardItem: ArtworkCardItem {
            ArtworkCardItem(
                id: id,
                title: title.isEmpty ? "#\(id)" : title,
                authorName: authorName,
                authorId: authorId,
                imagePath: imagePath,
                imageUrl: imageUrl,
                width: 1000,
                height: 1080,
                pageCount: 1,
                isBookmarked: false,
                isAI: false,
                isUgoira: false,
                isMuted: false,
                isNsfw: false,
                tags: []
            )
        }
    }

    private struct HistoryPayload: Decodable {
        let config: FeedDisplayConfig?
        let items: [RawHistoryItem]?
    }

    private struct HistoryGroup {
        let title: String
        let items: [RawHistoryItem]
    }

    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private var collectionView: UICollectionView!
    private let searchBar = UISearchBar()
    private let lockContainer = UIVisualEffectView(effect: UIGlassEffect(style: .regular))

    private var groups: [HistoryGroup] = []
    private var flatCards: [ArtworkCardItem] = []
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var searchQuery: String = ""
    private var searchDebounce: DispatchWorkItem?
    private var isUnlocked: Bool = true

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        buildSearchHeader()
        buildCollectionView()
        buildBiometricLockCard()
        checkBiometricAndLoad()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if isUnlocked {
            fetchHistory(word: searchQuery)
        }
    }

    private func buildSearchHeader() {
        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = "搜索标题、画师或作品"
        searchBar.delegate = self
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(searchBar)

        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2),
            searchBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            searchBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
        ])
    }

    private func buildCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] _, env in
            let width = env.container.effectiveContentSize.width
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            let cols: Int
            if width >= 880 {
                cols = 4
            } else if width >= 580 {
                cols = 3
            } else {
                cols = isPad ? 3 : 2
            }
            let spacing: CGFloat = isPad ? 14 : 10
            let horizontalInset: CGFloat = 14
            let available = max(120, width - horizontalInset * 2 - CGFloat(cols - 1) * spacing)
            let cardW = floor(available / CGFloat(cols))
            let cardH = floor(cardW * 1.06 + 54)

            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(cols)),
                heightDimension: .absolute(cardH)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)

            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .absolute(cardH)
            )
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: cols)
            group.interItemSpacing = .fixed(spacing)

            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = spacing
            section.contentInsets = NSDirectionalEdgeInsets(
                top: 6,
                leading: horizontalInset,
                bottom: 18,
                trailing: horizontalInset
            )

            let headerSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(34)
            )
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            if (self?.groups.count ?? 0) > 0 {
                section.boundarySupplementaryItems = [header]
            }
            return section
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            ArtworkGridCell.self,
            forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier
        )
        collectionView.register(
            HistorySectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: HistorySectionHeaderView.reuseIdentifier
        )
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 2),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildBiometricLockCard() {
        lockContainer.cornerConfiguration = .corners(radius: 24)
        lockContainer.isHidden = true
        lockContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(lockContainer)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        let icon = UIImageView(image: UIImage(systemName: "faceid"))
        icon.tintColor = .systemBlue
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 36, weight: .medium)

        let label = UILabel()
        label.text = "历史记录已受生物识别保护"
        label.font = .preferredFont(forTextStyle: .headline)
        label.textColor = .label

        let btn = UIButton(type: .system)
        var cfg = UIButton.Configuration.prominentGlass()
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = .systemBlue
        cfg.baseForegroundColor = .white
        cfg.title = "验证并查看"
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
        btn.configuration = cfg
        btn.addTarget(self, action: #selector(authenticateBiometrics), for: .touchUpInside)

        [icon, label, btn].forEach { stack.addArrangedSubview($0) }
        lockContainer.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            lockContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            lockContainer.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            lockContainer.widthAnchor.constraint(equalToConstant: 280),

            stack.topAnchor.constraint(equalTo: lockContainer.contentView.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: lockContainer.contentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: lockContainer.contentView.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: lockContainer.contentView.bottomAnchor, constant: -24),
        ])
    }

    private func checkBiometricAndLoad() {
        let requiresBio = UserDefaults.standard.bool(forKey: "flutter.history_enable_biometric")
        if requiresBio {
            isUnlocked = false
            collectionView.isHidden = true
            searchBar.isHidden = true
            lockContainer.isHidden = false
            authenticateBiometrics()
        } else {
            isUnlocked = true
            fetchHistory(word: "")
        }
    }

    @objc private func authenticateBiometrics() {
        let ctx = LAContext()
        var err: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) {
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁浏览历史记录") { [weak self] ok, _ in
                DispatchQueue.main.async {
                    guard let self, ok else { return }
                    self.isUnlocked = true
                    self.lockContainer.isHidden = true
                    self.searchBar.isHidden = false
                    self.collectionView.isHidden = false
                    self.fetchHistory(word: self.searchQuery)
                }
            }
        } else {
            isUnlocked = true
            lockContainer.isHidden = true
            searchBar.isHidden = false
            collectionView.isHidden = false
            fetchHistory(word: searchQuery)
        }
    }

    func confirmClearAll() {
        guard !flatCards.isEmpty else { return }
        let sheet = UIAlertController(
            title: "清空历史记录",
            message: "确定要删除本地保存的全部浏览记录吗？此操作无法撤销。",
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: "清空全部记录", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.channel.invokeMethod("clearHistory", arguments: nil) { [weak self] _ in
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                self?.fetchHistory(word: self?.searchQuery ?? "")
            }
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.width - 44, y: 12, width: 32, height: 32)
        }
        present(sheet, animated: true)
    }

    private func fetchHistory(word: String) {
        channel.invokeMethod("fetchHistory", arguments: word) { [weak self] raw in
            guard let self,
                  let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let payload = try? JSONDecoder().decode(HistoryPayload.self, from: data) else {
                return
            }
            if let cfg = payload.config {
                self.config = cfg
            }
            let items = payload.items ?? []
            self.rebuildGroups(from: items)
            self.updateEmptyState()
            self.collectionView.reloadData()
        }
    }

    private func rebuildGroups(from items: [RawHistoryItem]) {
        flatCards = items.map(\.asCardItem)
        guard !items.isEmpty else {
            groups = []
            return
        }
        let cal = Calendar.current
        var today: [RawHistoryItem] = []
        var yesterday: [RawHistoryItem] = []
        var earlier: [RawHistoryItem] = []

        for item in items {
            let date = Date(timeIntervalSince1970: TimeInterval(item.visitedAtMs) / 1000.0)
            if cal.isDateInToday(date) {
                today.append(item)
            } else if cal.isDateInYesterday(date) {
                yesterday.append(item)
            } else {
                earlier.append(item)
            }
        }

        var built: [HistoryGroup] = []
        if !today.isEmpty { built.append(HistoryGroup(title: "今天 · \(today.count)", items: today)) }
        if !yesterday.isEmpty { built.append(HistoryGroup(title: "昨天 · \(yesterday.count)", items: yesterday)) }
        if !earlier.isEmpty { built.append(HistoryGroup(title: "更早 · \(earlier.count)", items: earlier)) }
        groups = built
    }

    private func updateEmptyState() {
        if groups.isEmpty && isUnlocked {
            var empty = UIContentUnavailableConfiguration.empty()
            empty.image = UIImage(systemName: searchQuery.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass")
            empty.text = searchQuery.isEmpty ? "暂无浏览记录" : "未找到匹配的历史记录"
            empty.secondaryText = searchQuery.isEmpty ? "浏览过的插画与漫画会自动保存在这里" : "请尝试更换关键词搜索"
            contentUnavailableConfiguration = empty
        } else {
            contentUnavailableConfiguration = nil
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        groups.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        groups[section].items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let raw = groups[indexPath.section].items[indexPath.item]
        let card = raw.asCardItem
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
            for: indexPath
        ) as! ArtworkGridCell
        cell.configure(
            with: card,
            pureImageMode: false,
            showAIBadge: config.showAIBadge,
            nsfwMode: config.effectiveNsfwMode
        ) { [weak self] in
            self?.channel.invokeMethod("bookmark", arguments: ["id": card.id, "private": false])
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: HistorySectionHeaderView.reuseIdentifier,
            for: indexPath
        ) as! HistorySectionHeaderView
        header.configure(title: groups[indexPath.section].title)
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let raw = groups[indexPath.section].items[indexPath.item]
        guard let flatIdx = flatCards.firstIndex(where: { $0.id == raw.id }) else { return }

        let pager = ArtworkPagerViewController(
            items: flatCards,
            initialIndex: flatIdx,
            nsfwMode: config.effectiveNsfwMode,
            messenger: messenger,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        present(pager, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let raw = groups[indexPath.section].items[indexPath.item]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let authorAction = UIAction(
                title: "查看画师主页",
                image: UIImage(systemName: "person.crop.circle")
            ) { _ in
                guard let self, raw.authorId > 0 else { return }
                let vc = UserProfileViewController(
                    userId: raw.authorId,
                    messenger: self.messenger,
                    initialName: raw.authorName
                )
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .fullScreen
                self.present(nav, animated: true)
            }
            let deleteAction = UIAction(
                title: "从历史记录移除",
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                guard let self else { return }
                self.channel.invokeMethod("deleteHistoryItem", arguments: raw.id) { [weak self] _ in
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self?.fetchHistory(word: self?.searchQuery ?? "")
                }
            }
            return UIMenu(title: "", children: [authorAction, deleteAction])
        }
    }

    func updateSearchResults(for searchController: UISearchController) {}

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        for (secIdx, group) in groups.enumerated() {
            if let itemIdx = group.items.firstIndex(where: { $0.id == id }) {
                let ip = IndexPath(item: itemIdx, section: secIdx)
                if let cell = collectionView.cellForItem(at: ip) as? ArtworkGridCell {
                    return cell.transitionImageView
                }
                collectionView.scrollToItem(at: ip, at: .centeredVertically, animated: false)
                collectionView.layoutIfNeeded()
                return (collectionView.cellForItem(at: ip) as? ArtworkGridCell)?.transitionImageView
            }
        }
        return nil
    }

    func requestMoreArtworksForPager() {}
}

extension HistoryViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        searchDebounce?.cancel()
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        searchQuery = trimmed
        let work = DispatchWorkItem { [weak self] in
            self?.fetchHistory(word: trimmed)
        }
        searchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }
}

private final class HistorySectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "HistorySectionHeaderView"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String) {
        label.text = title
    }
}

/// SwiftUI wrapper so `HistoryViewController` mounts natively inside
/// `MoreRootView`'s `NavigationStack` (on iPhone) and `NavigationSplitView`
/// secondary column (on iPad) with a clean toolbar Clear button.
struct NativeHistoryContainerView: View {
    let messenger: FlutterBinaryMessenger
    let title: String
    @State private var controllerRef = WeakBox<HistoryViewController>()

    var body: some View {
        HistoryControllerRepresentable(messenger: messenger, box: controllerRef)
            .ignoresSafeArea(edges: .bottom)
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        controllerRef.value?.confirmClearAll()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("清空历史记录")
                }
            }
    }
}

private final class WeakBox<T: AnyObject> {
    weak var value: T?
}

private struct HistoryControllerRepresentable: UIViewControllerRepresentable {
    let messenger: FlutterBinaryMessenger
    let box: WeakBox<HistoryViewController>

    func makeUIViewController(context: Context) -> HistoryViewController {
        let vc = HistoryViewController(messenger: messenger)
        box.value = vc
        return vc
    }

    func updateUIViewController(_ uiViewController: HistoryViewController, context: Context) {
        box.value = uiViewController
    }
}

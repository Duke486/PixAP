import Flutter
import UIKit

/// Horizontal paging container for native artwork detail screens.
///
/// Swiping left/right moves seamlessly across artworks in the active feed,
/// auto-triggers `requestMoreArtworksForPager()` near the tail, and keeps
/// `currentArtworkID` up to date so the parent feed's native zoom transition
/// dynamically flies back into the newly viewed card on dismiss.
final class ArtworkPagerViewController: UIViewController,
    UIPageViewControllerDataSource,
    UIPageViewControllerDelegate {

    private var items: [ArtworkCardItem]
    private var currentIndex: Int
    private let nsfwMode: String
    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private weak var zoomSource: ArtworkZoomSourceProviding?

    private let pageVC: UIPageViewController

    var currentArtworkID: Int {
        guard items.indices.contains(currentIndex) else { return items.first?.id ?? 0 }
        return items[currentIndex].id
    }

    init(
        items: [ArtworkCardItem],
        initialIndex: Int,
        nsfwMode: String,
        messenger: FlutterBinaryMessenger,
        zoomSource: ArtworkZoomSourceProviding?
    ) {
        self.items = items
        self.currentIndex = min(max(0, initialIndex), max(0, items.count - 1))
        self.nsfwMode = nsfwMode
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        self.zoomSource = zoomSource
        self.pageVC = UIPageViewController(
            transitionStyle: .scroll,
            navigationOrientation: .horizontal,
            options: [.interPageSpacing: 16]
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        addChild(pageVC)
        pageVC.view.frame = view.bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageVC.dataSource = self
        pageVC.delegate = self
        view.addSubview(pageVC.view)
        pageVC.didMove(toParent: self)

        if let first = makeDetailController(at: currentIndex) {
            pageVC.setViewControllers([first], direction: .forward, animated: false)
        }
    }

    /// Updates the backing feed list when the underlying feed loads more items.
    func updateItems(_ newItems: [ArtworkCardItem]) {
        guard !newItems.isEmpty else { return }
        let activeID = currentArtworkID
        items = newItems
        if let idx = newItems.firstIndex(where: { $0.id == activeID }) {
            currentIndex = idx
        }
    }

    private func makeDetailController(at index: Int) -> ArtworkDetailViewController? {
        guard items.indices.contains(index) else { return nil }
        return ArtworkDetailViewController(
            card: items[index],
            nsfwMode: nsfwMode,
            messenger: messenger,
            channel: channel,
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
            },
            onDismissToHome: { [weak self] in
                self?.presentingViewController?.dismiss(animated: true)
            },
            onOpenRelated: { [weak self] relatedItems, selectedIndex, sourceProvider in
                self?.presentRelated(relatedItems: relatedItems, initialIndex: selectedIndex, sourceProvider: sourceProvider)
            },
            onBookmarkChanged: { [weak self] id, bookmarked in
                guard let self, let idx = self.items.firstIndex(where: { $0.id == id }) else { return }
                let old = self.items[idx]
                self.items[idx] = ArtworkCardItem(
                    id: old.id,
                    title: old.title,
                    authorName: old.authorName,
                    authorId: old.authorId,
                    imagePath: old.imagePath,
                    imageUrl: old.imageUrl,
                    width: old.width,
                    height: old.height,
                    pageCount: old.pageCount,
                    isBookmarked: bookmarked,
                    isAI: old.isAI,
                    isUgoira: old.isUgoira,
                    isMuted: old.isMuted,
                    isNsfw: old.isNsfw,
                    tags: old.tags
                )
            }
        )
    }

    private func presentRelated(
        relatedItems: [ArtworkCardItem],
        initialIndex: Int,
        sourceProvider: @escaping (Int) -> UIView?
    ) {
        let pager = ArtworkPagerViewController(
            items: relatedItems,
            initialIndex: initialIndex,
            nsfwMode: nsfwMode,
            messenger: messenger,
            zoomSource: nil
        )
        pager.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak pager] _ in
            guard let pager else { return nil }
            return sourceProvider(pager.currentArtworkID)
        }
        present(pager, animated: true)
    }

    // MARK: - UIPageViewControllerDataSource & Delegate

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerBefore viewController: UIViewController
    ) -> UIViewController? {
        guard let detail = viewController as? ArtworkDetailViewController,
              let idx = items.firstIndex(where: { $0.id == detail.artworkID }) else {
            return nil
        }
        return makeDetailController(at: idx - 1)
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerAfter viewController: UIViewController
    ) -> UIViewController? {
        guard let detail = viewController as? ArtworkDetailViewController,
              let idx = items.firstIndex(where: { $0.id == detail.artworkID }) else {
            return nil
        }
        if idx >= items.count - 3 {
            zoomSource?.requestMoreArtworksForPager()
        }
        return makeDetailController(at: idx + 1)
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        guard completed,
              let detail = pageViewController.viewControllers?.first as? ArtworkDetailViewController,
              let idx = items.firstIndex(where: { $0.id == detail.artworkID }) else {
            return
        }
        currentIndex = idx
        if idx >= items.count - 3 {
            zoomSource?.requestMoreArtworksForPager()
        }
    }
}

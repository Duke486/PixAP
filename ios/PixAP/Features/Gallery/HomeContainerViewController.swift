import PixAPCore
import UIKit

/// 3.0 Home root container hosting the 4 top-level categories (`插画 | 漫画 | 小说 | 画师`)
/// under a centered compact `ProgressiveBlurTopTabBar` with live horizontal swipe support.
///
/// Cold launch lazily instantiates ONLY the `插画` (`HomeFeedViewController`) child so startup
/// latency and memory stay identical to 2.x.
// 用户决策：3.0 首页顶部分类固定为「插画 / 漫画 / 小说 / 画师」，采用顶部居中粗体圆体渐进式模糊分页栏（iPhone 与 iPad 均居中），支持左右滑动切换且保持一镜到底。
@MainActor
final class HomeContainerViewController: UIViewController {
    enum Category: Int, CaseIterable {
        case illust = 0
        case manga = 1
        case novel = 2
        case artists = 3
    }

    private let topTabBar = ProgressiveBlurTopTabBar()
    private let pageContainer = UIView()
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?

    private var selectedCategory: Category = .illust
    private weak var activeChildVC: UIViewController?

    private var isIllustLoaded = false
    private var isMangaLoaded = false
    private var isNovelLoaded = false
    private var isArtistsLoaded = false

    private lazy var illustVC: HomeFeedViewController = {
        isIllustLoaded = true
        let vc = HomeFeedViewController(embeddedInHomeContainer: true)
        vc.railInset = railInset
        vc.onRequestLogin = { [weak self] in self?.onRequestLogin?() }
        vc.onContentReady = { [weak self] in self?.onContentReady?() }
        return vc
    }()

    private lazy var mangaVC: HomeMangaTabViewController = {
        isMangaLoaded = true
        let vc = HomeMangaTabViewController()
        vc.railInset = railInset
        vc.onRequestLogin = { [weak self] in self?.onRequestLogin?() }
        return vc
    }()

    private lazy var novelVC: HomeNovelFeedViewController = {
        isNovelLoaded = true
        let vc = HomeNovelFeedViewController()
        vc.railInset = railInset
        vc.onRequestLogin = { [weak self] in self?.onRequestLogin?() }
        return vc
    }()

    private lazy var artistsVC: HomeArtistsShelfViewController = {
        isArtistsLoaded = true
        let vc = HomeArtistsShelfViewController()
        vc.railInset = railInset
        vc.onRequestLogin = { [weak self] in self?.onRequestLogin?() }
        return vc
    }()

    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            if isIllustLoaded { illustVC.railInset = railInset }
            if isMangaLoaded { mangaVC.railInset = railInset }
            if isNovelLoaded { novelVC.railInset = railInset }
            if isArtistsLoaded { artistsVC.railInset = railInset }
        }
    }

    var onRequestLogin: (() -> Void)?
    var onContentReady: (() -> Void)?
    var hasContent: Bool { isIllustLoaded ? illustVC.hasContent : false }

    init() {
        super.init(nibName: nil, bundle: nil)
        if case let .home(section) = PixAPRuntime.shared.settings.welcomeLaunchDestination {
            switch section {
            case .illust: selectedCategory = .illust
            case .manga: selectedCategory = .manga
            case .novel: selectedCategory = .novel
            case .artist: selectedCategory = .artists
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground

        pageContainer.translatesAutoresizingMaskIntoConstraints = false
        pageContainer.backgroundColor = .clear
        view.addSubview(pageContainer)

        topTabBar.translatesAutoresizingMaskIntoConstraints = false
        topTabBar.onSelectTab = { [weak self] index in
            guard let self, let cat = Category(rawValue: index) else { return }
            self.subTabSwipeCoordinator?.cancelActiveTransition()
            self.switchCategory(to: cat, animated: true)
        }
        topTabBar.onReselectCurrentTab = { [weak self] _ in
            self?.scrollToTop()
        }
        view.addSubview(topTabBar)

        NSLayoutConstraint.activate([
            pageContainer.topAnchor.constraint(equalTo: view.topAnchor),
            pageContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pageContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pageContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            topTabBar.topAnchor.constraint(equalTo: view.topAnchor),
            topTabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topTabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        refreshTabTitles()
        topTabBar.setSelectedIndex(selectedCategory.rawValue, animated: false)
        switchCategory(to: selectedCategory, animated: false)

        subTabSwipeCoordinator = SubTabHorizontalSwipeCoordinator(
            hostView: view,
            canStep: { [weak self] delta in
                guard let self else { return false }
                return Category(rawValue: self.selectedCategory.rawValue + delta) != nil
            },
            onStep: { [weak self] delta in
                guard let self, let next = Category(rawValue: self.selectedCategory.rawValue + delta) else { return }
                self.topTabBar.setSelectedIndex(next.rawValue, animated: true)
                self.switchCategory(to: next, animated: true)
            },
            contentViewProvider: { [weak self] in self?.activeChildVC?.view },
            snapshotClipMinYProvider: { [weak self] in
                guard let self else { return 0 }
                return self.view.safeAreaInsets.top + ProgressiveBlurTopTabBar.barContentHeight
            },
            onLiveDragChanged: { [weak self] _, progress in
                self?.topTabBar.setInteractiveSwipeProgress(progress)
            },
            onLiveDragEnded: { [weak self] committedDelta in
                guard let self else { return }
                if let delta = committedDelta, let next = Category(rawValue: self.selectedCategory.rawValue + delta) {
                    self.topTabBar.endInteractiveSwipe(commitToIndex: next.rawValue, animated: true)
                } else {
                    self.topTabBar.endInteractiveSwipe(commitToIndex: nil, animated: true)
                }
            }
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsChanged(_:)),
            name: .pixapSettingsDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccountChanged),
            name: .pixapAccountDidChange,
            object: nil
        )
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pauseChildBackgroundLoading(activeChildVC)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        topTabBar.updateTopSafeAreaInset(view.safeAreaInsets.top)
        updateChildTopInset(activeChildVC)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        topTabBar.updateTopSafeAreaInset(view.safeAreaInsets.top)
    }

    // MARK: - Shell Forwarding API

    func scrollToTop() {
        switch selectedCategory {
        case .illust: if isIllustLoaded { illustVC.scrollToTop() }
        case .manga: if isMangaLoaded { mangaVC.scrollToTop() }
        case .novel: if isNovelLoaded { novelVC.scrollToTop() }
        case .artists: if isArtistsLoaded { artistsVC.scrollToTop() }
        }
    }

    func fetchFeed(reset: Bool) {
        switch selectedCategory {
        case .illust: if isIllustLoaded { illustVC.fetchFeed(reset: reset) }
        case .manga: if isMangaLoaded { mangaVC.refreshForAccountChange() }
        case .novel: if isNovelLoaded { novelVC.refreshForAccountChange() }
        case .artists: if isArtistsLoaded { artistsVC.refreshForAccountChange() }
        }
    }

    func selectCategory(_ category: Category, animated: Bool = false) {
        topTabBar.setSelectedIndex(category.rawValue, animated: animated)
        switchCategory(to: category, animated: animated)
    }

    // MARK: - Private

    private func refreshTabTitles() {
        let lang = PixAPRuntime.shared.settings.language
        let titles = [
            PixAPL10n.text("home_tab_illust", language: lang, fallback: "插画"),
            PixAPL10n.text("home_tab_manga", language: lang, fallback: "漫画"),
            PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说"),
            PixAPL10n.text("home_tab_artists", language: lang, fallback: "画师"),
        ]
        topTabBar.configure(titles: titles, selectedIndex: selectedCategory.rawValue, language: lang)
    }

    private func viewController(for category: Category) -> UIViewController {
        switch category {
        case .illust: return illustVC
        case .manga: return mangaVC
        case .novel: return novelVC
        case .artists: return artistsVC
        }
    }

    private func scrollView(for category: Category) -> UIScrollView? {
        switch category {
        case .illust: return isIllustLoaded ? illustVC.primaryScrollView : nil
        case .manga: return isMangaLoaded ? mangaVC.primaryScrollView : nil
        case .novel: return isNovelLoaded ? novelVC.primaryScrollView : nil
        case .artists: return isArtistsLoaded ? artistsVC.primaryScrollView : nil
        }
    }

    private func updateChildTopInset(_ child: UIViewController?) {
        guard let child else { return }
        let targetTop = ProgressiveBlurTopTabBar.barContentHeight
        if abs(child.additionalSafeAreaInsets.top - targetTop) > 0.5 {
            child.additionalSafeAreaInsets.top = targetTop
        }
    }

    private func switchCategory(to category: Category, animated: Bool) {
        selectedCategory = category
        let target = viewController(for: category)
        target.view.layer.removeAllAnimations()
        target.view.transform = .identity
        if activeChildVC === target {
            target.view.isHidden = false
            topTabBar.attach(to: scrollView(for: category))
            return
        }

        if target.parent !== self {
            addChild(target)
            target.view.translatesAutoresizingMaskIntoConstraints = false
            pageContainer.addSubview(target.view)
            NSLayoutConstraint.activate([
                target.view.topAnchor.constraint(equalTo: pageContainer.topAnchor),
                target.view.leadingAnchor.constraint(equalTo: pageContainer.leadingAnchor),
                target.view.trailingAnchor.constraint(equalTo: pageContainer.trailingAnchor),
                target.view.bottomAnchor.constraint(equalTo: pageContainer.bottomAnchor),
            ])
            target.didMove(toParent: self)
        }
        updateChildTopInset(target)

        if let old = activeChildVC {
            pauseChildBackgroundLoading(old)
            old.view.layer.removeAllAnimations()
            old.view.transform = .identity
            old.view.isHidden = true
        }
        target.view.isHidden = false
        pageContainer.bringSubviewToFront(target.view)
        activeChildVC = target

        if let sv = scrollView(for: category) {
            setContentScrollView(sv, for: .all)
            topTabBar.attach(to: sv)
        }
        view.bringSubviewToFront(topTabBar)
    }

    // 用户决策：切换首页分栏或离屏时立即暂停隐藏页的图片预取与离屏译文任务，保证“看哪加载哪”流畅优先。
    private func pauseChildBackgroundLoading(_ child: UIViewController?) {
        guard let child else { return }
        if let vc = child as? HomeFeedViewController { vc.pauseBackgroundLoading() }
        else if let vc = child as? HomeMangaTabViewController { vc.pauseBackgroundLoading() }
        else if let vc = child as? HomeNovelFeedViewController { vc.pauseBackgroundLoading() }
        else if let vc = child as? HomeArtistsShelfViewController { vc.pauseBackgroundLoading() }
    }

    @objc private func handleSettingsChanged(_ note: Notification) {
        let cat = AppSettingsStore.changeCategory(from: note)
        if cat.contains(.language) {
            refreshTabTitles()
        }
    }

    @objc private func handleAccountChanged() {
        if isMangaLoaded { mangaVC.refreshForAccountChange() }
        if isNovelLoaded { novelVC.refreshForAccountChange() }
        if isArtistsLoaded { artistsVC.refreshForAccountChange() }
    }
}

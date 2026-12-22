import PixAPCore
import UIKit

/// 3.0 Search landing domain selector (`插画 / 漫画 / 小说 / 画师`), placed inside the
/// right edge of the main search capsule and synced directly into `SearchResultViewController`.
// 用户决策：3.0 搜索页将作品类型下拉选择器外移至搜索框内右侧；切为「小说」时底层热搜卡立即切换为小说热搜，输入态历史/联想采用悬浮液态玻璃卡而非白底遮挡。
enum PixAPSearchLandingDomain: Int, CaseIterable {
    case illust = 0
    case manga = 1
    case novel = 2
    case artist = 3

    func title(language: AppLanguage) -> String {
        switch self {
        case .illust: return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .manga: return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel: return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .artist: return PixAPL10n.text("home_tab_artists", language: language, fallback: "画师")
        }
    }

    var symbolName: String {
        switch self {
        case .illust: return "photo"
        case .manga: return "book.pages"
        case .novel: return "text.book.closed"
        case .artist: return "person.crop.circle"
        }
    }
}

private final class SearchLandingDomainState {
    var selectedDomain: PixAPSearchLandingDomain = .illust
    var displayedTrendsDomain: PixAPSearchLandingDomain = .illust
    var cachedIllustTrends: [TrendTagItem] = []
    var cachedIllustTagIds: [String: Int] = [:]
    var cachedNovelTrends: [TrendTagItem] = []
    var novelTrendTask: Task<Void, Never>?
    let domainDivider = UIView()
    let domainButton = UIButton(type: .system)
}

private var searchLandingDomainStateKey: UInt8 = 0

extension SearchViewController {
    private var landingDomainState: SearchLandingDomainState {
        if let existing = objc_getAssociatedObject(self, &searchLandingDomainStateKey) as? SearchLandingDomainState {
            return existing
        }
        let fresh = SearchLandingDomainState()
        objc_setAssociatedObject(self, &searchLandingDomainStateKey, fresh, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return fresh
    }

    var selectedLandingDomain: PixAPSearchLandingDomain {
        landingDomainState.selectedDomain
    }

    var displayedTrendsDomain: PixAPSearchLandingDomain {
        landingDomainState.displayedTrendsDomain
    }

    var landingDomainButton: UIButton { landingDomainState.domainButton }
    var landingDomainDivider: UIView { landingDomainState.domainDivider }

    func configureLandingDomainControl() {
        let state = landingDomainState
        state.domainDivider.backgroundColor = UIColor.separator.withAlphaComponent(0.35)
        state.domainDivider.isUserInteractionEnabled = false
        state.domainDivider.translatesAutoresizingMaskIntoConstraints = false

        state.domainButton.showsMenuAsPrimaryAction = true
        state.domainButton.translatesAutoresizingMaskIntoConstraints = false
        state.domainButton.setContentHuggingPriority(.required, for: .horizontal)
        state.domainButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        state.domainButton.accessibilityIdentifier = "search-landing-domain-dropdown"
        refreshLandingDomainButton()
    }

    func refreshLandingDomainButton() {
        let state = landingDomainState
        let lang = PixAPRuntime.shared.settings.language
        let current = state.selectedDomain

        var cfg = UIButton.Configuration.plain()
        cfg.title = current.title(language: lang)
        cfg.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        )
        cfg.imagePlacement = .trailing
        cfg.imagePadding = 3
        // 用户决策：3.0 搜索模式下拉选择器采用主题强调色。
        let accent = view.window?.tintColor ?? view.tintColor ?? AppleThemeTokens.pixivBlue
        cfg.baseForegroundColor = accent
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 7, bottom: 4, trailing: 4)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13.5, weight: .semibold)
            return out
        }
        state.domainButton.configuration = cfg

        let actions = PixAPSearchLandingDomain.allCases.map { domain in
            UIAction(
                title: domain.title(language: lang),
                image: UIImage(systemName: domain.symbolName),
                state: domain == current ? .on : .off
            ) { [weak self] _ in
                self?.selectLandingDomain(domain)
            }
        }
        state.domainButton.menu = UIMenu(children: actions)
    }

    func cacheIllustTrendsForLandingSwitch(tags: [TrendTagItem], illustIds: [String: Int]) {
        guard !tags.isEmpty else { return }
        landingDomainState.cachedIllustTrends = tags
        landingDomainState.cachedIllustTagIds = illustIds
        if landingDomainState.selectedDomain != .novel {
            landingDomainState.displayedTrendsDomain = .illust
        }
    }

    func selectDemoDomain(_ index: Int) {
        if let domain = PixAPSearchLandingDomain(rawValue: index) {
            selectLandingDomain(domain)
        }
    }

    func selectLandingDomain(_ domain: PixAPSearchLandingDomain) {
        let state = landingDomainState
        guard state.selectedDomain != domain else { return }
        if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
        state.selectedDomain = domain
        refreshLandingDomainButton()

        if domain == .novel {
            if !state.cachedNovelTrends.isEmpty {
                state.displayedTrendsDomain = .novel
                applyLandingTrendTags(state.cachedNovelTrends, illustIds: [:])
            } else {
                fetchNovelTrendsForLanding()
            }
        } else if !state.cachedIllustTrends.isEmpty {
            state.displayedTrendsDomain = .illust
            applyLandingTrendTags(state.cachedIllustTrends, illustIds: state.cachedIllustTagIds)
        }
    }

    func fetchNovelTrendsForLanding() {
        let state = landingDomainState
        state.novelTrendTask?.cancel()
        state.novelTrendTask = Task { [weak self] in
            guard let self else { return }
            do {
                let raw = try await PixAPRuntime.shared.api.getNovelTrendTags()
                guard !Task.isCancelled else { return }
                let core = NativeCoreService.shared
                let mapped: [TrendTagItem] = raw.map { item in
                    let (p, u) = core.resolveLocalOrRemote(item.coverURL)
                    return TrendTagItem(
                        tag: item.tag,
                        translatedName: item.translatedName,
                        imagePath: p,
                        imageUrl: u
                    )
                }
                await MainActor.run {
                    self.landingDomainState.cachedNovelTrends = mapped
                    if self.landingDomainState.selectedDomain == .novel {
                        self.landingDomainState.displayedTrendsDomain = .novel
                        self.applyLandingTrendTags(mapped, illustIds: [:])
                    }
                }
            } catch {
                // Keep existing background cards intact if novel trends fail transiently.
            }
        }
    }
}

/// Clean section header displayed above the Search landing trending tag grid
/// (`热门插画 Tag` / `热门小说 Tag`).
final class SearchTrendingHeaderCell: UICollectionViewCell {
    static let reuseID = "SearchTrendingHeaderCell"
    static let preferredHeight: CGFloat = 30

    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        titleLabel.font = .systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configure(title: String) {
        titleLabel.text = title
    }
}

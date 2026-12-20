import AuthenticationServices
import ObjectiveC.runtime
import PixAPCore
import SwiftUI
import UIKit
import WebKit

// MARK: - Mac Catalyst Key-Command Bridge (Mac-only; zero impact on iOS/iPadOS)

#if targetEnvironment(macCatalyst)
@MainActor
protocol MacKeyCommandProvider: AnyObject {
    var macKeyCommands: [UIKeyCommand]? { get }
    func macDidAppearForKeyCommands()
}

extension MacKeyCommandProvider {
    func macDidAppearForKeyCommands() {}
}

@MainActor
enum MacKeyCommandBridge {
    private static var didInstall = false

    static func install() {
        guard !didInstall else { return }
        didInstall = true

        swizzle(
            UIViewController.self,
            original: #selector(getter: UIResponder.canBecomeFirstResponder),
            swizzled: #selector(UIViewController.pixap_macCanBecomeFirstResponder)
        )
        swizzle(
            UIViewController.self,
            original: #selector(getter: UIResponder.keyCommands),
            swizzled: #selector(UIViewController.pixap_macKeyCommands)
        )
        swizzle(
            UIViewController.self,
            original: #selector(UIViewController.viewDidAppear(_:)),
            swizzled: #selector(UIViewController.pixap_macViewDidAppear(_:))
        )
    }

    private static func swizzle(_ cls: AnyClass, original: Selector, swizzled: Selector) {
        guard let originalMethod = class_getInstanceMethod(cls, original),
              let swizzledMethod = class_getInstanceMethod(cls, swizzled) else {
            return
        }
        let added = class_addMethod(
            cls,
            original,
            method_getImplementation(swizzledMethod),
            method_getTypeEncoding(swizzledMethod)
        )
        if added {
            class_replaceMethod(
                cls,
                swizzled,
                method_getImplementation(originalMethod),
                method_getTypeEncoding(originalMethod)
            )
        } else {
            method_exchangeImplementations(originalMethod, swizzledMethod)
        }
    }
}

private extension UIViewController {
    @objc func pixap_macCanBecomeFirstResponder() -> Bool {
        if self is MacKeyCommandProvider {
            return true
        }
        return pixap_macCanBecomeFirstResponder()
    }

    @objc func pixap_macKeyCommands() -> [UIKeyCommand]? {
        if let provider = self as? MacKeyCommandProvider {
            return provider.macKeyCommands
        }
        return pixap_macKeyCommands()
    }

    @objc func pixap_macViewDidAppear(_ animated: Bool) {
        pixap_macViewDidAppear(animated)
        if let provider = self as? MacKeyCommandProvider {
            provider.macDidAppearForKeyCommands()
        }
    }
}
#endif

// MARK: - NativeAuthFlowController Mac Catalyst Extensions

extension NativeLoginModel {
    #if targetEnvironment(macCatalyst)
    private func resolvePresentationWindow() -> UIWindow? {
        if let window = presenterProvider?()?.viewIfLoaded?.window {
            return window
        }
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        return activeScene?.windows.first(where: { $0.windowLevel == .normal && $0.isKeyWindow })
            ?? activeScene?.windows.first(where: { $0.windowLevel == .normal })
            ?? activeScene?.windows.first
    }
    #endif

    func macHasActivePresentationWindow() -> Bool {
        #if targetEnvironment(macCatalyst)
        guard resolvePresentationWindow() != nil else {
            errorMessage = l10n("login_window_unavailable", fallback: "当前无可用窗口，请重新打开主窗口后再试")
            return false
        }
        return true
        #else
        return true
        #endif
    }

    func macPresentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor? {
        #if targetEnvironment(macCatalyst)
        if let window = resolvePresentationWindow() {
            return window
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first {
            return ASPresentationAnchor(windowScene: activeScene)
        }
        return ASPresentationAnchor()
        #else
        return nil
        #endif
    }
}

#if targetEnvironment(macCatalyst)
extension NativeWebViewController: MacKeyCommandProvider, MacRefreshable {
    var macKeyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleClose)),
            UIKeyCommand(input: "r", modifierFlags: .command, action: #selector(handleReload)),
            UIKeyCommand(input: "[", modifierFlags: .command, action: #selector(handleMacGoBack)),
            UIKeyCommand(input: "]", modifierFlags: .command, action: #selector(handleMacGoForward)),
        ]
    }

    @objc func handleMacGoBack() {
        if isViewLoaded, webView != nil, webView.canGoBack {
            webView.goBack()
        }
    }

    @objc func handleMacGoForward() {
        if isViewLoaded, webView != nil, webView.canGoForward {
            webView.goForward()
        }
    }

    func performMacRefresh() -> Bool {
        guard isViewLoaded, webView != nil else { return false }
        handleReload()
        return true
    }
}
#endif

// MARK: - ArtworkCommentsSheetController Mac Catalyst Extensions

#if targetEnvironment(macCatalyst)
extension ArtworkCommentsSheetController: MacKeyCommandProvider {
    func macDidAppearForKeyCommands() {
        if !inputTextView.isFirstResponder {
            becomeFirstResponder()
        }
    }

    var macKeyCommands: [UIKeyCommand]? {
        let closeCommand = UIKeyCommand(
            title: l10n("close", fallback: "关闭"),
            action: #selector(handleClose),
            input: UIKeyCommand.inputEscape,
            modifierFlags: []
        )
        closeCommand.wantsPriorityOverSystemBehavior = true

        let sendCommand = UIKeyCommand(
            title: l10n("send", fallback: "发送"),
            action: #selector(handleSend),
            input: "\r",
            modifierFlags: .command
        )
        sendCommand.wantsPriorityOverSystemBehavior = true

        return [closeCommand, sendCommand]
    }
}
#endif

// MARK: - HomeFeedViewController & RecommendedUserStripCell Mac Catalyst Extensions

#if targetEnvironment(macCatalyst)
extension HomeFeedViewController: MacRefreshable {
    @discardableResult
    func performMacRefresh() -> Bool {
        guard isViewLoaded else { return false }
        if !refreshControl.isRefreshing {
            refreshControl.beginRefreshing()
        }
        loadingIndicator.startAnimating()
        handleRefresh()
        return true
    }
}
#endif

extension HomeFeedViewController {
    func macTriggerRefresh() {
        #if targetEnvironment(macCatalyst)
        performMacRefresh()
        #endif
    }
}

#if targetEnvironment(macCatalyst)

@MainActor
private enum HomeStripMacAssocKeys {
    static var state: UInt8 = 0
}

@MainActor
private final class RecommendedUserStripMacState {
    var onRefresh: (() -> Void)?
    let refreshButton = UIButton(type: .system)
    var refreshTrailingConstraint: NSLayoutConstraint?
}
#endif

extension RecommendedUserStripCell {
    #if targetEnvironment(macCatalyst)
    private var macState: RecommendedUserStripMacState {
        if let existing = objc_getAssociatedObject(
            self,
            &HomeStripMacAssocKeys.state
        ) as? RecommendedUserStripMacState {
            return existing
        }
        let created = RecommendedUserStripMacState()
        objc_setAssociatedObject(
            self,
            &HomeStripMacAssocKeys.state,
            created,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        return created
    }

    @objc private func handleMacRefreshTap() {
        macState.onRefresh?()
    }
    #endif

    func macSetOnRefresh(_ handler: (() -> Void)?) {
        #if targetEnvironment(macCatalyst)
        macState.onRefresh = handler
        #endif
    }

    func macUpdateHorizontalMargins(trailing: CGFloat) -> Bool {
        #if targetEnvironment(macCatalyst)
        macState.refreshTrailingConstraint?.constant = -trailing
        if scrollView.contentInset != .zero {
            scrollView.contentInset = .zero
        }
        return true
        #else
        return false
        #endif
    }

    func macSyncRefreshAccessibilityLabel() {
        #if targetEnvironment(macCatalyst)
        let lang = PixAPRuntime.shared.settings.language
        macState.refreshButton.accessibilityLabel = PixAPL10n.text("refresh", language: lang, fallback: "刷新")
        #endif
    }

    func macBuildRefreshButtonLayout(titleLead: NSLayoutConstraint) -> Bool {
        #if targetEnvironment(macCatalyst)
        let state = macState
        let macRefreshButton = state.refreshButton
        var refreshCfg = UIButton.Configuration.glass()
        refreshCfg.cornerStyle = .capsule
        refreshCfg.image = UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        refreshCfg.baseForegroundColor = .secondaryLabel
        refreshCfg.contentInsets = .zero
        macRefreshButton.configuration = refreshCfg
        macRefreshButton.applyLiquidGlassButtonStyle()
        macRefreshButton.translatesAutoresizingMaskIntoConstraints = false
        macRefreshButton.setContentHuggingPriority(.required, for: .horizontal)
        macRefreshButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        macRefreshButton.addTarget(self, action: #selector(handleMacRefreshTap), for: .touchUpInside)
        macRefreshButton.accessibilityLabel = PixAPL10n.text("refresh", language: PixAPRuntime.shared.settings.language, fallback: "刷新")
        contentView.addSubview(macRefreshButton)

        let refreshTrail = macRefreshButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12)
        state.refreshTrailingConstraint = refreshTrail
        let titleTrail = titleButton.trailingAnchor.constraint(lessThanOrEqualTo: macRefreshButton.leadingAnchor, constant: -8)
        titleTrailingConstraint = titleTrail

        NSLayoutConstraint.activate([
            titleLead,
            titleTrail,
            titleButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            macRefreshButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            refreshTrail,
            macRefreshButton.widthAnchor.constraint(equalToConstant: 34),
            macRefreshButton.heightAnchor.constraint(equalToConstant: 34),

            scrollView.leadingAnchor.constraint(equalTo: titleButton.trailingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: macRefreshButton.leadingAnchor, constant: -10),
            scrollView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: 38),

            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
        return true
        #else
        return false
        #endif
    }
}

// MARK: - QuickViewViewController Mac Catalyst Extensions

extension QuickViewViewController {
    func macListContextMenuConfiguration(
        for collectionView: UICollectionView,
        at indexPath: IndexPath
    ) -> UIContextMenuConfiguration? {
        #if targetEnvironment(macCatalyst)
        guard collectionView === listCollectionView else { return nil }
        let lang = PixAPRuntime.shared.settings.language
        if currentTab == .following, followingItems.indices.contains(indexPath.item) {
            let artist = followingItems[indexPath.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let openProfile = UIAction(
                    title: PixAPL10n.text("mac_view_artist_profile", language: lang, fallback: "查看画师主页"),
                    image: UIImage(systemName: "person.crop.circle")
                ) { [weak self] _ in
                    self?.openArtistProfile(artist)
                }
                let copyLink = UIAction(
                    title: PixAPL10n.text("mac_copy_artist_link", language: lang, fallback: "复制画师链接"),
                    image: UIImage(systemName: "link")
                ) { _ in
                    UIPasteboard.general.string = "https://www.pixiv.net/users/\(artist.id)"
                    NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
                }
                return UIMenu(title: "", children: [openProfile, copyLink])
            }
        }
        if currentTab == .watchlist, watchlistItems.indices.contains(indexPath.item) {
            let series = watchlistItems[indexPath.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                var actions: [UIAction] = [
                    UIAction(
                        title: PixAPL10n.text("mac_view_series_detail", language: lang, fallback: "查看系列详情"),
                        image: UIImage(systemName: "books.vertical")
                    ) { [weak self] _ in
                        guard let self else { return }
                        let detail = NativeSeriesDetailViewController(
                            seriesId: series.id,
                            initialTitle: series.title
                        )
                        let nav = UINavigationController(rootViewController: detail)
                        nav.modalPresentationStyle = .fullScreen
                        nav.enableSystemEdgeSwipeBack()
                        self.present(nav, animated: true)
                    }
                ]
                if series.userId > 0 && series.id > 0 {
                    let seriesURL = "https://www.pixiv.net/user/\(series.userId)/series/\(series.id)"
                    actions.append(UIAction(
                        title: PixAPL10n.text("mac_copy_series_link", language: lang, fallback: "复制系列链接"),
                        image: UIImage(systemName: "link")
                    ) { _ in
                        UIPasteboard.general.string = seriesURL
                        NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
                    })
                } else if series.latestContentId > 0 {
                    let workURL = "https://www.pixiv.net/artworks/\(series.latestContentId)"
                    actions.append(UIAction(
                        title: PixAPL10n.text("mac_copy_series_link", language: lang, fallback: "复制系列链接"),
                        image: UIImage(systemName: "link")
                    ) { _ in
                        UIPasteboard.general.string = workURL
                        NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
                    })
                }
                return UIMenu(title: "", children: actions)
            }
        }
        return nil
        #else
        return nil
        #endif
    }
}

#if targetEnvironment(macCatalyst)
extension QuickViewViewController: MacRefreshable {
    @discardableResult
    func performMacRefresh() -> Bool {
        guard isViewLoaded else { return false }
        let activeRC = (currentTab == .bookmark || currentTab == .activity) ? artworkRefresh : listRefresh
        if loggedIn, !activeRC.isRefreshing {
            activeRC.beginRefreshing()
        }
        handleRefresh()
        return true
    }
}
#endif

// MARK: - RankingViewController Mac Catalyst Extensions

#if targetEnvironment(macCatalyst)
extension RankingViewController: MacRefreshable {
    @discardableResult
    func performMacRefresh() -> Bool {
        guard isViewLoaded else { return false }
        if loggedIn, !refreshControl.isRefreshing {
            refreshControl.beginRefreshing()
        }
        handleRefresh()
        return true
    }
}
#endif

// MARK: - NativeJobsView & NativeBoardView Mac Catalyst Extensions

extension View {
    @ViewBuilder
    func macOnRefreshDetailRequested(_ action: @escaping () -> Void) -> some View {
        #if targetEnvironment(macCatalyst)
        self.onReceive(NotificationCenter.default.publisher(for: .pixapMacRefreshDetailRequested)) { _ in
            action()
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func macJobRowContextMenu(
        job: DownloadJobSnapshot,
        retryLabel: String,
        openFolderLabel: String,
        deleteLabel: String,
        onRetry: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) -> some View {
        #if targetEnvironment(macCatalyst)
        self.contextMenu {
            if job.status == DownloadTaskStatus.failed.rawValue {
                Button { onRetry() } label: { Label(retryLabel, systemImage: "arrow.clockwise") }
            }
            if MacFinderSaveManager.shared.hasConfiguredFolder {
                Button {
                    MacFinderSaveManager.shared.openBookmarkedFolderInFinder()
                } label: {
                    Label(openFolderLabel, systemImage: "folder")
                }
            }
            if job.id > 0 {
                Button(role: .destructive) { onDelete() } label: { Label(deleteLabel, systemImage: "trash") }
            }
        }
        #else
        self
        #endif
    }
}

extension NativeJobsView {
    @ViewBuilder
    func macOpenSaveFolderToolbarButton() -> some View {
        #if targetEnvironment(macCatalyst)
        if MacFinderSaveManager.shared.hasConfiguredFolder {
            Button {
                MacFinderSaveManager.shared.openBookmarkedFolderInFinder()
            } label: {
                Label(l10n("mac_open_save_folder_in_finder", fallback: "在访达中打开保存目录"), systemImage: "folder")
            }
        }
        #endif
    }

    var macClearAllJobsMessageText: String {
        #if targetEnvironment(macCatalyst)
        return MacFinderSaveManager.shared.hasConfiguredFolder
            ? l10n("jobs_clear_all_message_finder", fallback: "仅清除任务历史记录，不会删除已保存到访达目录的图片。")
            : l10n("jobs_clear_all_message", fallback: "仅清除任务历史记录，不会删除已保存到相册的图片。")
        #else
        return l10n("jobs_clear_all_message", fallback: "仅清除任务历史记录，不会删除已保存到相册的图片。")
        #endif
    }
}

// MARK: - SpotlightArticleViewController Mac Catalyst Extensions

#if targetEnvironment(macCatalyst)
extension SpotlightArticleViewController: MacKeyCommandProvider {
    var macKeyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(
                input: UIKeyCommand.inputEscape,
                modifierFlags: [],
                action: #selector(handleBack)
            )
        ]
    }

    func macDidAppearForKeyCommands() {
        if view.window != nil {
            becomeFirstResponder()
        }
    }
}
#endif

extension SpotlightArticleViewController {
    func macShowEditorialFinderSaveResult(_ result: Result<Void, Error>, language: AppLanguage) {
        #if targetEnvironment(macCatalyst)
        if case .success = result {
            NativeHUD.showSuccess(PixAPL10n.text("mac_saved_to_finder", language: language, fallback: "已保存到访达目录"))
        } else if case .failure(let err) = result {
            NativeHUD.showError(err.localizedDescription)
        }
        #else
        if case .success = result {
            NativeHUD.showSuccess(PixAPL10n.text("saved_to_photos", language: language, fallback: "已保存"))
        } else if case .failure(let err) = result {
            NativeHUD.showError(err.localizedDescription)
        }
        #endif
    }
}

// MARK: - StatsPosterStudioView Mac Catalyst Extensions

extension StatsPosterStudioView {
    var macSavePosterButtonTitle: String {
        #if targetEnvironment(macCatalyst)
        return MacFinderSaveManager.shared.hasConfiguredFolder
            ? l10n("stats_poster_save_finder", "保存到访达")
            : l10n("stats_poster_save_photos", "保存到相册")
        #else
        return l10n("stats_poster_save_photos", "保存到相册")
        #endif
    }

    var macPosterSavedSuccessMessage: String {
        #if targetEnvironment(macCatalyst)
        return l10n("stats_poster_saved_finder", "海报已保存到访达")
        #else
        return l10n("stats_poster_saved", "海报已保存")
        #endif
    }
}

// MARK: - PhoneTabShellController Mac Catalyst Extensions

extension PhoneTabShellController {
    #if targetEnvironment(macCatalyst)
    private func dismissNonBlockingModalsForMacNavigation(then action: @escaping () -> Void) {
        guard !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        guard let presented = presentedViewController, !presented.isBeingDismissed else {
            action()
            return
        }
        if presented.isModalInPresentation || topMostPresenter().isModalInPresentation {
            return
        }
        dismiss(animated: true) {
            action()
        }
    }
    #endif

    func macOpenPreferencesCommand() -> Bool {
        #if targetEnvironment(macCatalyst)
        dismissNonBlockingModalsForMacNavigation { [weak self] in
            guard let self else { return }
            self.moreModel.selected = "quality"
            self.moreModel.path = ["quality"]
            self.select(4)
        }
        return true
        #else
        return false
        #endif
    }

    func macOpenAboutAndCheckUpdatesCommand() -> Bool {
        #if targetEnvironment(macCatalyst)
        dismissNonBlockingModalsForMacNavigation { [weak self] in
            guard let self else { return }
            self.moreModel.selected = "about"
            self.moreModel.path = ["about"]
            self.select(4)
            UpdateManager.shared.checkImmediatelyForAbout()
            if case .updateAvailable(let info) = UpdateManager.shared.activeAboutStatus {
                UpdateManager.shared.openDetails(for: info)
            }
        }
        return true
        #else
        return false
        #endif
    }

    func macRefreshActiveTabCommand() -> Bool {
        #if targetEnvironment(macCatalyst)
        if let presented = presentedViewController, !presented.isBeingDismissed {
            let top = topMostPresenter()
            _ = PixAPPlatformCapabilities.triggerVisibleRefreshControl(in: top)
            return true
        }
        guard let currentTab = selectedTab, let index = destinations.firstIndex(of: currentTab) else { return true }
        switch index {
        case 0:
            _ = PixAPPlatformCapabilities.triggerVisibleRefreshControl(in: homeFeed)
        case 1:
            _ = PixAPPlatformCapabilities.triggerVisibleRefreshControl(in: rankingFeed)
        case 2:
            _ = PixAPPlatformCapabilities.triggerVisibleRefreshControl(in: quickViewFeed)
        case 3:
            if !PixAPPlatformCapabilities.triggerVisibleRefreshControl(in: searchNav) {
                searchFeed.fetchLanding()
            }
        case 4:
            NotificationCenter.default.post(name: .pixapMacRefreshDetailRequested, object: moreModel.selected)
            moreModel.reload()
        default:
            break
        }
        return true
        #else
        return false
        #endif
    }
}

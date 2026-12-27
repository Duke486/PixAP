import PixAPCore
import UIKit

enum AppRootCoordinator {
    static func visibleViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        return visibleViewController(from: window?.rootViewController)
    }

    private static func visibleViewController(from viewController: UIViewController?) -> UIViewController? {
        if let presentedViewController = viewController?.presentedViewController {
            return visibleViewController(from: presentedViewController)
        }
        if let navigationController = viewController as? UINavigationController {
            return visibleViewController(from: navigationController.visibleViewController)
        }
        if let tabBarController = viewController as? UITabBarController {
            return visibleViewController(from: tabBarController.selectedViewController)
        }
        return viewController
    }
}

extension PhoneTabShellController {
    func applyInitialLaunchSubrouteIfNeeded() {
        guard !didApplyInitialLaunchSubroute else { return }
        // Defer initial subroute (especially `.following` modal) until mandatory OOBE & App Lock finish.
        guard !SceneDelegate.isAwaitingMandatoryOOBE, !SceneDelegate.isAnySceneLocked else { return }
        didApplyInitialLaunchSubroute = true
        switch PixAPRuntime.shared.settings.welcomeLaunchDestination {
        case .bookmarks:
            moreModel.selected = SettingsDestination.bookmarks.rawValue
            // Use actual active layout (`usesFloatingRail` / `moreModel.wide`, false on iPhone and
            // iPad Split View / Slide Over < 600pt) so narrow iPad windows push onto `NavigationStack`.
            if !(usesFloatingRail || moreModel.wide) {
                moreModel.path = [SettingsDestination.bookmarks.rawValue]
            }
        case .following:
            Task { @MainActor [weak self] in
                guard let self,
                      let account = await PixAPRuntime.shared.auth.activeAccount(),
                      let uid = Int(account.userId), uid > 0 else { return }
                guard !SceneDelegate.isAwaitingMandatoryOOBE, !SceneDelegate.isAnySceneLocked else {
                    self.didApplyInitialLaunchSubroute = false
                    return
                }
                let vc = UserFollowingListViewController(
                    userId: uid,
                    userName: account.name.isEmpty ? account.account : account.name,
                    isMe: true,
                    mode: .following
                )
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .fullScreen
                nav.enableSystemEdgeSwipeBack()
                var presenter: UIViewController = self
                while let next = presenter.presentedViewController { presenter = next }
                presenter.present(nav, animated: false)
            }
        default:
            break
        }
    }
}

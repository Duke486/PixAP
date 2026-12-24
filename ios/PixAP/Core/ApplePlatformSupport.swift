import Foundation
import PixAPCore
import SafariServices
import UIKit

extension UIDevice {
    /// Minimum short-side dimension (in points) that identifies an unfolded foldable
    /// inner display (e.g. iPhone Duo inner screen 669×951pt). Ordinary candybar iPhones
    /// (up to 440pt short side) and folded outer screens (466×678pt) stay well below this.
    static let unfoldedInnerScreenShortSideThreshold: CGFloat = 550

    /// True only on physical iPad or Mac idiom (independent of current window geometry).
    var isNativePadOrMac: Bool {
        userInterfaceIdiom == .pad || userInterfaceIdiom == .mac
    }

    /// Active foreground main application window scene (excludes external displays / CarPlay).
    @MainActor
    private static func activeApplicationWindowScene() -> UIWindowScene? {
        let appScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        return appScenes.first(where: { $0.activationState == .foregroundActive }) ?? appScenes.first
    }

    /// True when the given canvas size belongs to a full-screen (non-split, non-windowed)
    /// unfolded foldable inner display (e.g. iPhone Duo inner screen 669×951pt / 951×669pt).
    @MainActor
    private static func matchesFullScreenUnfoldedInnerDisplay(
        canvasSize: CGSize?,
        in scene: UIWindowScene?
    ) -> Bool {
        guard let scene else { return false }
        let screenSize = scene.screen.bounds.size
        guard screenSize.width > 1, screenSize.height > 1 else { return false }
        let screenMin = min(screenSize.width, screenSize.height)
        let screenMax = max(screenSize.width, screenSize.height)
        guard screenMin >= unfoldedInnerScreenShortSideThreshold else { return false }

        let resolvedCanvas: CGSize
        if let canvasSize, canvasSize.width > 1, canvasSize.height > 1 {
            resolvedCanvas = canvasSize
        } else if let keyBounds = scene.windows.first(where: {
            $0.windowLevel == .normal && $0.isKeyWindow && $0.bounds.width > 1 && $0.bounds.height > 1
        })?.bounds {
            resolvedCanvas = keyBounds.size
        } else if let normalBounds = scene.windows.first(where: {
            $0.windowLevel == .normal && $0.bounds.width > 1 && $0.bounds.height > 1
        })?.bounds {
            resolvedCanvas = normalBounds.size
        } else if scene.effectiveGeometry.coordinateSpace.bounds.width > 1,
                  scene.effectiveGeometry.coordinateSpace.bounds.height > 1 {
            resolvedCanvas = scene.effectiveGeometry.coordinateSpace.bounds.size
        } else {
            return false
        }

        // 严格校验当前窗口占满整个内屏（排除分屏、Stage Manager / Resizable 自由窗口化等非全屏形态）；
        // 比较排序后的 (min, max) 以兼容横竖屏旋转过渡帧。
        let canvasMin = min(resolvedCanvas.width, resolvedCanvas.height)
        let canvasMax = max(resolvedCanvas.width, resolvedCanvas.height)
        return abs(canvasMin - screenMin) <= 2 && abs(canvasMax - screenMax) <= 2
    }

    /// True when running full-screen (non-split, non-windowed) on an unfolded foldable iPhone inner display.
    @MainActor
    var isUnfoldedInnerScreen: Bool {
        guard !isNativePadOrMac, userInterfaceIdiom == .phone else { return false }
        return Self.matchesFullScreenUnfoldedInnerDisplay(
            canvasSize: nil,
            in: Self.activeApplicationWindowScene()
        )
    }

    /// True on iPad and full-screen unfolded foldable iPhone inner displays (e.g. iPhone Duo).
    @MainActor
    var isPadOrMac: Bool {
        isNativePadOrMac || isUnfoldedInnerScreen
    }

    /// Geometry-aware overload avoiding stale window bounds during live fold/unfold/rotation transitions.
    @MainActor
    func isPadOrMac(for size: CGSize) -> Bool {
        if isNativePadOrMac { return true }
        guard userInterfaceIdiom == .phone else { return false }
        return Self.matchesFullScreenUnfoldedInnerDisplay(
            canvasSize: (size.width > 1 && size.height > 1) ? size : nil,
            in: Self.activeApplicationWindowScene()
        )
    }
}

enum PixAPPlatformCapabilities {
    /// Opens an HTTP/HTTPS web URL inside an in-app `SFSafariViewController` when a presenter is available.
    @MainActor
    static func openWebURL(
        _ url: URL,
        from presenter: UIViewController?,
        modalPresentationStyle: UIModalPresentationStyle? = nil
    ) {
        if let presenter, !(presenter is SFSafariViewController) {
            let safari = SFSafariViewController(url: url)
            if let style = modalPresentationStyle {
                safari.modalPresentationStyle = style
            }
            presenter.present(safari, animated: true)
        } else {
            UIApplication.shared.open(url)
        }
    }
}

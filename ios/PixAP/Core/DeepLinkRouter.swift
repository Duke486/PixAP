import Foundation
import PixAPCore
import UIKit

/// Prevents `URLSession` from automatically following redirects across untrusted hosts or plaintext schemes
/// when expanding `pixiv.me` short links.
private final class ManualRedirectBlocker: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Pure-Swift Universal Link & Custom URL Scheme router (`pixez://`, `pixiv://`,
/// `https://www.pixiv.net/...`, `https://www.pixivision.net/...`, `https://pixiv.me/...`),
/// routing artworks, profiles, search tags, spotlights, series, and novels directly to native screens.
enum DeepLinkRouter {
    private static let maxRedirectHops = 3

    private static func isPixivHost(_ host: String) -> Bool {
        host == "pixiv.net" || host.hasSuffix(".pixiv.net")
    }

    private static func isPixivisionHost(_ host: String) -> Bool {
        host == "pixivision.net" || host.hasSuffix(".pixivision.net")
    }

    private static func isPixivMeHost(_ host: String) -> Bool {
        host == "pixiv.me" || host == "www.pixiv.me"
    }

    private static func isAllowedRedirectHost(_ host: String) -> Bool {
        isPixivHost(host) || isPixivisionHost(host) || isPixivMeHost(host)
    }

    @MainActor
    @discardableResult
    static func handle(url: URL) -> Bool {
        handle(url: url, redirectDepth: 0)
    }

    @MainActor
    @discardableResult
    private static func handle(url: URL, redirectDepth: Int) -> Bool {
        guard redirectDepth <= maxRedirectHops else { return false }

        let raw = url.absoluteString
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""

        // 1) Pixiv OAuth PKCE callback: `pixiv://account/login?code=...`
        if scheme == "pixiv", host == "account",
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let code = comps.queryItems?.first(where: { $0.name == "code" })?.value,
           !code.isEmpty {
            let rt = PixAPRuntime.shared
            let lang = rt.settings.language
            Task {
                do {
                    // `AuthSessionManager.completeOAuth` already posts `.pixapAccountDidChange`.
                    _ = try await rt.auth.completeOAuth(callbackURLString: raw)
                    await MainActor.run {
                        NativeHUD.showSuccess(PixAPL10n.text("login_success", language: lang, fallback: "登录成功"))
                    }
                } catch {
                    await MainActor.run {
                        NativeHUD.showError(error.localizedDescription)
                    }
                }
            }
            return true
        }

        // 2) Short link `pixiv.me/...`: strictly validate exact host and step redirects manually
        //    (at most 3 hops, HTTPS-only, Pixiv/Pixivision domains only).
        if (scheme == "https" || scheme == "http"),
           isPixivMeHost(host),
           !url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty,
           redirectDepth < maxRedirectHops {
            let remainingHops = maxRedirectHops - redirectDepth
            Task.detached(priority: .userInitiated) {
                if let resolvedURL = await Self.resolvePixivMeShortLink(url, maxHops: remainingHops) {
                    await MainActor.run {
                        guard !SceneDelegate.isAnySceneLocked else { return }
                        _ = Self.handle(url: resolvedURL, redirectDepth: redirectDepth + 1)
                    }
                }
            }
            return true
        }

        // 3) Unified Pixiv & Pixivision link parsing
        if let target = PixivLinkParser.parse(url: url) {
            route(target)
            return true
        }

        // 4) Generic `/novel` hub fallback (strictly scoped to `pixiv.net` / `*.pixiv.net`)
        let lowerPath = url.path.lowercased()
        if (scheme == "https" || scheme == "http" || scheme == "pixap" || scheme == "pixiv" || scheme == "pixez"),
           isPixivHost(host),
           (lowerPath == "/novel" || lowerPath.hasPrefix("/novel/")) {
            PixAPNavigationBus.navigate(.novel(url: raw))
            return true
        }

        return false
    }

    private static func resolvePixivMeShortLink(_ initialURL: URL, maxHops: Int) async -> URL? {
        guard maxHops > 0 else { return nil }
        guard var comps = URLComponents(url: initialURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        // Always upgrade `pixiv.me` lookup to HTTPS and strip any embedded userinfo.
        comps.scheme = "https"
        comps.user = nil
        comps.password = nil
        guard var currentURL = comps.url,
              let initialHost = currentURL.host?.lowercased(),
              isPixivMeHost(initialHost) else {
            return nil
        }

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        let blocker = ManualRedirectBlocker()
        let session = URLSession(configuration: config, delegate: blocker, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        for _ in 0..<maxHops {
            var req = URLRequest(url: currentURL, timeoutInterval: 12)
            req.httpMethod = "HEAD"
            req.httpShouldHandleCookies = false
            guard let (_, response) = try? await session.data(for: req),
                  let http = response as? HTTPURLResponse,
                  (300...399).contains(http.statusCode),
                  let location = http.value(forHTTPHeaderField: "Location")?
                      .trimmingCharacters(in: .whitespacesAndNewlines),
                  !location.isEmpty,
                  let nextURL = URL(string: location, relativeTo: currentURL)?.absoluteURL else {
                break
            }

            guard nextURL.scheme?.lowercased() == "https",
                  nextURL.user == nil,
                  nextURL.password == nil,
                  let nextHost = nextURL.host?.lowercased(),
                  isAllowedRedirectHost(nextHost) else {
                return nil
            }
            if nextURL.absoluteString == currentURL.absoluteString {
                return nil
            }
            currentURL = nextURL
            if !isPixivMeHost(nextHost) {
                return currentURL
            }
        }
        return nil
    }

    @MainActor
    @discardableResult
    static func handle(urlString: String) -> Bool {
        if let target = PixivLinkParser.parse(urlString) {
            route(target)
            return true
        }
        if let candidate = PixivLinkParser.extractCandidateURLString(from: urlString),
           let url = URL(string: candidate) {
            return handle(url: url)
        }
        return false
    }

    @MainActor
    static func route(_ target: PixivLinkTarget) {
        switch target {
        case .artwork(let id):
            guard id > 0 else { return }
            PixAPNavigationBus.navigate(.artwork(id: id))

        case .user(let id):
            guard id > 0 else { return }
            PixAPNavigationBus.navigate(.userProfile(id: id))

        case .novel(let id, let rawURL):
            guard id > 0 else { return }
            let lower = rawURL.lowercased()
            let routedURL = (lower.contains("/novel/show.php") || lower.contains("/novels/"))
                ? rawURL
                : "https://www.pixiv.net/novel/show.php?id=\(id)"
            PixAPNavigationBus.navigate(.novel(url: routedURL))

        case .novelSeries(let id, let rawURL):
            guard id > 0 else { return }
            let routedURL = rawURL.lowercased().contains("/novel/series/")
                ? rawURL
                : "https://www.pixiv.net/novel/series/\(id)"
            PixAPNavigationBus.navigate(.novel(url: routedURL))

        case .illustSeries(_, let seriesId):
            guard seriesId > 0 else { return }
            presentIllustSeriesWhenReady(seriesId: seriesId, attempt: 0)

        case .spotlight(let articleId, let rawURL):
            guard articleId > 0 else { return }
            let item = SpotlightItem(
                id: articleId,
                title: "Pixivision #\(articleId)",
                pureTitle: nil,
                publishDate: nil,
                category: "spotlight",
                subcategoryLabel: nil,
                thumbnailPath: nil,
                thumbnailUrl: nil,
                articleUrl: rawURL
            )
            PixAPNavigationBus.navigate(.spotlight(item))

        case .tag(let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            PixAPNavigationBus.navigate(.searchResult(word: trimmed))
        }
    }

    static func openingHUDMessage(for target: PixivLinkTarget) -> String {
        switch target {
        case .artwork(let id):
            return "正在打开作品 #\(id)"
        case .user(let id):
            return "正在打开画师 #\(id)"
        case .novel(let id, _):
            return "正在打开小说 #\(id)"
        case .novelSeries(let id, _):
            return "正在打开小说系列 #\(id)"
        case .illustSeries(_, let seriesId):
            return "正在打开系列 #\(seriesId)"
        case .spotlight(let articleId, _):
            return "正在打开特辑 #\(articleId)"
        case .tag(let name):
            return "正在搜索「\(name)」"
        }
    }

    /// Presents `NativeSeriesDetailViewController` once the top presenter is idle (neither presenting
    /// nor dismissing), avoiding UIKit silently dropping presentations during `isBeingDismissed`.
    @MainActor
    private static func presentIllustSeriesWhenReady(seriesId: Int, attempt: Int) {
        guard !SceneDelegate.isAnySceneLocked else { return }
        guard let presenter = topMostViewController() else { return }

        if let dismissing = presenter.presentedViewController, dismissing.isBeingDismissed {
            guard attempt < 25 else { return }
            if let coordinator = dismissing.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in
                    DispatchQueue.main.async {
                        presentIllustSeriesWhenReady(seriesId: seriesId, attempt: attempt + 1)
                    }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    presentIllustSeriesWhenReady(seriesId: seriesId, attempt: attempt + 1)
                }
            }
            return
        }

        if presenter.isBeingDismissed || presenter.isBeingPresented || presenter.transitionCoordinator != nil {
            guard attempt < 25 else { return }
            if let coordinator = presenter.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in
                    DispatchQueue.main.async {
                        presentIllustSeriesWhenReady(seriesId: seriesId, attempt: attempt + 1)
                    }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    presentIllustSeriesWhenReady(seriesId: seriesId, attempt: attempt + 1)
                }
            }
            return
        }

        let seriesVC = NativeSeriesDetailViewController(
            seriesId: seriesId,
            initialTitle: "系列 #\(seriesId)"
        )
        let nav = UINavigationController(rootViewController: seriesVC)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        presenter.present(nav, animated: true)
    }

    @MainActor
    private static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let mainWindow: UIWindow?
        if let delegate = activeScene?.delegate as? SceneDelegate, let win = delegate.window {
            mainWindow = win
        } else {
            mainWindow = activeScene?.windows.first(where: { $0.windowLevel == .normal && $0.isKeyWindow })
                ?? activeScene?.windows.first(where: { $0.windowLevel == .normal })
                ?? activeScene?.windows.first
        }
        var top = mainWindow?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}

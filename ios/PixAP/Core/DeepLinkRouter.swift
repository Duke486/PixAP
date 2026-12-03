import Foundation
import PixAPCore
import UIKit

/// Pure-Swift Universal Link & Custom URL Scheme router (`pixez://`, `pixiv://`,
/// `https://www.pixiv.net/...`, `https://www.pixivision.net/...`, `https://pixiv.me/...`),
/// routing artworks, profiles, search tags, spotlights, series, and novels directly to native screens.
enum DeepLinkRouter {
    @MainActor
    static func handle(url: URL) {
        let raw = url.absoluteString
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""

        // 1) Pixiv OAuth PKCE callback: `pixiv://account/login?code=...`
        if scheme == "pixiv", host.contains("account"),
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let code = comps.queryItems?.first(where: { $0.name == "code" })?.value,
           !code.isEmpty {
            Task {
                do {
                    _ = try await PixAPRuntime.shared.auth.completeOAuth(callbackURLString: raw)
                    await MainActor.run {
                        NativeHUD.showSuccess("登录成功")
                        PixAPNavigationBus.postAccountChanged()
                    }
                } catch {
                    await MainActor.run {
                        NativeHUD.showError(error.localizedDescription)
                    }
                }
            }
            return
        }

        // 2) Short link `pixiv.me/...`: follow HTTP redirect then re-route
        if host.contains("pixiv.me") {
            Task {
                var req = URLRequest(url: url, timeoutInterval: 12)
                req.httpMethod = "HEAD"
                if let (_, resp) = try? await URLSession.shared.data(for: req),
                   let finalURL = resp.url,
                   finalURL.absoluteString != raw {
                    await MainActor.run { handle(url: finalURL) }
                }
            }
            return
        }

        // 3) Unified Pixiv & Pixivision link parsing
        if let target = PixivLinkParser.parse(url: url) {
            route(target)
            return
        }

        // 4) Generic `/novel` hub fallback (when URL has no specific novel or series ID)
        if url.path.lowercased().contains("/novel") {
            PixAPNavigationBus.navigate(.novel(url: raw))
        }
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
            handle(url: url)
            return true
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
            presentIllustSeries(seriesId: seriesId)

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

    @MainActor
    private static func presentIllustSeries(seriesId: Int) {
        guard let presenter = topMostViewController() else { return }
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
        let keyWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first
        var top = keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

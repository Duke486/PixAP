import Foundation
import PixAPCore
import UIKit

/// Pure-Swift Universal Link & Custom URL Scheme router (`pixez://`, `pixiv://`,
/// `https://www.pixiv.net/...`, `https://www.pixivision.net/...`, `https://pixiv.me/...`).
/// Replaces Flutter `Leader.pushWithUri` for all native flows while lazily dispatching
/// `/novel/...` links to `LazyFlutterNovelPresenter`.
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
                        PixAPNavigationBus.post(PixAPNavigationBus.accountChanged)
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

        // 3) Novel deep links -> lazy Flutter Novel presenter (until P5)
        if url.path.lowercased().contains("/novel") {
            PixAPNavigationBus.post(PixAPNavigationBus.openNovel, userInfo: ["url": raw])
            return
        }

        // 4) Pixivision article URL
        if host.contains("pixivision.net"), let articleId = firstIntMatch(in: raw, pattern: #"/a/(\d+)"#) {
            let item = SpotlightItem(
                id: articleId,
                title: "Pixivision #\(articleId)",
                pureTitle: nil,
                publishDate: nil,
                category: "spotlight",
                subcategoryLabel: nil,
                thumbnailPath: nil,
                thumbnailUrl: nil,
                articleUrl: raw
            )
            PixAPNavigationBus.post(PixAPNavigationBus.openSpotlight, userInfo: ["item": item])
            return
        }

        // 5) Pixiv Artwork URL (`/artworks/12345` or `illust_id=12345`)
        if let illustId = firstIntMatch(in: raw, pattern: #"(?:artworks/|illust_id=)(\d+)"#), illustId > 0 {
            PixAPNavigationBus.post(PixAPNavigationBus.openArtworkById, userInfo: ["id": illustId])
            return
        }

        // 6) Pixiv User Profile URL (`/users/12345` or `member.php?id=12345`)
        if let userId = firstIntMatch(in: raw, pattern: #"(?:users/|member\.php\?id=)(\d+)"#), userId > 0 {
            PixAPNavigationBus.post(PixAPNavigationBus.openUserProfile, userInfo: ["id": userId])
            return
        }

        // 7) Pixiv Tag URL (`/tags/<tag>`)
        if let tagRange = url.path.range(of: "/tags/") {
            let tail = String(url.path[tagRange.upperBound...])
            let tag = (tail.split(separator: "/").first.map(String.init) ?? tail).removingPercentEncoding ?? tail
            if !tag.isEmpty {
                PixAPNavigationBus.post(PixAPNavigationBus.openSearchResult, userInfo: ["word": tag])
            }
        }
    }

    private static func firstIntMatch(in text: String, pattern: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return Int(ns.substring(with: m.range(at: 1)))
    }
}

import Foundation

/// Protocol constants and image mirror host rewriter (1:1 parity with `PixezNetworkSettings` & `PixivImageSource`).
public enum PixivHosts {
    public static let appApi = "app-api.pixiv.net"
    public static let oauth = "oauth.secure.pixiv.net"
    public static let accounts = "accounts.pixiv.net"
    public static let image = "i.pximg.net"
    public static let imageStatic = "s.pximg.net"

    public static let echBootstrapHost = "cloudflare-ech.com"
    public static let echAliDnsDohEndpoint = "https://223.5.5.5/dns-query"
    public static let echAliDnsEndpoint = "https://223.5.5.5/resolve?name=cloudflare-ech.com&type=HTTPS"
    public static let echCloudflareIPs = ["104.18.10.118", "104.18.11.118"]
    public static let http3CloudflareIPs = ["104.18.42.239", "172.64.145.1", "104.18.10.118", "104.18.11.118"]

    public static let cloudflareDohHost = "1dot1dot1dot1.cloudflare-dns.com"
    public static let cloudflareDohIPs = ["104.16.248.249", "104.16.249.249"]

    // 用户决策：移除已失效的 app-api.pixiv.net / oauth.secure.pixiv.net 旧 IP 210.140.139.155，仅保留图床直连兜底 IP。
    public static let defaultCompatibleIPs: [String: String] = [
        image: "210.140.139.133",
        imageStatic: "210.140.139.133",
    ]

    public static let imageHeaders: [String: String] = [
        "Referer": "https://app-api.pixiv.net/",
        "User-Agent": "PixivIOSApp/5.8.0",
    ]

    public static func isECHTargetHost(_ host: String) -> Bool {
        host == appApi || host == oauth || host == accounts
    }
}

public enum PixivImageSource {
    /// Rewrites `i.pximg.net` URLs to `pictureSource` (e.g. `i.pixiv.re` or custom `host:port/prefix`)
    /// when `networkMode.allowsImageSource` is enabled. Non-`i.pximg.net` URLs (including `s.pximg.net`)
    /// are returned unchanged, matching `lib/er/pixiv_image_source.dart`.
    public static func resolve(_ urlString: String, pictureSource: String, networkMode: NetworkMode) -> URL? {
        guard let url = URL(string: urlString) else { return nil }
        return resolve(url, pictureSource: pictureSource, networkMode: networkMode)
    }

    public static func resolve(_ url: URL, pictureSource: String, networkMode: NetworkMode) -> URL {
        guard networkMode.allowsImageSource,
              url.host?.lowercased() == PixivHosts.image else {
            return url
        }
        let source = pictureSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, source.lowercased() != PixivHosts.image else {
            return url
        }

        let candidateString: String
        if source.contains("://") {
            candidateString = source
        } else if source.hasPrefix("//") {
            candidateString = (url.scheme ?? "https") + ":" + source
        } else {
            candidateString = (url.scheme ?? "https") + "://" + source
        }

        guard let base = URLComponents(string: candidateString),
              let newHost = base.host, !newHost.isEmpty,
              var target = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        target.scheme = base.scheme ?? target.scheme ?? "https"
        target.host = newHost
        target.port = base.port
        target.path = joinPaths(prefix: base.path, path: target.path)
        return target.url ?? url
    }

    private static func joinPaths(prefix: String, path: String) -> String {
        let p = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let rest = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if p.isEmpty { return "/" + rest }
        if rest.isEmpty { return "/" + p }
        return "/" + p + "/" + rest
    }
}

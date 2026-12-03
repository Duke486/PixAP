import Foundation

/// Pure Swift DoH IP resolver & cache matching `lib/er/hoster.dart` (`h_hoster_<host>`).
/// Queries Cloudflare DoH (`1dot1dot1dot1.cloudflare-dns.com` via `104.16.248.249` / `104.16.249.249`
/// with SNI-less TLS + strict `SecTrust` validation for `1dot1dot1dot1.cloudflare-dns.com`).
public actor HosterStore {
    private static let dohQueryHosts = [PixivHosts.image, PixivHosts.imageStatic]
    private static let persistedHosts = [PixivHosts.image, PixivHosts.imageStatic, PixivHosts.appApi, PixivHosts.oauth]

    private let settings: AppSettingsStore
    private var ipMap: [String: String]

    public init(settings: AppSettingsStore) {
        self.settings = settings
        var initial = PixivHosts.defaultCompatibleIPs
        for host in Self.persistedHosts {
            if let saved = settings.hosterIP(for: host), Self.isValidIPv4(saved) {
                initial[host] = saved
            }
        }
        self.ipMap = initial
    }

    public func resolvedIP(for host: String) -> String? {
        ipMap[host.lowercased()]
    }

    public func updateIP(_ ip: String, for host: String) {
        let lower = host.lowercased()
        guard Self.isValidIPv4(ip) else { return }
        ipMap[lower] = ip
        settings.setHosterIP(ip, for: lower)
    }

    /// Refreshes `i.pximg.net` and `s.pximg.net` via Cloudflare DoH when compat direct image loading is active.
    public func refreshImageHostsIfNeeded(using engine: PixivNetworkEngine) async {
        guard !settings.isDemoMode,
              settings.networkMode.usesCompatibleConnection,
              settings.effectivePictureSource == PixivHosts.image else {
            return
        }
        for host in Self.dohQueryHosts {
            if let resolved = await queryCloudflareDoH(for: host, using: engine) {
                updateIP(resolved, for: host)
            }
        }
    }

    public func queryCloudflareDoH(for host: String, using engine: PixivNetworkEngine) async -> String? {
        guard let encodedHost = host.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://\(PixivHosts.cloudflareDohHost)/dns-query?name=\(encodedHost)") else {
            return nil
        }
        let req = PixAPHTTPRequest(
            method: "GET",
            url: url,
            headers: [
                "Host": PixivHosts.cloudflareDohHost,
                "Accept": "application/dns-json",
            ],
            timeout: 8
        )
        for dohIP in PixivHosts.cloudflareDohIPs {
            do {
                let resp = try await engine.send(
                    req,
                    policy: .compat(targetIP: dohIP, verifyHostname: PixivHosts.cloudflareDohHost)
                )
                guard (200..<300).contains(resp.statusCode) else { continue }
                if let ip = Self.parseBestIPv4(fromDoHJSON: resp.data) {
                    return ip
                }
            } catch {
                continue
            }
        }
        return nil
    }

    /// Parses Cloudflare `application/dns-json` response, sorting `Answer` records descending by `TTL`
    /// and picking the first valid IPv4 address (1:1 parity with `Hoster.dnsQueryAll`).
    public static func parseBestIPv4(fromDoHJSON data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = obj["Answer"] as? [[String: Any]] else {
            return nil
        }
        let sorted = answers.sorted { ($0["TTL"] as? Int ?? 0) > ($1["TTL"] as? Int ?? 0) }
        for item in sorted {
            if let ip = item["data"] as? String, isValidIPv4(ip) {
                return ip
            }
        }
        return nil
    }

    public static func isValidIPv4(_ candidate: String) -> Bool {
        let parts = candidate.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let n = Int(part), (0...255).contains(n) else { return false }
            return true
        }
    }
}

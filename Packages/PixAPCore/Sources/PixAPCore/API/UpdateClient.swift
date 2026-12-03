import Foundation

// MARK: - GitHub Release Update Checker

public struct ReleaseUpdateInfo: Equatable, Sendable {
    public let tagName: String
    public let version: String
    public let htmlURL: String
    public let releaseNotes: String
    public let hasUpdate: Bool
}

public enum UpdateClient {
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/Duke486/PixAP/releases/latest")!
    public static let latestReleaseWebURL = "https://github.com/Duke486/PixAP/releases/latest"

    public static func check(currentVersion: String) async throws -> ReleaseUpdateInfo {
        var req = URLRequest(url: latestReleaseAPI, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release payload")
        }
        let htmlUrl = (json["html_url"] as? String) ?? latestReleaseWebURL
        let notes = (json["body"] as? String) ?? ""
        let cleanRemote = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let hasUpdate = compareSemver(cleanRemote, isNewerThan: currentVersion)
        return ReleaseUpdateInfo(tagName: tag, version: cleanRemote, htmlURL: htmlUrl, releaseNotes: notes, hasUpdate: hasUpdate)
    }

    public static func compareSemver(_ remote: String, isNewerThan local: String) -> Bool {
        let r = parseSemver(remote)
        let l = parseSemver(local)
        for i in 0..<3 {
            if r[i] != l[i] { return r[i] > l[i] }
        }
        return false
    }

    private static func parseSemver(_ s: String) -> [Int] {
        let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^v", with: "", options: .regularExpression)
            .split(separator: "+").first.map(String.init) ?? ""
        let parts = cleaned.split(separator: ".").compactMap { Int($0) }
        return [
            parts.indices.contains(0) ? parts[0] : 0,
            parts.indices.contains(1) ? parts[1] : 0,
            parts.indices.contains(2) ? parts[2] : 0,
        ]
    }
}

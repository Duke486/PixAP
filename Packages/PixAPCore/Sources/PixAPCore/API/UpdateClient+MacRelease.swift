import Foundation

/// Target client platform for release selection and update note resolution.
/// Used strictly client-side; never transmitted to update endpoints.
public enum UpdatePlatform: String, Codable, Equatable, Sendable, CaseIterable {
    case ios = "ios"
    case macos = "macos"

    public static var current: UpdatePlatform {
        #if targetEnvironment(macCatalyst) || os(macOS)
        return .macos
        #else
        return .ios
        #endif
    }

    public var includeMacReleaseNotices: Bool {
        self == .macos
    }

    public var jsonKeys: [String] {
        switch self {
        case .ios:
            return ["ios", "mobile", "iphone", "ipad"]
        case .macos:
            return ["macos", "mac", "catalyst"]
        }
    }

    public var dedicatedNotesAssetNames: [String] {
        switch self {
        case .ios:
            return ["release-notes-ios.json", "release-notes-mobile.json"]
        case .macos:
            return ["release-notes-macos.json", "release-notes-mac.json"]
        }
    }
}

public extension UpdateClient {
    /// Parses an optional platform prefix (`ios-`, `mobile-`, `macos-`, `mac-`, case-insensitive)
    /// when immediately followed by a version starting with `v`/`V` + digit or a digit.
    static func parsePlatformTag(_ rawTag: String) -> (platform: UpdatePlatform?, normalizedTag: String) {
        let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, "") }
        let lower = trimmed.lowercased()
        let prefixes: [(prefix: String, platform: UpdatePlatform)] = [
            ("macos-", .macos),
            ("mac-", .macos),
            ("mobile-", .ios),
            ("ios-", .ios),
        ]
        for entry in prefixes where lower.hasPrefix(entry.prefix) {
            let remainder = String(trimmed.dropFirst(entry.prefix.count))
            if startsWithVersionMarker(remainder) {
                return (entry.platform, remainder)
            }
        }
        return (nil, trimmed)
    }

    static func isTagCompatible(_ rawTag: String, with platform: UpdatePlatform) -> Bool {
        let parsed = parsePlatformTag(rawTag).platform
        return parsed == nil || parsed == platform
    }

    /// Extracts the dedicated iOS/iPadOS `.ipa` asset from a GitHub Release or `update-worker` JSON payload.
    static func extractIOSReleaseAsset(from json: [String: Any]) -> (url: String, name: String)? {
        if let directURL = ReleaseNotesLocalizer.sanitizeAssetDownloadURL(json["ios_download_url"] as? String) {
            let rawName = (json["ios_asset_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (rawName?.isEmpty == false) ? rawName! : directURL.lastPathComponent
            if isAcceptableIOSAssetName(name) {
                return (directURL.absoluteString, name)
            }
        }
        if let directURL = ReleaseNotesLocalizer.sanitizeAssetDownloadURL(json["download_url"] as? String) {
            let rawName = (json["asset_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (rawName?.isEmpty == false) ? rawName! : directURL.lastPathComponent
            if isAcceptableIOSAssetName(name) {
                return (directURL.absoluteString, name)
            }
        }

        guard let assets = json["assets"] as? [[String: Any]], !assets.isEmpty else {
            return nil
        }

        var bestMatch: (priority: Int, url: String, name: String)?
        for asset in assets {
            guard let rawName = asset["name"] as? String else { continue }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let priority = iosAssetPriority(forName: name),
                  let sanitizedURL = ReleaseNotesLocalizer.sanitizeAssetDownloadURL(asset["browser_download_url"] as? String) else {
                continue
            }
            if bestMatch == nil || priority < bestMatch!.priority {
                bestMatch = (priority, sanitizedURL.absoluteString, name)
            }
        }
        guard let bestMatch else { return nil }
        return (bestMatch.url, bestMatch.name)
    }

    /// Extracts the dedicated macOS installer asset (`.dmg` / Mac `.zip` / `.pkg`) from a GitHub Release
    /// or `update-worker` JSON payload while strictly rejecting `.ipa`, checksum, or non-GitHub URLs.
    static func extractMacReleaseAsset(from json: [String: Any]) -> (url: String, name: String)? {
        if let directURL = ReleaseNotesLocalizer.sanitizeAssetDownloadURL(json["mac_download_url"] as? String) {
            let rawName = (json["mac_asset_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (rawName?.isEmpty == false) ? rawName! : directURL.lastPathComponent
            if isAcceptableMacAssetName(name) {
                return (directURL.absoluteString, name)
            }
        }
        if let directURL = ReleaseNotesLocalizer.sanitizeAssetDownloadURL(json["download_url"] as? String) {
            let rawName = (json["asset_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (rawName?.isEmpty == false) ? rawName! : directURL.lastPathComponent
            if isAcceptableMacAssetName(name) {
                return (directURL.absoluteString, name)
            }
        }

        guard let assets = json["assets"] as? [[String: Any]], !assets.isEmpty else {
            return nil
        }

        var bestMatch: (priority: Int, url: String, name: String)?
        for asset in assets {
            guard let rawName = asset["name"] as? String else { continue }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let priority = macAssetPriority(forName: name),
                  let sanitizedURL = ReleaseNotesLocalizer.sanitizeAssetDownloadURL(asset["browser_download_url"] as? String) else {
                continue
            }
            if bestMatch == nil || priority < bestMatch!.priority {
                bestMatch = (priority, sanitizedURL.absoluteString, name)
            }
        }
        guard let bestMatch else { return nil }
        return (bestMatch.url, bestMatch.name)
    }

    /// Looks up a per-platform release payload under `rootJSON["platforms"]` matching `platform.jsonKeys`,
    /// re-validating that the extracted `tag_name` is compatible with `platform`.
    static func extractPlatformPayload(from rootJSON: [String: Any], for platform: UpdatePlatform) -> [String: Any]? {
        guard let platforms = rootJSON["platforms"] as? [String: Any], !platforms.isEmpty else {
            return nil
        }
        for key in platform.jsonKeys {
            guard let matchedEntry = platforms.first(where: { $0.key.lowercased() == key }),
                  let dict = matchedEntry.value as? [String: Any],
                  let rawTag = dict["tag_name"] as? String else {
                continue
            }
            let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else {
                continue
            }
            guard isTagCompatible(tag, with: platform) else {
                return nil
            }
            return dict
        }
        return nil
    }

    /// Determines whether a GitHub/Worker release JSON object is compatible with `platform`.
    /// Rejects incompatible platform tag prefixes and prevents iOS from ever selecting a Mac-only release.
    static func isReleaseJSONEligible(_ item: [String: Any], for platform: UpdatePlatform) -> Bool {
        guard let rawTag = item["tag_name"] as? String else { return false }
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, isTagCompatible(tag, with: platform) else { return false }
        guard let assets = item["assets"] as? [[String: Any]], !assets.isEmpty else {
            return true
        }
        switch platform {
        case .ios:
            return extractIOSReleaseAsset(from: item) != nil || extractMacReleaseAsset(from: item) == nil
        case .macos:
            return true
        }
    }

    /// Parses a `release-notes.json` payload with optional per-platform overrides under `"platforms"`.
    /// Partial platform overrides merge cleanly over shared top-level language entries.
    static func parsePlatformReleaseNotesJSON(
        _ data: Data,
        for platform: UpdatePlatform = .current
    ) -> (notes: [String: String], hasPlatformSpecific: Bool) {
        ReleaseNotesLocalizer.parsePlatformReleaseNotesJSON(data, for: platform)
    }

    internal static func isReleaseJSONOptimal(_ item: [String: Any], for platform: UpdatePlatform) -> Bool {
        guard isReleaseJSONEligible(item, for: platform) else { return false }
        switch platform {
        case .ios:
            return true
        case .macos:
            return extractMacReleaseAsset(from: item) != nil
        }
    }

    internal static func selectBestReleaseJSON(from items: [[String: Any]], for platform: UpdatePlatform) -> [String: Any]? {
        let stableEligible = items.filter { item in
            guard let rawTag = item["tag_name"] as? String else { return false }
            let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty,
                  (item["draft"] as? Bool) != true,
                  (item["prerelease"] as? Bool) != true,
                  !isPrereleaseTag(tag) else {
                return false
            }
            return isReleaseJSONEligible(item, for: platform)
        }
        let sortedEligible = stableEligible
            .enumerated()
            .sorted { lhs, rhs in
                let lhsTag = ((lhs.element["tag_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rhsTag = ((rhs.element["tag_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let lhsVersion = stripLeadingV(lhsTag)
                let rhsVersion = stripLeadingV(rhsTag)
                if compareSemver(lhsVersion, isNewerThan: rhsVersion) {
                    return true
                }
                if compareSemver(rhsVersion, isNewerThan: lhsVersion) {
                    return false
                }
                let lhsDate = releaseTimestamp(of: lhs.element)
                let rhsDate = releaseTimestamp(of: rhs.element)
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        switch platform {
        case .macos:
            if let withMacAsset = sortedEligible.first(where: { extractMacReleaseAsset(from: $0) != nil }) {
                return withMacAsset
            }
            return sortedEligible.first
        case .ios:
            if let withIOSAsset = sortedEligible.first(where: { extractIOSReleaseAsset(from: $0) != nil }) {
                return withIOSAsset
            }
            return sortedEligible.first
        }
    }

    private static func releaseTimestamp(of item: [String: Any]) -> Date {
        let raw = (item["published_at"] as? String) ?? (item["created_at"] as? String)
        return raw.flatMap(parseISO8601Date(_:)) ?? .distantPast
    }

    internal static func parseReleaseJSONObject(
        _ json: [String: Any],
        currentVersion: String,
        platform: UpdatePlatform
    ) throws -> ReleaseUpdateInfo {
        if let platformObj = extractPlatformPayload(from: json, for: platform) {
            let tag = ((platformObj["tag_name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else {
                throw PixAPTransportError.malformedHTTPResponse("Empty platform release tag_name")
            }
            let rootTag = (json["tag_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sameReleaseAsRoot = !rootTag.isEmpty && tag == rootTag
            let htmlUrl = sanitizeReleaseURL(
                (platformObj["html_url"] as? String) ?? (sameReleaseAsRoot ? json["html_url"] as? String : nil)
            )
            let notes = (platformObj["body"] as? String) ?? (sameReleaseAsRoot ? (json["body"] as? String) : nil) ?? ""
            let platformLocalized = (platformObj["localized_bodies"] as? [String: Any])
                .map(ReleaseNotesLocalizer.parseLocalizedJSONDictionary) ?? [:]
            let rootLocalized = sameReleaseAsRoot
                ? ((json["localized_bodies"] as? [String: Any]).map(ReleaseNotesLocalizer.parseLocalizedJSONDictionary) ?? [:])
                : [:]
            let localizedNotes = platformLocalized.isEmpty ? rootLocalized : platformLocalized
            let platformRecent = ReleaseNotesLocalizer.parseRecentReleasesArray(
                platformObj["recent_releases"],
                limit: 6,
                platform: platform
            )
            let recent = platformRecent.isEmpty
                ? ReleaseNotesLocalizer.parseRecentReleasesArray(json["recent_releases"], limit: 6, platform: platform)
                : platformRecent
            let publishedRaw = (platformObj["published_at"] as? String)
                ?? (platformObj["created_at"] as? String)
                ?? (sameReleaseAsRoot ? ((json["published_at"] as? String) ?? (json["created_at"] as? String)) : nil)
            let publishedAt = publishedRaw.flatMap(parseISO8601Date(_:))
            let cleanRemote = stripLeadingV(tag)
            let hasUpdate = shouldOfferReleaseUpdate(remote: cleanRemote, current: currentVersion)
            let iosAsset = extractIOSReleaseAsset(from: platformObj)
                ?? (sameReleaseAsRoot ? extractIOSReleaseAsset(from: json) : nil)
            let macAsset = extractMacReleaseAsset(from: platformObj)
                ?? (sameReleaseAsRoot ? extractMacReleaseAsset(from: json) : nil)
            let hasPlatformNotes = (platformObj["has_platform_notes"] as? Bool) ?? false
            return ReleaseUpdateInfo(
                tagName: tag,
                version: cleanRemote,
                htmlURL: htmlUrl,
                releaseNotes: notes,
                localizedReleaseNotes: localizedNotes,
                recentReleases: recent,
                publishedAt: publishedAt,
                hasUpdate: hasUpdate,
                macDownloadURL: macAsset?.url,
                macAssetName: macAsset?.name,
                iosDownloadURL: iosAsset?.url,
                iosAssetName: iosAsset?.name,
                resolvedPlatform: platform,
                hasPlatformSpecificNotes: hasPlatformNotes
            )
        }

        guard let rawTag = json["tag_name"] as? String else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release payload")
        }
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else {
            throw PixAPTransportError.malformedHTTPResponse("Empty GitHub release tag_name")
        }
        guard isTagCompatible(tag, with: platform) else {
            throw PixAPTransportError.malformedHTTPResponse("Release tag \(tag) is incompatible with \(platform.rawValue)")
        }
        let htmlUrl = sanitizeReleaseURL(json["html_url"] as? String)
        let notes = (json["body"] as? String) ?? ""
        let localizedNotes = (json["localized_bodies"] as? [String: Any])
            .map(ReleaseNotesLocalizer.parseLocalizedJSONDictionary) ?? [:]
        let recent = ReleaseNotesLocalizer.parseRecentReleasesArray(json["recent_releases"], limit: 6, platform: platform)
        let publishedRaw = (json["published_at"] as? String) ?? (json["created_at"] as? String)
        let publishedAt = publishedRaw.flatMap(parseISO8601Date(_:))
        let cleanRemote = stripLeadingV(tag)
        let hasUpdate = shouldOfferReleaseUpdate(remote: cleanRemote, current: currentVersion)
        let iosAsset = extractIOSReleaseAsset(from: json)
        let macAsset = extractMacReleaseAsset(from: json)
        let hasPlatformNotes = (json["has_platform_notes"] as? Bool) ?? false
        return ReleaseUpdateInfo(
            tagName: tag,
            version: cleanRemote,
            htmlURL: htmlUrl,
            releaseNotes: notes,
            localizedReleaseNotes: localizedNotes,
            recentReleases: recent,
            publishedAt: publishedAt,
            hasUpdate: hasUpdate,
            macDownloadURL: macAsset?.url,
            macAssetName: macAsset?.name,
            iosDownloadURL: iosAsset?.url,
            iosAssetName: iosAsset?.name,
            resolvedPlatform: platform,
            hasPlatformSpecificNotes: hasPlatformNotes
        )
    }

    internal static func resolveGitHubReleasePayload(
        _ payloadData: Data,
        currentVersion: String,
        platform: UpdatePlatform,
        session: URLSession
    ) async throws -> ReleaseUpdateInfo {
        guard let latestJSON = try JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release payload")
        }
        if isReleaseJSONOptimal(latestJSON, for: platform) {
            let info = try parseReleaseJSONObject(latestJSON, currentVersion: currentVersion, platform: platform)
            return await ReleaseNotesLocalizer.enrichFromGitHubPayload(
                info,
                payloadData: payloadData,
                platform: platform,
                session: session
            )
        }

        // Latest release is not optimal for this platform (e.g. Mac-only tag on iOS, or iOS-only release on Mac).
        // Query the GitHub releases list to pick the best compatible stable release for this platform.
        do {
            var listReq = URLRequest(url: ReleaseNotesLocalizer.releasesListAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            listReq.httpShouldHandleCookies = false
            listReq.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            listReq.setValue("PixAP", forHTTPHeaderField: "User-Agent")
            let (listData, listResp) = try await session.data(for: listReq)
            if let http = listResp as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let array = try JSONSerialization.jsonObject(with: listData) as? [[String: Any]],
               let best = selectBestReleaseJSON(from: array, for: platform),
               let bestData = try? JSONSerialization.data(withJSONObject: best) {
                let info = try parseReleaseJSONObject(best, currentVersion: currentVersion, platform: platform)
                return await ReleaseNotesLocalizer.enrichFromGitHubPayload(
                    info,
                    payloadData: bestData,
                    platform: platform,
                    session: session
                )
            }
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
        }

        guard isReleaseJSONEligible(latestJSON, for: platform) else {
            throw PixAPTransportError.malformedHTTPResponse("Latest GitHub release is incompatible with \(platform.rawValue)")
        }
        let fallbackInfo = try parseReleaseJSONObject(latestJSON, currentVersion: currentVersion, platform: platform)
        return await ReleaseNotesLocalizer.enrichFromGitHubPayload(
            fallbackInfo,
            payloadData: payloadData,
            platform: platform,
            session: session
        )
    }

    private static func startsWithVersionMarker(_ s: String) -> Bool {
        guard let first = s.first else { return false }
        if first.isASCII && first.isNumber {
            return true
        }
        if (first == "v" || first == "V"),
           let second = s.dropFirst().first,
           second.isASCII && second.isNumber {
            return true
        }
        return false
    }

    private static func isAcceptableIOSAssetName(_ name: String) -> Bool {
        iosAssetPriority(forName: name) != nil
    }

    private static func iosAssetPriority(forName name: String) -> Int? {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lower.hasSuffix(".ipa") else { return nil }
        return lower == "pixap-ios.ipa" ? 0 : 1
    }

    private static func isAcceptableMacAssetName(_ name: String) -> Bool {
        macAssetPriority(forName: name) != nil
    }

    private static func macAssetPriority(forName name: String) -> Int? {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty,
              !lower.hasSuffix(".ipa"),
              !lower.hasSuffix(".sha256"),
              !lower.hasSuffix(".sha256sum"),
              !lower.hasSuffix(".json"),
              !lower.hasSuffix(".txt"),
              !lower.hasSuffix(".sig") else {
            return nil
        }
        let mentionsMac = lower.contains("mac") || lower.contains("macos") || lower.contains("osx")
        if lower.hasSuffix(".dmg") {
            return mentionsMac ? 0 : 1
        }
        if mentionsMac && lower.hasSuffix(".pkg") {
            return 2
        }
        if mentionsMac && (lower.hasSuffix(".zip") || lower.hasSuffix(".app.zip")) {
            return 3
        }
        return nil
    }
}

public extension ReleaseUpdateInfo {
    /// True when this release includes a dedicated macOS package asset (`.dmg` / Mac `.zip` / `.pkg`).
    var hasMacPackage: Bool {
        guard let macDownloadURL else { return false }
        return !macDownloadURL.isEmpty
    }

    /// Preferred package download URL for `resolvedPlatform`.
    var preferredDownloadURL: String? {
        switch resolvedPlatform {
        case .macos:
            return macDownloadURL
        case .ios:
            return iosDownloadURL
        }
    }

    /// Preferred package asset filename for `resolvedPlatform`.
    var preferredAssetName: String? {
        switch resolvedPlatform {
        case .macos:
            return macAssetName
        case .ios:
            return iosAssetName
        }
    }
}

public extension ReleaseNotesLocalizer {
    /// Parses a `release-notes.json` payload (top-level map or nested under `localized_bodies` / `notes`)
    /// and merges optional `"platforms": { "ios": {...}, "macos": {...} }` overrides for `platform`.
    static func parsePlatformReleaseNotesJSON(
        _ data: Data,
        for platform: UpdatePlatform = .current
    ) -> (notes: [String: String], hasPlatformSpecific: Bool) {
        guard !data.isEmpty, data.count <= maxAssetBytes,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([:], false)
        }
        let shared = extractLocalizedMap(fromObject: root)
        guard let platforms = root["platforms"] as? [String: Any] else {
            return (shared, false)
        }
        var platformOverride: [String: String] = [:]
        for key in platform.jsonKeys {
            if let matched = platforms.first(where: { $0.key.lowercased() == key }),
               let dict = matched.value as? [String: Any] {
                let parsed = extractLocalizedMap(fromObject: dict)
                if !parsed.isEmpty {
                    platformOverride = parsed
                    break
                }
            }
        }
        guard !platformOverride.isEmpty else {
            return (shared, false)
        }
        var merged = shared
        for (lang, text) in platformOverride {
            merged[lang] = text
        }
        return (merged, true)
    }

    private static func extractLocalizedMap(fromObject obj: [String: Any]) -> [String: String] {
        if let nested = obj["localized_bodies"] as? [String: Any] {
            let parsed = parseLocalizedJSONDictionary(nested)
            if !parsed.isEmpty { return parsed }
        }
        if let nested = obj["notes"] as? [String: Any] {
            let parsed = parseLocalizedJSONDictionary(nested)
            if !parsed.isEmpty { return parsed }
        }
        return parseLocalizedJSONDictionary(obj)
    }

    /// True only on Mac Catalyst builds so mobile (iOS/iPadOS) update checks never display
    /// macOS-only limited-support notices authored in GitHub Release bodies.
    static var defaultIncludeMacNotices: Bool {
        UpdatePlatform.current.includeMacReleaseNotices
    }

    /// Filters out macOS-specific limited-support notice sections/blockquotes when `includeMacNotices`
    /// is `false` (mobile update checks), while preserving them unchanged on macOS.
    // 用户决策：GitHub Release 面向 Mac 发布时可包含 Mac 有限支持提示，但移动端检查更新日志不展示该提示。
    static func stripMacLimitedSupportNotices(
        from markdown: String,
        includeMacNotices: Bool = defaultIncludeMacNotices
    ) -> String {
        guard !includeMacNotices else {
            return markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var output: [String] = []
        var skippingSectionLevel: Int?
        var inCodeFence = false

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence.toggle()
                if skippingSectionLevel == nil {
                    output.append(rawLine)
                }
                continue
            }
            if inCodeFence {
                if skippingSectionLevel == nil {
                    output.append(rawLine)
                }
                continue
            }

            if let heading = parseMarkdownHeadingLevel(trimmed) {
                if let activeLevel = skippingSectionLevel {
                    if heading.level <= activeLevel {
                        skippingSectionLevel = nil
                    } else {
                        continue
                    }
                }
                if isMacNoticeHeading(heading.title) {
                    skippingSectionLevel = heading.level
                    continue
                }
                output.append(rawLine)
                continue
            }

            if skippingSectionLevel != nil {
                continue
            }

            if isStandaloneMacLimitedSupportLine(trimmed) {
                continue
            }

            output.append(rawLine)
        }

        // Collapse excessive consecutive blank lines left behind by removed sections.
        var collapsed: [String] = []
        var consecutiveBlanks = 0
        for line in output {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                consecutiveBlanks += 1
                if consecutiveBlanks <= 2 {
                    collapsed.append("")
                }
            } else {
                consecutiveBlanks = 0
                collapsed.append(line)
            }
        }
        return collapsed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseMarkdownHeadingLevel(_ trimmed: String) -> (level: Int, title: String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (hashes, title)
    }

    private static func isMacNoticeHeading(_ title: String) -> Bool {
        let lower = title.lowercased()
        let exactMacNoticeHeadings: Set<String> = [
            "macos", "mac", "mac 版", "macos 版", "mac 说明", "mac 版说明", "macos 说明", "macos 版说明",
            "mac 說明", "mac 版說明", "macos 說明", "macos 版說明",
            "mac note", "mac notice", "macos note", "macos notice", "mac support", "macos support",
            "mac 版（有限支持）", "macos（有限支持）", "mac（有限支持）",
            "mac 版（有限支援）", "macos（有限支援）", "mac（有限支援）",
            "mac (limited support)", "macos (limited support)",
            "mac版（限定サポート）", "macos（限定サポート）",
            "mac (제한적 지원)", "macos (제한적 지원)",
        ]
        if exactMacNoticeHeadings.contains(lower) {
            return true
        }
        let mentionsMac = lower.contains("macos") || lower.hasPrefix("mac ") || lower.hasPrefix("mac（") || lower.hasPrefix("mac(") || lower.contains("mac版") || lower.contains("mac 版")
        let mentionsLimitedNotice = lower.contains("有限支持") || lower.contains("有限支援")
            || lower.contains("limited support") || lower.contains("beta")
            || lower.contains("限定サポート") || lower.contains("제한적 지원")
        return mentionsMac && mentionsLimitedNotice
    }

    private static func isStandaloneMacLimitedSupportLine(_ trimmed: String) -> Bool {
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        let mentionsMac = lower.contains("macos") || lower.contains("mac 版") || lower.contains("mac版")
            || lower.contains("mac build") || lower.contains("mac version")
        guard mentionsMac else { return false }
        return lower.contains("有限支持")
            || lower.contains("有限支援")
            || lower.contains("limited support")
            || lower.contains("限定サポート")
            || lower.contains("제한적 지원")
    }
}

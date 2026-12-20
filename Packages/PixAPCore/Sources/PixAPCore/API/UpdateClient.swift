import Foundation

// MARK: - GitHub Release Update Checker

public struct ReleaseUpdateInfo: Codable, Equatable, Sendable, Identifiable {
    public let tagName: String
    public let version: String
    public let htmlURL: String
    public let releaseNotes: String
    public let localizedReleaseNotes: [String: String]
    public let recentReleases: [ReleaseHistoryEntry]
    public let publishedAt: Date?
    public let hasUpdate: Bool
    public let macDownloadURL: String?
    public let macAssetName: String?
    public let iosDownloadURL: String?
    public let iosAssetName: String?
    public let resolvedPlatform: UpdatePlatform
    public let hasPlatformSpecificNotes: Bool

    public var id: String { tagName }

    public init(
        tagName: String, version: String, htmlURL: String, releaseNotes: String,
        localizedReleaseNotes: [String: String] = [:], recentReleases: [ReleaseHistoryEntry] = [],
        publishedAt: Date? = nil, hasUpdate: Bool,
        macDownloadURL: String? = nil, macAssetName: String? = nil,
        iosDownloadURL: String? = nil, iosAssetName: String? = nil,
        resolvedPlatform: UpdatePlatform = .current, hasPlatformSpecificNotes: Bool = false
    ) {
        self.tagName = tagName; self.version = version; self.htmlURL = htmlURL
        self.releaseNotes = releaseNotes; self.localizedReleaseNotes = localizedReleaseNotes
        self.recentReleases = recentReleases; self.publishedAt = publishedAt; self.hasUpdate = hasUpdate
        self.macDownloadURL = macDownloadURL; self.macAssetName = macAssetName
        self.iosDownloadURL = iosDownloadURL; self.iosAssetName = iosAssetName
        self.resolvedPlatform = resolvedPlatform; self.hasPlatformSpecificNotes = hasPlatformSpecificNotes
    }

    private enum CodingKeys: String, CodingKey {
        case tagName, version, htmlURL, releaseNotes, localizedReleaseNotes, recentReleases, publishedAt, hasUpdate
        case macDownloadURL, macAssetName, iosDownloadURL, iosAssetName, resolvedPlatform, hasPlatformSpecificNotes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tagName = try c.decode(String.self, forKey: .tagName)
        version = try c.decode(String.self, forKey: .version)
        htmlURL = try c.decode(String.self, forKey: .htmlURL)
        releaseNotes = try c.decode(String.self, forKey: .releaseNotes)
        localizedReleaseNotes = try c.decodeIfPresent([String: String].self, forKey: .localizedReleaseNotes) ?? [:]
        recentReleases = try c.decodeIfPresent([ReleaseHistoryEntry].self, forKey: .recentReleases) ?? []
        publishedAt = try c.decodeIfPresent(Date.self, forKey: .publishedAt)
        hasUpdate = try c.decode(Bool.self, forKey: .hasUpdate)
        macDownloadURL = try c.decodeIfPresent(String.self, forKey: .macDownloadURL)
        macAssetName = try c.decodeIfPresent(String.self, forKey: .macAssetName)
        iosDownloadURL = try c.decodeIfPresent(String.self, forKey: .iosDownloadURL)
        iosAssetName = try c.decodeIfPresent(String.self, forKey: .iosAssetName)
        resolvedPlatform = try c.decodeIfPresent(UpdatePlatform.self, forKey: .resolvedPlatform) ?? .current
        hasPlatformSpecificNotes = try c.decodeIfPresent(Bool.self, forKey: .hasPlatformSpecificNotes) ?? false
    }

    /// Returns a copy marked as an available update (`hasUpdate = true`) for Debug Menu simulation
    /// while preserving the real release's tag, URL, publish date, localized notes, and history.
    public func asSimulatedUpdate() -> ReleaseUpdateInfo {
        guard !hasUpdate else { return self }
        return ReleaseUpdateInfo(
            tagName: tagName,
            version: version,
            htmlURL: htmlURL,
            releaseNotes: releaseNotes,
            localizedReleaseNotes: localizedReleaseNotes,
            recentReleases: recentReleases,
            publishedAt: publishedAt,
            hasUpdate: true,
            macDownloadURL: macDownloadURL,
            macAssetName: macAssetName,
            iosDownloadURL: iosDownloadURL,
            iosAssetName: iosAssetName,
            resolvedPlatform: resolvedPlatform,
            hasPlatformSpecificNotes: hasPlatformSpecificNotes
        )
    }
}

// MARK: - Anonymous Active User Counting (Zero-ID Period Marker)

/// Identifier-free period flags attached to update checks at most once per UTC day / ISO week / month.
/// Carries zero device IDs, zero random tokens, and zero user attributes.
public struct AnonymousActivePeriod: OptionSet, Equatable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let day = AnonymousActivePeriod(rawValue: 1 << 0)
    public static let week = AnonymousActivePeriod(rawValue: 1 << 1)
    public static let month = AnonymousActivePeriod(rawValue: 1 << 2)

    /// Compact query value sent only on the first check of each UTC period (e.g. `"d"`, `"dw"`, `"dwm"`).
    /// Returns `nil` when empty so subsequent checks carry zero extra query parameters.
    public var queryValue: String? {
        var value = ""
        if contains(.day) { value.append("d") }
        if contains(.week) { value.append("w") }
        if contains(.month) { value.append("m") }
        return value.isEmpty ? nil : value
    }
}

/// Purely local UTC calendar keys used to guarantee at-most-once counting per UTC day, ISO week, and month.
/// Never uploaded to any server.
public struct AnonymousActiveBucket: Equatable, Sendable {
    public let dayKey: String
    public let weekKey: String
    public let monthKey: String

    public init(dayKey: String, weekKey: String, monthKey: String) {
        self.dayKey = dayKey
        self.weekKey = weekKey
        self.monthKey = monthKey
    }

    public static func current(for date: Date = Date()) -> AnonymousActiveBucket {
        var utcGregorian = Calendar(identifier: .gregorian)
        utcGregorian.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let gregorianComponents = utcGregorian.dateComponents([.year, .month, .day], from: date)
        let year = gregorianComponents.year ?? 1970
        let month = gregorianComponents.month ?? 1
        let day = gregorianComponents.day ?? 1

        var utcISO = Calendar(identifier: .iso8601)
        utcISO.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let isoComponents = utcISO.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        let isoYear = isoComponents.yearForWeekOfYear ?? year
        let isoWeek = isoComponents.weekOfYear ?? 1

        return AnonymousActiveBucket(
            dayKey: String(format: "%04d-%02d-%02d", year, month, day),
            weekKey: String(format: "%04d-W%02d", isoYear, isoWeek),
            monthKey: String(format: "%04d-%02d", year, month)
        )
    }
}

public struct UpdateCheckOutcome: Equatable, Sendable {
    public let info: ReleaseUpdateInfo
    /// True only when the update check succeeded through the configured anonymous counting endpoint.
    public let countedViaAnonymousEndpoint: Bool

    public init(info: ReleaseUpdateInfo, countedViaAnonymousEndpoint: Bool) {
        self.info = info
        self.countedViaAnonymousEndpoint = countedViaAnonymousEndpoint
    }
}

public enum UpdateClient {
    /// Optional Cloudflare Worker endpoint serving GitHub-compatible latest release JSON
    /// and tallying identifier-free `?f=d|dw|dwm` period increments.
    // 用户决策：开启「允许将我计入APP用户量」时优先请求自有匿名静态更新源并附带零 ID 周期标记（d/w/m），
    // 不上传任何设备标识或用户数据；关闭开关或端点未配置/不可达时直接走原有 GitHub 三级降级通道。
    public static let anonymousUpdateEndpoint: URL? = URL(string: "https://update.duke486.com/latest.json")
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/Duke486/PixAP/releases/latest")!
    public static let releasesAtomURL = URL(string: "https://github.com/Duke486/PixAP/releases.atom")!
    public static let latestReleaseWebURL = "https://github.com/Duke486/PixAP/releases/latest"
    public static let latestReleaseWebEndpoint = URL(string: "https://github.com/Duke486/PixAP/releases/latest")!

    private final class ConditionalAPICacheStore: @unchecked Sendable {
        struct Entry: Codable {
            let etag: String
            let payload: Data
        }

        private let lock = NSLock()
        private let fileURL: URL?
        private var loadedFromDisk = false
        private var entries: [String: Entry] = [:]

        init(fileURL: URL? = ConditionalAPICacheStore.defaultFileURL()) {
            self.fileURL = fileURL
        }

        private static func defaultFileURL() -> URL? {
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
                .first?
                .appendingPathComponent("pixap_update_etag.json", isDirectory: false)
        }

        func snapshot(for channel: String) -> (etag: String, payload: Data)? {
            lock.lock()
            defer { lock.unlock() }
            loadFromDiskIfNeededLocked()
            guard let entry = entries[channel] else { return nil }
            return (entry.etag, entry.payload)
        }

        func store(channel: String, etag: String, payload: Data) {
            guard !etag.isEmpty, !payload.isEmpty, payload.count <= 512 * 1024 else { return }
            lock.lock()
            defer { lock.unlock() }
            loadFromDiskIfNeededLocked()
            entries[channel] = Entry(etag: etag, payload: payload)
            persistToDiskLocked()
        }

        func clear(channel: String) {
            lock.lock()
            defer { lock.unlock() }
            loadFromDiskIfNeededLocked()
            guard entries.removeValue(forKey: channel) != nil else { return }
            persistToDiskLocked()
        }

        private func loadFromDiskIfNeededLocked() {
            guard !loadedFromDisk else { return }
            loadedFromDisk = true
            guard let fileURL,
                  let data = try? Data(contentsOf: fileURL),
                  let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else {
                return
            }
            entries = decoded
        }

        private func persistToDiskLocked() {
            guard let fileURL,
                  let data = try? JSONEncoder().encode(entries) else {
                return
            }
            let dir = fileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: [.atomic])
        }
    }

    private static let anonymousCacheChannel = "anonymous"
    private static let githubAPICacheChannel = "github_api"
    private static let conditionalCacheStore = ConditionalAPICacheStore()

    public static func pendingAnonymousPeriods(
        lastDay: String?,
        lastWeek: String?,
        lastMonth: String?,
        now: Date = Date()
    ) -> (periods: AnonymousActivePeriod, bucket: AnonymousActiveBucket) {
        let bucket = AnonymousActiveBucket.current(for: now)
        var periods: AnonymousActivePeriod = []
        if lastDay != bucket.dayKey { periods.insert(.day) }
        if lastWeek != bucket.weekKey { periods.insert(.week) }
        if lastMonth != bucket.monthKey { periods.insert(.month) }
        return (periods, bucket)
    }

    /// Builds a minimal, identifier-free update check request for the anonymous update endpoint.
    /// Carries only `Accept`, `User-Agent: PixAP`, and an optional `?f=d|dw|dwm` period marker on first check.
    public static func buildAnonymousUpdateRequest(
        endpoint: URL,
        pendingPeriod: AnonymousActivePeriod,
        etag: String? = nil
    ) -> URLRequest {
        var resolvedURL = endpoint
        if let token = pendingPeriod.queryValue,
           var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) {
            var items = components.queryItems ?? []
            items.removeAll { $0.name == "f" }
            items.append(URLQueryItem(name: "f", value: token))
            components.queryItems = items
            if let composed = components.url {
                resolvedURL = composed
            }
        }
        var req = URLRequest(url: resolvedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        // Only send ETag conditional header when not carrying a period increment so first-of-period counts always register cleanly.
        if pendingPeriod.isEmpty, let etag, !etag.isEmpty {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        return req
    }

    /// Builds a diagnostic update check request (`?debug=1`) targeting only the isolated debug counter on the server.
    public static func buildAnonymousDebugPingRequest(endpoint: URL) -> URLRequest {
        var resolvedURL = endpoint
        if var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) {
            var items = components.queryItems ?? []
            items.removeAll { $0.name == "f" || $0.name == "debug" }
            items.append(URLQueryItem(name: "debug", value: "1"))
            components.queryItems = items
            if let composed = components.url {
                resolvedURL = composed
            }
        }
        var req = URLRequest(url: resolvedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        return req
    }

    /// Directly hits the anonymous update endpoint with `?debug=1` (no GitHub fallback and no local period mutation)
    /// so developers can verify connectivity and the isolated server debug counter from the hidden Debug Menu.
    public static func checkAnonymousDebugPing(
        currentVersion: String,
        anonymousEndpointOverride: URL? = nil,
        platform: UpdatePlatform = .current,
        session: URLSession = .shared
    ) async throws -> ReleaseUpdateInfo {
        guard let endpoint = anonymousEndpointOverride ?? anonymousUpdateEndpoint else {
            throw PixAPTransportError.malformedHTTPResponse("Anonymous update endpoint is not configured")
        }
        let req = buildAnonymousDebugPingRequest(endpoint: endpoint)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid anonymous update HTTP response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.malformedHTTPResponse("HTTP \(http.statusCode)")
        }
        return try parseReleasePayload(data, currentVersion: currentVersion, platform: platform)
    }

    // 用户决策：检查更新优先请求 GitHub Releases API（附带 ETag 条件缓存并持久化至 Caches 减少冷启配额消耗）；遭遇 403/429 限流或请求失败时自动降级到 github.com releases.atom 与 releases/latest 网页接口，避免共享出口 IP 频繁提示检查失败。
    public static func checkWithOutcome(
        currentVersion: String,
        allowAnonymousCounting: Bool = false,
        pendingPeriod: AnonymousActivePeriod = [],
        anonymousEndpointOverride: URL? = nil,
        platform: UpdatePlatform = .current,
        session: URLSession = .shared
    ) async throws -> UpdateCheckOutcome {
        var lastError: Error?

        if allowAnonymousCounting, let endpoint = anonymousEndpointOverride ?? anonymousUpdateEndpoint {
            do {
                let info = try await fetchFromAnonymousEndpoint(
                    endpoint: endpoint,
                    currentVersion: currentVersion,
                    pendingPeriod: pendingPeriod,
                    useSharedCache: anonymousEndpointOverride == nil,
                    platform: platform,
                    session: session
                )
                return UpdateCheckOutcome(info: info, countedViaAnonymousEndpoint: true)
            } catch {
                if isCancellationError(error) { throw error }
                lastError = error
            }
        }

        do {
            let info = try await fetchFromGitHubAPI(currentVersion: currentVersion, platform: platform, session: session)
            return UpdateCheckOutcome(info: info, countedViaAnonymousEndpoint: false)
        } catch {
            if isCancellationError(error) { throw error }
            lastError = error
        }

        do {
            let info = try await fetchFromReleasesAtom(currentVersion: currentVersion, platform: platform, session: session)
            return UpdateCheckOutcome(info: info, countedViaAnonymousEndpoint: false)
        } catch {
            if isCancellationError(error) { throw error }
            lastError = error
        }

        do {
            let info = try await fetchFromLatestWebEndpoint(currentVersion: currentVersion, platform: platform, session: session)
            return UpdateCheckOutcome(info: info, countedViaAnonymousEndpoint: false)
        } catch {
            if isCancellationError(error) { throw error }
            throw lastError ?? error
        }
    }

    private static func fetchFromAnonymousEndpoint(
        endpoint: URL,
        currentVersion: String,
        pendingPeriod: AnonymousActivePeriod,
        useSharedCache: Bool,
        platform: UpdatePlatform,
        session: URLSession
    ) async throws -> ReleaseUpdateInfo {
        let cached = useSharedCache ? conditionalCacheStore.snapshot(for: anonymousCacheChannel) : nil
        let req = buildAnonymousUpdateRequest(
            endpoint: endpoint,
            pendingPeriod: pendingPeriod,
            etag: cached?.etag
        )

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid anonymous update HTTP response")
        }
        if http.statusCode == 304, let cached {
            do {
                let info = try parseReleasePayload(cached.payload, currentVersion: currentVersion, platform: platform)
                if info.hasUsableReleaseNotes { return info }
                if useSharedCache { conditionalCacheStore.clear(channel: anonymousCacheChannel) }
                return await ReleaseNotesLocalizer.enrichFromDefaultAsset(info, platform: platform, session: session)
            } catch {
                conditionalCacheStore.clear(channel: anonymousCacheChannel)
                throw error
            }
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid anonymous update HTTP status: \(http.statusCode)")
        }
        let info = try parseReleasePayload(data, currentVersion: currentVersion, platform: platform)
        if useSharedCache {
            if info.hasUsableReleaseNotes, let etag = http.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
                conditionalCacheStore.store(channel: anonymousCacheChannel, etag: etag, payload: data)
            } else if !info.hasUsableReleaseNotes {
                conditionalCacheStore.clear(channel: anonymousCacheChannel)
            }
        }
        if !info.hasUsableReleaseNotes {
            return await ReleaseNotesLocalizer.enrichFromDefaultAsset(info, platform: platform, session: session)
        }
        return info
    }

    private static func fetchFromGitHubAPI(
        currentVersion: String,
        platform: UpdatePlatform = .current,
        session: URLSession = .shared
    ) async throws -> ReleaseUpdateInfo {
        var req = URLRequest(url: latestReleaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.httpShouldHandleCookies = false
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        let cached = conditionalCacheStore.snapshot(for: githubAPICacheChannel)
        if let cached { req.setValue(cached.etag, forHTTPHeaderField: "If-None-Match") }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release HTTP response")
        }
        if http.statusCode == 304, let cached {
            do {
                return try await resolveGitHubReleasePayload(cached.payload, currentVersion: currentVersion, platform: platform, session: session)
            } catch {
                conditionalCacheStore.clear(channel: githubAPICacheChannel)
                throw error
            }
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release HTTP status: \(http.statusCode)")
        }
        let resolved = try await resolveGitHubReleasePayload(data, currentVersion: currentVersion, platform: platform, session: session)
        if resolved.hasUsableReleaseNotes, let etag = http.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
            conditionalCacheStore.store(channel: githubAPICacheChannel, etag: etag, payload: data)
        } else if !resolved.hasUsableReleaseNotes {
            conditionalCacheStore.clear(channel: githubAPICacheChannel)
        }
        return resolved
    }

    private static func fetchFromReleasesAtom(
        currentVersion: String,
        platform: UpdatePlatform = .current,
        session: URLSession = .shared
    ) async throws -> ReleaseUpdateInfo {
        var req = URLRequest(url: releasesAtomURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.httpShouldHandleCookies = false
        req.setValue("application/atom+xml, application/xml, text/xml;q=0.9", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub Atom feed HTTP status")
        }
        let info = try parseAtomFeed(data, currentVersion: currentVersion, platform: platform)
        return await ReleaseNotesLocalizer.enrichFromDefaultAsset(info, platform: platform, session: session)
    }

    private static func fetchFromLatestWebEndpoint(
        currentVersion: String,
        platform: UpdatePlatform = .current,
        session: URLSession = .shared
    ) async throws -> ReleaseUpdateInfo {
        var jsonReq = URLRequest(url: latestReleaseWebEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        jsonReq.httpShouldHandleCookies = false
        jsonReq.setValue("application/json", forHTTPHeaderField: "Accept")
        jsonReq.setValue("PixAP", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: jsonReq)
            if let http = response as? HTTPURLResponse {
                if (200..<300).contains(http.statusCode) {
                    if let info = try? parseWebLatestJSONPayload(data, finalURL: http.url, currentVersion: currentVersion, platform: platform) {
                        return await ReleaseNotesLocalizer.enrichFromDefaultAsset(info, platform: platform, session: session)
                    }
                    if let finalURL = http.url,
                       let info = try? parseReleaseRedirectURL(finalURL, currentVersion: currentVersion, platform: platform) {
                        return await ReleaseNotesLocalizer.enrichFromDefaultAsset(info, platform: platform, session: session)
                    }
                } else if (300..<400).contains(http.statusCode),
                          let location = http.value(forHTTPHeaderField: "Location"),
                          let redirectURL = URL(string: location, relativeTo: latestReleaseWebEndpoint)?.absoluteURL,
                          let info = try? parseReleaseRedirectURL(redirectURL, currentVersion: currentVersion, platform: platform) {
                    return await ReleaseNotesLocalizer.enrichFromDefaultAsset(info, platform: platform, session: session)
                }
            }
        } catch {
            if isCancellationError(error) { throw error }
        }

        // Plain HEAD redirect fallback if Accept: application/json was rejected or returned non-JSON.
        var headReq = URLRequest(url: latestReleaseWebEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        headReq.httpShouldHandleCookies = false
        headReq.httpMethod = "HEAD"
        headReq.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        let (_, response) = try await session.data(for: headReq)
        guard let http = response as? HTTPURLResponse else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub web release response")
        }
        if let finalURL = http.url,
           let info = try? parseReleaseRedirectURL(finalURL, currentVersion: currentVersion, platform: platform) {
            return await ReleaseNotesLocalizer.enrichFromDefaultAsset(info, platform: platform, session: session)
        }
        if let location = http.value(forHTTPHeaderField: "Location"),
           let redirectURL = URL(string: location, relativeTo: latestReleaseWebEndpoint)?.absoluteURL {
            let info = try parseReleaseRedirectURL(redirectURL, currentVersion: currentVersion, platform: platform)
            return await ReleaseNotesLocalizer.enrichFromDefaultAsset(info, platform: platform, session: session)
        }
        throw PixAPTransportError.malformedHTTPResponse("Unable to resolve GitHub latest release tag")
    }

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    /// Strictly validates that a release URL points to `https://github.com/Duke486/PixAP/...`
    /// without credentials, custom ports, or path traversal; falls back to `latestReleaseWebURL` otherwise.
    public static func sanitizeReleaseURL(_ raw: String?) -> String {
        guard let raw else { return latestReleaseWebURL }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\\"),
              let url = URL(string: trimmed),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              url.scheme?.lowercased() == "https",
              components.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              components.host?.lowercased() == "github.com",
              url.user == nil,
              components.user == nil,
              url.password == nil,
              components.password == nil,
              (url.port == nil || url.port == 443),
              (components.port == nil || components.port == 443) else {
            return latestReleaseWebURL
        }
        let segments = components.path.split(separator: "/")
        if segments.contains("..") || segments.contains(".") {
            return latestReleaseWebURL
        }
        guard components.path.lowercased().hasPrefix("/duke486/pixap/") else {
            return latestReleaseWebURL
        }
        return trimmed
    }

    public static func parseReleasePayload(
        _ data: Data,
        currentVersion: String,
        platform: UpdatePlatform = .current
    ) throws -> ReleaseUpdateInfo {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release payload")
        }
        return try parseReleaseJSONObject(json, currentVersion: currentVersion, platform: platform)
    }

    /// Parses GitHub's `releases.atom` Atom XML feed (Fallback 1 when `api.github.com` is rate-limited).
    /// Skips pre-release tags (e.g. `-alpha`, `-beta`, `-rc`) and incompatible platform tags.
    public static func parseAtomFeed(
        _ data: Data,
        currentVersion: String,
        platform: UpdatePlatform = .current
    ) throws -> ReleaseUpdateInfo {
        let delegate = AtomReleaseFeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()

        guard !delegate.entries.isEmpty else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid or empty GitHub releases Atom feed")
        }

        var recentEntries: [ReleaseHistoryEntry] = []
        var seenTags = Set<String>()
        for entry in delegate.entries {
            let resolvedTag = extractTag(fromReleaseURLString: entry.linkHref)
                ?? extractTag(fromAtomID: entry.id)
                ?? extractTag(fromReleaseTitle: entry.title)
            guard let rawTag = resolvedTag?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawTag.isEmpty,
                  !isPrereleaseTag(rawTag),
                  isTagCompatible(rawTag, with: platform),
                  seenTags.insert(rawTag).inserted else {
                continue
            }
            let rawHTMLURL: String = {
                let trimmed = entry.linkHref.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") { return trimmed }
                if trimmed.hasPrefix("/"), !trimmed.hasPrefix("//") { return "https://github.com\(trimmed)" }
                let encodedTag = rawTag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawTag
                return "https://github.com/Duke486/PixAP/releases/tag/\(encodedTag)"
            }()
            let rawContent = entry.content
            let notes = (entry.contentType == "html" || (rawContent.contains("<") && rawContent.contains(">")))
                ? convertHTMLToMarkdown(rawContent)
                : rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
            recentEntries.append(ReleaseHistoryEntry(
                tagName: rawTag,
                version: stripLeadingV(rawTag),
                htmlURL: sanitizeReleaseURL(rawHTMLURL),
                releaseNotes: notes,
                publishedAt: parseISO8601Date(entry.updated)
            ))
            if recentEntries.count >= 6 { break }
        }

        guard let first = recentEntries.first else {
            throw PixAPTransportError.malformedHTTPResponse("No stable release entry found in GitHub Atom feed")
        }
        return ReleaseUpdateInfo(
            tagName: first.tagName,
            version: first.version,
            htmlURL: first.htmlURL,
            releaseNotes: first.releaseNotes,
            recentReleases: recentEntries,
            publishedAt: first.publishedAt,
            hasUpdate: shouldOfferUpdate(remote: first.version, current: currentVersion),
            resolvedPlatform: platform
        )
    }

    /// Parses GitHub's `https://github.com/<owner>/<repo>/releases/latest` response when requested
    /// with `Accept: application/json` (Fallback 2a).
    public static func parseWebLatestJSONPayload(
        _ data: Data,
        finalURL: URL? = nil,
        currentVersion: String,
        platform: UpdatePlatform = .current
    ) throws -> ReleaseUpdateInfo {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTag = json["tag_name"] as? String else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub web latest release JSON")
        }
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty, isTagCompatible(tag, with: platform) else {
            throw PixAPTransportError.malformedHTTPResponse("Empty or incompatible GitHub web latest release tag_name")
        }

        let rawHTMLURL: String = {
            if let finalURL, extractTag(fromReleaseURLString: finalURL.absoluteString) != nil {
                return finalURL.absoluteString
            }
            if let updatePath = json["update_url"] as? String {
                let trimmed = updatePath.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") { return trimmed }
                if trimmed.hasPrefix("/"), !trimmed.hasPrefix("//") { return "https://github.com\(trimmed)" }
            }
            let encodedTag = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tag
            return "https://github.com/Duke486/PixAP/releases/tag/\(encodedTag)"
        }()
        let htmlURL = sanitizeReleaseURL(rawHTMLURL)

        let cleanRemote = stripLeadingV(tag)
        let hasUpdate = shouldOfferUpdate(remote: cleanRemote, current: currentVersion)
        return ReleaseUpdateInfo(
            tagName: tag,
            version: cleanRemote,
            htmlURL: htmlURL,
            releaseNotes: "",
            publishedAt: nil,
            hasUpdate: hasUpdate,
            resolvedPlatform: platform
        )
    }

    /// Extracts the latest release tag from a redirected GitHub release URL
    /// such as `https://github.com/Duke486/PixAP/releases/tag/v2.2.1` (Fallback 2b).
    public static func parseReleaseRedirectURL(
        _ url: URL,
        currentVersion: String,
        platform: UpdatePlatform = .current
    ) throws -> ReleaseUpdateInfo {
        guard let tag = extractTag(fromReleaseURLString: url.absoluteString),
              !tag.isEmpty,
              isTagCompatible(tag, with: platform) else {
            throw PixAPTransportError.malformedHTTPResponse("GitHub release URL does not contain a compatible tag segment")
        }
        let cleanRemote = stripLeadingV(tag)
        let hasUpdate = shouldOfferUpdate(remote: cleanRemote, current: currentVersion)
        return ReleaseUpdateInfo(
            tagName: tag,
            version: cleanRemote,
            htmlURL: sanitizeReleaseURL(url.absoluteString),
            releaseNotes: "",
            publishedAt: nil,
            hasUpdate: hasUpdate,
            resolvedPlatform: platform
        )
    }

    /// Converts GitHub Atom HTML release notes into lightweight Markdown compatible with `SimpleMarkdownView`.
    public static func convertHTMLToMarkdown(_ html: String) -> String {
        var text = html
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // 1) Fenced code blocks first so inner <code> tags are not wrapped as inline code.
        text = replaceRegex(
            in: text,
            pattern: #"<pre\b[^>]*>\s*<code\b[^>]*>(.*?)</code>\s*</pre>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) { groups in
            let code = groups[1].trimmingCharacters(in: .newlines)
            return "\n\n```\n\(code)\n```\n\n"
        }
        text = replaceRegex(
            in: text,
            pattern: #"<pre\b[^>]*>(.*?)</pre>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) { groups in
            let code = groups[1].trimmingCharacters(in: .newlines)
            return "\n\n```\n\(code)\n```\n\n"
        }

        // 2) Inline code, emphasis, strikethrough, and links.
        text = replaceRegex(
            in: text,
            pattern: #"<code\b[^>]*>(.*?)</code>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) { groups in
            "`\(groups[1])`"
        }
        text = replaceRegex(
            in: text,
            pattern: #"<(?:strong|b)(?:\s[^>]*)?>(.*?)</(?:strong|b)>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) { groups in
            let inner = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? "" : "**\(inner)**"
        }
        text = replaceRegex(
            in: text,
            pattern: #"<(?:em|i)(?:\s[^>]*)?>(.*?)</(?:em|i)>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) { groups in
            let inner = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? "" : "*\(inner)*"
        }
        text = replaceRegex(
            in: text,
            pattern: #"<(?:del|s)(?:\s[^>]*)?>(.*?)</(?:del|s)>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) { groups in
            let inner = groups[1].trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? "" : "~~\(inner)~~"
        }
        text = replaceRegex(
            in: text,
            pattern: #"<a\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>(.*?)</a>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) { groups in
            let href = (!groups[1].isEmpty ? groups[1] : groups[2]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawLabel = stripHTMLTags(groups[3]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawLabel.isEmpty else { return "" }
            if href.isEmpty || rawLabel == href {
                return rawLabel
            }
            return "[\(rawLabel)](\(href))"
        }

        // 3) Headings h1..h6.
        for level in 1...6 {
            let prefix = String(repeating: "#", count: min(level, 4))
            text = replaceRegex(
                in: text,
                pattern: "<h\(level)\\b[^>]*>(.*?)</h\(level)>",
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            ) { groups in
                let heading = stripHTMLTags(groups[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                return heading.isEmpty ? "\n\n" : "\n\n\(prefix) \(heading)\n\n"
            }
        }

        // 4) Dividers, lists, line breaks, and paragraphs.
        text = replaceRegex(in: text, pattern: #"<hr\b[^>]*/?>"#, options: [.caseInsensitive]) { _ in "\n\n---\n\n" }
        text = replaceRegex(in: text, pattern: #"<li\b[^>]*>\s*(?:<p\b[^>]*>)?"#, options: [.caseInsensitive]) { _ in "\n- " }
        text = replaceRegex(in: text, pattern: #"(?:</p>\s*)?</li>"#, options: [.caseInsensitive]) { _ in "\n" }
        text = replaceRegex(in: text, pattern: #"</?(?:ul|ol)\b[^>]*>"#, options: [.caseInsensitive]) { _ in "\n" }
        text = replaceRegex(in: text, pattern: #"<br\b[^>]*/?>"#, options: [.caseInsensitive]) { _ in "\n" }
        text = replaceRegex(in: text, pattern: #"</?p\b[^>]*>"#, options: [.caseInsensitive]) { _ in "\n\n" }
        text = replaceRegex(in: text, pattern: #"</?div\b[^>]*>"#, options: [.caseInsensitive]) { _ in "\n" }

        // 5) Blockquotes (after inner <p>/<br> converted to newlines).
        text = replaceRegex(
            in: text,
            pattern: #"<blockquote\b[^>]*>(.*?)</blockquote>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) { groups in
            let inner = stripHTMLTags(groups[1])
            let lines = inner
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { return "\n\n" }
            let quoted = lines.map { "> \($0)" }.joined(separator: "\n")
            return "\n\n\(quoted)\n\n"
        }

        // 6) Strip any remaining HTML tags BEFORE decoding HTML entities so literal `<T>` stays intact.
        text = stripHTMLTags(text)
        text = decodeHTMLEntities(text)

        // 7) Clean up per-line trailing spaces and collapse excessive blank lines.
        let cleanedLines = text
            .components(separatedBy: "\n")
            .map { line -> String in
                var trimmedEnd = line
                while let last = trimmedEnd.last, last == " " || last == "\t" {
                    trimmedEnd.removeLast()
                }
                return trimmedEnd
            }
        var collapsed: [String] = []
        var blankRun = 0
        for line in cleanedLines {
            if line.isEmpty {
                blankRun += 1
                if blankRun <= 1 && !collapsed.isEmpty {
                    collapsed.append("")
                }
            } else {
                blankRun = 0
                collapsed.append(line)
            }
        }
        while collapsed.last == "" {
            collapsed.removeLast()
        }
        return collapsed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractTag(fromReleaseURLString raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let range = trimmed.range(of: "/releases/tag/", options: .caseInsensitive) else {
            return nil
        }
        var remainder = String(trimmed[range.upperBound...])
        if let queryIdx = remainder.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            remainder = String(remainder[..<queryIdx])
        }
        while remainder.hasSuffix("/") {
            remainder.removeLast()
        }
        let decoded = (remainder.removingPercentEncoding ?? remainder).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    private static func extractTag(fromAtomID raw: String) -> String? {
        // GitHub Atom entry IDs look like: "tag:github.com,2008:Repository/1465577941/v2.2.1"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let repoRange = trimmed.range(of: "Repository/") else { return nil }
        let afterRepo = trimmed[repoRange.upperBound...]
        guard let slashIdx = afterRepo.firstIndex(of: "/") else { return nil }
        let rawTag = String(afterRepo[afterRepo.index(after: slashIdx)...])
        let decoded = (rawTag.removingPercentEncoding ?? rawTag).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    private static func extractTag(fromReleaseTitle raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let regex = try? NSRegularExpression(pattern: #"\b(?:(?:macos|mac|ios|mobile)-)?v?\d+\.\d+(?:\.\d+)?(?:[-+][0-9A-Za-z.-]+)?\b"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let range = Range(match.range, in: trimmed) {
            return String(trimmed[range])
        }
        return trimmed
    }

    private static func stripHTMLTags(_ input: String) -> String {
        replaceRegex(in: input, pattern: #"<[^>]+>"#, options: [.dotMatchesLineSeparators]) { _ in "" }
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        var result = replaceRegex(in: input, pattern: #"&#x([0-9a-fA-F]+);"#, options: []) { groups in
            if let code = UInt32(groups[1], radix: 16), let scalar = UnicodeScalar(code) {
                return String(scalar)
            }
            return groups[0]
        }
        result = replaceRegex(in: result, pattern: #"&#(\d+);"#, options: []) { groups in
            if let code = UInt32(groups[1]), let scalar = UnicodeScalar(code) {
                return String(scalar)
            }
            return groups[0]
        }
        // Decode &amp; last so double-encoded entities like &amp;lt; become &lt; instead of <.
        return result
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func replaceRegex(
        in input: String,
        pattern: String,
        options: NSRegularExpression.Options,
        transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return input
        }
        let nsInput = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: nsInput.length))
        guard !matches.isEmpty else { return input }

        var output = ""
        var lastLocation = 0
        for match in matches {
            let fullRange = match.range
            if fullRange.location > lastLocation {
                output += nsInput.substring(with: NSRange(location: lastLocation, length: fullRange.location - lastLocation))
            }
            var groups: [String] = []
            groups.reserveCapacity(match.numberOfRanges)
            for idx in 0..<match.numberOfRanges {
                let r = match.range(at: idx)
                if r.location != NSNotFound {
                    groups.append(nsInput.substring(with: r))
                } else {
                    groups.append("")
                }
            }
            output += transform(groups)
            lastLocation = fullRange.location + fullRange.length
        }
        if lastLocation < nsInput.length {
            output += nsInput.substring(from: lastLocation)
        }
        return output
    }

    private final class AtomReleaseFeedParser: NSObject, XMLParserDelegate {
        struct Entry {
            var id: String = ""
            var title: String = ""
            var updated: String = ""
            var linkHref: String = ""
            var content: String = ""
            var contentType: String = ""
        }

        private static let maxEntries = 20

        private(set) var entries: [Entry] = []
        private var currentEntry: Entry?
        private var entryDepth = 0
        private var currentElement: String?
        private var currentText = ""

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            guard entries.count < Self.maxEntries else { return }
            let local = elementName.lowercased()
            if currentEntry == nil {
                if local == "entry" {
                    currentEntry = Entry()
                    entryDepth = 0
                    currentElement = nil
                    currentText = ""
                }
                return
            }
            entryDepth += 1
            guard entryDepth == 1 else { return }
            currentElement = local
            currentText = ""
            if local == "link" {
                let rel = attributeDict["rel"]?.lowercased()
                if let href = attributeDict["href"], !href.isEmpty,
                   (rel == nil || rel == "alternate" || currentEntry?.linkHref.isEmpty == true) {
                    currentEntry?.linkHref = href
                }
            } else if local == "content" {
                currentEntry?.contentType = attributeDict["type"]?.lowercased() ?? ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard currentEntry != nil, entryDepth == 1, currentElement != nil else { return }
            currentText.append(string)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            guard currentEntry != nil, entryDepth == 1, currentElement != nil else { return }
            if let text = String(data: CDATABlock, encoding: .utf8) {
                currentText.append(text)
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            guard currentEntry != nil else { return }
            let local = elementName.lowercased()
            if entryDepth == 0 && local == "entry" {
                if let finished = currentEntry {
                    entries.append(finished)
                }
                currentEntry = nil
                currentElement = nil
                currentText = ""
                if entries.count >= Self.maxEntries {
                    parser.abortParsing()
                }
                return
            }
            if entryDepth == 1, currentElement == local {
                switch local {
                case "id":
                    currentEntry?.id = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
                case "title":
                    currentEntry?.title = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
                case "updated":
                    currentEntry?.updated = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
                case "content":
                    currentEntry?.content = currentText
                default:
                    break
                }
                currentElement = nil
                currentText = ""
            }
            if entryDepth > 0 {
                entryDepth -= 1
            }
        }
    }

    private struct SemverVersion {
        let core: [Int]
        let prerelease: [String]
    }

    public static func isPrereleaseTag(_ raw: String) -> Bool {
        let parsed = parseSemverVersion(raw)
        if !parsed.prerelease.isEmpty {
            return true
        }
        let lower = stripLeadingV(raw).lowercased()
        let withoutBuild = lower.split(separator: "+", maxSplits: 1).first.map(String.init) ?? lower
        let markers = ["-alpha", "-beta", "-rc", "-pre", "-preview", "-dev", "-nightly", "-canary"]
        return markers.contains { withoutBuild.contains($0) }
    }

    internal static func shouldOfferReleaseUpdate(remote: String, current: String) -> Bool {
        shouldOfferUpdate(remote: remote, current: current)
    }

    private static func shouldOfferUpdate(remote: String, current: String) -> Bool {
        // Stable installations must never be prompted to upgrade to a pre-release build.
        if isPrereleaseTag(remote) && !isPrereleaseTag(current) {
            return false
        }
        return compareSemver(remote, isNewerThan: current)
    }

    /// Full SemVer 2.0.0 precedence comparison including pre-release identifiers
    /// (e.g. `2.4.0` > `2.4.0-rc.1` > `2.4.0-beta.10` > `2.4.0-beta.2` > `2.4.0-alpha.1`).
    public static func compareSemver(_ remote: String, isNewerThan local: String) -> Bool {
        let r = parseSemverVersion(remote)
        let l = parseSemverVersion(local)
        for i in 0..<3 {
            if r.core[i] != l.core[i] {
                return r.core[i] > l.core[i]
            }
        }
        // Core versions are equal — apply SemVer 2.0.0 §11.3 & §11.4 pre-release precedence.
        if r.prerelease.isEmpty && l.prerelease.isEmpty {
            return false
        }
        if r.prerelease.isEmpty {
            return true // Stable release has higher precedence than pre-release
        }
        if l.prerelease.isEmpty {
            return false // Pre-release has lower precedence than stable release
        }

        let sharedCount = min(r.prerelease.count, l.prerelease.count)
        for i in 0..<sharedCount {
            let ri = r.prerelease[i]
            let li = l.prerelease[i]
            if ri == li { continue }
            let rIsNumeric = isASCIIUnsignedInteger(ri)
            let lIsNumeric = isASCIIUnsignedInteger(li)
            switch (rIsNumeric, lIsNumeric) {
            case (true, true):
                return compareUnsignedDecimalStrings(ri, isGreaterThan: li)
            case (true, false):
                return false // SemVer 2.0.0 §11.4.3: numeric < non-numeric
            case (false, true):
                return true
            case (false, false):
                return ri > li // ASCII lexical comparison
            }
        }
        // SemVer 2.0.0 §11.4.4: larger set of pre-release fields has higher precedence.
        return r.prerelease.count > l.prerelease.count
    }

    public static func parseISO8601Date(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: trimmed) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }

    internal static func stripLeadingV(_ s: String) -> String {
        let normalized = parsePlatformTag(s).normalizedTag
        if normalized.hasPrefix("v") || normalized.hasPrefix("V") {
            return String(normalized.dropFirst())
        }
        return normalized
    }

    internal static func parseSemver(_ s: String) -> [Int] {
        parseSemverVersion(s).core
    }

    private static func parseSemverVersion(_ s: String) -> SemverVersion {
        let stripped = stripLeadingV(s)
        let withoutBuild = stripped.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? ""
        let coreAndPre = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let coreStr = coreAndPre.first.map(String.init) ?? ""
        let parts = coreStr.split(separator: ".").compactMap { Int($0) }
        let core = [
            parts.indices.contains(0) ? parts[0] : 0,
            parts.indices.contains(1) ? parts[1] : 0,
            parts.indices.contains(2) ? parts[2] : 0,
        ]
        let prerelease: [String]
        if coreAndPre.count > 1 {
            let rawPre = String(coreAndPre[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            prerelease = rawPre.isEmpty ? [] : rawPre.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        } else {
            prerelease = []
        }
        return SemverVersion(core: core, prerelease: prerelease)
    }

    private static func isASCIIUnsignedInteger(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        return s.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    private static func compareUnsignedDecimalStrings(_ lhs: String, isGreaterThan rhs: String) -> Bool {
        let lTrim = String(lhs.drop(while: { $0 == "0" }))
        let rTrim = String(rhs.drop(while: { $0 == "0" }))
        if lTrim.count != rTrim.count {
            return lTrim.count > rTrim.count
        }
        return lTrim > rTrim
    }
}

import Foundation

// MARK: - GitHub Release Update Checker

public struct ReleaseUpdateInfo: Codable, Equatable, Sendable, Identifiable {
    public let tagName: String
    public let version: String
    public let htmlURL: String
    public let releaseNotes: String
    public let publishedAt: Date?
    public let hasUpdate: Bool

    public var id: String { tagName }

    public init(
        tagName: String,
        version: String,
        htmlURL: String,
        releaseNotes: String,
        publishedAt: Date? = nil,
        hasUpdate: Bool
    ) {
        self.tagName = tagName
        self.version = version
        self.htmlURL = htmlURL
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        self.hasUpdate = hasUpdate
    }
}

public enum UpdateClient {
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/Duke486/PixAP/releases/latest")!
    public static let releasesAtomURL = URL(string: "https://github.com/Duke486/PixAP/releases.atom")!
    public static let latestReleaseWebURL = "https://github.com/Duke486/PixAP/releases/latest"
    public static let latestReleaseWebEndpoint = URL(string: "https://github.com/Duke486/PixAP/releases/latest")!

    private final class ConditionalAPICache: @unchecked Sendable {
        private let lock = NSLock()
        private var etag: String?
        private var payload: Data?

        func snapshot() -> (etag: String, payload: Data)? {
            lock.lock()
            defer { lock.unlock() }
            guard let etag, let payload else { return nil }
            return (etag, payload)
        }

        func store(etag: String, payload: Data) {
            lock.lock()
            defer { lock.unlock() }
            self.etag = etag
            self.payload = payload
        }
    }

    private static let apiCache = ConditionalAPICache()

    // 用户决策：检查更新优先请求 GitHub Releases API（附带 ETag 条件缓存减少配额消耗）；遭遇 403/429 限流或请求失败时自动降级到 github.com releases.atom 与 releases/latest 网页接口，避免共享出口 IP 频繁提示检查失败。
    public static func check(currentVersion: String) async throws -> ReleaseUpdateInfo {
        var lastError: Error?

        do {
            return try await fetchFromGitHubAPI(currentVersion: currentVersion)
        } catch {
            if isCancellationError(error) { throw error }
            lastError = error
        }

        do {
            return try await fetchFromReleasesAtom(currentVersion: currentVersion)
        } catch {
            if isCancellationError(error) { throw error }
            lastError = error
        }

        do {
            return try await fetchFromLatestWebEndpoint(currentVersion: currentVersion)
        } catch {
            if isCancellationError(error) { throw error }
            throw lastError ?? error
        }
    }

    private static func fetchFromGitHubAPI(currentVersion: String) async throws -> ReleaseUpdateInfo {
        var req = URLRequest(url: latestReleaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        let cached = apiCache.snapshot()
        if let cached {
            req.setValue(cached.etag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release HTTP response")
        }
        if http.statusCode == 304, let cached {
            return try parseReleasePayload(cached.payload, currentVersion: currentVersion)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release HTTP status: \(http.statusCode)")
        }
        if let etag = http.value(forHTTPHeaderField: "ETag"), !etag.isEmpty {
            apiCache.store(etag: etag, payload: data)
        }
        return try parseReleasePayload(data, currentVersion: currentVersion)
    }

    private static func fetchFromReleasesAtom(currentVersion: String) async throws -> ReleaseUpdateInfo {
        var req = URLRequest(url: releasesAtomURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("application/atom+xml, application/xml, text/xml;q=0.9", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub Atom feed HTTP status")
        }
        return try parseAtomFeed(data, currentVersion: currentVersion)
    }

    private static func fetchFromLatestWebEndpoint(currentVersion: String) async throws -> ReleaseUpdateInfo {
        var jsonReq = URLRequest(url: latestReleaseWebEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        jsonReq.setValue("application/json", forHTTPHeaderField: "Accept")
        jsonReq.setValue("PixAP", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: jsonReq)
            if let http = response as? HTTPURLResponse {
                if (200..<300).contains(http.statusCode) {
                    if let info = try? parseWebLatestJSONPayload(data, finalURL: http.url, currentVersion: currentVersion) {
                        return info
                    }
                    if let finalURL = http.url,
                       let info = try? parseReleaseRedirectURL(finalURL, currentVersion: currentVersion) {
                        return info
                    }
                } else if (300..<400).contains(http.statusCode),
                          let location = http.value(forHTTPHeaderField: "Location"),
                          let redirectURL = URL(string: location, relativeTo: latestReleaseWebEndpoint)?.absoluteURL,
                          let info = try? parseReleaseRedirectURL(redirectURL, currentVersion: currentVersion) {
                    return info
                }
            }
        } catch {
            if isCancellationError(error) { throw error }
        }

        // Plain HEAD redirect fallback if Accept: application/json was rejected or returned non-JSON.
        var headReq = URLRequest(url: latestReleaseWebEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        headReq.httpMethod = "HEAD"
        headReq.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: headReq)
        guard let http = response as? HTTPURLResponse else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub web release response")
        }
        if let finalURL = http.url,
           let info = try? parseReleaseRedirectURL(finalURL, currentVersion: currentVersion) {
            return info
        }
        if let location = http.value(forHTTPHeaderField: "Location"),
           let redirectURL = URL(string: location, relativeTo: latestReleaseWebEndpoint)?.absoluteURL {
            return try parseReleaseRedirectURL(redirectURL, currentVersion: currentVersion)
        }
        throw PixAPTransportError.malformedHTTPResponse("Unable to resolve GitHub latest release tag")
    }

    private static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    public static func parseReleasePayload(_ data: Data, currentVersion: String) throws -> ReleaseUpdateInfo {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTag = json["tag_name"] as? String else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release payload")
        }
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else {
            throw PixAPTransportError.malformedHTTPResponse("Empty GitHub release tag_name")
        }
        let htmlUrl = (json["html_url"] as? String) ?? latestReleaseWebURL
        let notes = (json["body"] as? String) ?? ""
        let publishedRaw = (json["published_at"] as? String) ?? (json["created_at"] as? String)
        let publishedAt = publishedRaw.flatMap(parseISO8601Date(_:))
        let cleanRemote = stripLeadingV(tag)
        let hasUpdate = compareSemver(cleanRemote, isNewerThan: currentVersion)
        return ReleaseUpdateInfo(
            tagName: tag,
            version: cleanRemote,
            htmlURL: htmlUrl,
            releaseNotes: notes,
            publishedAt: publishedAt,
            hasUpdate: hasUpdate
        )
    }

    /// Parses GitHub's `releases.atom` Atom XML feed (Fallback 1 when `api.github.com` is rate-limited).
    public static func parseAtomFeed(_ data: Data, currentVersion: String) throws -> ReleaseUpdateInfo {
        let delegate = AtomReleaseFeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()

        guard delegate.didFinishFirstEntry, let entry = delegate.firstEntry else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid or empty GitHub releases Atom feed")
        }

        let resolvedTag = extractTag(fromReleaseURLString: entry.linkHref)
            ?? extractTag(fromAtomID: entry.id)
            ?? extractTag(fromReleaseTitle: entry.title)
        guard let rawTag = resolvedTag?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTag.isEmpty else {
            throw PixAPTransportError.malformedHTTPResponse("Missing release tag in GitHub Atom entry")
        }

        let htmlURL: String = {
            let trimmed = entry.linkHref.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") {
                return trimmed
            }
            if trimmed.hasPrefix("/") {
                return "https://github.com\(trimmed)"
            }
            let encodedTag = rawTag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawTag
            return "https://github.com/Duke486/PixAP/releases/tag/\(encodedTag)"
        }()

        let publishedAt = parseISO8601Date(entry.updated)
        let rawContent = entry.content
        let notes: String
        if entry.contentType == "html" || (rawContent.contains("<") && rawContent.contains(">")) {
            notes = convertHTMLToMarkdown(rawContent)
        } else {
            notes = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let cleanRemote = stripLeadingV(rawTag)
        let hasUpdate = compareSemver(cleanRemote, isNewerThan: currentVersion)
        return ReleaseUpdateInfo(
            tagName: rawTag,
            version: cleanRemote,
            htmlURL: htmlURL,
            releaseNotes: notes,
            publishedAt: publishedAt,
            hasUpdate: hasUpdate
        )
    }

    /// Parses GitHub's `https://github.com/<owner>/<repo>/releases/latest` response when requested
    /// with `Accept: application/json` (Fallback 2a).
    public static func parseWebLatestJSONPayload(
        _ data: Data,
        finalURL: URL? = nil,
        currentVersion: String
    ) throws -> ReleaseUpdateInfo {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTag = json["tag_name"] as? String else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub web latest release JSON")
        }
        let tag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else {
            throw PixAPTransportError.malformedHTTPResponse("Empty GitHub web latest release tag_name")
        }

        let htmlURL: String = {
            if let finalURL, extractTag(fromReleaseURLString: finalURL.absoluteString) != nil {
                return finalURL.absoluteString
            }
            if let updatePath = json["update_url"] as? String {
                let trimmed = updatePath.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://") {
                    return trimmed
                }
                if trimmed.hasPrefix("/") {
                    return "https://github.com\(trimmed)"
                }
            }
            let encodedTag = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tag
            return "https://github.com/Duke486/PixAP/releases/tag/\(encodedTag)"
        }()

        let cleanRemote = stripLeadingV(tag)
        let hasUpdate = compareSemver(cleanRemote, isNewerThan: currentVersion)
        return ReleaseUpdateInfo(
            tagName: tag,
            version: cleanRemote,
            htmlURL: htmlURL,
            releaseNotes: "",
            publishedAt: nil,
            hasUpdate: hasUpdate
        )
    }

    /// Extracts the latest release tag from a redirected GitHub release URL
    /// such as `https://github.com/Duke486/PixAP/releases/tag/v2.2.1` (Fallback 2b).
    public static func parseReleaseRedirectURL(_ url: URL, currentVersion: String) throws -> ReleaseUpdateInfo {
        guard let tag = extractTag(fromReleaseURLString: url.absoluteString), !tag.isEmpty else {
            throw PixAPTransportError.malformedHTTPResponse("GitHub release URL does not contain a tag segment")
        }
        let cleanRemote = stripLeadingV(tag)
        let hasUpdate = compareSemver(cleanRemote, isNewerThan: currentVersion)
        return ReleaseUpdateInfo(
            tagName: tag,
            version: cleanRemote,
            htmlURL: url.absoluteString,
            releaseNotes: "",
            publishedAt: nil,
            hasUpdate: hasUpdate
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
        if let regex = try? NSRegularExpression(pattern: #"\bv?\d+\.\d+(?:\.\d+)?(?:[-+][0-9A-Za-z.-]+)?\b"#),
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

        private(set) var firstEntry: Entry?
        private(set) var didFinishFirstEntry = false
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
            guard !didFinishFirstEntry else { return }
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
            guard !didFinishFirstEntry, currentEntry != nil, entryDepth == 1, currentElement != nil else { return }
            currentText.append(string)
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            guard !didFinishFirstEntry, currentEntry != nil, entryDepth == 1, currentElement != nil else { return }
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
            guard !didFinishFirstEntry, currentEntry != nil else { return }
            let local = elementName.lowercased()
            if entryDepth == 0 && local == "entry" {
                firstEntry = currentEntry
                didFinishFirstEntry = true
                currentEntry = nil
                currentElement = nil
                currentText = ""
                parser.abortParsing()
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

    /// Generates a deterministic, harmless local Release payload for Debug Menu simulation
    /// and DemoMode preview testing (supports simple Markdown formatting).
    public static func simulatedRelease(
        currentVersion: String,
        language: AppLanguage = .zhCN,
        publishedAt: Date = Date()
    ) -> ReleaseUpdateInfo {
        let parsed = parseSemver(currentVersion)
        let nextVersion = "\(parsed[0]).\(parsed[1] + 1).0"
        let tag = "v\(nextVersion)"
        let notes: String
        switch language {
        case .enUS:
            notes = """
            ## What's New in \(tag)

            ### Highlights
            - **Smart Update Checks**: Configurable check frequency (`Every Launch`, `Every 6 Hours`, `Daily`, `Weekly`, `Never`) with an unobtrusive card in **More**.
            - **Refined Release Notes**: Full *Markdown* formatting with headings, lists, and direct download actions.
            - **Performance & Polish**: Smoother scrolling on iPhone, iPad, and Mac.

            > Note: This is a simulated update entry for interface preview.
            """
        case .zhTW:
            notes = """
            ## \(tag) 更新亮點

            ### 新增功能
            - **智慧檢查更新**：支援自訂檢查頻率（`每次啟動`、`六小時`、`一天`、`一週`、`永不`），並在「更多」頁面展示更新卡片。
            - **更新詳情檢視**：支援標題、清單、**粗體**與`行內程式碼`等常見 Markdown 排版。
            - **體驗最佳化**：進一步提升 iPhone、iPad 與 Mac 介面流暢度。

            > 此為模擬更新資訊，用於介面除錯與預覽。
            """
        case .ja:
            notes = """
            ## \(tag) の新機能

            ### 主な変更点
            - **スマートアップデート確認**：起動時の確認頻度（`起動ごと`、`6時間ごと`、`1日ごと`、`1週間ごと`、`しない`）を設定可能になりました。
            - **リリースノート表示**：見出し・箇条書き・**太字**・`コード` などの簡易 Markdown 表示に対応。
            - **パフォーマンス改善**：iPhone・iPad・Mac での動作をより滑らかに最適化。

            > これは UI 確認用のシミュレーション表示です。
            """
        case .ko:
            notes = """
            ## \(tag) 주요 변경 사항

            ### 새로운 기능
            - **스마트 업데이트 확인**: 환경설정에서 확인 주기(`매 실행 시`, `6시간마다`, `매일`, `매주`, `안 함`)를 선택할 수 있습니다.
            - **업데이트 상세 보기**: 제목, 목록, **굵게**, `인라인 코드` 등 간단한 Markdown 렌더링을 지원합니다.
            - **성능 및 안정성 개선**: iPhone, iPad, Mac 환경에서 더 부드러운 탐색 경험 제공.

            > 인터페이스 미리보기용 모의 업데이트 안내입니다.
            """
        case .zhCN:
            notes = """
            ## \(tag) 更新亮点

            ### 新增功能
            - **定时检查更新**：默认按启动间隔 **6 小时**静默检查，可在偏好设置自由切换为`每次启动`、`六小时`、`一天`、`一周`或`永不`。
            - **更新卡片与详情**：在「更多」页面直观呈现新版本提示，详情弹窗支持标题、列表、**加粗**与`行内代码`等常见 Markdown 格式。
            - **体验优化**：进一步打磨 iPhone、iPad 与 Mac 端的液态玻璃交互细节。

            > 此为调试模式下生成的模拟更新内容，方便预览卡片与详情弹窗效果。
            """
        }
        return ReleaseUpdateInfo(
            tagName: tag,
            version: nextVersion,
            htmlURL: latestReleaseWebURL,
            releaseNotes: notes,
            publishedAt: publishedAt,
            hasUpdate: true
        )
    }

    public static func compareSemver(_ remote: String, isNewerThan local: String) -> Bool {
        let r = parseSemver(remote)
        let l = parseSemver(local)
        for i in 0..<3 {
            if r[i] != l[i] { return r[i] > l[i] }
        }
        return false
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

    private static func stripLeadingV(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    private static func parseSemver(_ s: String) -> [Int] {
        let stripped = stripLeadingV(s)
        let withoutBuild = stripped.split(separator: "+").first.map(String.init) ?? ""
        let core = withoutBuild.split(separator: "-").first.map(String.init) ?? ""
        let parts = core.split(separator: ".").compactMap { Int($0) }
        return [
            parts.indices.contains(0) ? parts[0] : 0,
            parts.indices.contains(1) ? parts[1] : 0,
            parts.indices.contains(2) ? parts[2] : 0,
        ]
    }
}

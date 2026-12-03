import Foundation

// MARK: - SauceNAO Reverse Image Search Client

public struct SauceNaoMatch: Equatable, Sendable {
    public let illustId: Int
    public let similarity: String?
    public let fallbackTitle: String?
    public let fallbackAuthorName: String?
    public let fallbackAuthorId: Int?
    public let fallbackThumbnailUrl: String?
}

public struct SauceNaoResultItem: Equatable, Sendable {
    public let similarity: String?
    public let illust: PixivIllust
}

public enum SauceNaoClient {
    private static let pixivFallbackRegex = try! NSRegularExpression(
        pattern: #"(?:illust_id=|pixiv\.net/(?:[a-z]{2}/)?artworks/)(\d+)"#
    )
    private static let endpoint = URL(string: "https://saucenao.com/search.php")!

    public static func search(
        jpegData: Data,
        apiClient: PixivAPIClient,
        isDemoMode: Bool
    ) async throws -> [SauceNaoResultItem] {
        if isDemoMode {
            try? await Task.sleep(nanoseconds: 320_000_000)
            let matches = await apiClient.demo.demoSauceNaoMatches()
            return matches.map { SauceNaoResultItem(similarity: $0.similarity, illust: $0.illust) }
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"image.jpg\"\r\n".utf8))
        body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpegData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: endpoint, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        }

        let rawMatches = parseRawMatches(from: data)
        let topMatches = Array(rawMatches.prefix(12))

        // Enrich top 12 matches in parallel via `apiClient.getIllustDetail`
        return await withTaskGroup(of: (Int, SauceNaoResultItem?).self) { group in
            for (idx, match) in topMatches.enumerated() {
                group.addTask {
                    if let detail = try? await apiClient.getIllustDetail(id: match.illustId) {
                        return (idx, SauceNaoResultItem(similarity: match.similarity, illust: detail))
                    }
                    let fallbackUrl = match.fallbackThumbnailUrl ?? ""
                    let fallback = PixivIllust(
                        id: match.illustId,
                        title: match.fallbackTitle ?? "#\(match.illustId)",
                        imageUrls: PixivImageUrls(squareMedium: fallbackUrl, medium: fallbackUrl, large: fallbackUrl),
                        user: PixivUser(id: match.fallbackAuthorId ?? 0, name: match.fallbackAuthorName ?? "")
                    )
                    return (idx, SauceNaoResultItem(similarity: match.similarity, illust: fallback))
                }
            }
            var ordered: [(Int, SauceNaoResultItem)] = []
            for await (idx, item) in group {
                if let item { ordered.append((idx, item)) }
            }
            return ordered.sorted(by: { $0.0 < $1.0 }).map(\.1)
        }
    }

    public static func parseRawMatches(from data: Data) -> [SauceNaoMatch] {
        var seen = Set<Int>()
        var matches: [SauceNaoMatch] = []

        // 1) Try JSON format first
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let results = json["results"] as? [[String: Any]] {
            for entry in results {
                let header = entry["header"] as? [String: Any]
                let d = entry["data"] as? [String: Any]
                var illustId: Int? = d?["pixiv_id"] as? Int
                if illustId == nil, let str = d?["pixiv_id"] as? String { illustId = Int(str) }
                if illustId == nil, let extUrls = d?["ext_urls"] as? [String] {
                    for u in extUrls {
                        if let id = extractPixivIllustId(from: u) { illustId = id; break }
                    }
                }
                guard let id = illustId, id > 0, !seen.contains(id) else { continue }
                seen.insert(id)
                let sim = (header?["similarity"] as? String).map { $0.hasSuffix("%") ? $0 : "\($0)%" }
                let thumb = header?["thumbnail"] as? String
                let title = d?["title"] as? String
                let author = (d?["member_name"] as? String) ?? (d?["author_name"] as? String) ?? (d?["author"] as? String)
                let authorId = (d?["member_id"] as? Int) ?? (d?["member_id"] as? String).flatMap(Int.init)
                matches.append(SauceNaoMatch(
                    illustId: id,
                    similarity: sim,
                    fallbackTitle: title,
                    fallbackAuthorName: author,
                    fallbackAuthorId: authorId,
                    fallbackThumbnailUrl: thumb
                ))
            }
            if !matches.isEmpty { return matches }
        }

        // 2) Fallback: HTML scraping of `.result` blocks
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        let resultBlocks = html.components(separatedBy: "class=\"result\"")
        if resultBlocks.count > 1 {
            for block in resultBlocks.dropFirst() {
                guard let id = extractPixivIllustId(from: block), !seen.contains(id) else { continue }
                seen.insert(id)
                let sim = firstMatch(in: block, pattern: #"class="resultsimilarityinfo"[^>]*>([^<]+)<"#)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let title = firstMatch(in: block, pattern: #"class="resulttitle"[^>]*>(.*?)</div"#)
                    .map(stripHTMLTags)
                let thumb = firstMatch(in: block, pattern: #"class="resultimage"[\s\S]*?<img[^>]+(?:data-src|src)="([^"]+)""#)
                let authorId = firstMatch(in: block, pattern: #"(?:member\.php\?id=|pixiv\.net/(?:[a-z]{2}/)?users/)(\d+)"#)
                    .flatMap(Int.init)
                matches.append(SauceNaoMatch(
                    illustId: id,
                    similarity: sim,
                    fallbackTitle: title,
                    fallbackAuthorName: nil,
                    fallbackAuthorId: authorId,
                    fallbackThumbnailUrl: thumb
                ))
            }
        }
        if !matches.isEmpty { return matches }

        // 3) Final fallback: scan all pixiv artwork URLs in HTML
        let ns = html as NSString
        for m in Self.pixivFallbackRegex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if let id = Int(ns.substring(with: m.range(at: 1))), id > 0, !seen.contains(id) {
                seen.insert(id)
                matches.append(SauceNaoMatch(
                    illustId: id,
                    similarity: nil,
                    fallbackTitle: nil,
                    fallbackAuthorName: nil,
                    fallbackAuthorId: nil,
                    fallbackThumbnailUrl: nil
                ))
            }
        }
        return matches
    }

    public static func extractPixivIllustId(from text: String) -> Int? {
        firstMatch(in: text, pattern: #"(?:illust_id=|pixiv\.net/(?:[a-z]{2}/)?artworks/)(\d+)"#).flatMap(Int.init)
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func stripHTMLTags(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeHTMLEntities(stripped).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

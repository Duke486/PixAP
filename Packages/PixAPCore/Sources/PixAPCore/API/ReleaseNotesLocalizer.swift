import Foundation

// MARK: - Multilingual Release Notes Resolver

// 用户决策：检查更新支持按客户端语言展示对应语言的更新日志；优先读取 Worker 内联的 `localized_bodies` 或 Release 附件 `release-notes.json`，
// 其次兼容解析 Release `body` 中的 Markdown 多语言分节，最终按语言回退链安全降级至默认正文，且不向服务端上传用户语言偏好。
public enum ReleaseNotesLocalizer {
    public static let assetFileName = "release-notes.json"
    public static let maxAssetBytes = 128 * 1024
    private static let repoPrefixLowercased = "/duke486/pixap/releases/download/"

    /// Normalizes common BCP-47 tags and localized section headings into PixAP's 5 canonical `acceptLanguage` keys.
    public static func normalizeLanguageKey(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Strip optional trailing parenthetical tag like "简体中文 (zh-CN)" or "English（en-US）".
        let baseHeading: String = {
            if let parenIdx = trimmed.firstIndex(where: { $0 == "(" || $0 == "（" }) {
                let prefix = trimmed[..<parenIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !prefix.isEmpty {
                    return prefix
                }
            }
            return trimmed
        }()

        for candidate in [trimmed, baseHeading] {
            let cleaned = candidate
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: "_", with: "-")
            switch cleaned {
            case "en", "en-us", "en-gb", "english":
                return AppLanguage.enUS.acceptLanguage
            case "zh", "zh-cn", "zh-hans", "zh-sg", "简体中文", "中文", "中文（简体）", "中文(简体)":
                return AppLanguage.zhCN.acceptLanguage
            case "zh-tw", "zh-hant", "zh-hk", "zh-mo", "繁體中文", "繁体中文", "中文（繁體）", "中文(繁體)":
                return AppLanguage.zhTW.acceptLanguage
            case "ja", "ja-jp", "jp", "japanese", "日本語", "日文":
                return AppLanguage.ja.acceptLanguage
            case "ko", "ko-kr", "kr", "korean", "한국어", "韩文", "韓文":
                return AppLanguage.ko.acceptLanguage
            default:
                continue
            }
        }
        return nil
    }

    public static func fallbackKeys(for language: AppLanguage) -> [String] {
        switch language {
        case .enUS:
            return [AppLanguage.enUS.acceptLanguage]
        case .zhCN:
            return [AppLanguage.zhCN.acceptLanguage, AppLanguage.zhTW.acceptLanguage, AppLanguage.enUS.acceptLanguage]
        case .zhTW:
            return [AppLanguage.zhTW.acceptLanguage, AppLanguage.zhCN.acceptLanguage, AppLanguage.enUS.acceptLanguage]
        case .ja:
            return [AppLanguage.ja.acceptLanguage, AppLanguage.enUS.acceptLanguage]
        case .ko:
            return [AppLanguage.ko.acceptLanguage, AppLanguage.enUS.acceptLanguage]
        }
    }

    /// Parses a `release-notes.json` payload (top-level map, or nested under `localized_bodies` / `notes`).
    public static func parseLocalizedJSON(_ data: Data) -> [String: String] {
        guard !data.isEmpty, data.count <= maxAssetBytes,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        if let nested = root["localized_bodies"] as? [String: Any] {
            let parsed = parseLocalizedJSONDictionary(nested)
            if !parsed.isEmpty { return parsed }
        }
        if let nested = root["notes"] as? [String: Any] {
            let parsed = parseLocalizedJSONDictionary(nested)
            if !parsed.isEmpty { return parsed }
        }
        return parseLocalizedJSONDictionary(root)
    }

    public static func parseLocalizedJSONDictionary(_ raw: [String: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in raw {
            guard let text = value as? String,
                  let normalizedKey = normalizeLanguageKey(key) else {
                continue
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result[normalizedKey] = trimmed
            }
        }
        return result
    }

    /// Extracts localized Markdown sections separated by top-level `#` or `##` language headings
    /// (e.g. `## English`, `## 简体中文`, `## 日本語`). Requires at least 2 distinct language sections
    /// so single-language release notes are never accidentally truncated.
    public static func extractLocalizedSections(fromMarkdown markdown: String) -> [String: String] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var sections: [(key: String, lines: [String])] = []
        var activeFence: Character?
        var currentKey: String?
        var currentLines: [String] = []

        func flushCurrent() {
            guard let key = currentKey else { return }
            sections.append((key: key, lines: currentLines))
            currentKey = nil
            currentLines.removeAll()
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if let fenceChar = detectFenceCharacter(trimmed) {
                if activeFence == nil {
                    activeFence = fenceChar
                } else if activeFence == fenceChar {
                    activeFence = nil
                }
                if currentKey != nil {
                    currentLines.append(rawLine)
                }
                continue
            }

            if activeFence == nil, let headingKey = parseLanguageSectionHeading(trimmed) {
                flushCurrent()
                currentKey = headingKey
                continue
            }

            if currentKey != nil {
                currentLines.append(rawLine)
            }
        }
        flushCurrent()

        var map: [String: String] = [:]
        for section in sections {
            let cleaned = trimSectionBody(section.lines)
            if !cleaned.isEmpty, map[section.key] == nil {
                map[section.key] = cleaned
            }
        }
        return map.count >= 2 ? map : [:]
    }

    /// Resolves the best release notes string for the requested `AppLanguage`.
    /// Merges Markdown multi-language sections from `fallbackBody` with explicit `localizedNotes`
    /// (explicit entries override same-language Markdown sections), so a bilingual Release body
    /// (`zh-CN` + `en-US`) can work standalone or be complemented by `release-notes.json`.
    public static func resolve(
        language: AppLanguage,
        localizedNotes: [String: String],
        fallbackBody: String
    ) -> String {
        var combined = extractLocalizedSections(fromMarkdown: fallbackBody)
        for (key, value) in normalizeLocalizedMap(localizedNotes) {
            combined[key] = value
        }

        if !combined.isEmpty {
            for key in fallbackKeys(for: language) {
                if let hit = combined[key], !hit.isEmpty {
                    return hit
                }
            }
            if let anyMatched = combined.values.first(where: { !$0.isEmpty }) {
                return anyMatched
            }
        }

        return fallbackBody.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Strictly validates a GitHub Release download URL pointing to `https://github.com/Duke486/PixAP/releases/download/...`.
    public static func sanitizeAssetDownloadURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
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
            return nil
        }
        let segments = components.path.split(separator: "/")
        if segments.contains("..") || segments.contains(".") {
            return nil
        }
        guard components.path.lowercased().hasPrefix(repoPrefixLowercased) else {
            return nil
        }
        return url
    }

    public static func releaseNotesAssetURL(fromGitHubReleaseJSON json: [String: Any]) -> URL? {
        guard let assets = json["assets"] as? [[String: Any]] else { return nil }
        for asset in assets {
            guard let name = asset["name"] as? String,
                  name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == assetFileName,
                  let url = sanitizeAssetDownloadURL(asset["browser_download_url"] as? String) else {
                continue
            }
            return url
        }
        return nil
    }

    public static func defaultAssetURL(forTag tag: String) -> URL? {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("..") else { return nil }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? trimmed
        return sanitizeAssetDownloadURL("https://github.com/Duke486/PixAP/releases/download/\(encoded)/\(assetFileName)")
    }

    public static func fetchLocalizedNotes(
        from url: URL,
        session: URLSession = .shared
    ) async -> [String: String] {
        guard sanitizeAssetDownloadURL(url.absoluteString) != nil else { return [:] }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  data.count <= maxAssetBytes else {
                return [:]
            }
            return parseLocalizedJSON(data)
        } catch {
            return [:]
        }
    }

    static func enrichFromGitHubPayload(
        _ info: ReleaseUpdateInfo,
        payloadData: Data,
        session: URLSession
    ) async -> ReleaseUpdateInfo {
        guard info.hasUpdate,
              info.localizedReleaseNotes.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              let assetURL = releaseNotesAssetURL(fromGitHubReleaseJSON: json) else {
            return info
        }
        let fetched = await fetchLocalizedNotes(from: assetURL, session: session)
        return info.mergingLocalizedReleaseNotes(fetched)
    }

    static func enrichFromDefaultAsset(
        _ info: ReleaseUpdateInfo,
        session: URLSession
    ) async -> ReleaseUpdateInfo {
        guard info.hasUpdate,
              info.localizedReleaseNotes.isEmpty,
              let assetURL = defaultAssetURL(forTag: info.tagName) else {
            return info
        }
        let fetched = await fetchLocalizedNotes(from: assetURL, session: session)
        return info.mergingLocalizedReleaseNotes(fetched)
    }

    /// Deterministic multi-language preview notes for Debug Menu simulation and DemoMode UI verification.
    public static func simulatedLocalizedNotes(tag: String) -> [String: String] {
        [
            AppLanguage.enUS.acceptLanguage: """
            ## Simulated Update Preview (\(tag))

            ### Formatting Sample
            - **Sample Item 1**: Placeholder text used to verify *emphasis*, **bold**, and `inline code` layout.
            - **Sample Item 2**: Not an actual release note — generated locally for debug UI inspection only.

            > Debug preview only. Real updates will display the official GitHub Release notes here.
            """,
            AppLanguage.zhCN.acceptLanguage: """
            ## 模拟更新预览（\(tag)）

            ### 排版测试示例
            - **示例条目一**：用于检查标题、列表、**加粗**与`行内代码`的排版效果。
            - **示例条目二**：此处仅为本地生成的调试占位文字，不代表实际版本的更新内容。

            > 仅供调试预览使用；实际检测到新版本时，此处会展示正式的发行说明。
            """,
            AppLanguage.zhTW.acceptLanguage: """
            ## 模擬更新預覽（\(tag)）

            ### 排版範例
            - **範例項目一**：用於確認標題、清單、**粗體**與`行內程式碼`的顯示效果。
            - **範例項目二**：此處僅為本地產生的測試佔位文字，並非實際版本更新紀錄。

            > 僅供除錯介面預覽使用；正式檢查到新版本時，這裡會顯示真實的發行說明。
            """,
            AppLanguage.ja.acceptLanguage: """
            ## テスト用アップデート表示（\(tag)）

            ### 表示サンプル
            - **サンプル項目 1**：見出し・箇条書き・**太字**・`インラインコード` の表示確認用テキストです。
            - **サンプル項目 2**：実際の変更内容ではなく、デバッグ表示専用のダミー文言です。

            > これは UI 確認用のダミー表示です。実際の更新時には公式リリースノートが表示されます。
            """,
            AppLanguage.ko.acceptLanguage: """
            ## 모의 업데이트 미리보기 (\(tag))

            ### 서식 테스트 예시
            - **예시 항목 1**: 제목, 목록, **굵게**, `인라인 코드` 표시를 확인하기 위한 테스트 문구입니다.
            - **예시 항목 2**: 실제 변경 사항이 아닌 디버그 미리보기 전용 임시 텍스트입니다.

            > 디버그 화면 확인용 예시입니다. 실제 업데이트 시 공식 릴리스 노트가 표시됩니다.
            """,
        ]
    }

    private static func normalizeLocalizedMap(_ raw: [String: String]) -> [String: String] {
        guard !raw.isEmpty else { return [:] }
        var normalized: [String: String] = [:]
        for (key, value) in raw {
            guard let canonical = normalizeLanguageKey(key) else { continue }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                normalized[canonical] = trimmed
            }
        }
        return normalized
    }

    private static func detectFenceCharacter(_ trimmed: String) -> Character? {
        if trimmed.hasPrefix("```") { return "`" }
        if trimmed.hasPrefix("~~~") { return "~" }
        return nil
    }

    private static func parseLanguageSectionHeading(_ trimmed: String) -> String? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard hashes == 1 || hashes == 2 else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizeLanguageKey(title)
    }

    private static func trimSectionBody(_ rawLines: [String]) -> String {
        var lines = rawLines
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        while let last = lines.last {
            let trimmed = last.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || isHorizontalRule(trimmed) {
                lines.removeLast()
            } else {
                break
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" }
            || stripped.allSatisfy { $0 == "*" }
            || stripped.allSatisfy { $0 == "_" }
    }
}

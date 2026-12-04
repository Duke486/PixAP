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
    public static let latestReleaseWebURL = "https://github.com/Duke486/PixAP/releases/latest"

    public static func check(currentVersion: String) async throws -> ReleaseUpdateInfo {
        var req = URLRequest(url: latestReleaseAPI, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid GitHub release HTTP status")
        }
        return try parseReleasePayload(data, currentVersion: currentVersion)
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

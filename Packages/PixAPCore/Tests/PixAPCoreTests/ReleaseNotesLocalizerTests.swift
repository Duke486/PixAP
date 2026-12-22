import Foundation
import XCTest
@testable import PixAPCore

final class ReleaseNotesLocalizerTests: XCTestCase {
    func testNormalizeLanguageKeysAndFallbackOrder() {
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("en"), "en-US")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("en_US"), "en-US")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("English (en-US)"), "en-US")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("zh_Hans"), "zh-CN")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("简体中文"), "zh-CN")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("zh-Hant"), "zh-TW")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("繁體中文（zh-TW）"), "zh-TW")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("ja_JP"), "ja")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("日本語"), "ja")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("ko_KR"), "ko")
        XCTAssertEqual(ReleaseNotesLocalizer.normalizeLanguageKey("한국어"), "ko")
        XCTAssertNil(ReleaseNotesLocalizer.normalizeLanguageKey("fr-FR"))
        XCTAssertNil(ReleaseNotesLocalizer.normalizeLanguageKey("What's New"))
    }

    func testWorkerInlineLocalizedBodiesAndFallbackChain() throws {
        let payload = """
        {
          "tag_name": "v2.6.0",
          "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.6.0",
          "body": "Default fallback notes",
          "published_at": "2026-12-11T01:00:00Z",
          "localized_bodies": {
            "en": "## What's New\\n- English item",
            "zh_CN": "## 更新内容\\n- 简体中文条目",
            "ja": "## 新機能\\n- 日本語項目"
          }
        }
        """

        let info = try UpdateClient.parseReleasePayload(Data(payload.utf8), currentVersion: "2.5.0")
        XCTAssertTrue(info.hasUpdate)
        XCTAssertEqual(info.resolvedReleaseNotes(for: .enUS), "## What's New\n- English item")
        XCTAssertEqual(info.resolvedReleaseNotes(for: .zhCN), "## 更新内容\n- 简体中文条目")
        // zhTW falls back to zhCN before enUS when zh-TW is omitted.
        XCTAssertEqual(info.resolvedReleaseNotes(for: .zhTW), "## 更新内容\n- 简体中文条目")
        XCTAssertEqual(info.resolvedReleaseNotes(for: .ja), "## 新機能\n- 日本語項目")
        // ko falls back to enUS when ko is omitted.
        XCTAssertEqual(info.resolvedReleaseNotes(for: .ko), "## What's New\n- English item")

        // Nested {"notes": {...}} schema is also supported.
        let nestedJSON = Data(#"{"notes":{"zh-TW":"繁中說明","ko":"한국어 안내"}}"#.utf8)
        let parsedNested = ReleaseNotesLocalizer.parseLocalizedJSON(nestedJSON)
        XCTAssertEqual(parsedNested["zh-TW"], "繁中說明")
        XCTAssertEqual(parsedNested["ko"], "한국어 안내")

        // Legacy encoded ReleaseUpdateInfo without `localizedReleaseNotes` decodes cleanly.
        let legacyEncoded = Data("""
        {
          "tagName": "v2.5.0",
          "version": "2.5.0",
          "htmlURL": "https://github.com/Duke486/PixAP/releases/tag/v2.5.0",
          "releaseNotes": "Legacy body",
          "hasUpdate": true
        }
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(ReleaseUpdateInfo.self, from: legacyEncoded)
        XCTAssertTrue(decodedLegacy.localizedReleaseNotes.isEmpty)
        XCTAssertEqual(decodedLegacy.resolvedReleaseNotes(for: .zhCN), "Legacy body")
    }

    func testMarkdownMultilingualSectionsAndSingleLanguageGuardrail() {
        let multiLangMarkdown = """
        ## English
        - Improved update dialog.

        ```bash
        # 日本語
        echo "not a heading"
        ```

        ---

        ## 简体中文
        - 优化检查更新弹窗。

        ---

        ## 日本語
        - アップデート画面を改善しました。
        """

        let sections = ReleaseNotesLocalizer.extractLocalizedSections(fromMarkdown: multiLangMarkdown)
        XCTAssertEqual(sections.count, 3)
        XCTAssertTrue(sections["en-US"]?.contains("Improved update dialog.") == true)
        XCTAssertTrue(sections["en-US"]?.contains("# 日本語") == true)
        XCTAssertEqual(sections["zh-CN"], "- 优化检查更新弹窗。")
        XCTAssertEqual(sections["ja"], "- アップデート画面を改善しました。")

        let info = ReleaseUpdateInfo(
            tagName: "v2.6.0",
            version: "2.6.0",
            htmlURL: UpdateClient.latestReleaseWebURL,
            releaseNotes: multiLangMarkdown,
            hasUpdate: true
        )
        XCTAssertEqual(info.resolvedReleaseNotes(for: .zhCN), "- 优化检查更新弹窗。")
        XCTAssertEqual(info.resolvedReleaseNotes(for: .zhTW), "- 优化检查更新弹窗。")
        XCTAssertEqual(info.resolvedReleaseNotes(for: .ja), "- アップデート画面を改善しました。")
        XCTAssertTrue(info.resolvedReleaseNotes(for: .ko).contains("Improved update dialog."))

        // Single-language document with only one language heading must NOT be truncated.
        let singleLang = """
        ## Overview
        General release summary.

        ## English
        Only one language heading exists here.
        """
        XCTAssertTrue(ReleaseNotesLocalizer.extractLocalizedSections(fromMarkdown: singleLang).isEmpty)
        XCTAssertEqual(
            ReleaseNotesLocalizer.resolve(language: .zhCN, localizedNotes: [:], fallbackBody: singleLang),
            singleLang.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    func testAssetURLSanitization() {
        XCTAssertNotNil(
            ReleaseNotesLocalizer.sanitizeAssetDownloadURL(
                "https://github.com/Duke486/PixAP/releases/download/v2.6.0/release-notes.json"
            )
        )
        XCTAssertNil(
            ReleaseNotesLocalizer.sanitizeAssetDownloadURL(
                "http://github.com/Duke486/PixAP/releases/download/v2.6.0/release-notes.json"
            )
        )
        XCTAssertNil(
            ReleaseNotesLocalizer.sanitizeAssetDownloadURL(
                "https://evil.example.com/Duke486/PixAP/releases/download/v2.6.0/release-notes.json"
            )
        )
        XCTAssertNil(
            ReleaseNotesLocalizer.sanitizeAssetDownloadURL(
                "https://github.com/Duke486/PixAP/releases/download/../evil/release-notes.json"
            )
        )
        XCTAssertNil(
            ReleaseNotesLocalizer.sanitizeAssetDownloadURL(
                "https://github.com/other/repo/releases/download/v1.0.0/release-notes.json"
            )
        )
    }

    func testGitHubAPIAndAtomLocalizedAssetEnrichment() async throws {
        final class MockLocalizedUpdateProtocol: URLProtocol {
            nonisolated(unsafe) static var requestedURLs: [String] = []
            nonisolated(unsafe) static var mode: String = "api_with_asset"

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let url = request.url!
                Self.requestedURLs.append(url.absoluteString)

                func respond(status: Int, contentType: String, body: String) {
                    let resp = HTTPURLResponse(
                        url: url,
                        statusCode: status,
                        httpVersion: nil,
                        headerFields: ["Content-Type": contentType]
                    )!
                    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: Data(body.utf8))
                    client?.urlProtocolDidFinishLoading(self)
                }

                if url.absoluteString == UpdateClient.latestReleaseAPI.absoluteString {
                    if Self.mode == "atom_fallback" || Self.mode == "atom_html_sections" {
                        respond(status: 403, contentType: "application/json", body: #"{"message":"rate limit"}"#)
                        return
                    }
                    respond(
                        status: 200,
                        contentType: "application/json",
                        body: """
                        {
                          "tag_name": "v2.6.0",
                          "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.6.0",
                          "body": "Fallback English Body",
                          "assets": [
                            {
                              "name": "PixAP-iOS.ipa",
                              "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.6.0/PixAP-iOS.ipa"
                            },
                            {
                              "name": "release-notes.json",
                              "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.6.0/release-notes.json"
                            }
                          ]
                        }
                        """
                    )
                    return
                }

                if url.absoluteString == UpdateClient.releasesAtomURL.absoluteString {
                    let htmlContent = Self.mode == "atom_html_sections"
                        ? "&lt;h2&gt;English&lt;/h2&gt;&lt;p&gt;Atom EN&lt;/p&gt;&lt;h2&gt;简体中文&lt;/h2&gt;&lt;p&gt;Atom 简中&lt;/p&gt;"
                        : "&lt;p&gt;Atom plain body&lt;/p&gt;"
                    respond(
                        status: 200,
                        contentType: "application/atom+xml",
                        body: """
                        <?xml version="1.0" encoding="UTF-8"?>
                        <feed xmlns="http://www.w3.org/2005/Atom">
                          <entry>
                            <id>tag:github.com,2008:Repository/12345/v2.6.0</id>
                            <updated>2026-12-11T01:00:00Z</updated>
                            <link rel="alternate" type="text/html" href="https://github.com/Duke486/PixAP/releases/tag/v2.6.0"/>
                            <title>v2.6.0</title>
                            <content type="html">\(htmlContent)</content>
                          </entry>
                        </feed>
                        """
                    )
                    return
                }

                if url.absoluteString == "https://github.com/Duke486/PixAP/releases/download/v2.6.0/release-notes.json" {
                    if Self.mode == "atom_html_sections" {
                        respond(status: 404, contentType: "text/plain", body: "Not Found")
                        return
                    }
                    respond(
                        status: 200,
                        contentType: "application/json",
                        body: #"{"en-US":"Asset EN","zh-CN":"附件简中","zh-TW":"附件繁中","ja":"アセット日本語","ko":"에셋 한국어"}"#
                    )
                    return
                }

                respond(status: 404, contentType: "text/plain", body: "Not Found")
            }

            override func stopLoading() {}
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockLocalizedUpdateProtocol.self]
        let session = URLSession(configuration: config)

        // 1) GitHub API with update available -> fetches release-notes.json asset.
        MockLocalizedUpdateProtocol.requestedURLs = []
        MockLocalizedUpdateProtocol.mode = "api_with_asset"
        let apiOutcome = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.5.0",
            allowAnonymousCounting: false,
            platform: .ios,
            session: session
        )
        XCTAssertEqual(apiOutcome.info.resolvedReleaseNotes(for: .zhCN), "附件简中")
        XCTAssertEqual(apiOutcome.info.resolvedReleaseNotes(for: .zhTW), "附件繁中")
        XCTAssertEqual(apiOutcome.info.resolvedReleaseNotes(for: .ja), "アセット日本語")
        XCTAssertEqual(apiOutcome.info.resolvedReleaseNotes(for: .ko), "에셋 한국어")
        XCTAssertEqual(apiOutcome.info.resolvedReleaseNotes(for: .enUS), "Asset EN")
        XCTAssertEqual(MockLocalizedUpdateProtocol.requestedURLs.count, 2)

        // 2) GitHub API when already up-to-date -> skips extra release-notes.json request.
        MockLocalizedUpdateProtocol.requestedURLs = []
        let upToDateOutcome = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.6.0",
            allowAnonymousCounting: false,
            platform: .ios,
            session: session
        )
        XCTAssertFalse(upToDateOutcome.info.hasUpdate)
        XCTAssertEqual(MockLocalizedUpdateProtocol.requestedURLs, [UpdateClient.latestReleaseAPI.absoluteString])

        // 3) Atom fallback with plain body -> probes release-notes.json asset and enriches.
        MockLocalizedUpdateProtocol.requestedURLs = []
        MockLocalizedUpdateProtocol.mode = "atom_fallback"
        let atomOutcome = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.5.0",
            allowAnonymousCounting: false,
            platform: .ios,
            session: session
        )
        XCTAssertEqual(atomOutcome.info.resolvedReleaseNotes(for: .zhCN), "附件简中")
        XCTAssertEqual(MockLocalizedUpdateProtocol.requestedURLs, [
            UpdateClient.latestReleaseAPI.absoluteString,
            UpdateClient.releasesAtomURL.absoluteString,
            "https://github.com/Duke486/PixAP/releases/download/v2.6.0/release-notes.json",
        ])

        // 4) Atom fallback whose HTML has bilingual headings and no release-notes.json (404) -> cleanly resolves bilingual HTML sections.
        MockLocalizedUpdateProtocol.requestedURLs = []
        MockLocalizedUpdateProtocol.mode = "atom_html_sections"
        let atomSectionOutcome = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.5.0",
            allowAnonymousCounting: false,
            session: session
        )
        XCTAssertEqual(atomSectionOutcome.info.resolvedReleaseNotes(for: .zhCN), "Atom 简中")
        XCTAssertEqual(atomSectionOutcome.info.resolvedReleaseNotes(for: .enUS), "Atom EN")
        XCTAssertEqual(atomSectionOutcome.info.resolvedReleaseNotes(for: .ja), "Atom EN")
        XCTAssertEqual(MockLocalizedUpdateProtocol.requestedURLs, [
            UpdateClient.latestReleaseAPI.absoluteString,
            UpdateClient.releasesAtomURL.absoluteString,
            "https://github.com/Duke486/PixAP/releases/download/v2.6.0/release-notes.json",
        ])

        // 5) Bilingual body (zh-CN + en-US) combined with partial localized_bodies (ja only) merges seamlessly.
        let bilingualBody = "## 简体中文\n- 简中更新\n\n## English\n- English update"
        let mergedInfo = ReleaseUpdateInfo(
            tagName: "v2.6.0",
            version: "2.6.0",
            htmlURL: UpdateClient.latestReleaseWebURL,
            releaseNotes: bilingualBody,
            localizedReleaseNotes: ["ja": "- 日本語アップデート"],
            hasUpdate: true
        )
        XCTAssertEqual(mergedInfo.resolvedReleaseNotes(for: .zhCN), "- 简中更新")
        XCTAssertEqual(mergedInfo.resolvedReleaseNotes(for: .enUS), "- English update")
        XCTAssertEqual(mergedInfo.resolvedReleaseNotes(for: .ja), "- 日本語アップデート")
        XCTAssertEqual(mergedInfo.resolvedReleaseNotes(for: .ko), "- English update")
        XCTAssertEqual(mergedInfo.resolvedReleaseNotes(for: .zhTW), "- 简中更新")
    }

    func testSimulatedReleaseSupportsInstantLanguageSwitching() {
        let simulated = UpdateClient.simulatedRelease(currentVersion: "2.5.0", language: .zhCN)
        XCTAssertTrue(simulated.resolvedReleaseNotes(for: .zhCN).contains("模拟更新预览"))
        XCTAssertTrue(simulated.resolvedReleaseNotes(for: .zhTW).contains("模擬更新預覽"))
        XCTAssertTrue(simulated.resolvedReleaseNotes(for: .enUS).contains("Simulated Update Preview"))
        XCTAssertTrue(simulated.resolvedReleaseNotes(for: .ja).contains("テスト用アップデート表示"))
        XCTAssertTrue(simulated.resolvedReleaseNotes(for: .ko).contains("모의 업데이트 미리보기"))

        let historyBelowLatest = simulated.recentHistoryReleases(excludingLatest: true, limit: 5)
        XCTAssertEqual(historyBelowLatest.count, 5)
        XCTAssertFalse(historyBelowLatest.contains(where: { $0.tagName == simulated.tagName }))
        XCTAssertFalse(historyBelowLatest[0].resolvedReleaseNotes(for: .ja).isEmpty)
        XCTAssertFalse(historyBelowLatest[0].resolvedReleaseNotes(for: .ko).isEmpty)

        let aboutChangelog = simulated.recentHistoryReleases(excludingLatest: false, limit: 5)
        XCTAssertEqual(aboutChangelog.count, 5)
        XCTAssertEqual(aboutChangelog.first?.tagName, simulated.tagName)
    }

    func testRecentReleasesParsingAndMultiChannelFetch() async throws {
        // 1) Worker payload containing `recent_releases` (latest + 5 prior stable versions)
        let workerPayload = """
        {
          "tag_name": "v2.7.0",
          "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.7.0",
          "body": "Latest body",
          "localized_bodies": {"zh-CN": "最新简中", "en-US": "Latest EN"},
          "recent_releases": [
            {"tag_name": "v2.7.0", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.7.0", "body": "Latest body", "localized_bodies": {"zh-CN": "最新简中", "en-US": "Latest EN"}},
            {"tag_name": "v2.6.0-beta.1", "prerelease": true, "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.6.0-beta.1", "body": "Beta"},
            {"tag_name": "v2.6.0", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.6.0", "body": "## 简体中文\\n- 2.6简中\\n\\n## English\\n- 2.6 EN"},
            {"tag_name": "v2.5.0", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.5.0", "body": "2.5 body"},
            {"tag_name": "v2.4.0", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.0", "body": "2.4 body"},
            {"tag_name": "v2.3.0", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.3.0", "body": "2.3 body"},
            {"tag_name": "v2.2.0", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.2.0", "body": "2.2 body"}
          ]
        }
        """
        let parsed = try UpdateClient.parseReleasePayload(Data(workerPayload.utf8), currentVersion: "2.5.0")
        XCTAssertEqual(parsed.recentReleases.map(\.tagName), ["v2.7.0", "v2.6.0", "v2.5.0", "v2.4.0", "v2.3.0", "v2.2.0"])
        let belowLatest = parsed.recentHistoryReleases(excludingLatest: true, limit: 5)
        XCTAssertEqual(belowLatest.map(\.tagName), ["v2.6.0", "v2.5.0", "v2.4.0", "v2.3.0", "v2.2.0"])
        XCTAssertEqual(belowLatest[0].resolvedReleaseNotes(for: .zhCN), "- 2.6简中")
        XCTAssertEqual(belowLatest[0].resolvedReleaseNotes(for: .enUS), "- 2.6 EN")

        // 2) `fetchRecentReleases` falls back cleanly from GitHub Releases list API to Atom and never appends `?f=`
        final class MockRecentReleasesProtocol: URLProtocol {
            nonisolated(unsafe) static var requestedURLs: [String] = []
            nonisolated(unsafe) static var failAPI = false

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let url = request.url!
                Self.requestedURLs.append(url.absoluteString)
                func respond(_ status: Int, _ contentType: String, _ body: String) {
                    let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": contentType])!
                    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: Data(body.utf8))
                    client?.urlProtocolDidFinishLoading(self)
                }

                if url.absoluteString == ReleaseNotesLocalizer.releasesListAPI.absoluteString {
                    if Self.failAPI {
                        respond(403, "application/json", #"{"message":"rate limited"}"#)
                        return
                    }
                    respond(200, "application/json", """
                    [
                      {"tag_name": "v2.7.0", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.7.0", "body": "2.7", "assets": [{"name": "release-notes.json", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.7.0/release-notes.json"}]},
                      {"tag_name": "v2.6.9-rc.1", "prerelease": true, "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.6.9-rc.1", "body": "RC"},
                      {"tag_name": "v2.6.0", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.6.0", "body": "## 简体中文\\n- 旧版简中\\n\\n## English\\n- Old EN", "assets": []}
                    ]
                    """)
                    return
                }
                if url.absoluteString == "https://github.com/Duke486/PixAP/releases/download/v2.7.0/release-notes.json" {
                    respond(200, "application/json", #"{"zh-CN":"2.7 附件简中","en-US":"2.7 Asset EN"}"#)
                    return
                }
                if url.absoluteString == UpdateClient.releasesAtomURL.absoluteString {
                    respond(200, "application/atom+xml", """
                    <?xml version="1.0" encoding="UTF-8"?>
                    <feed xmlns="http://www.w3.org/2005/Atom">
                      <entry>
                        <id>tag:github.com,2008:Repository/1/v2.7.0</id>
                        <updated>2026-12-11T01:00:00Z</updated>
                        <link rel="alternate" href="https://github.com/Duke486/PixAP/releases/tag/v2.7.0"/>
                        <title>v2.7.0</title>
                        <content type="html">&lt;p&gt;Atom 2.7&lt;/p&gt;</content>
                      </entry>
                      <entry>
                        <id>tag:github.com,2008:Repository/1/v2.6.0</id>
                        <updated>2026-12-01T01:00:00Z</updated>
                        <link rel="alternate" href="https://github.com/Duke486/PixAP/releases/tag/v2.6.0"/>
                        <title>v2.6.0</title>
                        <content type="html">&lt;p&gt;Atom 2.6&lt;/p&gt;</content>
                      </entry>
                    </feed>
                    """)
                    return
                }
                respond(404, "text/plain", "Not Found")
            }

            override func stopLoading() {}
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockRecentReleasesProtocol.self]
        let session = URLSession(configuration: config)

        MockRecentReleasesProtocol.requestedURLs = []
        MockRecentReleasesProtocol.failAPI = false
        let fromAPI = try await ReleaseNotesLocalizer.fetchRecentReleases(
            allowAnonymousEndpoint: false,
            limit: 5,
            session: session
        )
        XCTAssertEqual(fromAPI.map(\.tagName), ["v2.7.0", "v2.6.0"])
        XCTAssertEqual(fromAPI[0].resolvedReleaseNotes(for: .zhCN), "2.7 附件简中")
        XCTAssertEqual(fromAPI[1].resolvedReleaseNotes(for: .zhCN), "- 旧版简中")

        MockRecentReleasesProtocol.requestedURLs = []
        MockRecentReleasesProtocol.failAPI = true
        let fromAtom = try await ReleaseNotesLocalizer.fetchRecentReleases(
            allowAnonymousEndpoint: false,
            limit: 5,
            session: session
        )
        XCTAssertEqual(fromAtom.map(\.tagName), ["v2.7.0", "v2.6.0"])
        XCTAssertEqual(fromAtom[0].resolvedReleaseNotes(for: .zhCN), "2.7 附件简中")
        XCTAssertEqual(fromAtom[1].resolvedReleaseNotes(for: .enUS), "Atom 2.6")
    }

    func testSimulatedReleasePrefersFetchedLatestAndFallsBackToPlaceholder() {
        let publishDate = Date(timeIntervalSince1970: 1_765_000_000)
        let recent = [
            ReleaseHistoryEntry(
                tagName: "v2.5.1",
                version: "2.5.1",
                htmlURL: "https://github.com/Duke486/PixAP/releases/tag/v2.5.1",
                releaseNotes: "Real notes 2.5.1",
                localizedReleaseNotes: ["zh-CN": "真实 2.5.1 简中", "en-US": "Real 2.5.1 EN"],
                publishedAt: publishDate
            ),
            ReleaseHistoryEntry(
                tagName: "v2.5.0",
                version: "2.5.0",
                htmlURL: "https://github.com/Duke486/PixAP/releases/tag/v2.5.0",
                releaseNotes: "Real notes 2.5.0",
                localizedReleaseNotes: ["zh-CN": "真实 2.5.0 简中", "en-US": "Real 2.5.0 EN"],
                publishedAt: publishDate.addingTimeInterval(-86_400 * 7)
            ),
        ]
        let fetchedLatest = ReleaseUpdateInfo(
            tagName: "v2.5.1",
            version: "2.5.1",
            htmlURL: "https://github.com/Duke486/PixAP/releases/tag/v2.5.1",
            releaseNotes: "Real notes 2.5.1",
            localizedReleaseNotes: ["zh-CN": "真实 2.5.1 简中", "en-US": "Real 2.5.1 EN"],
            recentReleases: recent,
            publishedAt: publishDate,
            hasUpdate: false
        )

        // When current latest release is available, pretend it is a new update preserving real metadata & notes.
        let simulatedFromLatest = UpdateClient.simulatedRelease(
            fromLatest: fetchedLatest,
            currentVersion: "2.5.1",
            language: .zhCN
        )
        XCTAssertTrue(simulatedFromLatest.hasUpdate)
        XCTAssertEqual(simulatedFromLatest.tagName, "v2.5.1")
        XCTAssertEqual(simulatedFromLatest.version, "2.5.1")
        XCTAssertEqual(simulatedFromLatest.htmlURL, "https://github.com/Duke486/PixAP/releases/tag/v2.5.1")
        XCTAssertEqual(simulatedFromLatest.publishedAt, publishDate)
        XCTAssertEqual(simulatedFromLatest.resolvedReleaseNotes(for: .zhCN), "真实 2.5.1 简中")
        XCTAssertEqual(simulatedFromLatest.resolvedReleaseNotes(for: .enUS), "Real 2.5.1 EN")
        XCTAssertEqual(simulatedFromLatest.recentHistoryReleases(excludingLatest: true, limit: 5).map(\.tagName), ["v2.5.0"])

        // When latest release cannot be fetched, fall back to deterministic local placeholder release notes.
        let fallbackSimulated = UpdateClient.simulatedRelease(
            fromLatest: nil,
            currentVersion: "2.5.1",
            language: .zhCN,
            publishedAt: publishDate
        )
        XCTAssertTrue(fallbackSimulated.hasUpdate)
        XCTAssertEqual(fallbackSimulated.tagName, "v2.6.0")
        XCTAssertEqual(fallbackSimulated.version, "2.6.0")
        XCTAssertTrue(fallbackSimulated.resolvedReleaseNotes(for: .zhCN).contains("模拟更新预览"))
        XCTAssertTrue(fallbackSimulated.resolvedReleaseNotes(for: .enUS).contains("Simulated Update Preview"))
    }

    func testDegradedEmptyNotesEnrichmentAndBackfillMerge() async throws {
        final class MockDegradedWorkerProtocol: URLProtocol {
            nonisolated(unsafe) static var requestedURLs: [String] = []
            nonisolated(unsafe) static var assetReturns404 = false

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let url = request.url!
                Self.requestedURLs.append(url.absoluteString)

                func respond(status: Int, contentType: String, body: String, headers: [String: String] = [:]) {
                    var allHeaders = headers
                    allHeaders["Content-Type"] = contentType
                    let resp = HTTPURLResponse(
                        url: url,
                        statusCode: status,
                        httpVersion: nil,
                        headerFields: allHeaders
                    )!
                    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: Data(body.utf8))
                    client?.urlProtocolDidFinishLoading(self)
                }

                if url.host == "update.test.invalid" {
                    respond(
                        status: 200,
                        contentType: "application/json",
                        body: """
                        {
                          "tag_name": "v2.9.0",
                          "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.9.0",
                          "body": ""
                        }
                        """,
                        headers: ["ETag": "\"degraded-empty-etag\""]
                    )
                    return
                }

                if url.absoluteString == "https://github.com/Duke486/PixAP/releases/download/v2.9.0/release-notes.json" {
                    if Self.assetReturns404 {
                        respond(status: 404, contentType: "text/plain", body: "Not Found")
                    } else {
                        respond(
                            status: 200,
                            contentType: "application/json",
                            body: #"{"zh-CN":"补拉成功的简中日志","en-US":"Enriched English notes"}"#
                        )
                    }
                    return
                }

                respond(status: 404, contentType: "text/plain", body: "Not Found")
            }

            override func stopLoading() {}
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockDegradedWorkerProtocol.self]
        let session = URLSession(configuration: config)
        let endpoint = URL(string: "https://update.test.invalid/latest.json")!

        // 1) Degraded anonymous payload with empty body & no localized_bodies triggers release-notes.json fallback.
        MockDegradedWorkerProtocol.requestedURLs = []
        MockDegradedWorkerProtocol.assetReturns404 = false
        let outcome = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.4.0",
            allowAnonymousCounting: true,
            anonymousEndpointOverride: endpoint,
            session: session
        )
        XCTAssertTrue(outcome.countedViaAnonymousEndpoint)
        XCTAssertTrue(outcome.info.hasUsableReleaseNotes)
        XCTAssertEqual(outcome.info.resolvedReleaseNotes(for: .zhCN), "补拉成功的简中日志")
        XCTAssertEqual(outcome.info.resolvedReleaseNotes(for: .enUS), "Enriched English notes")
        XCTAssertEqual(MockDegradedWorkerProtocol.requestedURLs, [
            "https://update.test.invalid/latest.json",
            "https://github.com/Duke486/PixAP/releases/download/v2.9.0/release-notes.json",
        ])

        // 2) mergingNotes(from:) backfills empty release notes, localized notes, and publish date for matching tag only.
        let degraded = ReleaseUpdateInfo(
            tagName: "v2.9.0",
            version: "2.9.0",
            htmlURL: "https://github.com/Duke486/PixAP/releases/tag/v2.9.0",
            releaseNotes: "",
            localizedReleaseNotes: [:],
            publishedAt: nil,
            hasUpdate: true
        )
        XCTAssertFalse(degraded.hasUsableReleaseNotes)

        let publishDate = Date(timeIntervalSince1970: 1_797_182_000)
        let richerEntry = ReleaseHistoryEntry(
            tagName: "v2.9.0",
            version: "2.9.0",
            htmlURL: "https://github.com/Duke486/PixAP/releases/tag/v2.9.0",
            releaseNotes: "Full body",
            localizedReleaseNotes: ["zh-CN": "回填简中日志", "en-US": "Backfilled EN"],
            publishedAt: publishDate
        )
        let backfilled = degraded.mergingNotes(from: richerEntry)
        XCTAssertTrue(backfilled.hasUsableReleaseNotes)
        XCTAssertEqual(backfilled.resolvedReleaseNotes(for: .zhCN), "回填简中日志")
        XCTAssertEqual(backfilled.resolvedReleaseNotes(for: .enUS), "Backfilled EN")
        XCTAssertEqual(backfilled.publishedAt, publishDate)

        // Mismatched tag must not overwrite.
        let otherTagEntry = ReleaseHistoryEntry(
            tagName: "v2.8.0",
            version: "2.8.0",
            htmlURL: "https://github.com/Duke486/PixAP/releases/tag/v2.8.0",
            releaseNotes: "Other body",
            localizedReleaseNotes: ["zh-CN": "其他版本"]
        )
        XCTAssertEqual(degraded.mergingNotes(from: otherTagEntry), degraded)
    }

    func testFetchRecentReleasesSkipsDegradedEmptyWorkerNotesAndFallsBackToGitHubAPI() async throws {
        final class MockDegradedRecentProtocol: URLProtocol {
            nonisolated(unsafe) static var requestedURLs: [String] = []
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let url = request.url!
                Self.requestedURLs.append(url.absoluteString)
                func respond(_ status: Int, _ ct: String, _ body: String) {
                    let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": ct])!
                    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: Data(body.utf8))
                    client?.urlProtocolDidFinishLoading(self)
                }
                if url.host == "update.test.invalid" {
                    respond(200, "application/json", """
                    {
                      "tag_name": "v2.9.1",
                      "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.9.1",
                      "body": "",
                      "recent_releases": [
                        {"tag_name": "v2.9.1", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.9.1", "body": ""}
                      ]
                    }
                    """)
                    return
                }
                if url.absoluteString == ReleaseNotesLocalizer.releasesListAPI.absoluteString {
                    respond(200, "application/json", """
                    [
                      {"tag_name": "v2.9.1", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.9.1", "body": "## 简体中文\\n- 真实回退日志\\n\\n## English\\n- Real fallback notes", "assets": []}
                    ]
                    """)
                    return
                }
                respond(404, "text/plain", "Not Found")
            }

            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockDegradedRecentProtocol.self]
        let session = URLSession(configuration: cfg)
        MockDegradedRecentProtocol.requestedURLs = []

        let endpoint = try XCTUnwrap(URL(string: "https://update.test.invalid/latest.json"))
        let entries = try await ReleaseNotesLocalizer.fetchRecentReleases(
            allowAnonymousEndpoint: true,
            anonymousEndpointOverride: endpoint,
            limit: 5,
            session: session
        )
        XCTAssertEqual(entries.count, 1)
        XCTAssertTrue(entries[0].hasUsableReleaseNotes)
        XCTAssertEqual(entries[0].resolvedReleaseNotes(for: .zhCN), "- 真实回退日志")
        XCTAssertEqual(MockDegradedRecentProtocol.requestedURLs.count, 2)
    }

    func testPlatformReleaseNotesJSONOverridesAndOldClientCompatibility() throws {
        let jsonStr = """
        {
          "zh-CN": "共享简中日志",
          "en-US": "Shared English notes",
          "ja": "共有日本語ノート",
          "platforms": {
            "ios": {
              "zh-CN": "移动端专属简中日志"
            },
            "macos": {
              "zh-CN": "Mac 专属简中日志",
              "en-US": "Mac-specific English notes"
            }
          }
        }
        """
        let data = Data(jsonStr.utf8)

        // Old <= v2.4.3 client path (`parseLocalizedJSONDictionary`) safely ignores non-String "platforms" object.
        let rootObj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let oldClientMap = ReleaseNotesLocalizer.parseLocalizedJSONDictionary(rootObj)
        XCTAssertEqual(oldClientMap["zh-CN"], "共享简中日志")
        XCTAssertEqual(oldClientMap["en-US"], "Shared English notes")
        XCTAssertEqual(oldClientMap["ja"], "共有日本語ノート")

        // New client partial override merges cleanly over shared notes for `.ios`.
        let iosParsed = UpdateClient.parsePlatformReleaseNotesJSON(data, for: .ios)
        XCTAssertTrue(iosParsed.hasPlatformSpecific)
        XCTAssertEqual(iosParsed.notes["zh-CN"], "移动端专属简中日志")
        XCTAssertEqual(iosParsed.notes["en-US"], "Shared English notes")
        XCTAssertEqual(iosParsed.notes["ja"], "共有日本語ノート")

        // New client partial override merges cleanly over shared notes for `.macos`.
        let macParsed = ReleaseNotesLocalizer.parsePlatformReleaseNotesJSON(data, for: .macos)
        XCTAssertTrue(macParsed.hasPlatformSpecific)
        XCTAssertEqual(macParsed.notes["zh-CN"], "Mac 专属简中日志")
        XCTAssertEqual(macParsed.notes["en-US"], "Mac-specific English notes")
        XCTAssertEqual(macParsed.notes["ja"], "共有日本語ノート")

        // Unified `release-notes.json` without `"platforms"` remains default (`hasPlatformSpecific == false`).
        let sharedOnly = Data(#"{"zh-CN":"统一简中","en-US":"Unified EN"}"#.utf8)
        let unifiedParsed = ReleaseNotesLocalizer.parsePlatformReleaseNotesJSON(sharedOnly, for: .ios)
        XCTAssertFalse(unifiedParsed.hasPlatformSpecific)
        XCTAssertEqual(unifiedParsed.notes["zh-CN"], "统一简中")
        XCTAssertEqual(unifiedParsed.notes["en-US"], "Unified EN")
    }

    func testDedicatedPlatformReleaseNotesAssetEnrichmentWithoutExtra404Probes() async throws {
        final class MockDedicatedNotesProtocol: URLProtocol {
            nonisolated(unsafe) static var requestedURLs: [String] = []
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let url = request.url!
                Self.requestedURLs.append(url.absoluteString)
                func respond(_ status: Int, _ body: String) {
                    let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: Data(body.utf8))
                    client?.urlProtocolDidFinishLoading(self)
                }

                if url.absoluteString == "https://github.com/Duke486/PixAP/releases/download/v2.8.0/release-notes.json" {
                    respond(200, #"{"zh-CN":"统一简中","en-US":"Shared EN","ja":"共通日本語"}"#)
                    return
                }
                if url.absoluteString == "https://github.com/Duke486/PixAP/releases/download/v2.8.0/release-notes-macos.json" {
                    respond(200, #"{"zh-CN":"Mac 独立附件简中"}"#)
                    return
                }
                respond(404, "{}")
            }

            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockDedicatedNotesProtocol.self]
        let session = URLSession(configuration: cfg)

        let githubPayload = """
        {
          "tag_name": "v2.8.0",
          "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.8.0",
          "body": "Fallback body",
          "assets": [
            {"name": "PixAP-iOS.ipa", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.8.0/PixAP-iOS.ipa"},
            {"name": "PixAP-macOS.dmg", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.8.0/PixAP-macOS.dmg"},
            {"name": "release-notes.json", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.8.0/release-notes.json"},
            {"name": "release-notes-macos.json", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.8.0/release-notes-macos.json"}
          ]
        }
        """
        let payloadData = Data(githubPayload.utf8)

        // macOS fetches shared + dedicated `release-notes-macos.json` and merges dedicated on top.
        MockDedicatedNotesProtocol.requestedURLs = []
        let macBase = try UpdateClient.parseReleasePayload(payloadData, currentVersion: "2.7.0", platform: .macos)
        let macEnriched = await ReleaseNotesLocalizer.enrichFromGitHubPayload(
            macBase,
            payloadData: payloadData,
            platform: .macos,
            session: session
        )
        XCTAssertTrue(macEnriched.hasPlatformSpecificNotes)
        XCTAssertEqual(macEnriched.resolvedReleaseNotes(for: .zhCN), "Mac 独立附件简中")
        XCTAssertEqual(macEnriched.resolvedReleaseNotes(for: .enUS), "Shared EN")
        XCTAssertEqual(macEnriched.resolvedReleaseNotes(for: .ja), "共通日本語")
        XCTAssertEqual(MockDedicatedNotesProtocol.requestedURLs.count, 2)

        // iOS does NOT probe any non-existent `release-notes-ios.json` (zero extra 404 requests).
        MockDedicatedNotesProtocol.requestedURLs = []
        let iosBase = try UpdateClient.parseReleasePayload(payloadData, currentVersion: "2.7.0", platform: .ios)
        let iosEnriched = await ReleaseNotesLocalizer.enrichFromGitHubPayload(
            iosBase,
            payloadData: payloadData,
            platform: .ios,
            session: session
        )
        XCTAssertFalse(iosEnriched.hasPlatformSpecificNotes)
        XCTAssertEqual(iosEnriched.resolvedReleaseNotes(for: .zhCN), "统一简中")
        XCTAssertEqual(MockDedicatedNotesProtocol.requestedURLs, [
            "https://github.com/Duke486/PixAP/releases/download/v2.8.0/release-notes.json",
        ])
    }
}

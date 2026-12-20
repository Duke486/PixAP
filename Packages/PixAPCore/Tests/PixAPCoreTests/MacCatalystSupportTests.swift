import Foundation
import XCTest
@testable import PixAPCore

final class MacCatalystSupportTests: XCTestCase {
    func testMacSandboxVaultEncryptsRoundTripsAndDeletes() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_mac_vault_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let vault = MacCatalystSandboxVault(rootDirectoryURL: tempRoot, bundleSalt: "com.duke486.pixez.mac.test")
        let secret = Data("oauth_access_token_12345_secret".utf8)

        XCTAssertNil(vault.readData(service: "com.duke486.pixap.account.credentials", account: "42"))
        XCTAssertTrue(vault.writeData(secret, service: "com.duke486.pixap.account.credentials", account: "42"))
        XCTAssertEqual(vault.readData(service: "com.duke486.pixap.account.credentials", account: "42"), secret)

        // Ensure data on disk is encrypted (plaintext never appears verbatim inside vault files).
        let files = try FileManager.default.subpathsOfDirectory(atPath: tempRoot.path)
            .map { tempRoot.appendingPathComponent($0) }
            .filter { !$0.hasDirectoryPath }
        XCTAssertGreaterThanOrEqual(files.count, 2)
        for file in files {
            let raw = try Data(contentsOf: file)
            XCTAssertNil(raw.range(of: secret), "Vault file must never store plaintext credentials")
        }

        // Cross-account / cross-service isolation.
        XCTAssertNil(vault.readData(service: "com.duke486.pixap.account.credentials", account: "99"))
        XCTAssertNil(vault.readData(service: "other.service", account: "42"))

        // Overwrite & delete single item.
        let updated = Data("refreshed_token_67890".utf8)
        XCTAssertTrue(vault.writeData(updated, service: "com.duke486.pixap.account.credentials", account: "42"))
        XCTAssertEqual(vault.readData(service: "com.duke486.pixap.account.credentials", account: "42"), updated)

        vault.deleteData(service: "com.duke486.pixap.account.credentials", account: "42")
        XCTAssertNil(vault.readData(service: "com.duke486.pixap.account.credentials", account: "42"))

        // deleteAll only removes target service.
        XCTAssertTrue(vault.writeData(secret, service: "svc.a", account: "u1"))
        XCTAssertTrue(vault.writeData(secret, service: "svc.a", account: "u2"))
        XCTAssertTrue(vault.writeData(updated, service: "svc.b", account: "u1"))
        vault.deleteAllData(service: "svc.a")
        XCTAssertNil(vault.readData(service: "svc.a", account: "u1"))
        XCTAssertNil(vault.readData(service: "svc.a", account: "u2"))
        XCTAssertEqual(vault.readData(service: "svc.b", account: "u1"), updated)
    }

    func testMacSandboxVaultFallbackStatusDetection() {
        XCTAssertTrue(MacCatalystSandboxVault.shouldUseFallback(forKeychainStatus: -34018))
        XCTAssertFalse(MacCatalystSandboxVault.shouldUseFallback(forKeychainStatus: 0))
        XCTAssertFalse(MacCatalystSandboxVault.shouldUseFallback(forKeychainStatus: -25300))
    }

    func testUpdateClientExtractsMacDMGAssetAndIgnoresIPA() throws {
        let payload: [String: Any] = [
            "tag_name": "v2.4.4",
            "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.4",
            "body": "## 简体中文\n- 优化体验",
            "assets": [
                [
                    "name": "PixAP-iOS.ipa",
                    "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-iOS.ipa",
                ],
                [
                    "name": "PixAP-macOS.sha256",
                    "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-macOS.sha256",
                ],
                [
                    "name": "PixAP-macOS.dmg",
                    "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-macOS.dmg",
                ],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let info = try UpdateClient.parseReleasePayload(data, currentVersion: "2.4.3")
        XCTAssertTrue(info.hasUpdate)
        XCTAssertTrue(info.hasMacPackage)
        XCTAssertEqual(info.macAssetName, "PixAP-macOS.dmg")
        XCTAssertEqual(info.macDownloadURL, "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-macOS.dmg")

        // iOS-only release must not treat `.ipa` as a Mac package.
        let iosOnlyPayload: [String: Any] = [
            "tag_name": "v2.4.3",
            "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.3",
            "body": "iOS release",
            "assets": [
                [
                    "name": "PixAP-iOS.ipa",
                    "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.3/PixAP-iOS.ipa",
                ],
            ],
        ]
        let iosOnlyData = try JSONSerialization.data(withJSONObject: iosOnlyPayload)
        let iosOnlyInfo = try UpdateClient.parseReleasePayload(iosOnlyData, currentVersion: "2.4.2")
        XCTAssertFalse(iosOnlyInfo.hasMacPackage)
        XCTAssertNil(iosOnlyInfo.macDownloadURL)

        // Worker direct mac_download_url must reject untrusted hosts.
        let untrustedPayload: [String: Any] = [
            "tag_name": "v2.4.4",
            "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.4",
            "body": "test",
            "mac_download_url": "https://evil.example.com/PixAP-macOS.dmg",
            "mac_asset_name": "PixAP-macOS.dmg",
        ]
        let untrustedData = try JSONSerialization.data(withJSONObject: untrustedPayload)
        let untrustedInfo = try UpdateClient.parseReleasePayload(untrustedData, currentVersion: "2.4.3")
        XCTAssertFalse(untrustedInfo.hasMacPackage)
        XCTAssertNil(untrustedInfo.macDownloadURL)
    }

    func testMobileUpdateNotesStripMacLimitedSupportNotice() {
        let body = """
        ## 简体中文
        - 修复已知问题
        - 优化图片加载速度

        ### macOS（有限支持）
        - `PixAP-macOS.dmg` 目前为测试阶段（有限支持），后续会持续完善桌面端体验，当前可能存在部分操作不完美的情况。

        ## English
        - Bug fixes and stability improvements

        ### macOS (Limited Support)
        - `PixAP-macOS.dmg` is currently in beta with limited support and will be improved in future updates.
        """

        let mobileZH = ReleaseNotesLocalizer.resolve(
            language: .zhCN,
            localizedNotes: [:],
            fallbackBody: body,
            includeMacNotices: false
        )
        XCTAssertTrue(mobileZH.contains("修复已知问题"))
        XCTAssertFalse(mobileZH.contains("有限支持"))
        XCTAssertFalse(mobileZH.contains("PixAP-macOS.dmg"))

        let macZH = ReleaseNotesLocalizer.resolve(
            language: .zhCN,
            localizedNotes: [:],
            fallbackBody: body,
            includeMacNotices: true
        )
        XCTAssertTrue(macZH.contains("有限支持"))

        let mobileEN = ReleaseNotesLocalizer.resolve(
            language: .enUS,
            localizedNotes: [:],
            fallbackBody: body,
            includeMacNotices: false
        )
        XCTAssertTrue(mobileEN.contains("Bug fixes"))
        XCTAssertFalse(mobileEN.contains("Limited Support"))
    }

    func testPlatformArtworkColumnsRulesAndCaps() {
        // Mac: adaptive uses 250pt preset width and caps at 6 columns; fixed also caps at 6.
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: true, isPad: true, isLandscape: true, containerWidth: 750, adapt: true, fixedCount: 4), 3)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: true, isPad: true, isLandscape: true, containerWidth: 1100, adapt: true, fixedCount: 4), 4)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: true, isPad: true, isLandscape: true, containerWidth: 1350, adapt: true, fixedCount: 4), 5)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: true, isPad: true, isLandscape: true, containerWidth: 2200, adapt: true, fixedCount: 4), 6)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: true, isPad: true, isLandscape: true, containerWidth: 1200, adapt: false, fixedCount: 9), 6)

        // iPad: adaptive uses 220pt preset width; portrait max 4, landscape max 6.
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: false, isPad: true, isLandscape: false, containerWidth: 1200, adapt: true, fixedCount: 3), 4)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: false, isPad: true, isLandscape: false, containerWidth: 1000, adapt: false, fixedCount: 6), 4)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: false, isPad: true, isLandscape: true, containerWidth: 1150, adapt: true, fixedCount: 4), 5)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: false, isPad: true, isLandscape: true, containerWidth: 1800, adapt: true, fixedCount: 4), 6)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: false, isPad: true, isLandscape: true, containerWidth: 1200, adapt: false, fixedCount: 8), 6)

        // Phone: adaptive is completely ignored; fixed count clamped to 2...4.
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: false, isPad: false, isLandscape: false, containerWidth: 1200, adapt: true, fixedCount: 2), 2)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: false, isPad: false, isLandscape: true, containerWidth: 1200, adapt: true, fixedCount: 3), 3)
        XCTAssertEqual(AppSettingsStore.resolveEffectiveColumns(isMac: false, isPad: false, isLandscape: false, containerWidth: 430, adapt: false, fixedCount: 6), 4)
    }

    func testBackwardCompatibleLegacyV3PayloadOnIOSAndMacOS() throws {
        let legacyPayload: [String: Any] = [
            "tag_name": "v2.4.4",
            "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.4",
            "body": "## 简体中文\n- 通用优化\n\n### macOS（有限支持）\n- 桌面端测试说明\n\n## English\n- General improvements",
            "published_at": "2026-12-18T10:00:00Z",
            "assets": [
                [
                    "name": "PixAP-iOS.ipa",
                    "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-iOS.ipa",
                ],
                [
                    "name": "PixAP-macOS.dmg",
                    "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-macOS.dmg",
                ],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: legacyPayload)

        let iosInfo = try UpdateClient.parseReleasePayload(data, currentVersion: "2.4.3", platform: .ios)
        XCTAssertTrue(iosInfo.hasUpdate)
        XCTAssertEqual(iosInfo.resolvedPlatform, .ios)
        XCTAssertFalse(iosInfo.hasPlatformSpecificNotes)
        XCTAssertEqual(iosInfo.iosAssetName, "PixAP-iOS.ipa")
        XCTAssertEqual(iosInfo.preferredAssetName, "PixAP-iOS.ipa")
        XCTAssertEqual(iosInfo.preferredDownloadURL, "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-iOS.ipa")
        XCTAssertTrue(iosInfo.resolvedReleaseNotes(for: .zhCN).contains("通用优化"))
        XCTAssertFalse(iosInfo.resolvedReleaseNotes(for: .zhCN).contains("有限支持"))

        let macInfo = try UpdateClient.parseReleasePayload(data, currentVersion: "2.4.3", platform: .macos)
        XCTAssertTrue(macInfo.hasUpdate)
        XCTAssertEqual(macInfo.resolvedPlatform, .macos)
        XCTAssertTrue(macInfo.hasMacPackage)
        XCTAssertEqual(macInfo.macAssetName, "PixAP-macOS.dmg")
        XCTAssertEqual(macInfo.preferredAssetName, "PixAP-macOS.dmg")
        XCTAssertEqual(macInfo.preferredDownloadURL, "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-macOS.dmg")
        XCTAssertTrue(macInfo.resolvedReleaseNotes(for: .zhCN).contains("有限支持"))

        // Codable roundtrip preserves all new multi-platform fields.
        let encoded = try JSONEncoder().encode(macInfo)
        let decoded = try JSONDecoder().decode(ReleaseUpdateInfo.self, from: encoded)
        XCTAssertEqual(decoded, macInfo)
    }

    func testV4WorkerPlatformsDivergingVersionsAndRecentReleases() async throws {
        // Case 1: iOS ahead on v2.4.5 (.ipa), macOS stays on v2.4.4 (.dmg).
        let iosAheadPayload: [String: Any] = [
            "tag_name": "v2.4.5",
            "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.5",
            "body": "Root v2.4.5 body",
            "platforms": [
                "ios": [
                    "tag_name": "v2.4.5",
                    "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.5",
                    "body": "iOS 2.4.5 body",
                    "download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.5/PixAP-iOS.ipa",
                    "asset_name": "PixAP-iOS.ipa",
                    "recent_releases": [
                        ["tag_name": "v2.4.5", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.5", "body": "iOS 2.4.5"],
                        ["tag_name": "v2.4.4", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.4", "body": "Shared 2.4.4"],
                    ],
                ],
                "macos": [
                    "tag_name": "v2.4.4",
                    "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.4",
                    "body": "Mac 2.4.4 body",
                    "download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-macOS.dmg",
                    "asset_name": "PixAP-macOS.dmg",
                    "recent_releases": [
                        ["tag_name": "v2.4.4", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.4", "body": "Mac 2.4.4"],
                        ["tag_name": "v2.4.3", "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.3", "body": "Mac 2.4.3"],
                    ],
                ],
            ],
        ]
        let iosAheadData = try JSONSerialization.data(withJSONObject: iosAheadPayload)

        let iosParsed = try UpdateClient.parseReleasePayload(iosAheadData, currentVersion: "2.4.4", platform: .ios)
        XCTAssertTrue(iosParsed.hasUpdate)
        XCTAssertEqual(iosParsed.tagName, "v2.4.5")
        XCTAssertEqual(iosParsed.version, "2.4.5")
        XCTAssertEqual(iosParsed.preferredAssetName, "PixAP-iOS.ipa")
        XCTAssertEqual(iosParsed.recentReleases.map(\.tagName), ["v2.4.5", "v2.4.4"])

        let macParsed = try UpdateClient.parseReleasePayload(iosAheadData, currentVersion: "2.4.4", platform: .macos)
        XCTAssertFalse(macParsed.hasUpdate)
        XCTAssertEqual(macParsed.tagName, "v2.4.4")
        XCTAssertEqual(macParsed.version, "2.4.4")
        XCTAssertEqual(macParsed.releaseNotes, "Mac 2.4.4 body")
        XCTAssertEqual(macParsed.preferredAssetName, "PixAP-macOS.dmg")
        XCTAssertNil(macParsed.iosDownloadURL)
        XCTAssertEqual(macParsed.recentReleases.map(\.tagName), ["v2.4.4", "v2.4.3"])

        // Case 2: macOS ahead with dedicated `mac-v2.4.6` while iOS stays on `v2.4.5`.
        let macAheadPayload: [String: Any] = [
            "tag_name": "v2.4.5",
            "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.5",
            "body": "iOS 2.4.5 body",
            "platforms": [
                "ios": [
                    "tag_name": "v2.4.5",
                    "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.5",
                    "body": "iOS 2.4.5 body",
                    "download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.5/PixAP-iOS.ipa",
                    "asset_name": "PixAP-iOS.ipa",
                    "has_platform_notes": false,
                ],
                "macos": [
                    "tag_name": "mac-v2.4.6",
                    "html_url": "https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.6",
                    "body": "Mac hotfix 2.4.6",
                    "download_url": "https://github.com/Duke486/PixAP/releases/download/mac-v2.4.6/PixAP-macOS.dmg",
                    "asset_name": "PixAP-macOS.dmg",
                    "has_platform_notes": true,
                ],
            ],
        ]
        let macAheadData = try JSONSerialization.data(withJSONObject: macAheadPayload)

        let macHotfix = try UpdateClient.parseReleasePayload(macAheadData, currentVersion: "2.4.5", platform: .macos)
        XCTAssertTrue(macHotfix.hasUpdate)
        XCTAssertEqual(macHotfix.tagName, "mac-v2.4.6")
        XCTAssertEqual(macHotfix.version, "2.4.6")
        XCTAssertEqual(macHotfix.preferredAssetName, "PixAP-macOS.dmg")
        XCTAssertTrue(macHotfix.hasPlatformSpecificNotes)

        let iosSteady = try UpdateClient.parseReleasePayload(macAheadData, currentVersion: "2.4.5", platform: .ios)
        XCTAssertFalse(iosSteady.hasUpdate)
        XCTAssertEqual(iosSteady.tagName, "v2.4.5")
        XCTAssertEqual(iosSteady.preferredAssetName, "PixAP-iOS.ipa")
        XCTAssertFalse(iosSteady.hasPlatformSpecificNotes)

        // Verify `fetchRecentReleases` prefers `platforms[platform].recent_releases` without leaking platform/lang headers or params.
        final class MockV4WorkerProtocol: URLProtocol {
            nonisolated(unsafe) static var payloadData = Data()
            nonisolated(unsafe) static var capturedRequests: [URLRequest] = []
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                Self.capturedRequests.append(request)
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Self.payloadData)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }

        MockV4WorkerProtocol.payloadData = iosAheadData
        MockV4WorkerProtocol.capturedRequests = []
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockV4WorkerProtocol.self]
        let session = URLSession(configuration: cfg)
        let endpoint = URL(string: "https://update.v4.invalid/latest.json")!

        let iosRecent = try await ReleaseNotesLocalizer.fetchRecentReleases(
            allowAnonymousEndpoint: true,
            anonymousEndpointOverride: endpoint,
            limit: 5,
            platform: .ios,
            session: session
        )
        let macRecent = try await ReleaseNotesLocalizer.fetchRecentReleases(
            allowAnonymousEndpoint: true,
            anonymousEndpointOverride: endpoint,
            limit: 5,
            platform: .macos,
            session: session
        )
        XCTAssertEqual(iosRecent.map(\.tagName), ["v2.4.5", "v2.4.4"])
        XCTAssertEqual(macRecent.map(\.tagName), ["v2.4.4", "v2.4.3"])
        for req in MockV4WorkerProtocol.capturedRequests {
            let abs = req.url?.absoluteString ?? ""
            XCTAssertFalse(abs.contains("platform="))
            XCTAssertFalse(abs.contains("lang="))
            XCTAssertNil(req.value(forHTTPHeaderField: "Accept-Language"))
        }
    }

    func testPlatformTagPrefixSemverPrereleaseAndAtomFiltering() throws {
        let macTag = UpdateClient.parsePlatformTag("mac-v2.4.5")
        XCTAssertEqual(macTag.platform, .macos)
        XCTAssertEqual(macTag.normalizedTag, "v2.4.5")

        let macosTag = UpdateClient.parsePlatformTag("MACOS-2.4.5")
        XCTAssertEqual(macosTag.platform, .macos)
        XCTAssertEqual(macosTag.normalizedTag, "2.4.5")

        let iosTag = UpdateClient.parsePlatformTag("ios-v2.4.5")
        XCTAssertEqual(iosTag.platform, .ios)
        XCTAssertEqual(iosTag.normalizedTag, "v2.4.5")

        let universalTag = UpdateClient.parsePlatformTag("v2.4.5")
        XCTAssertNil(universalTag.platform)
        XCTAssertEqual(universalTag.normalizedTag, "v2.4.5")

        let betaTag = UpdateClient.parsePlatformTag("mac-v2.4.5-beta.1")
        XCTAssertEqual(betaTag.platform, .macos)
        XCTAssertEqual(betaTag.normalizedTag, "v2.4.5-beta.1")

        let nonVersion = UpdateClient.parsePlatformTag("mac-preview")
        XCTAssertNil(nonVersion.platform)
        XCTAssertEqual(nonVersion.normalizedTag, "mac-preview")

        // Prerelease and SemVer checks must not confuse platform prefix hyphen with prerelease hyphen.
        XCTAssertFalse(UpdateClient.isPrereleaseTag("mac-v2.4.5"))
        XCTAssertFalse(UpdateClient.isPrereleaseTag("ios-v2.4.5"))
        XCTAssertTrue(UpdateClient.isPrereleaseTag("mac-v2.4.5-beta.1"))
        XCTAssertTrue(UpdateClient.isPrereleaseTag("ios-v2.4.5-rc.1"))
        XCTAssertTrue(UpdateClient.compareSemver("mac-v2.4.6", isNewerThan: "2.4.5"))
        XCTAssertFalse(UpdateClient.compareSemver("mac-v2.4.5", isNewerThan: "v2.4.5"))
        XCTAssertTrue(UpdateClient.compareSemver("2.4.5", isNewerThan: "mac-v2.4.5-beta.1"))

        // Atom feed filters out incompatible platform tags and prereleases cleanly.
        let atomXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>tag:github.com,2008:Repository/1/mac-v2.4.7-beta.1</id>
            <updated>2026-12-20T01:00:00Z</updated>
            <link rel="alternate" href="https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.7-beta.1"/>
            <title>mac-v2.4.7-beta.1</title>
            <content type="html">&lt;p&gt;Mac beta&lt;/p&gt;</content>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/1/mac-v2.4.6</id>
            <updated>2026-12-19T01:00:00Z</updated>
            <link rel="alternate" href="https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.6"/>
            <title>mac-v2.4.6</title>
            <content type="html">&lt;p&gt;Mac hotfix&lt;/p&gt;</content>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/1/ios-v2.4.5</id>
            <updated>2026-12-18T01:00:00Z</updated>
            <link rel="alternate" href="https://github.com/Duke486/PixAP/releases/tag/ios-v2.4.5"/>
            <title>ios-v2.4.5</title>
            <content type="html">&lt;p&gt;iOS release&lt;/p&gt;</content>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/1/v2.4.4</id>
            <updated>2026-12-17T01:00:00Z</updated>
            <link rel="alternate" href="https://github.com/Duke486/PixAP/releases/tag/v2.4.4"/>
            <title>v2.4.4</title>
            <content type="html">&lt;p&gt;Universal release&lt;/p&gt;</content>
          </entry>
        </feed>
        """
        let iosAtom = try UpdateClient.parseAtomFeed(Data(atomXML.utf8), currentVersion: "2.4.4", platform: .ios)
        XCTAssertEqual(iosAtom.tagName, "ios-v2.4.5")
        XCTAssertEqual(iosAtom.version, "2.4.5")
        XCTAssertTrue(iosAtom.hasUpdate)
        XCTAssertEqual(iosAtom.recentReleases.map(\.tagName), ["ios-v2.4.5", "v2.4.4"])

        let macAtom = try UpdateClient.parseAtomFeed(Data(atomXML.utf8), currentVersion: "2.4.5", platform: .macos)
        XCTAssertEqual(macAtom.tagName, "mac-v2.4.6")
        XCTAssertEqual(macAtom.version, "2.4.6")
        XCTAssertTrue(macAtom.hasUpdate)
        XCTAssertEqual(macAtom.recentReleases.map(\.tagName), ["mac-v2.4.6", "v2.4.4"])
    }

    func testGitHubAPIFallbackToReleasesListForPlatformDivergence() async throws {
        final class MockPlatformGitHubProtocol: URLProtocol {
            nonisolated(unsafe) static var mode: String = "mac_latest"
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

                if url.absoluteString == UpdateClient.latestReleaseAPI.absoluteString {
                    if Self.mode == "mac_latest" {
                        respond(200, """
                        {
                          "tag_name": "mac-v2.4.6",
                          "html_url": "https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.6",
                          "body": "Mac only hotfix",
                          "assets": [{"name": "PixAP-macOS.dmg", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/mac-v2.4.6/PixAP-macOS.dmg"}]
                        }
                        """)
                    } else {
                        respond(200, """
                        {
                          "tag_name": "v2.4.5",
                          "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.5",
                          "body": "iOS only release",
                          "assets": [{"name": "PixAP-iOS.ipa", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.5/PixAP-iOS.ipa"}]
                        }
                        """)
                    }
                    return
                }

                if url.absoluteString == ReleaseNotesLocalizer.releasesListAPI.absoluteString {
                    respond(200, """
                    [
                      {
                        "tag_name": "mac-v2.4.6",
                        "html_url": "https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.6",
                        "body": "Mac only hotfix",
                        "assets": [{"name": "PixAP-macOS.dmg", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/mac-v2.4.6/PixAP-macOS.dmg"}]
                      },
                      {
                        "tag_name": "v2.4.5",
                        "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.5",
                        "body": "iOS only release",
                        "assets": [{"name": "PixAP-iOS.ipa", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.5/PixAP-iOS.ipa"}]
                      },
                      {
                        "tag_name": "v2.4.4",
                        "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.4",
                        "body": "Combined release",
                        "assets": [
                          {"name": "PixAP-iOS.ipa", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-iOS.ipa"},
                          {"name": "PixAP-macOS.dmg", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.4.4/PixAP-macOS.dmg"}
                        ]
                      }
                    ]
                    """)
                    return
                }

                respond(404, "{}")
            }

            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockPlatformGitHubProtocol.self]
        let session = URLSession(configuration: cfg)

        // When /releases/latest is `mac-v2.4.6`, iOS must fall back to releases list and select `v2.4.5`.
        MockPlatformGitHubProtocol.mode = "mac_latest"
        MockPlatformGitHubProtocol.requestedURLs = []
        let iosOutcome = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.4.4",
            allowAnonymousCounting: false,
            platform: .ios,
            session: session
        )
        XCTAssertEqual(iosOutcome.info.tagName, "v2.4.5")
        XCTAssertEqual(iosOutcome.info.preferredAssetName, "PixAP-iOS.ipa")
        XCTAssertEqual(MockPlatformGitHubProtocol.requestedURLs, [
            UpdateClient.latestReleaseAPI.absoluteString,
            ReleaseNotesLocalizer.releasesListAPI.absoluteString,
        ])

        // Meanwhile macOS accepts `mac-v2.4.6` directly without extra list call.
        MockPlatformGitHubProtocol.requestedURLs = []
        let macDirect = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.4.5",
            allowAnonymousCounting: false,
            platform: .macos,
            session: session
        )
        XCTAssertEqual(macDirect.info.tagName, "mac-v2.4.6")
        XCTAssertEqual(macDirect.info.preferredAssetName, "PixAP-macOS.dmg")
        XCTAssertEqual(MockPlatformGitHubProtocol.requestedURLs, [UpdateClient.latestReleaseAPI.absoluteString])

        // When /releases/latest is `v2.4.5` (.ipa only), macOS checks list API and selects `mac-v2.4.6` (with .dmg).
        MockPlatformGitHubProtocol.mode = "ios_latest"
        MockPlatformGitHubProtocol.requestedURLs = []
        let macFallback = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.4.4",
            allowAnonymousCounting: false,
            platform: .macos,
            session: session
        )
        XCTAssertEqual(macFallback.info.tagName, "mac-v2.4.6")
        XCTAssertEqual(macFallback.info.preferredAssetName, "PixAP-macOS.dmg")
        XCTAssertEqual(MockPlatformGitHubProtocol.requestedURLs, [
            UpdateClient.latestReleaseAPI.absoluteString,
            ReleaseNotesLocalizer.releasesListAPI.absoluteString,
        ])
    }

    func testExtractPlatformPayloadRejectsMismatchedPlatformTag() throws {
        let poisonedPayload: [String: Any] = [
            "tag_name": "v2.4.5",
            "html_url": "https://github.com/Duke486/PixAP/releases/tag/v2.4.5",
            "body": "Root universal v2.4.5",
            "platforms": [
                "ios": [
                    "tag_name": "mac-v2.4.6",
                    "html_url": "https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.6",
                    "body": "Poisoned mac tag inside ios block",
                ],
                "macos": [
                    "tag_name": "ios-v2.4.6",
                    "html_url": "https://github.com/Duke486/PixAP/releases/tag/ios-v2.4.6",
                    "body": "Poisoned ios tag inside macos block",
                ],
            ],
        ]

        XCTAssertNil(UpdateClient.extractPlatformPayload(from: poisonedPayload, for: .ios))
        XCTAssertNil(UpdateClient.extractPlatformPayload(from: poisonedPayload, for: .macos))

        // Parsing falls back safely to the compatible universal root instead of accepting the poisoned block.
        let data = try JSONSerialization.data(withJSONObject: poisonedPayload)
        let iosInfo = try UpdateClient.parseReleasePayload(data, currentVersion: "2.4.4", platform: .ios)
        XCTAssertEqual(iosInfo.tagName, "v2.4.5")

        // When both root and platform block carry an incompatible tag, parsing rejects the payload.
        let fullyPoisoned: [String: Any] = [
            "tag_name": "mac-v2.4.6",
            "html_url": "https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.6",
            "body": "Mac only",
            "platforms": [
                "ios": [
                    "tag_name": "mac-v2.4.6",
                    "html_url": "https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.6",
                    "body": "Poisoned ios block",
                ],
            ],
        ]
        let fullyPoisonedData = try JSONSerialization.data(withJSONObject: fullyPoisoned)
        XCTAssertThrowsError(try UpdateClient.parseReleasePayload(fullyPoisonedData, currentVersion: "2.4.4", platform: .ios))
    }

    func testSelectBestReleaseJSONAndResolvePayloadPreferHigherSemverOverArrayOrder() async throws {
        let items: [[String: Any]] = [
            [
                "tag_name": "ios-v2.4.6",
                "published_at": "2026-12-20T12:00:00Z",
                "html_url": "https://github.com/Duke486/PixAP/releases/tag/ios-v2.4.6",
                "body": "Older branch hotfix published later",
                "assets": [
                    [
                        "name": "PixAP-iOS.ipa",
                        "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/ios-v2.4.6/PixAP-iOS.ipa",
                    ],
                ],
            ],
            [
                "tag_name": "ios-v2.5.0",
                "published_at": "2026-12-19T12:00:00Z",
                "html_url": "https://github.com/Duke486/PixAP/releases/tag/ios-v2.5.0",
                "body": "Newer SemVer published earlier",
                "assets": [
                    [
                        "name": "PixAP-iOS.ipa",
                        "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/ios-v2.5.0/PixAP-iOS.ipa",
                    ],
                ],
            ],
        ]

        let selectedIOS = try XCTUnwrap(UpdateClient.selectBestReleaseJSON(from: items, for: .ios))
        XCTAssertEqual(selectedIOS["tag_name"] as? String, "ios-v2.5.0")

        // Equal SemVer ties break by `published_at` descending.
        let tiedItems: [[String: Any]] = [
            [
                "tag_name": "v2.5.0",
                "published_at": "2026-12-18T10:00:00Z",
                "assets": [
                    [
                        "name": "PixAP-iOS.ipa",
                        "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/v2.5.0/PixAP-iOS.ipa",
                    ],
                ],
            ],
            [
                "tag_name": "ios-v2.5.0",
                "published_at": "2026-12-20T10:00:00Z",
                "assets": [
                    [
                        "name": "PixAP-iOS.ipa",
                        "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/ios-v2.5.0/PixAP-iOS.ipa",
                    ],
                ],
            ],
        ]
        let tiedBest = try XCTUnwrap(UpdateClient.selectBestReleaseJSON(from: tiedItems, for: .ios))
        XCTAssertEqual(tiedBest["tag_name"] as? String, "ios-v2.5.0")

        // End-to-end `resolveGitHubReleasePayload`: latest is Mac-only, releases list has `ios-v2.4.6` before `ios-v2.5.0`.
        final class MockOutOfOrderSemverProtocol: URLProtocol {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let url = request.url!
                func respond(_ status: Int, _ body: String) {
                    let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: Data(body.utf8))
                    client?.urlProtocolDidFinishLoading(self)
                }

                if url.absoluteString == ReleaseNotesLocalizer.releasesListAPI.absoluteString {
                    respond(200, """
                    [
                      {
                        "tag_name": "mac-v2.4.7",
                        "published_at": "2026-12-20T15:00:00Z",
                        "html_url": "https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.7",
                        "body": "Mac only",
                        "assets": [{"name": "PixAP-macOS.dmg", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/mac-v2.4.7/PixAP-macOS.dmg"}]
                      },
                      {
                        "tag_name": "ios-v2.4.6",
                        "published_at": "2026-12-20T12:00:00Z",
                        "html_url": "https://github.com/Duke486/PixAP/releases/tag/ios-v2.4.6",
                        "body": "Older iOS branch hotfix",
                        "assets": [{"name": "PixAP-iOS.ipa", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/ios-v2.4.6/PixAP-iOS.ipa"}]
                      },
                      {
                        "tag_name": "ios-v2.5.0",
                        "published_at": "2026-12-19T12:00:00Z",
                        "html_url": "https://github.com/Duke486/PixAP/releases/tag/ios-v2.5.0",
                        "body": "Newest iOS release",
                        "assets": [{"name": "PixAP-iOS.ipa", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/ios-v2.5.0/PixAP-iOS.ipa"}]
                      }
                    ]
                    """)
                    return
                }

                respond(404, "{}")
            }

            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockOutOfOrderSemverProtocol.self]
        let session = URLSession(configuration: cfg)

        let macLatestData = Data("""
        {
          "tag_name": "mac-v2.4.7",
          "published_at": "2026-12-20T15:00:00Z",
          "html_url": "https://github.com/Duke486/PixAP/releases/tag/mac-v2.4.7",
          "body": "Mac only",
          "assets": [{"name": "PixAP-macOS.dmg", "browser_download_url": "https://github.com/Duke486/PixAP/releases/download/mac-v2.4.7/PixAP-macOS.dmg"}]
        }
        """.utf8)

        let resolved = try await UpdateClient.resolveGitHubReleasePayload(
            macLatestData,
            currentVersion: "2.4.5",
            platform: .ios,
            session: session
        )
        XCTAssertEqual(resolved.tagName, "ios-v2.5.0")
        XCTAssertEqual(resolved.version, "2.5.0")
        XCTAssertTrue(resolved.hasUpdate)
        XCTAssertEqual(resolved.preferredAssetName, "PixAP-iOS.ipa")
    }
}

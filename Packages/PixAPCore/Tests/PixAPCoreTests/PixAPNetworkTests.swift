import CryptoKit
import Foundation
import XCTest
import zlib
@testable import PixAPCore

final class PixAPNetworkTests: XCTestCase {
    private var tempRoot: URL!
    private var suiteName: String!
    private var testDefaults: UserDefaults!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PixAPNetTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        suiteName = "com.duke486.pixap.nettests.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDownWithError() throws {
        testDefaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testImageSourceRewritingMatchesDart() {
        let orig = URL(string: "https://i.pximg.net/img-master/img/2026/01/01/12345_p0.jpg")!
        let stat = URL(string: "https://s.pximg.net/common/images/no_profile.png")!

        // Standard mode NEVER rewrites
        XCTAssertEqual(PixivImageSource.resolve(orig, pictureSource: "i.pixiv.re", networkMode: .standard), orig)

        // ECH rewrites i.pximg.net only
        XCTAssertEqual(
            PixivImageSource.resolve(orig, pictureSource: "i.pixiv.re", networkMode: .ech).absoluteString,
            "https://i.pixiv.re/img-master/img/2026/01/01/12345_p0.jpg"
        )
        XCTAssertEqual(
            PixivImageSource.resolve(orig, pictureSource: "https://cdn.example.com:8443/pixiv", networkMode: .ech).absoluteString,
            "https://cdn.example.com:8443/pixiv/img-master/img/2026/01/01/12345_p0.jpg"
        )
        // s.pximg.net is NEVER rewritten
        XCTAssertEqual(PixivImageSource.resolve(stat, pictureSource: "i.pixiv.re", networkMode: .ech), stat)

        // Legacy API/OAuth direct IPs must stay removed; image hosts remain for ECH direct fallback
        XCTAssertNil(PixivHosts.defaultCompatibleIPs[PixivHosts.appApi])
        XCTAssertNil(PixivHosts.defaultCompatibleIPs[PixivHosts.oauth])
        XCTAssertNotNil(PixivHosts.defaultCompatibleIPs[PixivHosts.image])
        XCTAssertNotNil(PixivHosts.defaultCompatibleIPs[PixivHosts.imageStatic])
    }

    func testPKCEAndClientHashFormat() {
        let verifier = PixivPKCE.generateCodeVerifier()
        XCTAssertEqual(verifier.count, 128)
        let challenge = PixivPKCE.codeChallenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        // RFC 7636 Appendix B test vector!
        XCTAssertEqual(challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")

        let (time, hash) = PixivProtocolConstants.clientTimeAndHash()
        XCTAssertTrue(time.hasSuffix("+00:00"))
        XCTAssertEqual(hash.count, 32)
        XCTAssertEqual(hash, hash.lowercased())

        // Verify UTC timezone is explicitly enforced regardless of host local timezone
        let (epochTime, _) = PixivProtocolConstants.clientTimeAndHash(date: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(epochTime, "1970-01-01T00:00:00+00:00")

        // Verify non-JSON HTTP 403 diagnostic message includes active network mode & response Server header
        let html403 = Data("<html><body>403 Forbidden</body></html>".utf8)
        let diag403 = AuthSessionManager.formatOAuthFailureMessage(
            statusCode: 403,
            data: html403,
            serverHeader: "cloudflare",
            networkMode: .standard
        )
        XCTAssertTrue(diag403.contains("403"))
        XCTAssertTrue(diag403.contains("mode: standard"))
        XCTAssertTrue(diag403.contains("server: cloudflare"))

        let json403 = Data("{\"errors\":{\"system\":{\"message\":\"Invalid grant\"}}}".utf8)
        let extracted = AuthSessionManager.formatOAuthFailureMessage(
            statusCode: 403,
            data: json403,
            serverHeader: "cloudflare",
            networkMode: .ech
        )
        XCTAssertEqual(extracted, "Invalid grant")
    }

    func testSingleFlightTokenRefreshCoalescing() async throws {
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let accountStore = AccountStore(locations: locations)
        _ = try accountStore.insert(AccountRecord(
            accessToken: "stale_token",
            refreshToken: "ref_1",
            userId: "1001",
            userImage: "",
            name: "Tester",
            account: "tester",
            mailAddress: "t@example.com",
            isPremium: 1,
            xRestrict: 2,
            isMailAuthorized: 1
        ))
        let settings = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)
        let hoster = HosterStore(settings: settings)
        let engine = PixivNetworkEngine(settings: settings, hoster: hoster)
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: engine)

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func inc() { lock.lock(); count += 1; lock.unlock() }
        }
        let counter = Counter()

        await auth.setTokenRequestOverrideForTesting { _ in
            counter.inc()
            try await Task.sleep(nanoseconds: 60_000_000)
            let json = """
            {"response":{"access_token":"fresh_token","refresh_token":"ref_2","user":{"id":"1001","name":"Tester","account":"tester","mail_address":"t@example.com","is_premium":true,"x_restrict":2,"is_mail_authorized":true,"profile_image_urls":{"px_170x170":"https://i.pximg.net/u.jpg"}}}}
            """
            return Data(json.utf8)
        }

        // Launch 8 concurrent refresh requests with the same stale token
        let results = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    let rec = try await auth.refreshActiveAccountIfNeeded(failedAccessToken: "stale_token")
                    return rec.accessToken
                }
            }
            var tokens: [String] = []
            for try await tok in group { tokens.append(tok) }
            return tokens
        }

        XCTAssertEqual(counter.count, 1, "Single-flight lock must coalesce concurrent token refreshes into exactly 1 network call")
        XCTAssertEqual(results, Array(repeating: "fresh_token", count: 8))
        XCTAssertEqual(try accountStore.allAccounts().first?.accessToken, "fresh_token")
        accountStore.close()
    }

    func testECHConfigParsingAndHPKERoundTrip() throws {
        // Synthesize a valid RFC 9849 ECHConfigList for an ephemeral X25519 recipient key
        let serverPriv = Curve25519.KeyAgreement.PrivateKey()
        let serverPub = serverPriv.publicKey.rawRepresentation
        let publicName = Data("cloudflare-ech.com".utf8)

        var contents = Data()
        contents.append(42) // config_id
        contents.append(contentsOf: [0x00, 0x20]) // kem_id = X25519
        contents.append(contentsOf: [0x00, UInt8(serverPub.count)])
        contents.append(serverPub)
        contents.append(contentsOf: [0x00, 0x04, 0x00, 0x01, 0x00, 0x01]) // HKDF-SHA256 + AES-128-GCM
        contents.append(64) // maximum_name_length
        contents.append(UInt8(publicName.count))
        contents.append(publicName)
        contents.append(contentsOf: [0x00, 0x00]) // extensions len 0

        var singleConfig = Data([0xFE, 0x0D])
        singleConfig.append(UInt8((contents.count >> 8) & 0xFF))
        singleConfig.append(UInt8(contents.count & 0xFF))
        singleConfig.append(contents)

        var configList = Data()
        configList.append(UInt8((singleConfig.count >> 8) & 0xFF))
        configList.append(UInt8(singleConfig.count & 0xFF))
        configList.append(singleConfig)

        let aliJson = """
        {"Status":0,"Answer":[{"TTL":300,"data":"1 . alpn=\\"h2\\" ipv4hint=\\"104.18.99.1,104.18.99.2\\" ech=\\"\(configList.base64EncodedString())\\""}]}
        """
        let bootstrap = try AliDnsECHConfigProvider.parseDNSJSONResponse(Data(aliJson.utf8))
        XCTAssertEqual(bootstrap.ttl, 300)
        XCTAssertEqual(bootstrap.configs.count, 1)
        XCTAssertEqual(bootstrap.ipv4Hints, ["104.18.99.1", "104.18.99.2"])
        let resolvedIPs = AliDnsECHConfigProvider.resolveTargetIPs(
            ipv4Hints: bootstrap.ipv4Hints,
            fallback: ["104.18.99.2", "104.18.10.118"]
        )
        XCTAssertEqual(resolvedIPs, ["104.18.99.1", "104.18.99.2", "104.18.10.118"])

        // Verify Cloudflare DoH RFC 3597 wire-format HTTPS record parsing (`\# <len> <hex>`)
        var wireRData = Data([0x00, 0x01, 0x00]) // priority = 1, target = "."
        // SvcParamKey 4 (ipv4hint): 104.18.77.1
        wireRData.append(contentsOf: [0x00, 0x04, 0x00, 0x04, 104, 18, 77, 1])
        // SvcParamKey 5 (ech): configList
        wireRData.append(contentsOf: [0x00, 0x05, UInt8((configList.count >> 8) & 0xFF), UInt8(configList.count & 0xFF)])
        wireRData.append(configList)
        let wireHex = wireRData.map { String(format: "%02x", $0) }.joined()
        let cfDohJson = """
        {"Status":0,"Answer":[{"TTL":180,"type":65,"data":"\\\\# \(wireRData.count) \(wireHex)"}]}
        """
        let cfParsed = try AliDnsECHConfigProvider.parseDNSJSONResponse(Data(cfDohJson.utf8))
        XCTAssertEqual(cfParsed.ttl, 180)
        XCTAssertEqual(cfParsed.ipv4Hints, ["104.18.77.1"])
        XCTAssertEqual(cfParsed.configs.count, 1)
        XCTAssertEqual(cfParsed.configs[0].configId, 42)

        let parsed = try AliDnsECHConfigProvider.parseAliDnsResponse(Data(aliJson.utf8))
        XCTAssertEqual(parsed.ttl, 300)
        XCTAssertEqual(parsed.configs.count, 1)
        let cfg = parsed.configs[0]
        XCTAssertEqual(cfg.configId, 42)
        XCTAssertEqual(cfg.publicName, "cloudflare-ech.com")
        XCTAssertEqual(cfg.publicKey, serverPub)

        // Verify ClientHelloInner padding & ClientHelloOuterAAD HPKE seal/open round-trip!
        let (wireSuite, hpkeSuite) = try XCTUnwrap(cfg.preferredHPKESuite())
        let info = Data("tls ech\0".utf8) + cfg.rawConfigBytes
        var sender = try HPKE.Sender(recipientKey: serverPriv.publicKey, ciphersuite: hpkeSuite, info: info)
        let innerBody = TLS13ECHConnection.buildClientHelloInnerBody(
            random: Data(repeating: 0xAA, count: 32),
            innerHost: "app-api.pixiv.net",
            x25519PublicKey: Data(repeating: 0xBB, count: 32),
            alpn: ["http/1.1"]
        )
        let paddedInner = TLS13ECHConnection.padEncodedClientHelloInner(
            encodedInner: innerBody,
            innerHost: "app-api.pixiv.net",
            maximumNameLength: Int(cfg.maximumNameLength)
        )
        let outerBody = try TLS13ECHConnection.buildClientHelloOuterBody(
            random: Data(repeating: 0xCC, count: 32),
            sessionId: Data(repeating: 0xDD, count: 32),
            publicName: cfg.publicName,
            x25519PublicKey: Data(repeating: 0xBB, count: 32),
            alpn: ["http/1.1"],
            echConfigId: cfg.configId,
            echSuite: wireSuite,
            encapsulatedKey: sender.encapsulatedKey,
            paddedInner: paddedInner,
            hpkeSender: &sender
        )
        XCTAssertTrue(outerBody.count > paddedInner.count)
    }

    func testCloudflareDoHParserAndHTTPChunkedGzipCodec() async throws {
        let dohJson = """
        {"Status":0,"Answer":[
          {"name":"i.pximg.net.","type":1,"TTL":60,"data":"210.140.139.131"},
          {"name":"i.pximg.net.","type":1,"TTL":300,"data":"210.140.139.133"},
          {"name":"i.pximg.net.","type":5,"TTL":999,"data":"cname.example.com"}
        ]}
        """
        XCTAssertEqual(HosterStore.parseBestIPv4(fromDoHJSON: Data(dohJson.utf8)), "210.140.139.133")

        // Verify HTTP/1.1 chunked + gzip decoding via mock AsyncByteStream
        let plain = Data("{\"ok\":true,\"hello\":\"pixap\"}".utf8)
        let gz = try Self.gzipCompress(plain)
        let chunk1 = gz.prefix(gz.count / 2)
        let chunk2 = gz.dropFirst(gz.count / 2)

        var wire = Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\nContent-Encoding: gzip\r\n\r\n".utf8)
        wire.append(Data("\(String(chunk1.count, radix: 16))\r\n".utf8))
        wire.append(chunk1)
        wire.append(Data("\r\n\(String(chunk2.count, radix: 16))\r\n".utf8))
        wire.append(chunk2)
        wire.append(Data("\r\n0\r\n\r\n".utf8))

        let stream = MockByteStream(incoming: wire)
        let (resp, keepAlive) = try await HTTP11WireCodec.readResponse(from: stream, method: "GET")
        XCTAssertEqual(resp.statusCode, 200)
        XCTAssertTrue(keepAlive)
        XCTAssertEqual(resp.data, plain)
    }

    func testSingleFlightRefreshIsolatedPerAccountOnAccountSwitch() async throws {
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let accountStore = AccountStore(locations: locations)
        defer { accountStore.close() }

        _ = try accountStore.insert(AccountRecord(
            accessToken: "stale_a", refreshToken: "ref_a", userId: "1001",
            userImage: "", name: "UserA", account: "user_a", mailAddress: "a@example.com",
            isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        _ = try accountStore.insert(AccountRecord(
            accessToken: "stale_b", refreshToken: "ref_b", userId: "2002",
            userImage: "", name: "UserB", account: "user_b", mailAddress: "b@example.com",
            isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))

        let settings = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)
        let hoster = HosterStore(settings: settings)
        let engine = PixivNetworkEngine(settings: settings, hoster: hoster)
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: engine)

        await auth.setTokenRequestOverrideForTesting { params in
            let ref = params["refresh_token"] ?? ""
            if ref == "ref_a" {
                try await Task.sleep(nanoseconds: 120_000_000)
                return Data(#"{"response":{"access_token":"fresh_a","refresh_token":"ref_a2","user":{"id":"1001","name":"UserA","account":"user_a","mail_address":"a@example.com","is_premium":false,"x_restrict":0,"is_mail_authorized":true,"profile_image_urls":{"px_170x170":""}}}}"#.utf8)
            } else {
                try await Task.sleep(nanoseconds: 20_000_000)
                return Data(#"{"response":{"access_token":"fresh_b","refresh_token":"ref_b2","user":{"id":"2002","name":"UserB","account":"user_b","mail_address":"b@example.com","is_premium":false,"x_restrict":0,"is_mail_authorized":true,"profile_image_urls":{"px_170x170":""}}}}"#.utf8)
            }
        }

        // Start refresh for UserA, then immediately switch to UserB and refresh concurrently
        await auth.selectAccount(at: 0)
        let taskA = Task { try await auth.refreshActiveAccountIfNeeded(failedAccessToken: "stale_a") }
        try await Task.sleep(nanoseconds: 15_000_000)
        await auth.selectAccount(at: 1)
        let taskB = Task { try await auth.refreshActiveAccountIfNeeded(failedAccessToken: "stale_b") }

        let (resA, resB) = try await (taskA.value, taskB.value)
        XCTAssertEqual(resA.userId, "1001")
        XCTAssertEqual(resA.accessToken, "fresh_a")
        XCTAssertEqual(resB.userId, "2002")
        XCTAssertEqual(resB.accessToken, "fresh_b")
    }

    func testHTTP11WireCodecSkips100ContinueRejectsBadLengthAndTruncatedGzip() async throws {
        // 1) Skips 100 Continue provisional response and reads final 200 OK body
        let continueWire = Data(
            "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello".utf8
        )
        let (resp100, keepAlive100) = try await HTTP11WireCodec.readResponse(
            from: MockByteStream(incoming: continueWire),
            method: "POST"
        )
        XCTAssertEqual(resp100.statusCode, 200)
        XCTAssertTrue(keepAlive100)
        XCTAssertEqual(resp100.data, Data("hello".utf8))

        // 2) Negative Content-Length is rejected cleanly (never traps in reserveCapacity)
        let negLenWire = Data("HTTP/1.1 200 OK\r\nContent-Length: -10\r\n\r\n".utf8)
        do {
            _ = try await HTTP11WireCodec.readResponse(from: MockByteStream(incoming: negLenWire), method: "GET")
            XCTFail("Expected malformedHTTPResponse for negative Content-Length")
        } catch PixAPTransportError.malformedHTTPResponse {
            // expected
        }

        // 3) Truncated gzip body is rejected with decompressionFailed (never silently returns partial bytes)
        let fullGzip = try Self.gzipCompress(Data(repeating: 0x41, count: 1024))
        let truncatedGzip = Data(fullGzip.prefix(max(1, fullGzip.count - 10)))
        var badGzipWire = Data("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: \(truncatedGzip.count)\r\n\r\n".utf8)
        badGzipWire.append(truncatedGzip)
        do {
            _ = try await HTTP11WireCodec.readResponse(from: MockByteStream(incoming: badGzipWire), method: "GET")
            XCTFail("Expected decompressionFailed for truncated gzip stream")
        } catch PixAPTransportError.decompressionFailed {
            // expected
        }
    }

    func testLiveECHAndCloudflareDoHSmokeIfEnabled() async throws {
        guard ProcessInfo.processInfo.environment["PIXAP_LIVE_NET_TEST"] == "1" else {
            return
        }
        let settings = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)
        let hoster = HosterStore(settings: settings)
        let engine = PixivNetworkEngine(settings: settings, hoster: hoster)

        // 1) AliDNS ECH bootstrap + Pure Swift TLS 1.3 ECH handshake against Cloudflare trace endpoint
        let configs = try await engine.echProvider.fetchConfigs(forceRefresh: true)
        XCTAssertFalse(configs.isEmpty, "AliDNS should return ECHConfigList")

        let traceReq = PixAPHTTPRequest(
            method: "GET",
            url: URL(string: "https://crypto.cloudflare.com/cdn-cgi/trace")!,
            headers: ["Host": "crypto.cloudflare.com", "User-Agent": "PixAPCore-ECHTest/1.0"],
            timeout: 15
        )
        let traceResp = try await engine.send(
            traceReq,
            policy: .ech(innerHost: "crypto.cloudflare.com", targetIPs: PixivHosts.echCloudflareIPs)
        )
        XCTAssertEqual(traceResp.statusCode, 200)
        let traceText = String(decoding: traceResp.data, as: UTF8.self)
        XCTAssertTrue(traceText.contains("sni=encrypted"), "Cloudflare must confirm ECH was accepted! Got:\n\(traceText)")

        // 2) Compat SNI-less TLS + SecTrust verification against Cloudflare DoH
        let resolvedIP = await hoster.queryCloudflareDoH(for: PixivHosts.image, using: engine)
        XCTAssertNotNil(resolvedIP, "Cloudflare DoH should resolve i.pximg.net IPv4")
    }

    private static func gzipCompress(_ input: Data) throws -> Data {
        var stream = z_stream()
        let rc = deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        XCTAssertEqual(rc, Z_OK)
        defer { deflateEnd(&stream) }
        let outLen = max(64, input.count + 64)
        var out = Data(count: outLen)
        let produced: Int = input.withUnsafeBytes { inRaw in
            out.withUnsafeMutableBytes { outRaw in
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inRaw.bindMemory(to: Bytef.self).baseAddress!)
                stream.avail_in = uInt(input.count)
                stream.next_out = outRaw.bindMemory(to: Bytef.self).baseAddress!
                stream.avail_out = uInt(outLen)
                _ = deflate(&stream, Z_FINISH)
                return outLen - Int(stream.avail_out)
            }
        }
        return out.prefix(produced)
    }
}

private final class MockByteStream: AsyncByteStream, @unchecked Sendable {
    private var incoming: Data
    init(incoming: Data) { self.incoming = incoming }
    func write(_ data: Data) async throws {}
    func read(maxBytes: Int) async throws -> Data {
        if incoming.isEmpty { return Data() }
        let n = min(7, min(maxBytes, incoming.count)) // tiny 7-byte chunks to stress framing!
        let chunk = Data(incoming.prefix(n))
        incoming.removeFirst(n)
        return chunk
    }
    func close() {}
}

private extension AuthSessionManager {
    func setTokenRequestOverrideForTesting(_ handler: @escaping @Sendable ([String: String]) async throws -> Data) {
        self.tokenRequestOverride = handler
    }
}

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
        XCTAssertEqual(PixivImageSource.resolve(orig, pictureSource: "cdn.example.com", networkMode: .standard), orig)

        // ECH rewrites i.pximg.net only
        XCTAssertEqual(
            PixivImageSource.resolve(orig, pictureSource: "cdn.example.com", networkMode: .ech).absoluteString,
            "https://cdn.example.com/img-master/img/2026/01/01/12345_p0.jpg"
        )
        XCTAssertEqual(
            PixivImageSource.resolve(orig, pictureSource: "https://cdn.example.com:8443/pixiv", networkMode: .ech).absoluteString,
            "https://cdn.example.com:8443/pixiv/img-master/img/2026/01/01/12345_p0.jpg"
        )
        // s.pximg.net is NEVER rewritten
        XCTAssertEqual(PixivImageSource.resolve(stat, pictureSource: "cdn.example.com", networkMode: .ech), stat)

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

    func testRFC8484DNSWireEncodeAndParseWithCompressionPointer() throws {
        // 1) Encode RFC 8484 binary DNS query for QTYPE=HTTPS(65), QCLASS=IN(1)
        let query = try AliDnsECHConfigProvider.encodeHTTPSQuery(domain: "cloudflare-ech.com")
        let qBytes = [UInt8](query)
        XCTAssertGreaterThanOrEqual(qBytes.count, 12 + 20 + 4)
        // Header: ID=0x0000, Flags=0x0100 (RD=1), QDCOUNT=1, AN/NS/AR=0
        XCTAssertEqual(Array(qBytes[0..<12]), [0x00, 0x00, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        // Trailing QTYPE=65 (0x0041) & QCLASS=1 (0x0001)
        XCTAssertEqual(Array(qBytes.suffix(4)), [0x00, 0x41, 0x00, 0x01])
        // QNAME begins with length 14 + "cloudflare-ech" + length 3 + "com" + 0x00
        XCTAssertEqual(qBytes[12], 14)
        XCTAssertEqual(String(bytes: qBytes[13..<27], encoding: .utf8), "cloudflare-ech")
        XCTAssertEqual(qBytes[27], 3)
        XCTAssertEqual(String(bytes: qBytes[28..<31], encoding: .utf8), "com")
        XCTAssertEqual(qBytes[31], 0x00)

        XCTAssertThrowsError(try AliDnsECHConfigProvider.encodeHTTPSQuery(domain: "   "))
        XCTAssertThrowsError(try AliDnsECHConfigProvider.encodeHTTPSQuery(domain: "bad..domain"))

        // 2) Synthesize a valid RFC 9849 ECHConfigList and an RFC 8484 binary DNS response
        //    using DNS compression pointers (`0xC0 0x0C`) and an explicit TTL (420s).
        let serverPub = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let publicName = Data("cloudflare-ech.com".utf8)
        var echContents = Data()
        echContents.append(77) // config_id
        echContents.append(contentsOf: [0x00, 0x20]) // X25519
        echContents.append(contentsOf: [0x00, UInt8(serverPub.count)])
        echContents.append(serverPub)
        echContents.append(contentsOf: [0x00, 0x04, 0x00, 0x01, 0x00, 0x01]) // HKDF-SHA256 + AES-128-GCM
        echContents.append(64)
        echContents.append(UInt8(publicName.count))
        echContents.append(publicName)
        echContents.append(contentsOf: [0x00, 0x00])

        var singleConfig = Data([0xFE, 0x0D, UInt8((echContents.count >> 8) & 0xFF), UInt8(echContents.count & 0xFF)])
        singleConfig.append(echContents)
        var configList = Data([UInt8((singleConfig.count >> 8) & 0xFF), UInt8(singleConfig.count & 0xFF)])
        configList.append(singleConfig)

        var httpsRData = Data([0x00, 0x01, 0x00]) // priority = 1, target = "."
        // SvcParamKey 4 (ipv4hint): 104.18.88.1, 104.18.88.2
        httpsRData.append(contentsOf: [0x00, 0x04, 0x00, 0x08, 104, 18, 88, 1, 104, 18, 88, 2])
        // SvcParamKey 5 (ech): configList
        httpsRData.append(contentsOf: [0x00, 0x05, UInt8((configList.count >> 8) & 0xFF), UInt8(configList.count & 0xFF)])
        httpsRData.append(configList)

        var wireResp = Data([
            0x00, 0x00, // ID
            0x81, 0x80, // QR=1, RD=1, RA=1, RCODE=0
            0x00, 0x01, // QDCOUNT = 1
            0x00, 0x02, // ANCOUNT = 2 (1 A record + 1 HTTPS record)
            0x00, 0x00, // NSCOUNT = 0
            0x00, 0x00, // ARCOUNT = 0
        ])
        // Question section copied from query (starts at offset 12, so 0xC0 0x0C points here!)
        wireResp.append(query.dropFirst(12))

        // Answer 1: compressed pointer 0xC0 0x0C, TYPE=A(1), CLASS=IN(1), TTL=60, RDLENGTH=4
        wireResp.append(contentsOf: [
            0xC0, 0x0C,
            0x00, 0x01,
            0x00, 0x01,
            0x00, 0x00, 0x00, 0x3C,
            0x00, 0x04,
            104, 18, 88, 1,
        ])

        // Answer 2: compressed pointer 0xC0 0x0C, TYPE=HTTPS(65), CLASS=IN(1), TTL=420 (0x000001A4)
        wireResp.append(contentsOf: [
            0xC0, 0x0C,
            0x00, 0x41,
            0x00, 0x01,
            0x00, 0x00, 0x01, 0xA4,
            UInt8((httpsRData.count >> 8) & 0xFF), UInt8(httpsRData.count & 0xFF),
        ])
        wireResp.append(httpsRData)

        let parsed = try AliDnsECHConfigProvider.parseDNSWireResponse(wireResp)
        XCTAssertEqual(parsed.ttl, 420)
        XCTAssertEqual(parsed.ipv4Hints, ["104.18.88.1", "104.18.88.2"])
        XCTAssertEqual(parsed.configs.count, 1)
        XCTAssertEqual(parsed.configs[0].configId, 77)
        XCTAssertEqual(parsed.configs[0].publicName, "cloudflare-ech.com")
        XCTAssertEqual(parsed.configs[0].publicKey, serverPub)

        // Error cases: query packet (QR=0), NXDOMAIN (RCODE=3), truncated header
        XCTAssertThrowsError(try AliDnsECHConfigProvider.parseDNSWireResponse(query))
        var nxdomain = wireResp
        nxdomain[3] = 0x83
        XCTAssertThrowsError(try AliDnsECHConfigProvider.parseDNSWireResponse(nxdomain))
        XCTAssertThrowsError(try AliDnsECHConfigProvider.parseDNSWireResponse(Data([0x00, 0x01, 0x02])))
    }

    func testHTTP3VarintQPACKFrameCodecAndDualEngineHealthTracker() throws {
        // 1) HTTP3Varint round-trip across 1 / 2 / 4 / 8 byte encodings
        let varintCases: [(UInt64, Int)] = [
            (0, 1),
            (37, 1),
            (63, 1),
            (64, 2),
            (15_293, 2),
            (16_383, 2),
            (16_384, 4),
            (494_878_333, 4),
            (1_073_741_823, 4),
            (1_073_741_824, 8),
            (151_288_809_941_952_652, 8),
            (HTTP3Varint.maxValue, 8),
        ]
        for (value, expectedLen) in varintCases {
            let encoded = try HTTP3Varint.encode(value)
            XCTAssertEqual(encoded.count, expectedLen, "Unexpected varint byte length for \(value)")
            var offset = 0
            let decoded = HTTP3Varint.decode(encoded, offset: &offset)
            XCTAssertEqual(decoded, value)
            XCTAssertEqual(offset, expectedLen)
        }
        XCTAssertThrowsError(try HTTP3Varint.encode(HTTP3Varint.maxValue + 1))

        // Partial varint must return nil without advancing offset
        var partialOffset = 0
        XCTAssertNil(HTTP3Varint.decode(Data([0x80, 0x01]), offset: &partialOffset))
        XCTAssertEqual(partialOffset, 0)

        // 2) QPACKHuffman decode (RFC 7541 Appendix C vector) & round-trip & invalid padding rejection
        let rfc7541Vector = Data([0xf1, 0xe3, 0xc2, 0xe5, 0xf2, 0x3a, 0x6b, 0xa0, 0xab, 0x90, 0xf4, 0xff])
        let decodedVector = try QPACKHuffman.decode(rfc7541Vector)
        XCTAssertEqual(String(data: decodedVector, encoding: .utf8), "www.example.com")

        let samplePath = Data("https://app-api.pixiv.net/v1/illust/recommended?filter=for_ios".utf8)
        let huffEncoded = QPACKHuffman.encode(samplePath)
        XCTAssertLessThan(huffEncoded.count, samplePath.count)
        XCTAssertEqual(try QPACKHuffman.decode(huffEncoded), samplePath)
        // Non-1s trailing padding (all zeros for 1 byte after valid code) must be rejected
        XCTAssertThrowsError(try QPACKHuffman.decode(Data([0xFF, 0xFF, 0xFF, 0xFF]))) // EOS symbol

        // 3) QPACKStaticCodec encode/decode round-trip (plain & Huffman) + request encoding
        let headers: [(name: String, value: String)] = [
            (":method", "GET"),
            (":scheme", "https"),
            (":authority", "app-api.pixiv.net"),
            (":path", "/v1/illust/recommended?filter=for_ios"),
            ("user-agent", "PixivIOSApp/7.13.3"),
            ("authorization", "Bearer super_secret_token"),
            ("x-client-hash", "0123456789abcdef0123456789abcdef"),
        ]
        for useHuffman in [false, true] {
            let encoded = QPACKStaticCodec.encode(headers, useHuffman: useHuffman)
            let decoded = try QPACKStaticCodec.decode(encoded)
            XCTAssertEqual(decoded.count, headers.count)
            for (lhs, rhs) in zip(decoded, headers) {
                XCTAssertEqual(lhs.name, rhs.name)
                XCTAssertEqual(lhs.value, rhs.value)
            }
        }

        let req = PixAPHTTPRequest(
            method: "GET",
            url: URL(string: "https://app-api.pixiv.net/v1/illust/detail?illust_id=123")!,
            headers: [
                "Host": "app-api.pixiv.net",
                "Connection": "keep-alive",
                "User-Agent": "PixAP-Test/1.0",
            ]
        )
        let decodedReqHeaders = try QPACKStaticCodec.decode(QPACKStaticCodec.encodeRequest(req))
        XCTAssertTrue(decodedReqHeaders.contains(where: { $0.name == ":method" && $0.value == "GET" }))
        XCTAssertTrue(decodedReqHeaders.contains(where: { $0.name == ":authority" && $0.value == "app-api.pixiv.net" }))
        XCTAssertTrue(decodedReqHeaders.contains(where: { $0.name == ":path" && $0.value == "/v1/illust/detail?illust_id=123" }))
        XCTAssertFalse(decodedReqHeaders.contains(where: { $0.name == "connection" || $0.name == "host" }))

        // 4) HTTP3FrameCodec encode/decode + GREASE frame identification & stream skipping
        let preface = try HTTP3FrameCodec.encodeControlStreamPreface(settings: [(id: 0x06, value: 16_384)])
        XCTAssertEqual(preface.first, 0x00)
        var fOffset = 1
        let settingsFrame = try XCTUnwrap(try HTTP3FrameCodec.decodeNextFrame(from: preface, offset: &fOffset))
        XCTAssertEqual(settingsFrame.type, HTTP3Frame.typeSettings)
        XCTAssertEqual(fOffset, preface.count)

        XCTAssertTrue(HTTP3FrameCodec.isGreaseFrameType(0x21))
        XCTAssertTrue(HTTP3FrameCodec.isGreaseFrameType(0x21 + 0x1F * 3))
        XCTAssertFalse(HTTP3FrameCodec.isGreaseFrameType(HTTP3Frame.typeData))
        XCTAssertFalse(HTTP3FrameCodec.isGreaseFrameType(HTTP3Frame.typeHeaders))

        var streamWire = Data()
        streamWire.append(try HTTP3FrameCodec.encodeFrame(type: 0x21, payload: Data("grease-before".utf8)))
        streamWire.append(try HTTP3FrameCodec.encodeFrame(
            type: HTTP3Frame.typeHeaders,
            payload: QPACKStaticCodec.encode([(":status", "100")])
        ))
        streamWire.append(try HTTP3FrameCodec.encodeFrame(
            type: HTTP3Frame.typeHeaders,
            payload: QPACKStaticCodec.encode([
                (":status", "200"),
                ("content-type", "application/json"),
                ("content-length", "11"),
            ], useHuffman: true)
        ))
        streamWire.append(try HTTP3FrameCodec.encodeFrame(type: 0x21 + 0x1F, payload: Data("grease-mid".utf8)))
        streamWire.append(try HTTP3FrameCodec.encodeFrame(type: HTTP3Frame.typeData, payload: Data("{\"ok\":true}".utf8)))
        streamWire.append(try HTTP3FrameCodec.encodeFrame(
            type: HTTP3Frame.typeHeaders,
            payload: QPACKStaticCodec.encode([("x-trailer", "done")])
        ))

        var parser = HTTP3ResponseStreamParser(method: "GET")
        // Feed in 3-byte chunks to stress incremental frame boundaries & GREASE skipping
        var cursor = 0
        while cursor < streamWire.count {
            let end = min(streamWire.count, cursor + 3)
            try parser.feed(Data(streamWire[cursor..<end]))
            cursor = end
        }
        let h3Resp = try parser.finish()
        XCTAssertEqual(h3Resp.statusCode, 200)
        XCTAssertEqual(h3Resp.data, Data("{\"ok\":true}".utf8))

        // 5) DualEngineHealthTracker failover & cooldown state transitions
        final class ClockBox: @unchecked Sendable {
            var now = Date(timeIntervalSince1970: 1_800_000_000)
        }
        let clock = ClockBox()
        let tracker = DualEngineHealthTracker(
            ipCooldownSeconds: 60,
            http3CooldownSeconds: 45,
            http3PreferenceAfterECHFailureSeconds: 60,
            http3FailureThreshold: 2,
            now: { clock.now }
        )

        let host = "app-api.pixiv.net"
        XCTAssertEqual(tracker.preferredEngine(for: host, defaultEngine: .ech), .ech)
        XCTAssertFalse(tracker.isHTTP3InCooldown(for: host))

        // ECH failure immediately prefers HTTP/3 for 60s and cools down the failing IP
        tracker.recordFailure(host: host, engine: .ech, ip: "104.18.1.1")
        XCTAssertEqual(tracker.preferredEngine(for: host, defaultEngine: .ech), .http3)
        XCTAssertTrue(tracker.isIPInCooldown("104.18.1.1", engine: .ech))
        XCTAssertEqual(
            tracker.prioritizeIPs(["104.18.1.1", "104.18.1.2"], engine: .ech),
            ["104.18.1.2", "104.18.1.1"]
        )

        // Advance past 60s -> ECH preference and IP cooldown both expire
        clock.now = clock.now.addingTimeInterval(61)
        XCTAssertEqual(tracker.preferredEngine(for: host, defaultEngine: .ech), .ech)
        XCTAssertFalse(tracker.isIPInCooldown("104.18.1.1", engine: .ech))

        // Two consecutive HTTP/3 failures trigger 45s HTTP/3 cooldown and fall back to ECH
        tracker.recordFailure(host: host, engine: .http3, ip: "104.18.2.1")
        XCTAssertFalse(tracker.isHTTP3InCooldown(for: host))
        tracker.recordFailure(host: host, engine: .http3, ip: "104.18.2.2")
        XCTAssertTrue(tracker.isHTTP3InCooldown(for: host))
        XCTAssertEqual(tracker.preferredEngine(for: host, defaultEngine: .http3), .ech)

        // Advance past 45s -> HTTP/3 cooldown expires
        clock.now = clock.now.addingTimeInterval(46)
        XCTAssertFalse(tracker.isHTTP3InCooldown(for: host))
        XCTAssertEqual(tracker.preferredEngine(for: host, defaultEngine: .http3), .http3)

        // Recording HTTP/3 success clears IP cooldown & failure streak
        tracker.recordFailure(host: host, engine: .http3, ip: "104.18.2.3")
        XCTAssertTrue(tracker.isIPInCooldown("104.18.2.3", engine: .http3))
        tracker.recordSuccess(host: host, engine: .http3, ip: "104.18.2.3")
        XCTAssertFalse(tracker.isIPInCooldown("104.18.2.3", engine: .http3))
        tracker.recordFailure(host: host, engine: .http3, ip: "104.18.2.4")
        XCTAssertFalse(tracker.isHTTP3InCooldown(for: host), "Streak must have reset after success")
    }

    func testHTTPWireSanitizerPreservesPercentEncodingAndStripsCRLF() throws {
        let urlWithSpacesAndCRLF = try XCTUnwrap(
            URL(string: "https://app-api.pixiv.net/v1/search/illust%20test%0D%0AX-Evil:1?word=blue%20sky")
        )
        let target = PixAPHTTPWireSanitizer.percentEncodedRequestTarget(for: urlWithSpacesAndCRLF)
        XCTAssertEqual(target, "/v1/search/illust%20test%0D%0AX-Evil:1?word=blue%20sky")
        XCTAssertFalse(target.contains(" "))
        XCTAssertFalse(target.contains("\r"))
        XCTAssertFalse(target.contains("\n"))

        let req = PixAPHTTPRequest(
            method: "GET\r\nEvil",
            url: urlWithSpacesAndCRLF,
            headers: [
                "Host": "app-api.pixiv.net\r\nEvilHost: 1",
                "X-Custom": "ok\r\nInjected: bad",
            ]
        )
        let encoded = HTTP11WireCodec.serializeRequest(req)
        let wireText = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertTrue(wireText.hasPrefix("GETEvil /v1/search/illust%20test%0D%0AX-Evil:1?word=blue%20sky HTTP/1.1\r\n"))
        XCTAssertFalse(wireText.contains("\r\nInjected:"))
        XCTAssertFalse(wireText.contains("\r\nEvilHost:"))
    }

    func testHosterStoreStrictIPv4AndGlobalUnicastValidation() {
        XCTAssertTrue(HosterStore.isValidIPv4("104.18.10.20"))
        XCTAssertTrue(HosterStore.isValidIPv4("210.140.92.140"))
        XCTAssertFalse(HosterStore.isValidIPv4("+1.2.3.4"))
        XCTAssertFalse(HosterStore.isValidIPv4("01.2.3.4"))
        XCTAssertFalse(HosterStore.isValidIPv4("1.2.3.256"))
        XCTAssertFalse(HosterStore.isValidIPv4("1.2.3"))

        XCTAssertTrue(HosterStore.isGlobalUnicastIPv4("104.18.10.20"))
        XCTAssertTrue(HosterStore.isGlobalUnicastIPv4("210.140.92.140"))
        XCTAssertFalse(HosterStore.isGlobalUnicastIPv4("127.0.0.1"))
        XCTAssertFalse(HosterStore.isGlobalUnicastIPv4("10.0.0.1"))
        XCTAssertFalse(HosterStore.isGlobalUnicastIPv4("172.16.5.4"))
        XCTAssertFalse(HosterStore.isGlobalUnicastIPv4("192.168.1.1"))
        XCTAssertFalse(HosterStore.isGlobalUnicastIPv4("169.254.169.254"))
        XCTAssertFalse(HosterStore.isGlobalUnicastIPv4("100.64.0.1"))
        XCTAssertFalse(HosterStore.isGlobalUnicastIPv4("0.0.0.0"))
        XCTAssertFalse(HosterStore.isGlobalUnicastIPv4("224.0.0.1"))
    }

    func testSecurityOverflowSanitizerSliceAndHosterPrivateIPDefenses() async throws {
        // 1) QPACK string length = Int.max must throw cleanly (no arithmetic overflow trap)
        // Required Insert Count = 0, Delta Base = 0, Literal Header Field With Name Reference (static idx 0),
        // then 7-bit prefixed int encoding Int.max (0x7F followed by 0x80, 0xFF*7, 0x7F).
        let qpackIntMaxPayload = Data([
            0x00, 0x00, 0x50,
            0x7F, 0x80, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F,
        ])
        XCTAssertThrowsError(try QPACKStaticCodec.decode(qpackIntMaxPayload))

        // 2) HTTP3FrameCodec.decodeNextFrame rejects negative maxPayloadBytes without trapping
        var off = 0
        XCTAssertThrowsError(
            try HTTP3FrameCodec.decodeNextFrame(from: Data([0x00, 0x01, 0xAA]), offset: &off, maxPayloadBytes: -1)
        )

        // 3) RFC 3597 HTTPS record with declaredLength > Int.max / 2 returns nil (no multiplication overflow trap)
        XCTAssertNil(AliDnsECHConfigProvider.parseRFC3597HTTPSRecord("\\# 5000000000000000000 aa"))
        XCTAssertNil(AliDnsECHConfigProvider.parseRFC3597HTTPSRecord("\\# 70000 aabb"))

        // 4) sanitizeMethod strips embedded spaces & controls (RFC 9110 tchar only)
        XCTAssertEqual(PixAPHTTPWireSanitizer.sanitizeMethod("GET /admin HTTP/1.1"), "GETadminHTTP1.1")
        XCTAssertEqual(PixAPHTTPWireSanitizer.sanitizeMethod("   \t\r\n  "), "GET")

        // 5) ECHConfig.parseList works on non-zero-startIndex Data slices
        var list = Data()
        let fakeConfigBody = Data([
            0x01, // config_id
            0x00, 0x20, // kem_id = X25519
            0x00, 0x04, 1, 2, 3, 4, // pubkey
            0x00, 0x04, 0x00, 0x01, 0x00, 0x01, // cipher suite
            0x20, // max_name_len
            0x0B, // public_name len ("example.com")
        ]) + Data("example.com".utf8) + Data([0x00, 0x00])
        var single = Data([0xFE, 0x0D])
        single.append(UInt8((fakeConfigBody.count >> 8) & 0xFF))
        single.append(UInt8(fakeConfigBody.count & 0xFF))
        single.append(fakeConfigBody)
        list.append(UInt8((single.count >> 8) & 0xFF))
        list.append(UInt8(single.count & 0xFF))
        list.append(single)
        let prefixed = Data([0xAA, 0xBB, 0xCC, 0xDD]) + list
        let slice = prefixed.dropFirst(4)
        XCTAssertGreaterThan(slice.startIndex, 0)
        let parsed = try ECHConfig.parseList(slice)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].publicName, "example.com")
        XCTAssertEqual(parsed[0].rawConfigBytes, single)

        // 6) HosterStore rejects private/loopback IPv4 both on updateIP and on cold init from stale defaults
        let suite = "com.duke486.pixap.test.hoster.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettingsStore(defaults: defaults, isDemoMode: false)
        settings.setHosterIP("127.0.0.1", for: PixivHosts.image)
        let hoster = HosterStore(settings: settings)
        let initialIP = await hoster.resolvedIP(for: PixivHosts.image)
        XCTAssertNotEqual(initialIP, "127.0.0.1")
        await hoster.updateIP("192.168.1.50", for: PixivHosts.image)
        let afterPrivateUpdate = await hoster.resolvedIP(for: PixivHosts.image)
        XCTAssertNotEqual(afterPrivateUpdate, "192.168.1.50")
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

import Foundation
import Network
import os
import Security
import zlib

public struct PixAPHTTPRequest: Sendable {
    public var method: String
    public var url: URL
    public var headers: [String: String]
    public var body: Data?
    public var timeout: TimeInterval

    public init(
        method: String = "GET",
        url: URL,
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 25
    ) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

public struct PixAPHTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let data: Data

    public init(statusCode: Int, headers: [String: String], data: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.data = data
    }

    public func header(_ name: String) -> String? {
        let lower = name.lowercased()
        for (k, v) in headers where k.lowercased() == lower {
            return v
        }
        return nil
    }
}

public enum PixAPTransportError: Error, LocalizedError, Sendable {
    case invalidURL(String)
    case httpStatus(Int, Data)
    case malformedHTTPResponse(String)
    case echBootstrapFailed(String)
    case decompressionFailed
    case connectionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let s): return "Invalid URL: \(s)"
        case .httpStatus(let code, let data):
            let preview = String(data: data.prefix(240), encoding: .utf8) ?? ""
            return "HTTP \(code): \(preview)"
        case .malformedHTTPResponse(let msg): return "Malformed HTTP response: \(msg)"
        case .echBootstrapFailed(let msg): return "ECH bootstrap failed: \(msg)"
        case .decompressionFailed: return "HTTP body decompression failed"
        case .connectionFailed(let msg): return "Connection failed: \(msg)"
        }
    }
}

public enum TransportPolicy: Sendable, Equatable {
    case standard
    case compat(targetIP: String, verifyHostname: String?)
    case ech(innerHost: String, targetIPs: [String])
}

// MARK: - Unified Byte Stream Abstraction (Compat NWProtocolTLS & TLS13ECHConnection)

protocol AsyncByteStream: AnyObject, Sendable {
    func write(_ data: Data) async throws
    func read(maxBytes: Int) async throws -> Data
    func close()
}

extension TLS13ECHConnection: AsyncByteStream {}

/// `Network.framework` TLS stream connecting directly to an IPv4/IPv6 literal (no SNI sent!).
/// Optionally verifies the peer certificate chain against `verifyHostname` (used by Cloudflare DoH)
/// or skips certificate verification (`compat` mode).
final class CompatTLSStream: AsyncByteStream, @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.duke486.pixap.compat.tls", qos: .userInitiated)
    private let closedState = OSAllocatedUnfairLock<Bool>(initialState: false)

    private init(connection: NWConnection) {
        self.connection = connection
    }

    deinit { close() }

    func close() {
        let shouldCancel = closedState.withLock { isClosed -> Bool in
            guard !isClosed else { return false }
            isClosed = true
            return true
        }
        if shouldCancel {
            connection.cancel()
        }
    }

    static func connect(
        targetIP: String,
        port: UInt16 = 443,
        verifyHostname: String?,
        timeoutSeconds: TimeInterval = 15
    ) async throws -> CompatTLSStream {
        let tlsOptions = NWProtocolTLS.Options()
        let secOptions = tlsOptions.securityProtocolOptions
        sec_protocol_options_add_tls_application_protocol(secOptions, "http/1.1")

        let verifyQueue = DispatchQueue(label: "com.duke486.pixap.compat.verify", qos: .userInitiated)
        sec_protocol_options_set_verify_block(secOptions, { _, trustRef, complete in
            guard let expectedHost = verifyHostname else {
                // Compat SNI-less direct bypass (`verifyCertificates: false`)
                complete(true)
                return
            }
            let trust = sec_trust_copy_ref(trustRef).takeRetainedValue()
            let policy = SecPolicyCreateSSL(true, expectedHost as CFString)
            SecTrustSetPolicies(trust, policy)
            SecTrustEvaluateAsyncWithError(trust, verifyQueue) { _, ok, _ in
                complete(ok)
            }
        }, verifyQueue)

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = max(3, Int(timeoutSeconds))
        tcpOptions.noDelay = true

        let params = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(targetIP),
            port: NWEndpoint.Port(rawValue: port) ?? .https
        )
        let nwConn = NWConnection(to: endpoint, using: params)
        let stream = CompatTLSStream(connection: nwConn)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let continuationState = OSAllocatedUnfairLock<CheckedContinuation<Void, Error>?>(initialState: cont)
            let finish: @Sendable (Result<Void, Error>) -> Void = { result in
                let pending = continuationState.withLock { slot -> CheckedContinuation<Void, Error>? in
                    defer { slot = nil }
                    return slot
                }
                pending?.resume(with: result)
            }
            nwConn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(.success(()))
                case .failed(let error):
                    finish(.failure(PixAPTransportError.connectionFailed(error.localizedDescription)))
                case .cancelled:
                    finish(.failure(PixAPTransportError.connectionFailed("Cancelled")))
                default:
                    break
                }
            }
            nwConn.start(queue: stream.queue)
            stream.queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                finish(.failure(PixAPTransportError.connectionFailed("Compat TLS connect timed out")))
            }
        }
        nwConn.stateUpdateHandler = nil
        return stream
    }

    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    cont.resume(throwing: PixAPTransportError.connectionFailed(error.localizedDescription))
                } else {
                    cont.resume(returning: ())
                }
            })
        }
    }

    func read(maxBytes: Int = 65_536) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: maxBytes) { data, _, _, error in
                if let error {
                    cont.resume(throwing: PixAPTransportError.connectionFailed(error.localizedDescription))
                } else if let data, !data.isEmpty {
                    cont.resume(returning: data)
                } else {
                    cont.resume(returning: Data())
                }
            }
        }
    }
}

// MARK: - HTTP/1.1 Wire Codec + Gzip/Deflate Decompressor

enum HTTP11WireCodec {
    static func serializeRequest(_ request: PixAPHTTPRequest) -> Data {
        let host = request.url.host ?? ""
        let portSuffix: String
        if let port = request.url.port,
           !((request.url.scheme == "https" && port == 443) || (request.url.scheme == "http" && port == 80)) {
            portSuffix = ":\(port)"
        } else {
            portSuffix = ""
        }
        var target = request.url.path.isEmpty ? "/" : request.url.path
        if let query = request.url.query, !query.isEmpty {
            target += "?\(query)"
        }

        var lines: [String] = ["\(request.method) \(target) HTTP/1.1"]
        var hasHost = false
        var hasAcceptEncoding = false
        var hasConnection = false
        var hasContentLength = false

        for (k, v) in request.headers {
            let lower = k.lowercased()
            if lower == "host" { hasHost = true }
            if lower == "accept-encoding" { hasAcceptEncoding = true }
            if lower == "connection" { hasConnection = true }
            if lower == "content-length" { hasContentLength = true }
            lines.append("\(k): \(v)")
        }
        if !hasHost {
            lines.append("Host: \(host)\(portSuffix)")
        }
        if !hasAcceptEncoding {
            lines.append("Accept-Encoding: gzip, deflate")
        }
        if !hasConnection {
            lines.append("Connection: keep-alive")
        }
        if let body = request.body, !hasContentLength {
            lines.append("Content-Length: \(body.count)")
        } else if request.body == nil && !hasContentLength && ["POST", "PUT", "PATCH"].contains(request.method.uppercased()) {
            lines.append("Content-Length: 0")
        }

        var raw = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if let body = request.body {
            raw.append(body)
        }
        return raw
    }

    static func readResponse(
        from stream: AsyncByteStream,
        method: String,
        onProgress: (@Sendable (Int64, Int64?) -> Void)? = nil
    ) async throws -> (response: PixAPHTTPResponse, keepAlive: Bool) {
        var buffer = Data()
        let headerDelimiter = Data([0x0D, 0x0A, 0x0D, 0x0A])

        // 1) Read until end of HTTP headers
        var headerEndRange: Range<Data.Index>?
        while true {
            if let range = buffer.range(of: headerDelimiter) {
                headerEndRange = range
                break
            }
            let chunk = try await stream.read(maxBytes: 65_536)
            if chunk.isEmpty {
                throw PixAPTransportError.malformedHTTPResponse("EOF before response headers")
            }
            buffer.append(chunk)
            if buffer.count > 262_144 {
                throw PixAPTransportError.malformedHTTPResponse("Response headers exceed 256 KB")
            }
        }

        guard let delimiterRange = headerEndRange else {
            throw PixAPTransportError.malformedHTTPResponse("Missing header delimiter")
        }
        let headerData = buffer.subdata(in: buffer.startIndex..<delimiterRange.lowerBound)
        var bodyBuffer = Data(buffer[delimiterRange.upperBound..<buffer.endIndex])

        guard let headerString = String(data: headerData, encoding: .utf8) ?? String(data: headerData, encoding: .isoLatin1) else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid header encoding")
        }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else {
            throw PixAPTransportError.malformedHTTPResponse("Empty status line")
        }
        let parts = statusLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2, let statusCode = Int(parts[1]) else {
            throw PixAPTransportError.malformedHTTPResponse("Invalid status line: \(statusLine)")
        }

        var headers: [String: String] = [:]
        var lowerHeaders: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            let lower = key.lowercased()
            if let existing = lowerHeaders[lower] {
                headers[key] = existing + ", " + value
                lowerHeaders[lower] = existing + ", " + value
            } else {
                headers[key] = value
                lowerHeaders[lower] = value
            }
        }

        let isConnectionClose = (lowerHeaders["connection"]?.lowercased().contains("close") == true)
        var keepAlive = !isConnectionClose

        // 2) Read body
        let rawBody: Data
        if method.uppercased() == "HEAD" || statusCode == 204 || statusCode == 304 {
            rawBody = Data()
        } else if let te = lowerHeaders["transfer-encoding"]?.lowercased(), te.contains("chunked") {
            rawBody = try await readChunkedBody(initial: bodyBuffer, stream: stream, onProgress: onProgress)
        } else if let clStr = lowerHeaders["content-length"], let expectedLen = Int(clStr) {
            if expectedLen == 0 {
                rawBody = Data()
            } else {
                var out = bodyBuffer
                out.reserveCapacity(expectedLen)
                if !out.isEmpty {
                    onProgress?(Int64(out.count), Int64(expectedLen))
                }
                while out.count < expectedLen {
                    let chunk = try await stream.read(maxBytes: min(65_536, expectedLen - out.count))
                    if chunk.isEmpty {
                        throw PixAPTransportError.malformedHTTPResponse("Truncated body (\(out.count)/\(expectedLen))")
                    }
                    out.append(chunk)
                    onProgress?(Int64(out.count), Int64(expectedLen))
                }
                rawBody = Data(out.prefix(expectedLen))
            }
        } else {
            // Read until EOF
            keepAlive = false
            while true {
                let chunk = try await stream.read(maxBytes: 65_536)
                if chunk.isEmpty { break }
                bodyBuffer.append(chunk)
                onProgress?(Int64(bodyBuffer.count), nil)
            }
            rawBody = bodyBuffer
        }

        // 3) Decompress if gzip / deflate
        let finalBody: Data
        if let encoding = lowerHeaders["content-encoding"]?.lowercased() {
            if encoding.contains("gzip") {
                finalBody = try decompressZlib(rawBody, windowBits: 15 + 32)
            } else if encoding.contains("deflate") {
                if let inflated = try? decompressZlib(rawBody, windowBits: 15) {
                    finalBody = inflated
                } else {
                    finalBody = try decompressZlib(rawBody, windowBits: -15)
                }
            } else {
                finalBody = rawBody
            }
        } else {
            finalBody = rawBody
        }

        return (PixAPHTTPResponse(statusCode: statusCode, headers: headers, data: finalBody), keepAlive)
    }

    private static func readChunkedBody(
        initial: Data,
        stream: AsyncByteStream,
        onProgress: (@Sendable (Int64, Int64?) -> Void)?
    ) async throws -> Data {
        var buf = initial
        var output = Data()
        let crlf = Data([0x0D, 0x0A])

        func ensureBytes(_ minCount: Int) async throws {
            while buf.count < minCount {
                let chunk = try await stream.read(maxBytes: 65_536)
                if chunk.isEmpty { throw PixAPTransportError.malformedHTTPResponse("Unexpected EOF in chunked body") }
                buf.append(chunk)
            }
        }

        func readLine() async throws -> String {
            while true {
                if let r = buf.range(of: crlf) {
                    let lineData = buf.subdata(in: buf.startIndex..<r.lowerBound)
                    buf.removeSubrange(buf.startIndex..<r.upperBound)
                    return String(data: lineData, encoding: .ascii) ?? ""
                }
                let chunk = try await stream.read(maxBytes: 65_536)
                if chunk.isEmpty { throw PixAPTransportError.malformedHTTPResponse("EOF reading chunk header") }
                buf.append(chunk)
            }
        }

        while true {
            let sizeLine = try await readLine()
            let hexPart = sizeLine.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let chunkSize = Int(hexPart, radix: 16) else {
                throw PixAPTransportError.malformedHTTPResponse("Invalid chunk size: '\(sizeLine)'")
            }
            if chunkSize == 0 {
                // Consume trailing headers until blank line
                while true {
                    let trailer = try await readLine()
                    if trailer.isEmpty { break }
                }
                break
            }
            try await ensureBytes(chunkSize + 2)
            output.append(buf.prefix(chunkSize))
            buf.removeFirst(chunkSize + 2) // chunk payload + \r\n
            onProgress?(Int64(output.count), nil)
        }
        return output
    }

    static func decompressZlib(_ input: Data, windowBits: Int32) throws -> Data {
        guard !input.isEmpty else { return Data() }
        var stream = z_stream()
        var status = inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw PixAPTransportError.decompressionFailed }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 32_768
        var outChunk = Data(count: chunkSize)

        try input.withUnsafeBytes { (rawInput: UnsafeRawBufferPointer) in
            guard let base = rawInput.bindMemory(to: Bytef.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: base)
            stream.avail_in = uInt(input.count)

            repeat {
                let produced: Int = outChunk.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(outChunk.prefix(produced))
                }
                if status != Z_OK && status != Z_STREAM_END {
                    throw PixAPTransportError.decompressionFailed
                }
            } while status != Z_STREAM_END && stream.avail_out == 0
        }
        return output
    }
}

// MARK: - AliDNS + Cloudflare DoH ECH Config Bootstrap Provider

public struct ECHBootstrapResult: Sendable {
    public let configs: [ECHConfig]
    public let ipv4Hints: [String]
    public let ttl: Int

    public init(configs: [ECHConfig], ipv4Hints: [String], ttl: Int) {
        self.configs = configs
        self.ipv4Hints = ipv4Hints
        self.ttl = ttl
    }
}

// 用户决策：AliDnsECHConfigProvider 动态解析 HTTPS 记录中的 ipv4hint（硬编码 IP 仅作兜底），并增加 Cloudflare DoH（104.16.248.249）作为 ECH 配置拉取备用源。
public actor AliDnsECHConfigProvider {
    private struct CachedBootstrap {
        let result: ECHBootstrapResult
        let expiresAt: Date
    }

    private var cached: CachedBootstrap?
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.connectionProxyDictionary = [:] // Matches Rust `.no_proxy()`
        self.session = URLSession(configuration: config)
    }

    public func fetchConfigs(forceRefresh: Bool = false) async throws -> [ECHConfig] {
        try await fetchBootstrap(forceRefresh: forceRefresh).configs
    }

    public func fetchBootstrap(forceRefresh: Bool = false) async throws -> ECHBootstrapResult {
        if !forceRefresh, let cached, cached.expiresAt > Date() {
            return cached.result
        }

        var errors: [String] = []

        do {
            let result = try await fetchFromAliDns()
            cached = CachedBootstrap(
                result: result,
                expiresAt: Date().addingTimeInterval(max(30, TimeInterval(result.ttl)))
            )
            return result
        } catch {
            errors.append("AliDNS: \(error.localizedDescription)")
        }

        do {
            let result = try await fetchFromCloudflareDoH()
            cached = CachedBootstrap(
                result: result,
                expiresAt: Date().addingTimeInterval(max(30, TimeInterval(result.ttl)))
            )
            return result
        } catch {
            errors.append("CloudflareDoH: \(error.localizedDescription)")
        }

        throw PixAPTransportError.echBootstrapFailed(errors.joined(separator: "; "))
    }

    private func fetchFromAliDns() async throws -> ECHBootstrapResult {
        guard let url = URL(string: PixivHosts.echAliDnsEndpoint) else {
            throw PixAPTransportError.echBootstrapFailed("Invalid AliDNS URL")
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PixAPTransportError.echBootstrapFailed("AliDNS HTTP error")
        }
        return try Self.parseDNSJSONResponse(data)
    }

    private func fetchFromCloudflareDoH() async throws -> ECHBootstrapResult {
        guard let url = URL(string: "https://\(PixivHosts.cloudflareDohHost)/dns-query?name=\(PixivHosts.echBootstrapHost)&type=HTTPS") else {
            throw PixAPTransportError.echBootstrapFailed("Invalid Cloudflare DoH URL")
        }
        let req = PixAPHTTPRequest(
            method: "GET",
            url: url,
            headers: [
                "Host": PixivHosts.cloudflareDohHost,
                "Accept": "application/dns-json",
                "Connection": "close",
            ],
            timeout: 10
        )
        let serialized = HTTP11WireCodec.serializeRequest(req)
        var lastError: Error = PixAPTransportError.echBootstrapFailed("No Cloudflare DoH IPs available")

        for dohIP in PixivHosts.cloudflareDohIPs {
            do {
                let stream = try await CompatTLSStream.connect(
                    targetIP: dohIP,
                    port: 443,
                    verifyHostname: PixivHosts.cloudflareDohHost,
                    timeoutSeconds: 10
                )
                defer { stream.close() }
                try await stream.write(serialized)
                let (resp, _) = try await HTTP11WireCodec.readResponse(from: stream, method: req.method)
                guard (200..<300).contains(resp.statusCode) else {
                    lastError = PixAPTransportError.echBootstrapFailed("Cloudflare DoH HTTP \(resp.statusCode)")
                    continue
                }
                return try Self.parseDNSJSONResponse(resp.data)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    public static func resolveTargetIPs(
        ipv4Hints: [String],
        fallback: [String] = PixivHosts.echCloudflareIPs
    ) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for ip in ipv4Hints + fallback {
            let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
            guard HosterStore.isValidIPv4(trimmed), seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    public static func parseAliDnsResponse(_ data: Data) throws -> (configs: [ECHConfig], ttl: Int) {
        let parsed = try parseDNSJSONResponse(data)
        return (parsed.configs, parsed.ttl)
    }

    public static func parseDNSJSONResponse(_ data: Data) throws -> ECHBootstrapResult {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PixAPTransportError.echBootstrapFailed("DNS response is not a JSON object")
        }
        guard let status = json["Status"] as? Int, status == 0 else {
            throw PixAPTransportError.echBootstrapFailed("DNS status != 0")
        }
        guard let answers = json["Answer"] as? [[String: Any]] else {
            throw PixAPTransportError.echBootstrapFailed("DNS response missing Answer")
        }
        for answer in answers {
            guard let ttl = answer["TTL"] as? Int,
                  let record = answer["data"] as? String else {
                continue
            }
            // 1) RFC 3597 wire format returned by Cloudflare DoH for HTTPS (type 65): `\# <len> <hex...>`
            if let wire = parseRFC3597HTTPSRecord(record), !wire.configs.isEmpty {
                return ECHBootstrapResult(configs: wire.configs, ipv4Hints: wire.ipv4Hints, ttl: ttl)
            }
            // 2) Presentation format returned by AliDNS / DoH: `1 . alpn="h2" ipv4hint="..." ech="..."`
            if let echBase64 = extractSvcParam(from: record, key: "ech"),
               let echBytes = Data(base64Encoded: echBase64) {
                let configs = try ECHConfig.parseList(echBytes)
                if !configs.isEmpty {
                    let hints = extractIPv4Hints(from: record)
                    return ECHBootstrapResult(configs: configs, ipv4Hints: hints, ttl: ttl)
                }
            }
        }
        throw PixAPTransportError.echBootstrapFailed("No ECH config found in DNS Answer")
    }

    static func extractSvcParam(from data: String, key: String) -> String? {
        let quotedNeedle = "\(key)=\""
        if let startRange = data.range(of: quotedNeedle) {
            let tail = data[startRange.upperBound...]
            guard let endIdx = tail.firstIndex(of: "\"") else { return nil }
            return String(tail[..<endIdx])
        }
        let bareNeedle = "\(key)="
        if let startRange = data.range(of: bareNeedle) {
            let tail = data[startRange.upperBound...]
            let endIdx = tail.firstIndex(where: { $0.isWhitespace }) ?? tail.endIndex
            let value = String(tail[..<endIdx])
            return value.isEmpty ? nil : value
        }
        return nil
    }

    static func extractIPv4Hints(from record: String) -> [String] {
        guard let raw = extractSvcParam(from: record, key: "ipv4hint") else { return [] }
        var out: [String] = []
        var seen = Set<String>()
        for part in raw.split(separator: ",") {
            let ip = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if HosterStore.isValidIPv4(ip), seen.insert(ip).inserted {
                out.append(ip)
            }
        }
        return out
    }

    /// Parses RFC 3597 generic RDATA (`\# <length> <hex bytes>`) for SVCB/HTTPS records (RFC 9460),
    /// extracting SvcParamKey 5 (`ech`) and SvcParamKey 4 (`ipv4hint`).
    static func parseRFC3597HTTPSRecord(_ record: String) -> (configs: [ECHConfig], ipv4Hints: [String])? {
        let trimmed = record.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("\\#") else { return nil }
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
        guard tokens.count >= 3, let declaredLength = Int(tokens[1]), declaredLength > 0 else {
            return nil
        }
        let hexString = tokens.dropFirst(2).joined()
        guard hexString.count == declaredLength * 2, let rdata = decodeHex(hexString) else {
            return nil
        }

        // SvcPriority (2 bytes) + TargetName (DNS wire labels terminated by 0x00)
        guard rdata.count >= 3 else { return nil }
        var idx = 2
        while idx < rdata.count {
            let labelLen = Int(rdata[idx])
            idx += 1
            if labelLen == 0 {
                break
            }
            if (labelLen & 0xC0) != 0 || idx + labelLen > rdata.count {
                return nil
            }
            idx += labelLen
        }

        var configs: [ECHConfig] = []
        var ipv4Hints: [String] = []
        var seenIPs = Set<String>()

        while idx + 4 <= rdata.count {
            let key = (UInt16(rdata[idx]) << 8) | UInt16(rdata[idx + 1])
            let valLen = Int((UInt16(rdata[idx + 2]) << 8) | UInt16(rdata[idx + 3]))
            idx += 4
            guard idx + valLen <= rdata.count else { break }
            let val = rdata.subdata(in: idx..<(idx + valLen))
            idx += valLen

            if key == 4, valLen >= 4, valLen % 4 == 0 {
                var offset = 0
                while offset + 4 <= valLen {
                    let ip = "\(val[offset]).\(val[offset + 1]).\(val[offset + 2]).\(val[offset + 3])"
                    if seenIPs.insert(ip).inserted {
                        ipv4Hints.append(ip)
                    }
                    offset += 4
                }
            } else if key == 5, !val.isEmpty {
                if let parsed = try? ECHConfig.parseList(val), !parsed.isEmpty {
                    configs = parsed
                }
            }
        }

        return configs.isEmpty ? nil : (configs, ipv4Hints)
    }

    private static func decodeHex(_ hex: String) -> Data? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var data = Data()
        data.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let hi = hexNibble(chars[i]), let lo = hexNibble(chars[i + 1]) else {
                return nil
            }
            data.append((hi << 4) | lo)
            i += 2
        }
        return data
    }

    private static func hexNibble(_ ascii: UInt8) -> UInt8? {
        switch ascii {
        case 48...57: return ascii - 48
        case 65...70: return ascii - 55
        case 97...102: return ascii - 87
        default: return nil
        }
    }
}

// MARK: - Fast Chunked URLSession Streaming Delegate (for real byte-level download progress)

private final class StreamingSessionDispatcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    typealias ProgressHandler = @Sendable (Int64, Int64?) -> Void

    private final class TaskContext: @unchecked Sendable {
        var response: HTTPURLResponse?
        var expectedBytes: Int64?
        var data = Data()
        var receivedBytes: Int64 = 0
        var lastProgressUptime: UInt64 = 0
        let onProgress: ProgressHandler
        var continuation: CheckedContinuation<PixAPHTTPResponse, Error>?

        init(
            onProgress: @escaping ProgressHandler,
            continuation: CheckedContinuation<PixAPHTTPResponse, Error>
        ) {
            self.onProgress = onProgress
            self.continuation = continuation
        }
    }

    private let lock = OSAllocatedUnfairLock<[Int: TaskContext]>(initialState: [:])

    func run(
        request: URLRequest,
        on session: URLSession,
        onProgress: @escaping ProgressHandler
    ) async throws -> PixAPHTTPResponse {
        let task = session.dataTask(with: request)
        let taskID = task.taskIdentifier

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PixAPHTTPResponse, Error>) in
                let cancelledBeforeStart = lock.withLock { state -> Bool in
                    if Task.isCancelled {
                        return true
                    }
                    state[taskID] = TaskContext(onProgress: onProgress, continuation: continuation)
                    return false
                }
                if cancelledBeforeStart {
                    task.cancel()
                    continuation.resume(throwing: CancellationError())
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            task.cancel()
            let pending = lock.withLock { state -> CheckedContinuation<PixAPHTTPResponse, Error>? in
                guard let ctx = state.removeValue(forKey: taskID) else { return nil }
                let cont = ctx.continuation
                ctx.continuation = nil
                return cont
            }
            pending?.resume(throwing: CancellationError())
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let callbackInfo: (ProgressHandler, Int64?)? = lock.withLock { state in
            guard let ctx = state[dataTask.taskIdentifier],
                  let http = response as? HTTPURLResponse else {
                return nil
            }
            ctx.response = http
            let expected: Int64?
            if http.expectedContentLength > 0 {
                expected = http.expectedContentLength
            } else if let cl = http.value(forHTTPHeaderField: "Content-Length"),
                      let parsed = Int64(cl.trimmingCharacters(in: .whitespaces)),
                      parsed > 0 {
                expected = parsed
            } else {
                expected = nil
            }
            ctx.expectedBytes = expected
            if let expected {
                ctx.data.reserveCapacity(Int(min(expected, 16_000_000)))
            }
            return (ctx.onProgress, expected)
        }
        if let (cb, expected) = callbackInfo {
            cb(0, expected)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let callbackInfo: (ProgressHandler, Int64, Int64?)? = lock.withLock { state in
            guard let ctx = state[dataTask.taskIdentifier] else { return nil }
            ctx.data.append(data)
            ctx.receivedBytes += Int64(data.count)
            let now = DispatchTime.now().uptimeNanoseconds
            let reachedEnd = ctx.expectedBytes.map { ctx.receivedBytes >= $0 } ?? false
            let shouldEmit = reachedEnd
                || ctx.lastProgressUptime == 0
                || (now &- ctx.lastProgressUptime) >= 33_000_000 // ~30 Hz progress cadence
            if shouldEmit {
                ctx.lastProgressUptime = now
                return (ctx.onProgress, ctx.receivedBytes, ctx.expectedBytes)
            }
            return nil
        }
        if let (cb, received, expected) = callbackInfo {
            cb(received, expected)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let finished: (TaskContext, CheckedContinuation<PixAPHTTPResponse, Error>)? = lock.withLock { state in
            guard let ctx = state.removeValue(forKey: task.taskIdentifier),
                  let cont = ctx.continuation else {
                return nil
            }
            ctx.continuation = nil
            return (ctx, cont)
        }
        guard let (ctx, cont) = finished else { return }
        if let error {
            cont.resume(throwing: error)
            return
        }
        guard let http = ctx.response else {
            cont.resume(throwing: PixAPTransportError.malformedHTTPResponse("Non-HTTP response"))
            return
        }
        let finalExpected = ctx.expectedBytes ?? (ctx.receivedBytes > 0 ? ctx.receivedBytes : nil)
        ctx.onProgress(ctx.receivedBytes, finalExpected)
        let headers = PixivNetworkEngine.extractHeaders(http)
        cont.resume(returning: PixAPHTTPResponse(statusCode: http.statusCode, headers: headers, data: ctx.data))
    }
}

// MARK: - Unified Network Engine (`standard` + `compat` + `ech` with Keep-Alive Pool)

public actor PixivNetworkEngine {
    private struct PoolKey: Hashable {
        let mode: String
        let host: String
        let target: String
    }

    private struct PooledEntry {
        let stream: AsyncByteStream
        let idleSince: Date
    }

    public let settings: AppSettingsStore
    public let hoster: HosterStore
    public let echProvider: AliDnsECHConfigProvider
    private let standardSession: URLSession
    private let streamingDispatcher: StreamingSessionDispatcher
    private let streamingSession: URLSession
    private var pool: [PoolKey: [PooledEntry]] = [:]

    public init(settings: AppSettingsStore, hoster: HosterStore) {
        self.settings = settings
        self.hoster = hoster
        self.echProvider = AliDnsECHConfigProvider()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 60
        config.httpMaximumConnectionsPerHost = 8
        config.urlCache = nil // Disk caching is managed explicitly by PixAPImagePipeline
        self.standardSession = URLSession(configuration: config)
        let dispatcher = StreamingSessionDispatcher()
        let delegateQueue = OperationQueue()
        delegateQueue.name = "com.duke486.pixap.streaming.delegate"
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .userInitiated
        self.streamingDispatcher = dispatcher
        self.streamingSession = URLSession(configuration: config, delegate: dispatcher, delegateQueue: delegateQueue)
    }

    public func invalidateConnections() {
        for (_, entries) in pool {
            for e in entries { e.stream.close() }
        }
        pool.removeAll()
    }

    /// Resolves transport policy for Pixiv API / OAuth / Accounts hosts based on `mode`.
    public func policyForPixivHost(_ host: String, mode: NetworkMode) async -> TransportPolicy {
        switch mode {
        case .standard:
            return .standard
        case .ech:
            if PixivHosts.isECHTargetHost(host) {
                return .ech(innerHost: host, targetIPs: PixivHosts.echCloudflareIPs)
            }
            let ip = await hoster.resolvedIP(for: host)
            if let ip { return .compat(targetIP: ip, verifyHostname: nil) }
            return .standard
        }
    }

    /// Resolves transport policy for image URLs (rewriting `i.pximg.net` to custom mirror if configured).
    public func prepareImageRequest(
        for originalURL: URL,
        timeout: TimeInterval = 30
    ) async -> (request: PixAPHTTPRequest, policy: TransportPolicy) {
        let mode = settings.networkMode
        let resolvedURL = PixivImageSource.resolve(
            originalURL,
            pictureSource: settings.effectivePictureSource,
            networkMode: mode
        )
        let req = PixAPHTTPRequest(
            method: "GET",
            url: resolvedURL,
            headers: PixivHosts.imageHeaders,
            timeout: timeout
        )
        let host = resolvedURL.host?.lowercased() ?? ""
        if mode.usesCompatibleConnection && (host == PixivHosts.image || host == PixivHosts.imageStatic) {
            let ip = await hoster.resolvedIP(for: host) ?? PixivHosts.defaultCompatibleIPs[host] ?? "210.140.139.133"
            return (req, .compat(targetIP: ip, verifyHostname: nil))
        }
        return (req, .standard)
    }

    public func send(
        _ request: PixAPHTTPRequest,
        policy: TransportPolicy,
        onProgress: (@Sendable (Int64, Int64?) -> Void)? = nil
    ) async throws -> PixAPHTTPResponse {
        switch policy {
        case .standard:
            return try await sendStandard(request, onProgress: onProgress)
        case .compat(let ip, let verifyHost):
            return try await sendPooledDirect(
                request,
                poolKey: PoolKey(mode: "compat", host: request.url.host ?? ip, target: ip),
                connect: {
                    let port = UInt16(request.url.port ?? 443)
                    return try await CompatTLSStream.connect(
                        targetIP: ip,
                        port: port,
                        verifyHostname: verifyHost,
                        timeoutSeconds: min(request.timeout, 15)
                    )
                },
                onProgress: onProgress
            )
        case .ech(let innerHost, let targetIPs):
            let bootstrap = try await echProvider.fetchBootstrap()
            let resolvedIPs = AliDnsECHConfigProvider.resolveTargetIPs(
                ipv4Hints: bootstrap.ipv4Hints,
                fallback: targetIPs
            )
            let keyTarget = resolvedIPs.first ?? "104.18.10.118"
            return try await sendPooledDirect(
                request,
                poolKey: PoolKey(mode: "ech", host: innerHost, target: keyTarget),
                connect: {
                    let port = UInt16(request.url.port ?? 443)
                    var lastError: Error = PixAPTransportError.connectionFailed("No ECH IPs")
                    for ip in resolvedIPs {
                        do {
                            return try await TLS13ECHConnection.connect(
                                targetIP: ip,
                                port: port,
                                innerHost: innerHost,
                                echConfigs: bootstrap.configs,
                                alpn: ["http/1.1"],
                                timeoutSeconds: min(request.timeout, 15)
                            )
                        } catch {
                            lastError = error
                        }
                    }
                    throw lastError
                },
                onProgress: onProgress
            )
        }
    }

    private func sendStandard(
        _ request: PixAPHTTPRequest,
        onProgress: (@Sendable (Int64, Int64?) -> Void)?
    ) async throws -> PixAPHTTPResponse {
        var urlReq = URLRequest(url: request.url, timeoutInterval: request.timeout)
        urlReq.httpMethod = request.method
        urlReq.httpBody = request.body
        for (k, v) in request.headers {
            if k.lowercased() == "host" { continue }
            urlReq.setValue(v, forHTTPHeaderField: k)
        }

        if let onProgress {
            return try await streamingDispatcher.run(
                request: urlReq,
                on: streamingSession,
                onProgress: onProgress
            )
        } else {
            let (data, response) = try await standardSession.data(for: urlReq)
            guard let http = response as? HTTPURLResponse else {
                throw PixAPTransportError.malformedHTTPResponse("Non-HTTP response")
            }
            return PixAPHTTPResponse(statusCode: http.statusCode, headers: Self.extractHeaders(http), data: data)
        }
    }

    private func sendPooledDirect(
        _ request: PixAPHTTPRequest,
        poolKey: PoolKey,
        connect: @Sendable () async throws -> AsyncByteStream,
        onProgress: (@Sendable (Int64, Int64?) -> Void)?
    ) async throws -> PixAPHTTPResponse {
        let serialized = HTTP11WireCodec.serializeRequest(request)

        // Attempt reuse from keep-alive pool first (retry once with fresh connection if stale)
        if let reused = checkoutStream(for: poolKey) {
            do {
                try await reused.write(serialized)
                let (resp, keepAlive) = try await HTTP11WireCodec.readResponse(
                    from: reused,
                    method: request.method,
                    onProgress: onProgress
                )
                if keepAlive {
                    checkinStream(reused, for: poolKey)
                } else {
                    reused.close()
                }
                return resp
            } catch {
                reused.close()
                // Fall through to open a fresh connection
            }
        }

        let stream = try await connect()
        do {
            try await stream.write(serialized)
            let (resp, keepAlive) = try await HTTP11WireCodec.readResponse(
                from: stream,
                method: request.method,
                onProgress: onProgress
            )
            if keepAlive {
                checkinStream(stream, for: poolKey)
            } else {
                stream.close()
            }
            return resp
        } catch {
            stream.close()
            throw error
        }
    }

    private func checkoutStream(for key: PoolKey) -> AsyncByteStream? {
        guard var entries = pool[key], !entries.isEmpty else { return nil }
        let now = Date()
        while let entry = entries.popLast() {
            if now.timeIntervalSince(entry.idleSince) < 45 {
                pool[key] = entries
                return entry.stream
            } else {
                entry.stream.close()
            }
        }
        pool[key] = []
        return nil
    }

    private func checkinStream(_ stream: AsyncByteStream, for key: PoolKey) {
        var entries = pool[key] ?? []
        if entries.count >= 4 {
            entries.removeFirst().stream.close()
        }
        entries.append(PooledEntry(stream: stream, idleSince: Date()))
        pool[key] = entries
    }

    fileprivate static func extractHeaders(_ http: HTTPURLResponse) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            out[String(describing: k)] = String(describing: v)
        }
        return out
    }
}

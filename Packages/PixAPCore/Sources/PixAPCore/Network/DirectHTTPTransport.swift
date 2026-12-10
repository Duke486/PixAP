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
    private struct PendingOp<Value>: @unchecked Sendable {
        var continuation: CheckedContinuation<Value, Error>?
        var isDone = false

        mutating func finish() -> CheckedContinuation<Value, Error>? {
            isDone = true
            let cont = continuation
            continuation = nil
            return cont
        }
    }

    private final class CancellableTimeout: @unchecked Sendable {
        private let workItem: DispatchWorkItem

        init(_ block: @escaping @Sendable () -> Void) {
            self.workItem = DispatchWorkItem(block: block)
        }

        func schedule(on queue: DispatchQueue, after seconds: TimeInterval) {
            queue.asyncAfter(deadline: .now() + max(0.001, seconds), execute: workItem)
        }

        func cancel() {
            workItem.cancel()
        }
    }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.duke486.pixap.compat.tls", qos: .userInitiated)
    private let ioTimeoutSeconds: TimeInterval
    private let closedState = OSAllocatedUnfairLock<Bool>(initialState: false)

    private init(connection: NWConnection, ioTimeoutSeconds: TimeInterval = 30) {
        self.connection = connection
        self.ioTimeoutSeconds = max(1, ioTimeoutSeconds)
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
        timeoutSeconds: TimeInterval = 15,
        ioTimeoutSeconds: TimeInterval = 30
    ) async throws -> CompatTLSStream {
        try Task.checkCancellation()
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
        let stream = CompatTLSStream(connection: nwConn, ioTimeoutSeconds: ioTimeoutSeconds)

        let gate = OSAllocatedUnfairLock<PendingOp<Void>>(initialState: PendingOp())
        let finish: @Sendable (Result<Void, Error>, Bool) -> Void = { result, shouldClose in
            let pending = gate.withLock { $0.finish() }
            guard let pending else { return }
            nwConn.stateUpdateHandler = nil
            if shouldClose {
                stream.close()
            }
            pending.resume(with: result)
        }
        let timeout = CancellableTimeout {
            finish(.failure(PixAPTransportError.connectionFailed("Compat TLS connect timed out")), true)
        }
        defer {
            timeout.cancel()
            nwConn.stateUpdateHandler = nil
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let alreadyCancelled = gate.withLock { op -> Bool in
                    if op.isDone || Task.isCancelled {
                        op.isDone = true
                        return true
                    }
                    op.continuation = cont
                    return false
                }
                if alreadyCancelled {
                    timeout.cancel()
                    stream.close()
                    cont.resume(throwing: CancellationError())
                    return
                }
                nwConn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        timeout.cancel()
                        finish(.success(()), false)
                    case .failed(let error):
                        timeout.cancel()
                        finish(.failure(PixAPTransportError.connectionFailed(error.localizedDescription)), true)
                    case .cancelled:
                        timeout.cancel()
                        finish(.failure(PixAPTransportError.connectionFailed("Cancelled")), true)
                    default:
                        break
                    }
                }
                nwConn.start(queue: stream.queue)
                timeout.schedule(on: stream.queue, after: timeoutSeconds)
            }
        } onCancel: {
            timeout.cancel()
            stream.close()
            finish(.failure(CancellationError()), true)
        }
        return stream
    }

    func write(_ data: Data) async throws {
        try Task.checkCancellation()
        if closedState.withLock({ $0 }) {
            throw PixAPTransportError.connectionFailed("Compat TLS connection closed")
        }
        let gate = OSAllocatedUnfairLock<PendingOp<Void>>(initialState: PendingOp())
        let finish: @Sendable (Result<Void, Error>, Bool) -> Void = { [weak self] result, shouldClose in
            let pending = gate.withLock { $0.finish() }
            guard let pending else { return }
            if shouldClose {
                self?.close()
            }
            pending.resume(with: result)
        }
        let timeout = CancellableTimeout {
            finish(.failure(PixAPTransportError.connectionFailed("Compat TLS write timed out")), true)
        }
        defer { timeout.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let alreadyCancelled = gate.withLock { op -> Bool in
                    if op.isDone || Task.isCancelled {
                        op.isDone = true
                        return true
                    }
                    op.continuation = cont
                    return false
                }
                if alreadyCancelled {
                    timeout.cancel()
                    self.close()
                    cont.resume(throwing: CancellationError())
                    return
                }
                timeout.schedule(on: queue, after: ioTimeoutSeconds)
                connection.send(content: data, completion: .contentProcessed { error in
                    timeout.cancel()
                    if let error {
                        finish(.failure(PixAPTransportError.connectionFailed(error.localizedDescription)), true)
                    } else {
                        finish(.success(()), false)
                    }
                })
            }
        } onCancel: {
            timeout.cancel()
            self.close()
            finish(.failure(CancellationError()), true)
        }
    }

    func read(maxBytes: Int = 65_536) async throws -> Data {
        try Task.checkCancellation()
        if closedState.withLock({ $0 }) {
            throw PixAPTransportError.connectionFailed("Compat TLS connection closed")
        }
        let gate = OSAllocatedUnfairLock<PendingOp<Data>>(initialState: PendingOp())
        let finish: @Sendable (Result<Data, Error>, Bool) -> Void = { [weak self] result, shouldClose in
            let pending = gate.withLock { $0.finish() }
            guard let pending else { return }
            if shouldClose {
                self?.close()
            }
            pending.resume(with: result)
        }
        let timeout = CancellableTimeout {
            finish(.failure(PixAPTransportError.connectionFailed("Compat TLS read timed out")), true)
        }
        defer { timeout.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
                let alreadyCancelled = gate.withLock { op -> Bool in
                    if op.isDone || Task.isCancelled {
                        op.isDone = true
                        return true
                    }
                    op.continuation = cont
                    return false
                }
                if alreadyCancelled {
                    timeout.cancel()
                    self.close()
                    cont.resume(throwing: CancellationError())
                    return
                }
                timeout.schedule(on: queue, after: ioTimeoutSeconds)
                connection.receive(minimumIncompleteLength: 1, maximumLength: maxBytes) { data, _, _, error in
                    timeout.cancel()
                    if let error {
                        finish(.failure(PixAPTransportError.connectionFailed(error.localizedDescription)), true)
                    } else if let data, !data.isEmpty {
                        finish(.success(data), false)
                    } else {
                        finish(.success(Data()), false)
                    }
                }
            }
        } onCancel: {
            timeout.cancel()
            self.close()
            finish(.failure(CancellationError()), true)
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
        onProgress: (@Sendable (Int64, Int64?) -> Void)? = nil,
        onFirstByte: (@Sendable () -> Void)? = nil
    ) async throws -> (response: PixAPHTTPResponse, keepAlive: Bool) {
        var buffer = Data()
        let headerDelimiter = Data([0x0D, 0x0A, 0x0D, 0x0A])
        var notifiedFirstByte = false

        var statusCode = 0
        var headers: [String: String] = [:]
        var lowerHeaders: [String: String] = [:]
        var bodyBuffer = Data()
        var interimCount = 0

        // 1) Read until end of final HTTP response headers, skipping all 1xx interim responses (e.g. 100 Continue)
        while true {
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
                if !notifiedFirstByte {
                    notifiedFirstByte = true
                    onFirstByte?()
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
            let remainder = Data(buffer[delimiterRange.upperBound..<buffer.endIndex])

            guard let headerString = String(data: headerData, encoding: .utf8) ?? String(data: headerData, encoding: .isoLatin1) else {
                throw PixAPTransportError.malformedHTTPResponse("Invalid header encoding")
            }
            let lines = headerString.components(separatedBy: "\r\n")
            guard let statusLine = lines.first else {
                throw PixAPTransportError.malformedHTTPResponse("Empty status line")
            }
            let parts = statusLine.split(separator: " ", maxSplits: 2)
            guard parts.count >= 2, let parsedStatus = Int(parts[1]), (100...599).contains(parsedStatus) else {
                throw PixAPTransportError.malformedHTTPResponse("Invalid status line: \(statusLine)")
            }

            if (100...199).contains(parsedStatus) {
                interimCount += 1
                if interimCount > 16 {
                    throw PixAPTransportError.malformedHTTPResponse("Too many 1xx interim responses")
                }
                buffer = remainder
                continue
            }

            statusCode = parsedStatus
            bodyBuffer = remainder
            headers.removeAll(keepingCapacity: true)
            lowerHeaders.removeAll(keepingCapacity: true)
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
            break
        }

        let isConnectionClose = (lowerHeaders["connection"]?.lowercased().contains("close") == true)
        var keepAlive = !isConnectionClose

        // 2) Read body
        let rawBody: Data
        if method.uppercased() == "HEAD" || statusCode == 204 || statusCode == 304 {
            rawBody = Data()
        } else if let te = lowerHeaders["transfer-encoding"]?.lowercased(), te.contains("chunked") {
            rawBody = try await readChunkedBody(initial: bodyBuffer, stream: stream, onProgress: onProgress)
        } else if let clRaw = lowerHeaders["content-length"] {
            let clValues = clRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let firstCL = clValues.first,
                  clValues.allSatisfy({ $0 == firstCL }),
                  let expectedLen = Int(firstCL),
                  expectedLen >= 0 else {
                throw PixAPTransportError.malformedHTTPResponse("Invalid Content-Length: '\(clRaw)'")
            }
            if expectedLen == 0 {
                rawBody = Data()
            } else {
                var out = bodyBuffer
                out.reserveCapacity(min(expectedLen, 4_194_304))
                if !out.isEmpty {
                    onProgress?(Int64(min(out.count, expectedLen)), Int64(expectedLen))
                }
                while out.count < expectedLen {
                    let chunk = try await stream.read(maxBytes: min(65_536, expectedLen - out.count))
                    if chunk.isEmpty {
                        throw PixAPTransportError.malformedHTTPResponse("Truncated body (\(out.count)/\(expectedLen))")
                    }
                    out.append(chunk)
                    onProgress?(Int64(min(out.count, expectedLen)), Int64(expectedLen))
                }
                if out.count > expectedLen {
                    keepAlive = false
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
        let maxLineLength = 65_536
        let maxChunkSize = 128 * 1024 * 1024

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
                    let lineLen = buf.distance(from: buf.startIndex, to: r.lowerBound)
                    if lineLen > maxLineLength {
                        throw PixAPTransportError.malformedHTTPResponse("Chunk header line exceeds \(maxLineLength) bytes")
                    }
                    let lineData = buf.subdata(in: buf.startIndex..<r.lowerBound)
                    buf.removeSubrange(buf.startIndex..<r.upperBound)
                    return String(data: lineData, encoding: .ascii) ?? ""
                }
                if buf.count > maxLineLength {
                    throw PixAPTransportError.malformedHTTPResponse("Chunk header line exceeds \(maxLineLength) bytes")
                }
                let chunk = try await stream.read(maxBytes: 65_536)
                if chunk.isEmpty { throw PixAPTransportError.malformedHTTPResponse("EOF reading chunk header") }
                buf.append(chunk)
            }
        }

        while true {
            let sizeLine = try await readLine()
            let hexPart = sizeLine.split(separator: ";", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !hexPart.isEmpty,
                  hexPart.unicodeScalars.allSatisfy({
                      ($0.value >= 48 && $0.value <= 57)
                      || ($0.value >= 65 && $0.value <= 70)
                      || ($0.value >= 97 && $0.value <= 102)
                  }),
                  let chunkSize = Int(hexPart, radix: 16),
                  chunkSize >= 0,
                  chunkSize <= maxChunkSize else {
                throw PixAPTransportError.malformedHTTPResponse("Invalid chunk size: '\(sizeLine)'")
            }
            if chunkSize == 0 {
                // Consume trailing headers until blank line
                var trailerLines = 0
                while true {
                    let trailer = try await readLine()
                    if trailer.isEmpty { break }
                    trailerLines += 1
                    if trailerLines > 128 {
                        throw PixAPTransportError.malformedHTTPResponse("Too many chunk trailer lines")
                    }
                }
                break
            }
            try await ensureBytes(chunkSize + 2)
            let crIndex = buf.index(buf.startIndex, offsetBy: chunkSize)
            let lfIndex = buf.index(after: crIndex)
            guard buf[crIndex] == 0x0D && buf[lfIndex] == 0x0A else {
                throw PixAPTransportError.malformedHTTPResponse("Missing CRLF after chunk payload")
            }
            output.append(buf.prefix(chunkSize))
            buf.removeFirst(chunkSize + 2) // chunk payload + \r\n
            onProgress?(Int64(output.count), nil)
        }
        return output
    }

    static let maxDecompressedBytes = 64 * 1024 * 1024 // 64 MB decompression bomb guard

    static func decompressZlib(
        _ input: Data,
        windowBits: Int32,
        maxOutputBytes: Int = maxDecompressedBytes
    ) throws -> Data {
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
            var remainingIn = input.count
            var inOffset = 0

            while true {
                if stream.avail_in == 0 && remainingIn > 0 {
                    let feed = min(remainingIn, Int(uInt.max))
                    stream.next_in = UnsafeMutablePointer<Bytef>(mutating: base.advanced(by: inOffset))
                    stream.avail_in = uInt(feed)
                    inOffset += feed
                    remainingIn -= feed
                }

                let produced: Int = outChunk.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    if output.count + produced > maxOutputBytes {
                        throw PixAPTransportError.decompressionFailed
                    }
                    output.append(outChunk.prefix(produced))
                }
                if status == Z_STREAM_END {
                    break
                }
                if status != Z_OK {
                    throw PixAPTransportError.decompressionFailed
                }
                if stream.avail_out > 0 && stream.avail_in == 0 && remainingIn == 0 {
                    throw PixAPTransportError.decompressionFailed
                }
            }
        }
        guard status == Z_STREAM_END else {
            throw PixAPTransportError.decompressionFailed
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
    private var inFlightBootstrap: Task<ECHBootstrapResult, Error>?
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

    /// Hot-writes server-returned `retry_configs` back into the ECH bootstrap cache so subsequent
    /// connections reuse fresh keys without waiting for DNS TTL expiry.
    public func updateConfigs(_ configs: [ECHConfig], ttl: TimeInterval = 300) {
        guard !configs.isEmpty,
              configs.contains(where: { $0.preferredHPKESuite() != nil }) else {
            return
        }
        let existingHints = cached?.result.ipv4Hints ?? []
        let effectiveTTL = max(30, Int(ttl))
        let updated = ECHBootstrapResult(
            configs: configs,
            ipv4Hints: existingHints,
            ttl: effectiveTTL
        )
        cached = CachedBootstrap(
            result: updated,
            expiresAt: Date().addingTimeInterval(max(30, ttl))
        )
    }

    public func fetchBootstrap(forceRefresh: Bool = false) async throws -> ECHBootstrapResult {
        if !forceRefresh, let cached, cached.expiresAt > Date() {
            return cached.result
        }
        if !forceRefresh, let existing = inFlightBootstrap {
            return try await existing.value
        }

        let task = Task<ECHBootstrapResult, Error> {
            try await self.performBootstrapFetch()
        }
        inFlightBootstrap = task
        defer {
            if inFlightBootstrap == task {
                inFlightBootstrap = nil
            }
        }
        return try await task.value
    }

    private func performBootstrapFetch() async throws -> ECHBootstrapResult {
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
                    timeoutSeconds: 10,
                    ioTimeoutSeconds: 10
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
                        timeoutSeconds: min(request.timeout, 15),
                        ioTimeoutSeconds: max(request.timeout, 30)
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
            let provider = self.echProvider
            return try await sendPooledDirect(
                request,
                poolKey: PoolKey(mode: "ech", host: innerHost, target: keyTarget),
                connect: {
                    let port = UInt16(request.url.port ?? 443)
                    var lastError: Error = PixAPTransportError.connectionFailed("No ECH IPs")
                    for ip in resolvedIPs {
                        if Task.isCancelled { throw CancellationError() }
                        do {
                            return try await TLS13ECHConnection.connect(
                                targetIP: ip,
                                port: port,
                                innerHost: innerHost,
                                echConfigs: bootstrap.configs,
                                alpn: ["http/1.1"],
                                timeoutSeconds: min(request.timeout, 15),
                                ioTimeoutSeconds: max(request.timeout, 30),
                                onRetryConfigs: { retryConfigs in
                                    await provider.updateConfigs(retryConfigs)
                                }
                            )
                        } catch is CancellationError {
                            throw CancellationError()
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

        // Attempt reuse from keep-alive pool first.
        // Only retry on a fresh connection when the request is idempotent (GET/HEAD),
        // when the stale socket failed before sending, or when the server closed an idle socket
        // with a 0-byte EOF before sending any response bytes (never blindly replay non-idempotent POST).
        if let reused = checkoutStream(for: poolKey) {
            let methodUpper = request.method.uppercased()
            let isIdempotent = (methodUpper == "GET" || methodUpper == "HEAD")
            var writeSucceeded = false
            let receivedAnyByte = OSAllocatedUnfairLock<Bool>(initialState: false)
            do {
                try await reused.write(serialized)
                writeSucceeded = true
                let (resp, keepAlive) = try await HTTP11WireCodec.readResponse(
                    from: reused,
                    method: request.method,
                    onProgress: onProgress,
                    onFirstByte: { receivedAnyByte.withLock { $0 = true } }
                )
                if keepAlive {
                    checkinStream(reused, for: poolKey)
                } else {
                    reused.close()
                }
                return resp
            } catch {
                reused.close()
                if error is CancellationError || Task.isCancelled {
                    throw error
                }
                let gotZeroBytes = !receivedAnyByte.withLock { $0 }
                let canRetryOnFreshConnection = isIdempotent
                    || !writeSucceeded
                    || (gotZeroBytes && Self.isZeroByteEOFError(error))
                if !canRetryOnFreshConnection {
                    throw error
                }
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

    private static func isZeroByteEOFError(_ error: Error) -> Bool {
        if case TLS13ECHError.unexpectedEOF = error {
            return true
        }
        if case PixAPTransportError.malformedHTTPResponse(let msg) = error,
           msg == "EOF before response headers" {
            return true
        }
        return false
    }

    fileprivate static func extractHeaders(_ http: HTTPURLResponse) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            out[String(describing: k)] = String(describing: v)
        }
        return out
    }
}

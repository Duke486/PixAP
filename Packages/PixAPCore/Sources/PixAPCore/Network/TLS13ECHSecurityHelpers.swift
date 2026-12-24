import Foundation
import os
import Security

// MARK: - Shared HTTP Transport Request / Response / Error Types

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
        case .echBootstrapFailed(let msg): return "Secure bootstrap failed: \(msg)"
        case .decompressionFailed: return "HTTP body decompression failed"
        case .connectionFailed(let msg): return "Connection failed: \(msg)"
        }
    }
}

// MARK: - HTTP/3 Errors & RFC 9000 §16 Variable-Length Integer Codec

public enum HTTP3Error: Error, LocalizedError, Sendable, Equatable {
    case varintOverflow
    case huffmanDecodeFailed
    case qpackDynamicTableUnsupported
    case qpackInvalidStaticIndex(Int)
    case malformedHeaders(String)
    case malformedFrame(String)
    case connectionFailed(String)
    case streamClosedUnexpectedly

    public var errorDescription: String? {
        switch self {
        case .varintOverflow: return "HTTP/3 varint exceeds 62-bit maximum"
        case .huffmanDecodeFailed: return "QPACK Huffman decoding failed"
        case .qpackDynamicTableUnsupported: return "QPACK dynamic table references are unsupported"
        case .qpackInvalidStaticIndex(let idx): return "Invalid QPACK static table index: \(idx)"
        case .malformedHeaders(let msg): return "Malformed HTTP/3 headers: \(msg)"
        case .malformedFrame(let msg): return "Malformed HTTP/3 frame: \(msg)"
        case .connectionFailed(let msg): return "HTTP/3 QUIC connection failed: \(msg)"
        case .streamClosedUnexpectedly: return "HTTP/3 QUIC stream closed unexpectedly"
        }
    }
}

public enum HTTP3Varint {
    public static let maxValue: UInt64 = 0x3FFF_FFFF_FFFF_FFFF

    public static func encode(_ value: UInt64) throws -> Data {
        var out = Data()
        try append(value, to: &out)
        return out
    }

    public static func append(_ value: UInt64, to data: inout Data) throws {
        if value <= 0x3F {
            data.append(UInt8(value))
        } else if value <= 0x3FFF {
            data.append(UInt8(0x40 | ((value >> 8) & 0x3F)))
            data.append(UInt8(value & 0xFF))
        } else if value <= 0x3FFF_FFFF {
            data.append(UInt8(0x80 | ((value >> 24) & 0x3F)))
            data.append(UInt8((value >> 16) & 0xFF))
            data.append(UInt8((value >> 8) & 0xFF))
            data.append(UInt8(value & 0xFF))
        } else if value <= maxValue {
            data.append(UInt8(0xC0 | ((value >> 56) & 0x3F)))
            data.append(UInt8((value >> 48) & 0xFF))
            data.append(UInt8((value >> 40) & 0xFF))
            data.append(UInt8((value >> 32) & 0xFF))
            data.append(UInt8((value >> 24) & 0xFF))
            data.append(UInt8((value >> 16) & 0xFF))
            data.append(UInt8((value >> 8) & 0xFF))
            data.append(UInt8(value & 0xFF))
        } else {
            throw HTTP3Error.varintOverflow
        }
    }

    public static func decode(_ data: Data, offset: inout Int) -> UInt64? {
        decode([UInt8](data), offset: &offset)
    }

    public static func decode(_ bytes: [UInt8], offset: inout Int) -> UInt64? {
        guard offset < bytes.count else { return nil }
        let first = bytes[offset]
        let length = 1 << Int(first >> 6)
        guard offset + length <= bytes.count else { return nil }
        var value = UInt64(first & 0x3F)
        for i in 1..<length {
            value = (value << 8) | UInt64(bytes[offset + i])
        }
        offset += length
        return value
    }
}

// MARK: - TLS ByteReader

struct ByteReader {
    let data: Data
    var offset: Int = 0
    var remaining: Int { data.count - offset }

    init(_ data: Data) { self.data = data }

    mutating func readUInt8() throws -> UInt8 {
        guard remaining >= 1 else { throw TLS13ECHError.protocolError("Truncated UInt8") }
        let v = data[data.startIndex + offset]
        offset += 1
        return v
    }

    mutating func readUInt16() throws -> UInt16 {
        guard remaining >= 2 else { throw TLS13ECHError.protocolError("Truncated UInt16") }
        let b0 = UInt16(data[data.startIndex + offset])
        let b1 = UInt16(data[data.startIndex + offset + 1])
        offset += 2
        return (b0 << 8) | b1
    }

    mutating func readUInt24() throws -> Int {
        guard remaining >= 3 else { throw TLS13ECHError.protocolError("Truncated UInt24") }
        let b0 = Int(data[data.startIndex + offset])
        let b1 = Int(data[data.startIndex + offset + 1])
        let b2 = Int(data[data.startIndex + offset + 2])
        offset += 3
        return (b0 << 16) | (b1 << 8) | b2
    }

    mutating func readBytes(_ count: Int) throws -> Data {
        guard count >= 0, remaining >= count else {
            throw TLS13ECHError.protocolError("Truncated slice (\(count) > \(remaining))")
        }
        let start = data.startIndex + offset
        offset += count
        return Data(data[start..<(start + count)])
    }
}

// MARK: - HTTP Wire Target & Header Sanitizer (RFC 9110 / RFC 9112 / RFC 9114)

public enum PixAPHTTPWireSanitizer {
    /// Hard ceiling (128 MB) on uncompressed HTTP response bodies to prevent OOM / Jetsam DoS.
    public static let maxResponseBodyBytes = 128 * 1024 * 1024

    /// Extracts a wire-safe `:path` / HTTP/1.1 request-target preserving percent-encoding
    /// (`%20`, `%0D`, `%0A`, `%3F`, non-ASCII) instead of `Foundation.URL.path` (which percent-decodes).
    public static func percentEncodedRequestTarget(for url: URL) -> String {
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            let rawPath = comps.percentEncodedPath
            var target = rawPath.isEmpty ? "/" : rawPath
            if !target.hasPrefix("/") {
                target = "/" + target
            }
            if let query = comps.percentEncodedQuery, !query.isEmpty {
                target += "?\(query)"
            }
            return stripControlAndEncodeSpaces(target)
        }
        let fallbackPath = url.path.isEmpty ? "/" : url.path
        var fallback = fallbackPath
        if let query = url.query, !query.isEmpty {
            fallback += "?\(query)"
        }
        return stripControlAndEncodeSpaces(fallback)
    }

    public static func sanitizeMethod(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.utf8.count)
        for scalar in raw.unicodeScalars {
            let v = scalar.value
            let isTChar = (v >= 0x30 && v <= 0x39)
                || (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
                || v == 0x21 || v == 0x23 || v == 0x24 || v == 0x25 || v == 0x26
                || v == 0x27 || v == 0x2A || v == 0x2B || v == 0x2D || v == 0x2E
                || v == 0x5E || v == 0x5F || v == 0x60 || v == 0x7C || v == 0x7E
            if isTChar { out.unicodeScalars.append(scalar) }
        }
        return out.isEmpty ? "GET" : out
    }

    public static func sanitizeHeaderName(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.utf8.count)
        for scalar in raw.unicodeScalars {
            let v = scalar.value
            if v <= 0x20 || v == 0x7F || scalar == ":" { continue }
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    public static func sanitizeHeaderValue(_ raw: String) -> String {
        stripASCIIControls(raw)
    }

    public static func validatedPort(for url: URL, defaultPort: UInt16 = 443) -> UInt16 {
        if let port = url.port, (1...65_535).contains(port) {
            return UInt16(port)
        }
        if url.scheme?.lowercased() == "http" {
            return 80
        }
        return defaultPort
    }

    private static func stripControlAndEncodeSpaces(_ input: String) -> String {
        var out = ""
        out.reserveCapacity(input.utf8.count)
        for scalar in input.unicodeScalars {
            let v = scalar.value
            if v == 0x0D || v == 0x0A || v == 0x00 || v < 0x20 || v == 0x7F {
                continue
            }
            if v == 0x20 {
                out.append("%20")
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out.isEmpty ? "/" : out
    }

    private static func stripASCIIControls(_ input: String) -> String {
        var out = ""
        out.reserveCapacity(input.utf8.count)
        for scalar in input.unicodeScalars {
            let v = scalar.value
            if v == 0x0D || v == 0x0A || v == 0x00 || (v < 0x20 && v != 0x09) || v == 0x7F {
                continue
            }
            out.unicodeScalars.append(scalar)
        }
        return out
    }
}

// MARK: - RFC 9849 §6.1.6 Outer-Server Authentication for ECH `retry_configs`

extension TLS13ECHConnection {
    static func extractECHRetryConfigs(fromEncryptedExtensionsBody body: Data) throws -> [ECHConfig] {
        var reader = ByteReader(body)
        let extTotal = Int(try reader.readUInt16())
        guard extTotal <= reader.remaining else {
            throw TLS13ECHError.protocolError("EncryptedExtensions length exceeds body")
        }
        let end = reader.offset + extTotal
        while reader.offset < end {
            let extType = try reader.readUInt16()
            let extLen = Int(try reader.readUInt16())
            let extData = try reader.readBytes(extLen)
            if extType == ECHConfig.supportedVersion {
                return (try? ECHConfig.parseList(extData)) ?? []
            }
        }
        return []
    }

    func authenticateOuterServerAndExtractRetryConfigs(
        outerPublicName: String,
        suite: TLS13CipherSuite,
        sharedSecret: Data,
        outerTranscript: Data
    ) async throws -> [ECHConfig] {
        let trimmedPublicName = outerPublicName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPublicName.isEmpty else { return [] }

        let zeroHash = Data(repeating: 0, count: suite.hashLength)
        let emptyHash = suite.hash(Data())
        let earlySecret = suite.hkdfExtract(salt: zeroHash, ikm: zeroHash)
        let derivedEarly = suite.deriveSecret(secret: earlySecret, label: "derived", transcriptHash: emptyHash)
        let handshakeSecret = suite.hkdfExtract(salt: derivedEarly, ikm: sharedSecret)
        let serverHsSecret = suite.deriveSecret(
            secret: handshakeSecret,
            label: "s hs traffic",
            transcriptHash: suite.hash(outerTranscript)
        )

        try installOuterHandshakeReadKeys(suite: suite, serverHsSecret: serverHsSecret)

        var transcript = outerTranscript
        var candidateConfigs: [ECHConfig] = []
        var verifiedLeafKey: SecKey?
        var gotEncryptedExtensions = false
        var gotCertificate = false
        var gotCertificateVerify = false
        var gotServerFinished = false

        while !gotServerFinished {
            let hs = try await readHandshakeMessage()
            switch hs.type {
            case 0x08:
                guard !gotEncryptedExtensions else {
                    throw TLS13ECHError.protocolError("Duplicate EncryptedExtensions on reject flight")
                }
                gotEncryptedExtensions = true
                candidateConfigs = try Self.extractECHRetryConfigs(fromEncryptedExtensionsBody: hs.body)
                if candidateConfigs.isEmpty {
                    return []
                }
                transcript.append(hs.rawMessage)

            case 0x0D:
                guard gotEncryptedExtensions, !gotCertificate else {
                    throw TLS13ECHError.protocolError("Unexpected CertificateRequest order on reject flight")
                }
                transcript.append(hs.rawMessage)

            case 0x0B:
                guard gotEncryptedExtensions, !gotCertificate else {
                    throw TLS13ECHError.protocolError("Invalid Certificate order on reject flight")
                }
                let certDERs = try Self.parseCertificateMessage(hs.body)
                verifiedLeafKey = try await Self.verifyCertificateChain(certDERs, hostname: trimmedPublicName)
                gotCertificate = true
                transcript.append(hs.rawMessage)

            case 0x0F:
                guard gotCertificate, !gotCertificateVerify, let pubKey = verifiedLeafKey else {
                    throw TLS13ECHError.protocolError("Invalid CertificateVerify order on reject flight")
                }
                let preVerifyHash = suite.hash(transcript)
                try Self.verifyCertificateVerify(hs.body, publicKey: pubKey, transcriptHash: preVerifyHash)
                gotCertificateVerify = true
                transcript.append(hs.rawMessage)

            case 0x14:
                guard gotCertificateVerify else {
                    throw TLS13ECHError.protocolError("Server Finished arrived before CertificateVerify on reject flight")
                }
                let preFinHash = suite.hash(transcript)
                let serverFinKey = suite.hkdfExpandLabel(
                    secret: serverHsSecret,
                    label: "finished",
                    context: Data(),
                    length: suite.hashLength
                )
                let expectedVerifyData = suite.hmac(key: serverFinKey, data: preFinHash)
                guard hs.body == expectedVerifyData else {
                    throw TLS13ECHError.protocolError("Outer Server Finished MAC mismatch")
                }
                gotServerFinished = true

            default:
                throw TLS13ECHError.protocolError("Unexpected handshake type 0x\(String(hs.type, radix: 16)) on reject flight")
            }
        }

        return candidateConfigs
    }
}

// MARK: - Shared Async Network Operation Gate & Timeout

struct NetworkPendingOp<Value>: @unchecked Sendable {
    var continuation: CheckedContinuation<Value, Error>?
    var isDone = false

    mutating func finish() -> CheckedContinuation<Value, Error>? {
        isDone = true
        let cont = continuation
        continuation = nil
        return cont
    }
}

final class NetworkCancellableTimeout: @unchecked Sendable {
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

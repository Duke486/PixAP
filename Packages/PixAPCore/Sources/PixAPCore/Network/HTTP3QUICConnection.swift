import Foundation
import Network
import os
import Security

// MARK: - RFC 7541 Appendix B Static Huffman Codec

public enum QPACKHuffman {
    /// Complete RFC 7541 Appendix B Huffman code table (256 byte symbols + EOS symbol 256).
    /// Each entry is `(code: LSB-aligned bits, bitLength: 5...30)`.
    static let table: [(code: UInt32, bitLength: UInt8)] = [
        (0x1ff8, 13), (0x7fffd8, 23), (0xfffffe2, 28), (0xfffffe3, 28),
        (0xfffffe4, 28), (0xfffffe5, 28), (0xfffffe6, 28), (0xfffffe7, 28),
        (0xfffffe8, 28), (0xffffea, 24), (0x3ffffffc, 30), (0xfffffe9, 28),
        (0xfffffea, 28), (0x3ffffffd, 30), (0xfffffeb, 28), (0xfffffec, 28),
        (0xfffffed, 28), (0xfffffee, 28), (0xfffffef, 28), (0xffffff0, 28),
        (0xffffff1, 28), (0xffffff2, 28), (0x3ffffffe, 30), (0xffffff3, 28),
        (0xffffff4, 28), (0xffffff5, 28), (0xffffff6, 28), (0xffffff7, 28),
        (0xffffff8, 28), (0xffffff9, 28), (0xffffffa, 28), (0xffffffb, 28),
        (0x14, 6), (0x3f8, 10), (0x3f9, 10), (0xffa, 12),
        (0x1ff9, 13), (0x15, 6), (0xf8, 8), (0x7fa, 11),
        (0x3fa, 10), (0x3fb, 10), (0xf9, 8), (0x7fb, 11),
        (0xfa, 8), (0x16, 6), (0x17, 6), (0x18, 6),
        (0x0, 5), (0x1, 5), (0x2, 5), (0x19, 6),
        (0x1a, 6), (0x1b, 6), (0x1c, 6), (0x1d, 6),
        (0x1e, 6), (0x1f, 6), (0x5c, 7), (0xfb, 8),
        (0x7ffc, 15), (0x20, 6), (0xffb, 12), (0x3fc, 10),
        (0x1ffa, 13), (0x21, 6), (0x5d, 7), (0x5e, 7),
        (0x5f, 7), (0x60, 7), (0x61, 7), (0x62, 7),
        (0x63, 7), (0x64, 7), (0x65, 7), (0x66, 7),
        (0x67, 7), (0x68, 7), (0x69, 7), (0x6a, 7),
        (0x6b, 7), (0x6c, 7), (0x6d, 7), (0x6e, 7),
        (0x6f, 7), (0x70, 7), (0x71, 7), (0x72, 7),
        (0xfc, 8), (0x73, 7), (0xfd, 8), (0x1ffb, 13),
        (0x7fff0, 19), (0x1ffc, 13), (0x3ffc, 14), (0x22, 6),
        (0x7ffd, 15), (0x3, 5), (0x23, 6), (0x4, 5),
        (0x24, 6), (0x5, 5), (0x25, 6), (0x26, 6),
        (0x27, 6), (0x6, 5), (0x74, 7), (0x75, 7),
        (0x28, 6), (0x29, 6), (0x2a, 6), (0x7, 5),
        (0x2b, 6), (0x76, 7), (0x2c, 6), (0x8, 5),
        (0x9, 5), (0x2d, 6), (0x77, 7), (0x78, 7),
        (0x79, 7), (0x7a, 7), (0x7b, 7), (0x7ffe, 15),
        (0x7fc, 11), (0x3ffd, 14), (0x1ffd, 13), (0xffffffc, 28),
        (0xfffe6, 20), (0x3fffd2, 22), (0xfffe7, 20), (0xfffe8, 20),
        (0x3fffd3, 22), (0x3fffd4, 22), (0x3fffd5, 22), (0x7fffd9, 23),
        (0x3fffd6, 22), (0x7fffda, 23), (0x7fffdb, 23), (0x7fffdc, 23),
        (0x7fffdd, 23), (0x7fffde, 23), (0xffffeb, 24), (0x7fffdf, 23),
        (0xffffec, 24), (0xffffed, 24), (0x3fffd7, 22), (0x7fffe0, 23),
        (0xffffee, 24), (0x7fffe1, 23), (0x7fffe2, 23), (0x7fffe3, 23),
        (0x7fffe4, 23), (0x1fffdc, 21), (0x3fffd8, 22), (0x7fffe5, 23),
        (0x3fffd9, 22), (0x7fffe6, 23), (0x7fffe7, 23), (0xffffef, 24),
        (0x3fffda, 22), (0x1fffdd, 21), (0xfffe9, 20), (0x3fffdb, 22),
        (0x3fffdc, 22), (0x7fffe8, 23), (0x7fffe9, 23), (0x1fffde, 21),
        (0x7fffea, 23), (0x3fffdd, 22), (0x3fffde, 22), (0xfffff0, 24),
        (0x1fffdf, 21), (0x3fffdf, 22), (0x7fffeb, 23), (0x7fffec, 23),
        (0x1fffe0, 21), (0x1fffe1, 21), (0x3fffe0, 22), (0x1fffe2, 21),
        (0x7fffed, 23), (0x3fffe1, 22), (0x7fffee, 23), (0x7fffef, 23),
        (0xfffea, 20), (0x3fffe2, 22), (0x3fffe3, 22), (0x3fffe4, 22),
        (0x7ffff0, 23), (0x3fffe5, 22), (0x3fffe6, 22), (0x7ffff1, 23),
        (0x3ffffe0, 26), (0x3ffffe1, 26), (0xfffeb, 20), (0x7fff1, 19),
        (0x3fffe7, 22), (0x7ffff2, 23), (0x3fffe8, 22), (0x1ffffec, 25),
        (0x3ffffe2, 26), (0x3ffffe3, 26), (0x3ffffe4, 26), (0x7ffffde, 27),
        (0x7ffffdf, 27), (0x3ffffe5, 26), (0xfffff1, 24), (0x1ffffed, 25),
        (0x7fff2, 19), (0x1fffe3, 21), (0x3ffffe6, 26), (0x7ffffe0, 27),
        (0x7ffffe1, 27), (0x3ffffe7, 26), (0x7ffffe2, 27), (0xfffff2, 24),
        (0x1fffe4, 21), (0x1fffe5, 21), (0x3ffffe8, 26), (0x3ffffe9, 26),
        (0xffffffd, 28), (0x7ffffe3, 27), (0x7ffffe4, 27), (0x7ffffe5, 27),
        (0xfffec, 20), (0xfffff3, 24), (0xfffed, 20), (0x1fffe6, 21),
        (0x3fffe9, 22), (0x1fffe7, 21), (0x1fffe8, 21), (0x7ffff3, 23),
        (0x3fffea, 22), (0x3fffeb, 22), (0x1ffffee, 25), (0x1ffffef, 25),
        (0xfffff4, 24), (0xfffff5, 24), (0x3ffffea, 26), (0x7ffff4, 23),
        (0x3ffffeb, 26), (0x7ffffe6, 27), (0x3ffffec, 26), (0x3ffffed, 26),
        (0x7ffffe7, 27), (0x7ffffe8, 27), (0x7ffffe9, 27), (0x7ffffea, 27),
        (0x7ffffeb, 27), (0xffffffe, 28), (0x7ffffec, 27), (0x7ffffed, 27),
        (0x7ffffee, 27), (0x7ffffef, 27), (0x7fffff0, 27), (0x3ffffee, 26),
        (0x3fffffff, 30),
    ]

    private struct TrieNode: Sendable {
        var zero: Int32 = -1
        var one: Int32 = -1
        var symbol: Int16 = -1
    }

    private static let decodeTrie: [TrieNode] = {
        var nodes: [TrieNode] = [TrieNode()]
        nodes.reserveCapacity(514)
        for (sym, entry) in table.enumerated() {
            var idx = 0
            let len = Int(entry.bitLength)
            for shift in stride(from: len - 1, through: 0, by: -1) {
                let bit = (entry.code >> shift) & 1
                if bit == 0 {
                    if nodes[idx].zero < 0 {
                        nodes[idx].zero = Int32(nodes.count)
                        nodes.append(TrieNode())
                    }
                    idx = Int(nodes[idx].zero)
                } else {
                    if nodes[idx].one < 0 {
                        nodes[idx].one = Int32(nodes.count)
                        nodes.append(TrieNode())
                    }
                    idx = Int(nodes[idx].one)
                }
            }
            nodes[idx].symbol = Int16(sym)
        }
        return nodes
    }()

    public static func encode(_ data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        var out = Data()
        out.reserveCapacity(data.count)
        var acc: UInt64 = 0
        var bitsInAcc = 0

        for byte in data {
            let entry = table[Int(byte)]
            let len = Int(entry.bitLength)
            acc = (acc << len) | UInt64(entry.code)
            bitsInAcc += len
            while bitsInAcc >= 8 {
                bitsInAcc -= 8
                out.append(UInt8((acc >> bitsInAcc) & 0xFF))
            }
        }
        if bitsInAcc > 0 {
            let pad = 8 - bitsInAcc
            let padded = ((acc << pad) | UInt64((1 << pad) - 1)) & 0xFF
            out.append(UInt8(padded))
        }
        return out
    }

    public static func decode(_ data: Data) throws -> Data {
        try decode([UInt8](data)[...])
    }

    public static func decode(_ bytes: ArraySlice<UInt8>) throws -> Data {
        guard !bytes.isEmpty else { return Data() }
        let trie = decodeTrie
        var out = Data()
        out.reserveCapacity((bytes.count * 8) / 5)

        var nodeIdx = 0
        var bitsSinceSymbol = 0
        var allOnesSinceSymbol = true

        for byte in bytes {
            for shift in stride(from: 7, through: 0, by: -1) {
                let bit = (byte >> shift) & 1
                bitsSinceSymbol += 1
                if bit == 0 {
                    allOnesSinceSymbol = false
                }
                let next = (bit == 0) ? trie[nodeIdx].zero : trie[nodeIdx].one
                guard next >= 0 else {
                    throw HTTP3Error.huffmanDecodeFailed
                }
                nodeIdx = Int(next)
                let sym = trie[nodeIdx].symbol
                if sym >= 0 {
                    // RFC 7541 §5.2: EOS inside a string literal MUST be rejected
                    if sym == 256 {
                        throw HTTP3Error.huffmanDecodeFailed
                    }
                    out.append(UInt8(sym))
                    nodeIdx = 0
                    bitsSinceSymbol = 0
                    allOnesSinceSymbol = true
                }
            }
        }

        // RFC 7541 §5.2: trailing padding must be <= 7 bits and all 1s (MSB prefix of EOS)
        if nodeIdx != 0 {
            guard bitsSinceSymbol <= 7 && allOnesSinceSymbol else {
                throw HTTP3Error.huffmanDecodeFailed
            }
        }
        return out
    }
}

// MARK: - RFC 9204 QPACK Static-Only Encoder & Decoder

public enum QPACKStaticCodec {
    /// Complete RFC 9204 Appendix A 99-entry QPACK Static Table (0-indexed).
    public static let staticTable: [(name: String, value: String)] = [
        (":authority", ""),
        (":path", "/"),
        ("age", "0"),
        ("content-disposition", ""),
        ("content-length", "0"),
        ("cookie", ""),
        ("date", ""),
        ("etag", ""),
        ("if-modified-since", ""),
        ("if-none-match", ""),
        ("last-modified", ""),
        ("link", ""),
        ("location", ""),
        ("referer", ""),
        ("set-cookie", ""),
        (":method", "CONNECT"),
        (":method", "DELETE"),
        (":method", "GET"),
        (":method", "HEAD"),
        (":method", "OPTIONS"),
        (":method", "POST"),
        (":method", "PUT"),
        (":scheme", "http"),
        (":scheme", "https"),
        (":status", "103"),
        (":status", "200"),
        (":status", "304"),
        (":status", "404"),
        (":status", "503"),
        ("accept", "*/*"),
        ("accept", "application/dns-message"),
        ("accept-encoding", "gzip, deflate, br"),
        ("accept-ranges", "bytes"),
        ("access-control-allow-headers", "cache-control"),
        ("access-control-allow-headers", "content-type"),
        ("access-control-allow-origin", "*"),
        ("cache-control", "max-age=0"),
        ("cache-control", "max-age=2592000"),
        ("cache-control", "max-age=604800"),
        ("cache-control", "no-cache"),
        ("cache-control", "no-store"),
        ("cache-control", "public, max-age=31536000"),
        ("content-encoding", "br"),
        ("content-encoding", "gzip"),
        ("content-type", "application/dns-message"),
        ("content-type", "application/javascript"),
        ("content-type", "application/json"),
        ("content-type", "application/x-www-form-urlencoded"),
        ("content-type", "image/gif"),
        ("content-type", "image/jpeg"),
        ("content-type", "image/png"),
        ("content-type", "text/css"),
        ("content-type", "text/html; charset=utf-8"),
        ("content-type", "text/plain"),
        ("content-type", "text/plain;charset=utf-8"),
        ("range", "bytes=0-"),
        ("strict-transport-security", "max-age=31536000"),
        ("strict-transport-security", "max-age=31536000; includesubdomains"),
        ("strict-transport-security", "max-age=31536000; includesubdomains; preload"),
        ("vary", "accept-encoding"),
        ("vary", "origin"),
        ("x-content-type-options", "nosniff"),
        ("x-xss-protection", "1; mode=block"),
        (":status", "100"),
        (":status", "204"),
        (":status", "206"),
        (":status", "302"),
        (":status", "400"),
        (":status", "403"),
        (":status", "421"),
        (":status", "425"),
        (":status", "500"),
        ("accept-language", ""),
        ("access-control-allow-credentials", "FALSE"),
        ("access-control-allow-credentials", "TRUE"),
        ("access-control-allow-headers", "*"),
        ("access-control-allow-methods", "get"),
        ("access-control-allow-methods", "get, post, options"),
        ("access-control-allow-methods", "options"),
        ("access-control-expose-headers", "content-length"),
        ("access-control-request-headers", "content-type"),
        ("access-control-request-method", "get"),
        ("access-control-request-method", "post"),
        ("alt-svc", "clear"),
        ("authorization", ""),
        ("content-security-policy", "script-src 'none'; object-src 'none'; base-uri 'none'"),
        ("early-data", "1"),
        ("expect-ct", ""),
        ("forwarded", ""),
        ("if-range", ""),
        ("origin", ""),
        ("purpose", "prefetch"),
        ("server", ""),
        ("timing-allow-origin", "*"),
        ("upgrade-insecure-requests", "1"),
        ("user-agent", ""),
        ("x-forwarded-for", ""),
        ("x-frame-options", "deny"),
        ("x-frame-options", "sameorigin"),
    ]

    private struct NameValueKey: Hashable {
        let name: String
        let value: String
    }

    private static let exactIndexMap: [NameValueKey: Int] = {
        var map: [NameValueKey: Int] = [:]
        map.reserveCapacity(staticTable.count)
        for (idx, entry) in staticTable.enumerated() {
            let key = NameValueKey(name: entry.name, value: entry.value)
            if map[key] == nil {
                map[key] = idx
            }
        }
        return map
    }()

    private static let nameIndexMap: [String: Int] = {
        var map: [String: Int] = [:]
        map.reserveCapacity(staticTable.count)
        for (idx, entry) in staticTable.enumerated() {
            if map[entry.name] == nil {
                map[entry.name] = idx
            }
        }
        return map
    }()

    private static let forbiddenHTTP3Headers: Set<String> = [
        "host",
        "connection",
        "keep-alive",
        "proxy-connection",
        "transfer-encoding",
        "upgrade",
    ]

    private static let sensitiveHeaderNames: Set<String> = [
        "authorization",
        "cookie",
        "proxy-authorization",
    ]

    /// Encodes a `PixAPHTTPRequest` into a QPACK Encoded Field Section (RFC 9114 §4.3 + RFC 9204).
    public static func encodeRequest(_ request: PixAPHTTPRequest, useHuffman: Bool = false) -> Data {
        let scheme = request.url.scheme?.lowercased() ?? "https"
        let explicitHost = request.headers.first { $0.key.lowercased() == "host" }?.value
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let authority: String
        if let explicitHost, !explicitHost.isEmpty {
            authority = PixAPHTTPWireSanitizer.sanitizeHeaderValue(explicitHost)
        } else {
            let host = PixAPHTTPWireSanitizer.sanitizeHeaderValue(request.url.host ?? "")
            if let port = request.url.port, (1...65_535).contains(port),
               !((scheme == "https" && port == 443) || (scheme == "http" && port == 80)) {
                authority = "\(host):\(port)"
            } else {
                authority = host
            }
        }

        let path = PixAPHTTPWireSanitizer.percentEncodedRequestTarget(for: request.url)
        let method = PixAPHTTPWireSanitizer.sanitizeMethod(request.method).uppercased()

        var headers: [(name: String, value: String)] = [
            (":method", method),
            (":scheme", scheme),
            (":authority", authority),
            (":path", path),
        ]

        var hasAcceptEncoding = false
        var hasContentLength = false
        for (rawKey, rawValue) in request.headers {
            let lower = PixAPHTTPWireSanitizer.sanitizeHeaderName(rawKey).lowercased()
            if lower.isEmpty || forbiddenHTTP3Headers.contains(lower) { continue }
            let value = PixAPHTTPWireSanitizer.sanitizeHeaderValue(rawValue)
            if lower == "accept-encoding" { hasAcceptEncoding = true }
            if lower == "content-length" { hasContentLength = true }
            headers.append((lower, value))
        }

        if !hasAcceptEncoding {
            headers.append(("accept-encoding", "gzip, deflate"))
        }
        if let body = request.body, !hasContentLength {
            headers.append(("content-length", String(body.count)))
        } else if request.body == nil && !hasContentLength && ["POST", "PUT", "PATCH"].contains(request.method.uppercased()) {
            headers.append(("content-length", "0"))
        }

        return encode(headers, useHuffman: useHuffman)
    }

    /// Encodes field lines using static-only QPACK (`Required Insert Count = 0`, `Delta Base = 0`).
    public static func encode(_ headers: [(name: String, value: String)], useHuffman: Bool = false) -> Data {
        var out = Data()
        out.reserveCapacity(128)
        // RFC 9204 §4.5.1: Required Insert Count = 0, Sign = 0, Delta Base = 0
        out.append(0x00)
        out.append(0x00)

        for (rawName, value) in headers {
            let name = rawName.lowercased()
            let neverIndex = sensitiveHeaderNames.contains(name)

            if !neverIndex, let exactIdx = exactIndexMap[NameValueKey(name: name, value: value)] {
                // RFC 9204 §4.5.2: Indexed Field Line (`1 | T=1 | Index(6+)`)
                appendPrefixedInt(exactIdx, prefixBits: 6, firstByteMask: 0xC0, to: &out)
            } else if let nameIdx = nameIndexMap[name] {
                // RFC 9204 §4.5.4: Literal Field Line With Name Reference (`01 | N | T=1 | NameIndex(4+)`)
                let mask: UInt8 = neverIndex ? 0x70 : 0x50
                appendPrefixedInt(nameIdx, prefixBits: 4, firstByteMask: mask, to: &out)
                appendString(value, prefixBits: 7, firstByteMask: 0x00, useHuffman: useHuffman, to: &out)
            } else {
                // RFC 9204 §4.5.6: Literal Field Line With Literal Name (`001 | N | H | NameLen(3+)`)
                let mask: UInt8 = neverIndex ? 0x30 : 0x20
                appendString(name, prefixBits: 3, firstByteMask: mask, useHuffman: useHuffman, to: &out)
                appendString(value, prefixBits: 7, firstByteMask: 0x00, useHuffman: useHuffman, to: &out)
            }
        }
        return out
    }

    /// Decodes a QPACK Encoded Field Section (`Required Insert Count == 0` static-only mode).
    public static func decode(_ data: Data) throws -> [(name: String, value: String)] {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else {
            throw HTTP3Error.malformedHeaders("QPACK field section shorter than 2-byte prefix")
        }

        var offset = 0
        let encodedInsertCount = try decodePrefixedInt(bytes, offset: &offset, prefixBits: 8)
        guard encodedInsertCount == 0 else {
            throw HTTP3Error.qpackDynamicTableUnsupported
        }
        guard offset < bytes.count else {
            throw HTTP3Error.malformedHeaders("Truncated QPACK Delta Base")
        }
        let signBit = (bytes[offset] & 0x80) != 0
        let deltaBase = try decodePrefixedInt(bytes, offset: &offset, prefixBits: 7)
        guard !signBit && deltaBase == 0 else {
            throw HTTP3Error.qpackDynamicTableUnsupported
        }

        var headers: [(name: String, value: String)] = []
        var totalDecodedBytes = 0
        let maxHeaderCount = 512
        let maxTotalHeaderBytes = 262_144

        while offset < bytes.count {
            guard headers.count < maxHeaderCount else {
                throw HTTP3Error.malformedHeaders("HTTP/3 response exceeds \(maxHeaderCount) header fields")
            }
            let first = bytes[offset]
            let name: String
            let value: String

            if (first & 0x80) != 0 {
                // RFC 9204 §4.5.2: Indexed Field Line (`1 | T | Index(6+)`)
                guard (first & 0x40) != 0 else {
                    throw HTTP3Error.qpackDynamicTableUnsupported
                }
                let index = try decodePrefixedInt(bytes, offset: &offset, prefixBits: 6)
                guard index < staticTable.count else {
                    throw HTTP3Error.qpackInvalidStaticIndex(index)
                }
                (name, value) = staticTable[index]
            } else if (first & 0xC0) == 0x40 {
                // RFC 9204 §4.5.4: Literal Field Line With Name Reference (`01 | N | T | NameIndex(4+)`)
                guard (first & 0x10) != 0 else {
                    throw HTTP3Error.qpackDynamicTableUnsupported
                }
                let index = try decodePrefixedInt(bytes, offset: &offset, prefixBits: 4)
                guard index < staticTable.count else {
                    throw HTTP3Error.qpackInvalidStaticIndex(index)
                }
                name = staticTable[index].name
                value = try decodeString(bytes, offset: &offset, prefixBits: 7)
            } else if (first & 0xE0) == 0x20 {
                // RFC 9204 §4.5.6: Literal Field Line With Literal Name (`001 | N | H | NameLen(3+)`)
                name = try decodeString(bytes, offset: &offset, prefixBits: 3)
                value = try decodeString(bytes, offset: &offset, prefixBits: 7)
            } else {
                // §4.5.3 Post-Base Indexed (`0001...`) or §4.5.5 Post-Base Literal (`0000...`)
                throw HTTP3Error.qpackDynamicTableUnsupported
            }

            totalDecodedBytes += name.utf8.count + value.utf8.count
            guard totalDecodedBytes <= maxTotalHeaderBytes else {
                throw HTTP3Error.malformedHeaders("HTTP/3 headers exceed \(maxTotalHeaderBytes) bytes")
            }
            headers.append((name, value))
        }
        return headers
    }

    private static func appendPrefixedInt(
        _ value: Int,
        prefixBits: Int,
        firstByteMask: UInt8,
        to out: inout Data
    ) {
        let maxPrefix = (1 << prefixBits) - 1
        if value < maxPrefix {
            out.append(firstByteMask | UInt8(value))
            return
        }
        out.append(firstByteMask | UInt8(maxPrefix))
        var rem = value - maxPrefix
        while rem >= 128 {
            out.append(UInt8((rem & 0x7F) | 0x80))
            rem >>= 7
        }
        out.append(UInt8(rem))
    }

    private static func decodePrefixedInt(
        _ bytes: [UInt8],
        offset: inout Int,
        prefixBits: Int
    ) throws -> Int {
        guard offset < bytes.count else {
            throw HTTP3Error.malformedHeaders("Unexpected end of QPACK integer")
        }
        let maxPrefix = (1 << prefixBits) - 1
        var value = Int(bytes[offset]) & maxPrefix
        offset += 1
        if value < maxPrefix {
            return value
        }
        var shift = 0
        while true {
            guard offset < bytes.count else {
                throw HTTP3Error.malformedHeaders("Truncated QPACK multi-byte integer")
            }
            guard shift <= 56 else {
                throw HTTP3Error.malformedHeaders("QPACK integer overflow")
            }
            let b = bytes[offset]
            offset += 1
            let increment = Int(b & 0x7F) << shift
            let (nextValue, overflow) = value.addingReportingOverflow(increment)
            guard !overflow else {
                throw HTTP3Error.malformedHeaders("QPACK integer overflow")
            }
            value = nextValue
            if (b & 0x80) == 0 {
                return value
            }
            shift += 7
        }
    }

    private static func appendString(
        _ string: String,
        prefixBits: Int,
        firstByteMask: UInt8,
        useHuffman: Bool,
        to out: inout Data
    ) {
        let raw = Data(string.utf8)
        let payload: Data
        let huffmanFlag: UInt8
        if useHuffman {
            let encoded = QPACKHuffman.encode(raw)
            if encoded.count < raw.count {
                payload = encoded
                huffmanFlag = UInt8(1 << prefixBits)
            } else {
                payload = raw
                huffmanFlag = 0
            }
        } else {
            payload = raw
            huffmanFlag = 0
        }
        appendPrefixedInt(payload.count, prefixBits: prefixBits, firstByteMask: firstByteMask | huffmanFlag, to: &out)
        out.append(payload)
    }

    private static func decodeString(
        _ bytes: [UInt8],
        offset: inout Int,
        prefixBits: Int
    ) throws -> String {
        guard offset < bytes.count else {
            throw HTTP3Error.malformedHeaders("Unexpected end of QPACK string")
        }
        let huffmanMask = UInt8(1 << prefixBits)
        let isHuffman = (bytes[offset] & huffmanMask) != 0
        let length = try decodePrefixedInt(bytes, offset: &offset, prefixBits: prefixBits)
        guard length >= 0,
              length <= HTTP3FrameCodec.maxHeaderFrameBytes,
              length <= bytes.count - offset else {
            throw HTTP3Error.malformedHeaders("Truncated QPACK string literal")
        }
        let slice = bytes[offset..<(offset + length)]
        offset += length

        let decodedBytes: Data
        if isHuffman {
            decodedBytes = try QPACKHuffman.decode(slice)
        } else {
            decodedBytes = Data(slice)
        }
        if let utf8 = String(data: decodedBytes, encoding: .utf8) {
            return utf8
        }
        if let latin1 = String(data: decodedBytes, encoding: .isoLatin1) {
            return latin1
        }
        throw HTTP3Error.malformedHeaders("Invalid QPACK string encoding")
    }
}

// MARK: - RFC 9114 HTTP/3 Frame Codec & Incremental Response Parser

public struct HTTP3Frame: Equatable, Sendable {
    public let type: UInt64
    public let payload: Data

    public static let typeData: UInt64 = 0x00
    public static let typeHeaders: UInt64 = 0x01
    public static let typeCancelPush: UInt64 = 0x03
    public static let typeSettings: UInt64 = 0x04
    public static let typePushPromise: UInt64 = 0x05
    public static let typeGoaway: UInt64 = 0x07
    public static let typeMaxPushID: UInt64 = 0x0D

    public init(type: UInt64, payload: Data) {
        self.type = type
        self.payload = payload
    }
}

public enum HTTP3FrameCodec {
    public static let maxHeaderFrameBytes = 262_144
    public static let defaultMaxFramePayloadBytes = 128 * 1024 * 1024

    public static func encodeFrame(type: UInt64, payload: Data) throws -> Data {
        var out = Data()
        out.reserveCapacity(16 + payload.count)
        try HTTP3Varint.append(type, to: &out)
        try HTTP3Varint.append(UInt64(payload.count), to: &out)
        out.append(payload)
        return out
    }

    public static func encodeSettings(_ settings: [(id: UInt64, value: UInt64)] = []) throws -> Data {
        var payload = Data()
        for setting in settings {
            try HTTP3Varint.append(setting.id, to: &payload)
            try HTTP3Varint.append(setting.value, to: &payload)
        }
        return try encodeFrame(type: HTTP3Frame.typeSettings, payload: payload)
    }

    /// Encodes the RFC 9114 §6.2.1 client unidirectional Control Stream preface:
    /// stream type `0x00` followed by a `SETTINGS` frame (`0x04 0x00` when empty).
    public static func encodeControlStreamPreface(
        settings: [(id: UInt64, value: UInt64)] = []
    ) throws -> Data {
        var out = Data([0x00]) // Unidirectional Control Stream type = 0x00
        out.append(try encodeSettings(settings))
        return out
    }

    public static func isGreaseFrameType(_ type: UInt64) -> Bool {
        type >= 0x21 && (type - 0x21) % 0x1F == 0
    }

    /// Decodes the next complete HTTP/3 frame from `data` starting at `offset` (`0`-based).
    /// Returns `nil` without advancing `offset` when more bytes are required.
    public static func decodeNextFrame(
        from data: Data,
        offset: inout Int,
        maxPayloadBytes: Int = defaultMaxFramePayloadBytes
    ) throws -> HTTP3Frame? {
        let bytes = [UInt8](data)
        let saved = offset
        guard let type = HTTP3Varint.decode(bytes, offset: &offset),
              let length = HTTP3Varint.decode(bytes, offset: &offset) else {
            offset = saved
            return nil
        }
        guard maxPayloadBytes >= 0, length <= UInt64(maxPayloadBytes) else {
            throw HTTP3Error.malformedFrame("HTTP/3 frame payload \(length) exceeds limit \(maxPayloadBytes)")
        }
        let lenInt = Int(length)
        guard lenInt <= bytes.count - offset else {
            offset = saved
            return nil
        }
        let payload = Data(bytes[offset..<(offset + lenInt)])
        offset += lenInt
        return HTTP3Frame(type: type, payload: payload)
    }
}

/// Incremental RFC 9114 response parser allowing real-time `onProgress` reporting on large
/// `DATA` frames while gracefully skipping `1xx` interim responses, trailers, and GREASE/unknown frames.
struct HTTP3ResponseStreamParser {
    private enum State {
        case readingFrameHeader
        case readingDataPayload(remaining: UInt64)
        case readingHeadersPayload(remaining: Int, buffer: Data)
        case skippingUnknownPayload(remaining: UInt64)
    }

    private let method: String
    private let onProgress: (@Sendable (Int64, Int64?) -> Void)?
    private var state: State = .readingFrameHeader
    private var headerScratch: [UInt8] = []

    private var interimCount = 0
    private var hasFinalHeaders = false
    private(set) var statusCode: Int = 0
    private(set) var headers: [String: String] = [:]
    private var lowerHeaders: [String: String] = [:]
    private var expectedContentLength: Int64?
    private(set) var rawBody = Data()

    init(method: String, onProgress: (@Sendable (Int64, Int64?) -> Void)? = nil) {
        self.method = method
        self.onProgress = onProgress
    }

    mutating func feed(_ chunk: Data) throws {
        guard !chunk.isEmpty else { return }
        let bytes = [UInt8](chunk)
        var idx = 0

        while idx < bytes.count {
            switch state {
            case .readingFrameHeader:
                headerScratch.append(bytes[idx])
                idx += 1
                var parseOffset = 0
                if let type = HTTP3Varint.decode(headerScratch, offset: &parseOffset),
                   let length = HTTP3Varint.decode(headerScratch, offset: &parseOffset) {
                    headerScratch.removeAll(keepingCapacity: true)
                    try beginFrame(type: type, length: length)
                } else if headerScratch.count > 16 {
                    throw HTTP3Error.malformedFrame("HTTP/3 frame header exceeded 16 bytes")
                }

            case .readingDataPayload(let remaining):
                let available = bytes.count - idx
                let take = Int(min(UInt64(available), remaining))
                if take > 0 {
                    guard rawBody.count + take <= PixAPHTTPWireSanitizer.maxResponseBodyBytes else {
                        throw HTTP3Error.malformedFrame("HTTP/3 response body exceeds maximum size")
                    }
                    rawBody.append(contentsOf: bytes[idx..<(idx + take)])
                    idx += take
                    onProgress?(Int64(rawBody.count), expectedContentLength)
                }
                let nextRemaining = remaining - UInt64(take)
                if nextRemaining == 0 {
                    state = .readingFrameHeader
                } else {
                    state = .readingDataPayload(remaining: nextRemaining)
                }

            case .readingHeadersPayload(let remaining, var buffer):
                let available = bytes.count - idx
                let take = min(available, remaining)
                if take > 0 {
                    buffer.append(contentsOf: bytes[idx..<(idx + take)])
                    idx += take
                }
                let nextRemaining = remaining - take
                if nextRemaining == 0 {
                    try processHeadersFrame(buffer)
                    state = .readingFrameHeader
                } else {
                    state = .readingHeadersPayload(remaining: nextRemaining, buffer: buffer)
                }

            case .skippingUnknownPayload(let remaining):
                let available = bytes.count - idx
                let skip = Int(min(UInt64(available), remaining))
                idx += skip
                let nextRemaining = remaining - UInt64(skip)
                if nextRemaining == 0 {
                    state = .readingFrameHeader
                } else {
                    state = .skippingUnknownPayload(remaining: nextRemaining)
                }
            }
        }
    }

    mutating func finish() throws -> PixAPHTTPResponse {
        switch state {
        case .readingFrameHeader:
            guard headerScratch.isEmpty else {
                throw HTTP3Error.malformedFrame("Truncated HTTP/3 frame header at stream EOF")
            }
        case .readingDataPayload, .readingHeadersPayload, .skippingUnknownPayload:
            throw HTTP3Error.malformedFrame("Truncated HTTP/3 frame payload at stream EOF")
        }

        guard hasFinalHeaders, (100...599).contains(statusCode) else {
            throw HTTP3Error.malformedHeaders("HTTP/3 stream ended before final response headers")
        }

        let expectsNoBody = method.uppercased() == "HEAD" || statusCode == 204 || statusCode == 304
        if !expectsNoBody, let expected = expectedContentLength, Int64(rawBody.count) < expected {
            throw PixAPTransportError.malformedHTTPResponse("Truncated HTTP/3 body (\(rawBody.count)/\(expected))")
        }

        let bodyToDecompress = expectsNoBody ? Data() : rawBody
        let finalBody = try HTTP11WireCodec.decompress(
            bodyToDecompress,
            contentEncoding: lowerHeaders["content-encoding"]
        )
        return PixAPHTTPResponse(statusCode: statusCode, headers: headers, data: finalBody)
    }

    private mutating func beginFrame(type: UInt64, length: UInt64) throws {
        switch type {
        case HTTP3Frame.typeData:
            guard hasFinalHeaders else {
                throw HTTP3Error.malformedFrame("Received HTTP/3 DATA frame before response HEADERS")
            }
            if length == 0 {
                state = .readingFrameHeader
            } else {
                state = .readingDataPayload(remaining: length)
            }

        case HTTP3Frame.typeHeaders:
            guard length <= UInt64(HTTP3FrameCodec.maxHeaderFrameBytes) else {
                throw HTTP3Error.malformedHeaders("HTTP/3 HEADERS frame exceeds \(HTTP3FrameCodec.maxHeaderFrameBytes) bytes")
            }
            let lenInt = Int(length)
            if lenInt == 0 {
                try processHeadersFrame(Data())
                state = .readingFrameHeader
            } else {
                var buf = Data()
                buf.reserveCapacity(lenInt)
                state = .readingHeadersPayload(remaining: lenInt, buffer: buf)
            }

        case HTTP3Frame.typeSettings, HTTP3Frame.typeGoaway, HTTP3Frame.typeCancelPush, HTTP3Frame.typeMaxPushID:
            throw HTTP3Error.malformedFrame("Control frame 0x\(String(type, radix: 16)) is forbidden on request stream")

        default:
            // RFC 9114 §7.2.8 & §9: GREASE and unknown frame types MUST be ignored gracefully
            if length == 0 {
                state = .readingFrameHeader
            } else {
                state = .skippingUnknownPayload(remaining: length)
            }
        }
    }

    private mutating func processHeadersFrame(_ payload: Data) throws {
        let fields = try QPACKStaticCodec.decode(payload)

        // Trailing HEADERS frame after final response headers — consume cleanly without overwriting status
        if hasFinalHeaders {
            return
        }

        var parsedStatus: Int?
        var nextHeaders: [String: String] = [:]
        var nextLowerHeaders: [String: String] = [:]
        var sawRegularHeader = false

        for (name, value) in fields {
            if name.hasPrefix(":") {
                guard !sawRegularHeader else {
                    throw HTTP3Error.malformedHeaders("Pseudo-header '\(name)' appeared after regular header")
                }
                if name == ":status" {
                    guard parsedStatus == nil, let code = Int(value), (100...599).contains(code) else {
                        throw HTTP3Error.malformedHeaders("Invalid HTTP/3 :status '\(value)'")
                    }
                    parsedStatus = code
                }
            } else {
                sawRegularHeader = true
                let lower = name.lowercased()
                if let existing = nextLowerHeaders[lower] {
                    nextHeaders[lower] = existing + ", " + value
                    nextLowerHeaders[lower] = existing + ", " + value
                } else {
                    nextHeaders[lower] = value
                    nextLowerHeaders[lower] = value
                }
            }
        }

        guard let code = parsedStatus else {
            throw HTTP3Error.malformedHeaders("HTTP/3 HEADERS missing :status")
        }

        if (100...199).contains(code) {
            interimCount += 1
            if interimCount > 16 {
                throw HTTP3Error.malformedHeaders("Too many HTTP/3 1xx interim responses")
            }
            return
        }

        hasFinalHeaders = true
        statusCode = code
        headers = nextHeaders
        lowerHeaders = nextLowerHeaders

        if let clRaw = nextLowerHeaders["content-length"] {
            let clValues = clRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let firstCL = clValues.first,
                  clValues.allSatisfy({ $0 == firstCL }),
                  let expectedLen = Int64(firstCL),
                  expectedLen >= 0,
                  expectedLen <= Int64(PixAPHTTPWireSanitizer.maxResponseBodyBytes) else {
                throw PixAPTransportError.malformedHTTPResponse("Invalid Content-Length: '\(clRaw)'")
            }
            expectedContentLength = expectedLen
            if expectedLen > 0 {
                rawBody.reserveCapacity(Int(min(expectedLen, 4_194_304)))
                onProgress?(0, expectedLen)
            }
        }
    }
}

// MARK: - Dual-Engine Health Tracker (ECH <-> HTTP/3 Auto-Failover & IP Cooldown)

public enum DualEngineKind: String, Sendable, Equatable {
    case ech
    case http3
}

/// Thread-safe per-IP & per-host health tracker coordinating TCP 443 and UDP 443 HTTP/3 (QUIC):
/// - Per-IP failures incur a 60s cooldown (unhealthy IPs are deprioritized behind healthy ones).
/// - Two consecutive HTTP/3 failures on a host cool down HTTP/3 for 45s and prefer ECH / compat.
/// - Any ECH connection/TLS/bootstrap failure immediately prefers HTTP/3 for 60s.
public final class DualEngineHealthTracker: @unchecked Sendable {
    private struct IPHealthKey: Hashable {
        let engine: DualEngineKind
        let ip: String
    }

    private struct HostHealth {
        var consecutiveHTTP3Failures: Int = 0
        var http3CooldownUntil: Date?
        var preferHTTP3Until: Date?
    }

    private struct State {
        var ipCooldownUntil: [IPHealthKey: Date] = [:]
        var hosts: [String: HostHealth] = [:]
    }

    public let ipCooldownSeconds: TimeInterval
    public let http3CooldownSeconds: TimeInterval
    public let http3PreferenceAfterECHFailureSeconds: TimeInterval
    public let http3FailureThreshold: Int

    private let now: @Sendable () -> Date
    private let state = OSAllocatedUnfairLock<State>(initialState: State())

    public init(
        ipCooldownSeconds: TimeInterval = 60,
        http3CooldownSeconds: TimeInterval = 45,
        http3PreferenceAfterECHFailureSeconds: TimeInterval = 60,
        http3FailureThreshold: Int = 2,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.ipCooldownSeconds = ipCooldownSeconds
        self.http3CooldownSeconds = http3CooldownSeconds
        self.http3PreferenceAfterECHFailureSeconds = http3PreferenceAfterECHFailureSeconds
        self.http3FailureThreshold = max(1, http3FailureThreshold)
        self.now = now
    }

    public func preferredEngine(for host: String, defaultEngine: DualEngineKind = .ech) -> DualEngineKind {
        let key = host.lowercased()
        let current = now()
        return state.withLock { s in
            guard let health = s.hosts[key] else {
                return defaultEngine
            }
            if let cooldownUntil = health.http3CooldownUntil, cooldownUntil > current {
                return .ech
            }
            if let preferUntil = health.preferHTTP3Until, preferUntil > current {
                return .http3
            }
            return defaultEngine
        }
    }

    public func isHTTP3InCooldown(for host: String) -> Bool {
        let key = host.lowercased()
        let current = now()
        return state.withLock { s in
            guard let until = s.hosts[key]?.http3CooldownUntil else { return false }
            return until > current
        }
    }

    public func isIPInCooldown(_ ip: String, engine: DualEngineKind = .http3) -> Bool {
        let key = IPHealthKey(engine: engine, ip: ip)
        let current = now()
        return state.withLock { s in
            guard let until = s.ipCooldownUntil[key] else { return false }
            return until > current
        }
    }

    public func recordSuccess(host: String, engine: DualEngineKind, ip: String? = nil) {
        let hostKey = host.lowercased()
        state.withLock { s in
            if let ip {
                s.ipCooldownUntil.removeValue(forKey: IPHealthKey(engine: engine, ip: ip))
            }
            var health = s.hosts[hostKey] ?? HostHealth()
            switch engine {
            case .http3:
                health.consecutiveHTTP3Failures = 0
                health.http3CooldownUntil = nil
            case .ech:
                health.preferHTTP3Until = nil
            }
            s.hosts[hostKey] = health
        }
    }

    public func recordFailure(host: String, engine: DualEngineKind, ip: String? = nil) {
        let hostKey = host.lowercased()
        let current = now()
        state.withLock { s in
            if let ip {
                s.ipCooldownUntil[IPHealthKey(engine: engine, ip: ip)] = current.addingTimeInterval(ipCooldownSeconds)
            }
            var health = s.hosts[hostKey] ?? HostHealth()
            switch engine {
            case .http3:
                health.consecutiveHTTP3Failures += 1
                health.preferHTTP3Until = nil
                if health.consecutiveHTTP3Failures >= http3FailureThreshold {
                    health.http3CooldownUntil = current.addingTimeInterval(http3CooldownSeconds)
                }
            case .ech:
                health.preferHTTP3Until = current.addingTimeInterval(http3PreferenceAfterECHFailureSeconds)
            }
            s.hosts[hostKey] = health
        }
    }

    public func recordIPFailure(_ ip: String, engine: DualEngineKind = .http3) {
        let current = now()
        state.withLock { s in
            s.ipCooldownUntil[IPHealthKey(engine: engine, ip: ip)] = current.addingTimeInterval(ipCooldownSeconds)
        }
    }

    /// Returns deduplicated candidate IPs ordered with healthy (non-cooled-down) IPs first,
    /// followed by cooled-down IPs ordered by earliest cooldown expiry as fallback.
    public func prioritizeIPs(_ ips: [String], engine: DualEngineKind) -> [String] {
        let current = now()
        return state.withLock { s in
            var seen = Set<String>()
            var healthy: [String] = []
            var cooledDown: [(ip: String, until: Date)] = []

            for raw in ips {
                let ip = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !ip.isEmpty, seen.insert(ip).inserted else { continue }
                let key = IPHealthKey(engine: engine, ip: ip)
                if let until = s.ipCooldownUntil[key], until > current {
                    cooledDown.append((ip, until))
                } else {
                    s.ipCooldownUntil.removeValue(forKey: key)
                    healthy.append(ip)
                }
            }
            cooledDown.sort { $0.until < $1.until }
            return healthy + cooledDown.map(\.ip)
        }
    }

    public func reset() {
        state.withLock { s in
            s.ipCooldownUntil.removeAll()
            s.hosts.removeAll()
        }
    }
}

// MARK: - Clean-Room Apple Network.framework UDP 443 HTTP/3 (QUIC) Client

/// Pure-Swift clean-room HTTP/3 client built on Apple's `Network.framework` (`NWProtocolQUIC`,
/// `NWMultiplexGroup`, `NWConnectionGroup`). Connects UDP 443 directly to Cloudflare edge IPs
/// while preserving real SNI (`innerHost`) and strict `SecTrust` SSL certificate validation.
final class HTTP3QUICClient: @unchecked Sendable {
    private struct SessionKey: Hashable {
        let innerHost: String
        let targetIP: String
        let port: UInt16
    }

    private final class InFlightConnect: @unchecked Sendable {
        let generation: UInt64
        var task: Task<Void, Never>?
        var waiters: [UUID: CheckedContinuation<HTTP3QUICSession, Error>] = [:]
        var finished = false

        init(generation: UInt64) {
            self.generation = generation
        }
    }

    private struct PoolState {
        var generation: UInt64 = 0
        var sessions: [SessionKey: HTTP3QUICSession] = [:]
        var inFlightConnects: [SessionKey: InFlightConnect] = [:]
    }

    private let poolState = OSAllocatedUnfairLock<PoolState>(initialState: PoolState())

    deinit {
        closeAll()
    }

    func closeAll() {
        let (sessions, tasks, waiters) = poolState.withLock {
            s -> ([HTTP3QUICSession], [Task<Void, Never>], [CheckedContinuation<HTTP3QUICSession, Error>]) in
            s.generation &+= 1
            let allSessions = Array(s.sessions.values)
            var allTasks: [Task<Void, Never>] = []
            var allWaiters: [CheckedContinuation<HTTP3QUICSession, Error>] = []
            for entry in s.inFlightConnects.values {
                entry.finished = true
                if let t = entry.task { allTasks.append(t) }
                allWaiters.append(contentsOf: entry.waiters.values)
                entry.waiters.removeAll()
            }
            s.sessions.removeAll()
            s.inFlightConnects.removeAll()
            return (allSessions, allTasks, allWaiters)
        }
        for waiter in waiters {
            waiter.resume(throwing: CancellationError())
        }
        for task in tasks {
            task.cancel()
        }
        for session in sessions {
            session.close()
        }
    }

    func send(
        _ request: PixAPHTTPRequest,
        innerHost: String,
        targetIP: String,
        port: UInt16 = 443,
        connectTimeoutSeconds: TimeInterval = 12,
        ioTimeoutSeconds: TimeInterval = 30,
        onProgress: (@Sendable (Int64, Int64?) -> Void)? = nil,
        onWriteStarted: (@Sendable () -> Void)? = nil,
        onFirstByte: (@Sendable () -> Void)? = nil
    ) async throws -> PixAPHTTPResponse {
        try Task.checkCancellation()
        let key = SessionKey(innerHost: innerHost.lowercased(), targetIP: targetIP, port: port)
        let isIdempotent = (request.method.uppercased() == "GET" || request.method.uppercased() == "HEAD")

        if let cached = activeCachedSession(for: key) {
            let wrote = OSAllocatedUnfairLock<Bool>(initialState: false)
            let gotByte = OSAllocatedUnfairLock<Bool>(initialState: false)
            do {
                return try await cached.performRequest(
                    request,
                    ioTimeoutSeconds: ioTimeoutSeconds,
                    onProgress: onProgress,
                    onWriteStarted: {
                        wrote.withLock { $0 = true }
                        onWriteStarted?()
                    },
                    onFirstByte: {
                        gotByte.withLock { $0 = true }
                        onFirstByte?()
                    }
                )
            } catch {
                if error is CancellationError || Task.isCancelled {
                    // Single-stream cancellation must NEVER tear down a shared multiplexed QUIC session.
                    if !cached.isUsable {
                        evictSession(cached, for: key)
                    }
                    throw error
                }
                evictSession(cached, for: key)
                let didWrite = wrote.withLock { $0 }
                let didReceive = gotByte.withLock { $0 }
                if !(isIdempotent || !didWrite) || (didReceive && !isIdempotent) {
                    throw error
                }
                // Stale QUIC session failed cleanly before sending non-idempotent payload: open a fresh session once
            }
        }

        let session = try await connectOrJoinSession(
            for: key,
            innerHost: innerHost,
            connectTimeoutSeconds: connectTimeoutSeconds
        )
        do {
            return try await session.performRequest(
                request,
                ioTimeoutSeconds: ioTimeoutSeconds,
                onProgress: onProgress,
                onWriteStarted: onWriteStarted,
                onFirstByte: onFirstByte
            )
        } catch {
            if error is CancellationError || Task.isCancelled {
                if !session.isUsable {
                    evictSession(session, for: key)
                }
                throw error
            }
            evictSession(session, for: key)
            throw error
        }
    }

    private func activeCachedSession(for key: SessionKey) -> HTTP3QUICSession? {
        poolState.withLock { s in
            guard let session = s.sessions[key] else { return nil }
            if session.isUsable {
                return session
            }
            s.sessions.removeValue(forKey: key)
            session.close()
            return nil
        }
    }

    private func evictSession(_ session: HTTP3QUICSession, for key: SessionKey) {
        poolState.withLock { s in
            if s.sessions[key] === session {
                s.sessions.removeValue(forKey: key)
            }
        }
        session.close()
    }

    private func connectOrJoinSession(
        for key: SessionKey,
        innerHost: String,
        connectTimeoutSeconds: TimeInterval
    ) async throws -> HTTP3QUICSession {
        try Task.checkCancellation()
        let waiterId = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let action: (existing: HTTP3QUICSession?, startEntry: InFlightConnect?, cancelled: Bool) = poolState.withLock { s in
                    if Task.isCancelled {
                        return (nil, nil, true)
                    }
                    if let existing = s.sessions[key], existing.isUsable {
                        return (existing, nil, false)
                    }
                    if let existingEntry = s.inFlightConnects[key], !existingEntry.finished {
                        existingEntry.waiters[waiterId] = continuation
                        return (nil, nil, false)
                    }
                    let entry = InFlightConnect(generation: s.generation)
                    entry.waiters[waiterId] = continuation
                    s.inFlightConnects[key] = entry
                    return (nil, entry, false)
                }

                if action.cancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if let existing = action.existing {
                    continuation.resume(returning: existing)
                    return
                }
                guard let entry = action.startEntry else { return }

                let gen = entry.generation
                let connectTask = Task<Void, Never> {
                    do {
                        let session = try await HTTP3QUICSession.connect(
                            innerHost: innerHost, targetIP: key.targetIP, port: key.port, timeoutSeconds: connectTimeoutSeconds
                        )
                        let res: (admitted: Bool, prev: HTTP3QUICSession?, waiters: [CheckedContinuation<HTTP3QUICSession, Error>]) =
                            self.poolState.withLock { s in
                                let pending = Array(entry.waiters.values)
                                entry.waiters.removeAll(); entry.finished = true
                                let isCurrent = s.inFlightConnects[key] === entry
                                if isCurrent { s.inFlightConnects.removeValue(forKey: key) }
                                guard s.generation == gen, isCurrent, !pending.isEmpty else { return (false, nil, pending) }
                                let prev = s.sessions.updateValue(session, forKey: key)
                                return (true, prev === session ? nil : prev, pending)
                            }
                        res.prev?.close()
                        if res.admitted {
                            res.waiters.forEach { $0.resume(returning: session) }
                        } else {
                            session.close()
                            res.waiters.forEach { $0.resume(throwing: CancellationError()) }
                        }
                    } catch {
                        let waiters: [CheckedContinuation<HTTP3QUICSession, Error>] = self.poolState.withLock { s in
                            let pending = Array(entry.waiters.values)
                            entry.waiters.removeAll(); entry.finished = true
                            if s.inFlightConnects[key] === entry { s.inFlightConnects.removeValue(forKey: key) }
                            return pending
                        }
                        waiters.forEach { $0.resume(throwing: error) }
                    }
                }
                if poolState.withLock({ _ in entry.task = connectTask; return entry.finished || entry.waiters.isEmpty }) {
                    connectTask.cancel()
                }
            }
        } onCancel: {
            let cancelled: (waiter: CheckedContinuation<HTTP3QUICSession, Error>?, taskToCancel: Task<Void, Never>?) =
                poolState.withLock { s in
                    guard let entry = s.inFlightConnects[key],
                          let waiter = entry.waiters.removeValue(forKey: waiterId) else {
                        return (nil, nil)
                    }
                    if entry.waiters.isEmpty {
                        entry.finished = true
                        s.inFlightConnects.removeValue(forKey: key)
                        return (waiter, entry.task)
                    }
                    return (waiter, nil)
                }
            cancelled.taskToCancel?.cancel()
            cancelled.waiter?.resume(throwing: CancellationError())
        }
    }
}

/// Single multiplexed QUIC connection (`NWConnectionGroup` + `NWMultiplexGroup`) with a live
/// RFC 9114 client unidirectional Control Stream and passive draining of server unidirectional streams.
private final class HTTP3QUICSession: @unchecked Sendable {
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

    private struct SessionState {
        var closed = false
        var healthy = true
        var lastActivity = Date()
        var controlStream: NWConnection?
        var inboundStreams: [NWConnection] = []
    }

    private let group: NWConnectionGroup
    private let queue: DispatchQueue
    private let state = OSAllocatedUnfairLock<SessionState>(initialState: SessionState())

    private static let maxIdleReuseSeconds: TimeInterval = 25

    private init(group: NWConnectionGroup, queue: DispatchQueue) {
        self.group = group
        self.queue = queue
    }

    deinit {
        close()
    }

    var isUsable: Bool {
        state.withLock { s in
            guard !s.closed && s.healthy else { return false }
            return Date().timeIntervalSince(s.lastActivity) < Self.maxIdleReuseSeconds
        }
    }

    private func touchActivity() {
        state.withLock { $0.lastActivity = Date() }
    }

    private func markUnhealthy() {
        state.withLock { $0.healthy = false }
    }

    func close() {
        let toCancel = state.withLock { s -> (Bool, NWConnection?, [NWConnection]) in
            guard !s.closed else { return (false, nil, []) }
            s.closed = true
            s.healthy = false
            let ctrl = s.controlStream
            let inbound = s.inboundStreams
            s.controlStream = nil
            s.inboundStreams.removeAll()
            return (true, ctrl, inbound)
        }
        guard toCancel.0 else { return }
        group.stateUpdateHandler = nil
        group.newConnectionHandler = nil
        toCancel.1?.cancel()
        for conn in toCancel.2 {
            conn.cancel()
        }
        group.cancel()
    }

    static func connect(
        innerHost: String,
        targetIP: String,
        port: UInt16 = 443,
        timeoutSeconds: TimeInterval = 12
    ) async throws -> HTTP3QUICSession {
        try Task.checkCancellation()
        let trimmedHost = innerHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            throw HTTP3Error.connectionFailed("Missing TLS verification hostname")
        }

        let quicOptions = NWProtocolQUIC.Options(alpn: ["h3"])
        quicOptions.direction = .bidirectional
        quicOptions.idleTimeout = 30_000
        quicOptions.initialMaxData = 4 * 1024 * 1024
        quicOptions.initialMaxStreamDataBidirectionalLocal = 1 * 1024 * 1024
        quicOptions.initialMaxStreamDataBidirectionalRemote = 1 * 1024 * 1024
        quicOptions.initialMaxStreamDataUnidirectional = 65_536
        quicOptions.initialMaxStreamsBidirectional = 100
        // RFC 9114 §6.2 requires at least 3 unidirectional streams for peer control & QPACK streams
        quicOptions.initialMaxStreamsUnidirectional = 16

        let secOptions = quicOptions.securityProtocolOptions
        sec_protocol_options_set_tls_server_name(secOptions, trimmedHost)
        sec_protocol_options_set_min_tls_protocol_version(secOptions, .TLSv13)

        let verifyQueue = DispatchQueue(label: "com.duke486.pixap.h3.verify", qos: .userInitiated)
        sec_protocol_options_set_verify_block(secOptions, { _, trustRef, complete in
            let trust = sec_trust_copy_ref(trustRef).takeRetainedValue()
            let policy = SecPolicyCreateSSL(true, trimmedHost as CFString)
            SecTrustSetPolicies(trust, policy)
            let status = SecTrustEvaluateAsyncWithError(trust, verifyQueue) { _, ok, _ in
                complete(ok)
            }
            if status != errSecSuccess {
                complete(false)
            }
        }, verifyQueue)

        let params = NWParameters(quic: quicOptions)
        params.preferNoProxies = true

        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(targetIP),
            port: NWEndpoint.Port(rawValue: port) ?? .https
        )
        let descriptor = NWMultiplexGroup(to: endpoint)
        let group = NWConnectionGroup(with: descriptor, using: params)
        let queue = DispatchQueue(label: "com.duke486.pixap.h3.quic", qos: .userInitiated)
        let session = HTTP3QUICSession(group: group, queue: queue)

        // Retain and passively drain server-initiated unidirectional streams (control + QPACK)
        // so the server never sees STOP_SENDING / H3_CLOSED_CRITICAL_STREAM.
        group.newConnectionHandler = { [weak session] inbound in
            guard let session else {
                inbound.cancel()
                return
            }
            session.acceptInboundStream(inbound)
        }

        let effectiveTimeout = max(1, min(timeoutSeconds, 12))
        let gate = OSAllocatedUnfairLock<PendingOp<Void>>(initialState: PendingOp())
        let finish: @Sendable (Result<Void, Error>, Bool) -> Void = { [weak session] result, shouldClose in
            let pending = gate.withLock { $0.finish() }
            guard let pending else { return }
            if shouldClose {
                session?.close()
            }
            pending.resume(with: result)
        }
        let timeout = CancellableTimeout {
            finish(.failure(HTTP3Error.connectionFailed("HTTP/3 QUIC connect timed out (\(Int(effectiveTimeout))s)")), true)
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
                    session.close()
                    cont.resume(throwing: CancellationError())
                    return
                }

                group.stateUpdateHandler = { [weak session] newState in
                    switch newState {
                    case .ready:
                        timeout.cancel()
                        finish(.success(()), false)
                    case .failed(let error):
                        timeout.cancel()
                        session?.markUnhealthy()
                        finish(.failure(HTTP3Error.connectionFailed(error.localizedDescription)), true)
                    case .cancelled:
                        timeout.cancel()
                        session?.markUnhealthy()
                        finish(.failure(HTTP3Error.connectionFailed("QUIC connection cancelled")), true)
                    case .waiting(let error):
                        // Network path unavailable / UDP unreachable — let connect timeout bound waiting,
                        // or fail immediately on permanent error conditions
                        if case .posix(let code) = error, code == .ENETUNREACH || code == .EHOSTUNREACH {
                            timeout.cancel()
                            session?.markUnhealthy()
                            finish(.failure(HTTP3Error.connectionFailed(error.localizedDescription)), true)
                        }
                    default:
                        break
                    }
                }

                group.start(queue: queue)
                timeout.schedule(on: queue, after: effectiveTimeout)
            }
        } onCancel: {
            timeout.cancel()
            session.close()
            finish(.failure(CancellationError()), true)
        }

        // Open RFC 9114 client unidirectional Control Stream (0x00 + empty SETTINGS 0x04 0x00)
        // and keep it open for the lifetime of the QUIC connection.
        do {
            try await session.openControlStream(timeoutSeconds: effectiveTimeout)
            return session
        } catch {
            session.close()
            throw error
        }
    }

    private func acceptInboundStream(_ inbound: NWConnection) {
        let shouldStart = state.withLock { s -> Bool in
            guard !s.closed else { return false }
            if s.inboundStreams.count >= 32 {
                return false
            }
            s.inboundStreams.append(inbound)
            return true
        }
        guard shouldStart else {
            inbound.cancel()
            return
        }
        inbound.start(queue: queue)
        drainInboundStream(inbound)
    }

    private func drainInboundStream(_ inbound: NWConnection) {
        inbound.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self, weak inbound] _, _, isComplete, error in
            guard let self, let inbound else { return }
            if isComplete || error != nil {
                return
            }
            let stillOpen = self.state.withLock { !$0.closed }
            if stillOpen {
                self.drainInboundStream(inbound)
            }
        }
    }

    private func openControlStream(timeoutSeconds: TimeInterval) async throws {
        let ctrlOptions = NWProtocolQUIC.Options()
        ctrlOptions.direction = .unidirectional
        guard let controlStream = NWConnection(from: group, using: ctrlOptions) else {
            close()
            throw HTTP3Error.connectionFailed("Failed to open HTTP/3 control stream")
        }

        let stored = state.withLock { s -> Bool in
            guard !s.closed else { return false }
            s.controlStream = controlStream
            return true
        }
        guard stored else {
            controlStream.cancel()
            throw HTTP3Error.connectionFailed("QUIC session closed before control stream setup")
        }

        let preface = try HTTP3FrameCodec.encodeControlStreamPreface()
        try await startStreamAndWaitReady(controlStream, timeoutSeconds: timeoutSeconds)
        // Control stream MUST NOT be finished (isComplete: false); closing it violates RFC 9114 §6.2.1.
        try await sendOnStream(
            controlStream,
            data: preface,
            isFinal: false,
            timeoutSeconds: timeoutSeconds
        )
        touchActivity()
    }

    func performRequest(
        _ request: PixAPHTTPRequest,
        ioTimeoutSeconds: TimeInterval,
        onProgress: (@Sendable (Int64, Int64?) -> Void)?,
        onWriteStarted: (@Sendable () -> Void)?,
        onFirstByte: (@Sendable () -> Void)?
    ) async throws -> PixAPHTTPResponse {
        try Task.checkCancellation()
        guard isUsable else {
            throw HTTP3Error.connectionFailed("HTTP/3 QUIC session is not active")
        }

        let streamOptions = NWProtocolQUIC.Options()
        streamOptions.direction = .bidirectional
        guard let stream = NWConnection(from: group, using: streamOptions) else {
            markUnhealthy()
            throw HTTP3Error.connectionFailed("Failed to allocate bidirectional HTTP/3 request stream")
        }
        defer {
            stream.stateUpdateHandler = nil
            stream.cancel()
        }

        let effectiveTimeout = max(3, ioTimeoutSeconds)
        try await startStreamAndWaitReady(stream, timeoutSeconds: min(effectiveTimeout, 12))

        // Encode HEADERS frame (+ optional DATA frame)
        let encodedHeaders = QPACKStaticCodec.encodeRequest(request)
        let headersFrame = try HTTP3FrameCodec.encodeFrame(type: HTTP3Frame.typeHeaders, payload: encodedHeaders)

        onWriteStarted?()
        if let body = request.body, !body.isEmpty {
            let dataFrame = try HTTP3FrameCodec.encodeFrame(type: HTTP3Frame.typeData, payload: body)
            try await sendOnStream(stream, data: headersFrame, isFinal: false, timeoutSeconds: effectiveTimeout)
            try await sendOnStream(stream, data: dataFrame, isFinal: true, timeoutSeconds: effectiveTimeout)
        } else {
            try await sendOnStream(stream, data: headersFrame, isFinal: true, timeoutSeconds: effectiveTimeout)
        }
        touchActivity()

        // Read response frames until peer FIN (isComplete == true)
        var parser = HTTP3ResponseStreamParser(method: request.method, onProgress: onProgress)
        var notifiedFirstByte = false

        while true {
            let (chunk, isComplete) = try await receiveChunk(from: stream, timeoutSeconds: effectiveTimeout)
            if !chunk.isEmpty {
                if !notifiedFirstByte {
                    notifiedFirstByte = true
                    onFirstByte?()
                }
                touchActivity()
                try parser.feed(chunk)
            }
            if isComplete {
                break
            }
            if chunk.isEmpty {
                break
            }
        }

        touchActivity()
        return try parser.finish()
    }

    private func startStreamAndWaitReady(_ stream: NWConnection, timeoutSeconds: TimeInterval) async throws {
        try Task.checkCancellation()
        let gate = OSAllocatedUnfairLock<PendingOp<Void>>(initialState: PendingOp())
        let finish: @Sendable (Result<Void, Error>, Bool) -> Void = { result, shouldCancel in
            let pending = gate.withLock { $0.finish() }
            guard let pending else { return }
            stream.stateUpdateHandler = nil
            if shouldCancel {
                stream.cancel()
            }
            pending.resume(with: result)
        }
        let timeout = CancellableTimeout {
            finish(.failure(HTTP3Error.connectionFailed("HTTP/3 stream open timed out")), true)
        }
        defer {
            timeout.cancel()
            stream.stateUpdateHandler = nil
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
                    stream.cancel()
                    cont.resume(throwing: CancellationError())
                    return
                }
                stream.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        timeout.cancel()
                        finish(.success(()), false)
                    case .failed(let error):
                        timeout.cancel()
                        finish(.failure(HTTP3Error.connectionFailed(error.localizedDescription)), true)
                    case .cancelled:
                        timeout.cancel()
                        finish(.failure(HTTP3Error.streamClosedUnexpectedly), true)
                    default:
                        break
                    }
                }
                stream.start(queue: queue)
                timeout.schedule(on: queue, after: timeoutSeconds)
            }
        } onCancel: {
            timeout.cancel()
            stream.cancel()
            finish(.failure(CancellationError()), true)
        }
    }

    private func sendOnStream(
        _ stream: NWConnection,
        data: Data,
        isFinal: Bool,
        timeoutSeconds: TimeInterval
    ) async throws {
        try Task.checkCancellation()
        let gate = OSAllocatedUnfairLock<PendingOp<Void>>(initialState: PendingOp())
        let finish: @Sendable (Result<Void, Error>, Bool) -> Void = { result, shouldCancel in
            let pending = gate.withLock { $0.finish() }
            guard let pending else { return }
            if shouldCancel {
                stream.cancel()
            }
            pending.resume(with: result)
        }
        let timeout = CancellableTimeout {
            finish(.failure(HTTP3Error.connectionFailed("HTTP/3 stream write timed out")), true)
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
                    stream.cancel()
                    cont.resume(throwing: CancellationError())
                    return
                }
                timeout.schedule(on: queue, after: timeoutSeconds)
                let context: NWConnection.ContentContext = isFinal ? .finalMessage : .defaultMessage
                stream.send(content: data, contentContext: context, isComplete: isFinal, completion: .contentProcessed { error in
                    timeout.cancel()
                    if let error {
                        finish(.failure(HTTP3Error.connectionFailed(error.localizedDescription)), true)
                    } else {
                        finish(.success(()), false)
                    }
                })
            }
        } onCancel: {
            timeout.cancel()
            stream.cancel()
            finish(.failure(CancellationError()), true)
        }
    }

    private func receiveChunk(
        from stream: NWConnection,
        timeoutSeconds: TimeInterval
    ) async throws -> (data: Data, isComplete: Bool) {
        try Task.checkCancellation()
        let gate = OSAllocatedUnfairLock<PendingOp<(Data, Bool)>>(initialState: PendingOp())
        let finish: @Sendable (Result<(Data, Bool), Error>, Bool) -> Void = { result, shouldCancel in
            let pending = gate.withLock { $0.finish() }
            guard let pending else { return }
            if shouldCancel {
                stream.cancel()
            }
            pending.resume(with: result)
        }
        let timeout = CancellableTimeout {
            finish(.failure(HTTP3Error.connectionFailed("HTTP/3 stream read timed out")), true)
        }
        defer { timeout.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, Bool), Error>) in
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
                    stream.cancel()
                    cont.resume(throwing: CancellationError())
                    return
                }
                timeout.schedule(on: queue, after: timeoutSeconds)
                stream.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { content, _, isComplete, error in
                    timeout.cancel()
                    if let content, !content.isEmpty {
                        finish(.success((content, isComplete)), false)
                    } else if isComplete {
                        finish(.success((Data(), true)), false)
                    } else if let error {
                        finish(.failure(HTTP3Error.connectionFailed(error.localizedDescription)), true)
                    } else {
                        finish(.success((Data(), true)), false)
                    }
                }
            }
        } onCancel: {
            timeout.cancel()
            stream.cancel()
            finish(.failure(CancellationError()), true)
        }
    }
}

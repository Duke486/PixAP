import CryptoKit
import Foundation
import Network
import os
import Security

// MARK: - ECH Config Wire Format (RFC 9849 / draft-ietf-tls-esni-18, version 0xfe0d)

public struct ECHSymmetricCipherSuite: Equatable, Sendable {
    public let kdfId: UInt16
    public let aeadId: UInt16
}

public struct ECHConfig: Equatable, Sendable {
    public let version: UInt16
    public let configId: UInt8
    public let kemId: UInt16
    public let publicKey: Data
    public let cipherSuites: [ECHSymmetricCipherSuite]
    public let maximumNameLength: UInt8
    public let publicName: String
    /// Complete raw wire bytes of this single `ECHConfig` (including 4-byte `version || length` header).
    public let rawConfigBytes: Data

    public static let supportedVersion: UInt16 = 0xFE0D
    public static let kemX25519HKDFSHA256: UInt16 = 0x0020
    public static let kdfHKDFSHA256: UInt16 = 0x0001
    public static let aeadAES128GCM: UInt16 = 0x0001
    public static let aeadAES256GCM: UInt16 = 0x0002
    public static let aeadChaCha20Poly1305: UInt16 = 0x0003

    public static func parseList(_ data: Data) throws -> [ECHConfig] {
        var reader = ByteReader(data)
        let totalLength = Int(try reader.readUInt16())
        guard totalLength <= reader.remaining else {
            throw TLS13ECHError.invalidECHConfig("ECHConfigList length exceeds payload")
        }
        let endOffset = reader.offset + totalLength
        var configs: [ECHConfig] = []

        while reader.offset < endOffset {
            let configStart = reader.offset
            let version = try reader.readUInt16()
            let contentLength = Int(try reader.readUInt16())
            let contentBytes = try reader.readBytes(contentLength)
            let configEnd = reader.offset
            let rawConfig = data.subdata(in: (data.startIndex + configStart)..<(data.startIndex + configEnd))

            guard version == supportedVersion else { continue }
            var cr = ByteReader(contentBytes)
            let configId = try cr.readUInt8()
            let kemId = try cr.readUInt16()
            let pubKeyLen = Int(try cr.readUInt16())
            let publicKey = try cr.readBytes(pubKeyLen)

            let suitesLen = Int(try cr.readUInt16())
            guard suitesLen % 4 == 0, suitesLen > 0 else { continue }
            var suites: [ECHSymmetricCipherSuite] = []
            for _ in 0..<(suitesLen / 4) {
                let kdf = try cr.readUInt16()
                let aead = try cr.readUInt16()
                suites.append(ECHSymmetricCipherSuite(kdfId: kdf, aeadId: aead))
            }

            let maxNameLen = try cr.readUInt8()
            let publicNameLen = Int(try cr.readUInt8())
            let publicNameData = try cr.readBytes(publicNameLen)
            guard let publicName = String(data: publicNameData, encoding: .utf8), !publicName.isEmpty else {
                continue
            }
            // Skip trailing extensions if present
            if cr.remaining >= 2 {
                let extLen = Int(try cr.readUInt16())
                if extLen <= cr.remaining {
                    _ = try cr.readBytes(extLen)
                }
            }

            configs.append(ECHConfig(
                version: version,
                configId: configId,
                kemId: kemId,
                publicKey: publicKey,
                cipherSuites: suites,
                maximumNameLength: maxNameLen,
                publicName: publicName,
                rawConfigBytes: rawConfig
            ))
        }
        return configs
    }

    public func preferredHPKESuite() -> (ECHSymmetricCipherSuite, HPKE.Ciphersuite)? {
        guard kemId == Self.kemX25519HKDFSHA256 else { return nil }
        for suite in cipherSuites where suite.kdfId == Self.kdfHKDFSHA256 {
            switch suite.aeadId {
            case Self.aeadAES128GCM:
                return (suite, HPKE.Ciphersuite(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .AES_GCM_128))
            case Self.aeadChaCha20Poly1305:
                return (suite, HPKE.Ciphersuite(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .chaChaPoly))
            case Self.aeadAES256GCM:
                return (suite, HPKE.Ciphersuite(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .AES_GCM_256))
            default:
                continue
            }
        }
        return nil
    }
}

public enum TLS13ECHError: Error, LocalizedError, Sendable {
    case invalidECHConfig(String)
    case unsupportedECHSuite
    case connectionFailed(String)
    case protocolError(String)
    case alertReceived(level: UInt8, description: UInt8)
    case echRejected(retryConfigs: [ECHConfig])
    case certificateVerificationFailed(String)
    case signatureVerificationFailed(String)
    case unexpectedEOF

    public var errorDescription: String? {
        switch self {
        case .invalidECHConfig(let msg): return "Invalid ECH config: \(msg)"
        case .unsupportedECHSuite: return "No supported HPKE suite in ECHConfigList"
        case .connectionFailed(let msg): return "TCP connection failed: \(msg)"
        case .protocolError(let msg): return "TLS 1.3 protocol error: \(msg)"
        case .alertReceived(let l, let d): return "TLS alert (level=\(l), desc=\(d))"
        case .echRejected: return "Server rejected ECH (requireEch=true)"
        case .certificateVerificationFailed(let msg): return "Certificate verification failed: \(msg)"
        case .signatureVerificationFailed(let msg): return "CertificateVerify signature failed: \(msg)"
        case .unexpectedEOF: return "TLS connection closed unexpectedly"
        }
    }
}

// MARK: - Byte Stream Helpers

private extension Data {
    mutating func appendUInt8(_ value: UInt8) {
        append(value)
    }

    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }

    mutating func appendUInt24(_ value: Int) {
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }
}

// MARK: - TLS 1.3 Cipher Suite & Crypto Primitives

enum TLS13CipherSuite: UInt16, Sendable {
    case aes128GCM_SHA256 = 0x1301
    case aes256GCM_SHA384 = 0x1302
    case chacha20Poly1305_SHA256 = 0x1303

    var keyLength: Int {
        switch self {
        case .aes128GCM_SHA256: return 16
        case .aes256GCM_SHA384, .chacha20Poly1305_SHA256: return 32
        }
    }

    var hashLength: Int {
        switch self {
        case .aes256GCM_SHA384: return 48
        case .aes128GCM_SHA256, .chacha20Poly1305_SHA256: return 32
        }
    }

    var isSHA384: Bool { self == .aes256GCM_SHA384 }

    func hash(_ data: Data) -> Data {
        if isSHA384 {
            return Data(SHA384.hash(data: data))
        } else {
            return Data(SHA256.hash(data: data))
        }
    }

    func hkdfExtract(salt: Data, ikm: Data) -> Data {
        let key = SymmetricKey(data: ikm)
        if isSHA384 {
            let prk = HKDF<SHA384>.extract(inputKeyMaterial: key, salt: salt)
            return prk.withUnsafeBytes { Data($0) }
        } else {
            let prk = HKDF<SHA256>.extract(inputKeyMaterial: key, salt: salt)
            return prk.withUnsafeBytes { Data($0) }
        }
    }

    func hkdfExpandLabel(secret: Data, label: String, context: Data, length: Int) -> Data {
        let fullLabel = Data(("tls13 " + label).utf8)
        var info = Data()
        info.appendUInt16(UInt16(length))
        info.appendUInt8(UInt8(fullLabel.count))
        info.append(fullLabel)
        info.appendUInt8(UInt8(context.count))
        info.append(context)

        if isSHA384 {
            let derived = HKDF<SHA384>.expand(
                pseudoRandomKey: HashedAuthenticationCode<SHA384>.self,
                secret: secret,
                info: info,
                outputByteCount: length
            )
            return derived
        } else {
            let derived = HKDF<SHA256>.expand(
                pseudoRandomKey: HashedAuthenticationCode<SHA256>.self,
                secret: secret,
                info: info,
                outputByteCount: length
            )
            return derived
        }
    }

    func deriveSecret(secret: Data, label: String, transcriptHash: Data) -> Data {
        hkdfExpandLabel(secret: secret, label: label, context: transcriptHash, length: hashLength)
    }

    func hmac(key: Data, data: Data) -> Data {
        let sym = SymmetricKey(data: key)
        if isSHA384 {
            return Data(HMAC<SHA384>.authenticationCode(for: data, using: sym))
        } else {
            return Data(HMAC<SHA256>.authenticationCode(for: data, using: sym))
        }
    }
}

private extension HKDF {
    /// RFC 5869 HKDF-Expand directly from a raw PRK byte sequence (so intermediate TLS 1.3 secrets
    /// can be stored as `Data` cleanly across SHA-256 and SHA-384).
    static func expand<MAC>(
        pseudoRandomKey _: MAC.Type,
        secret: Data,
        info: Data,
        outputByteCount: Int
    ) -> Data {
        let key = SymmetricKey(data: secret)
        var output = Data()
        output.reserveCapacity(outputByteCount)
        var previous = Data()
        var counter: UInt8 = 1
        while output.count < outputByteCount {
            var blockInput = Data()
            blockInput.append(previous)
            blockInput.append(info)
            blockInput.append(counter)
            previous = Data(HMAC<H>.authenticationCode(for: blockInput, using: key))
            output.append(previous)
            counter &+= 1
        }
        return output.prefix(outputByteCount)
    }
}

struct TLS13TrafficKeys: Sendable {
    let suite: TLS13CipherSuite
    var secret: Data
    var key: SymmetricKey
    var iv: Data
    var seq: UInt64 = 0

    init(suite: TLS13CipherSuite, secret: Data) {
        self.suite = suite
        self.secret = secret
        let rawKey = suite.hkdfExpandLabel(secret: secret, label: "key", context: Data(), length: suite.keyLength)
        self.key = SymmetricKey(data: rawKey)
        self.iv = suite.hkdfExpandLabel(secret: secret, label: "iv", context: Data(), length: 12)
        self.seq = 0
    }

    mutating func updateSecret() {
        let next = suite.hkdfExpandLabel(secret: secret, label: "traffic upd", context: Data(), length: suite.hashLength)
        self.secret = next
        let rawKey = suite.hkdfExpandLabel(secret: next, label: "key", context: Data(), length: suite.keyLength)
        self.key = SymmetricKey(data: rawKey)
        self.iv = suite.hkdfExpandLabel(secret: next, label: "iv", context: Data(), length: 12)
        self.seq = 0
    }

    private func makeNonce(sequence: UInt64) -> Data {
        var nonce = iv
        var be = sequence.bigEndian
        withUnsafeBytes(of: &be) { raw in
            for i in 0..<8 {
                nonce[nonce.startIndex + 4 + i] ^= raw[i]
            }
        }
        return nonce
    }

    mutating func encryptRecord(contentType: UInt8, plaintext: Data) throws -> Data {
        var inner = Data()
        inner.reserveCapacity(plaintext.count + 1)
        inner.append(plaintext)
        inner.append(contentType)

        let encryptedLen = inner.count + 16
        var header = Data([0x17, 0x03, 0x03])
        header.appendUInt16(UInt16(encryptedLen))

        let nonceData = makeNonce(sequence: seq)
        seq += 1

        let sealedCombined: Data
        switch suite {
        case .aes128GCM_SHA256, .aes256GCM_SHA384:
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.seal(inner, using: key, nonce: nonce, authenticating: header)
            sealedCombined = box.ciphertext + box.tag
        case .chacha20Poly1305_SHA256:
            let nonce = try ChaChaPoly.Nonce(data: nonceData)
            let box = try ChaChaPoly.seal(inner, using: key, nonce: nonce, authenticating: header)
            sealedCombined = box.ciphertext + box.tag
        }

        var record = Data()
        record.reserveCapacity(5 + sealedCombined.count)
        record.append(header)
        record.append(sealedCombined)
        return record
    }

    mutating func decryptRecord(recordHeader: Data, ciphertextAndTag: Data) throws -> (contentType: UInt8, payload: Data) {
        guard ciphertextAndTag.count >= 17 else {
            throw TLS13ECHError.protocolError("Ciphertext record too short")
        }
        let ctCount = ciphertextAndTag.count - 16
        let ct = ciphertextAndTag.prefix(ctCount)
        let tag = ciphertextAndTag.suffix(16)
        let nonceData = makeNonce(sequence: seq)
        seq += 1

        let decrypted: Data
        switch suite {
        case .aes128GCM_SHA256, .aes256GCM_SHA384:
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ct, tag: tag)
            decrypted = try AES.GCM.open(box, using: key, authenticating: recordHeader)
        case .chacha20Poly1305_SHA256:
            let nonce = try ChaChaPoly.Nonce(data: nonceData)
            let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: ct, tag: tag)
            decrypted = try ChaChaPoly.open(box, using: key, authenticating: recordHeader)
        }

        // Strip trailing zero padding (RFC 8446 §5.4); final non-zero byte is inner ContentType
        var idx = decrypted.count - 1
        while idx >= 0 && decrypted[decrypted.startIndex + idx] == 0 {
            idx -= 1
        }
        guard idx >= 0 else {
            throw TLS13ECHError.protocolError("TLS 1.3 inner plaintext missing content type")
        }
        let innerType = decrypted[decrypted.startIndex + idx]
        let payload = Data(decrypted.prefix(idx))
        return (innerType, payload)
    }
}

// MARK: - Pure Swift TLS 1.3 + ECH Stream Connection over `NWConnection`

/// Async TLS 1.3 Encrypted Client Hello (RFC 9849) transport built strictly on
/// Apple `Network.framework`, `CryptoKit` (`HPKE` + `Curve25519` + `AES.GCM`/`ChaChaPoly`),
/// and `Security.framework` (`SecTrust` + `SecKeyVerifySignature`).
public final class TLS13ECHConnection: @unchecked Sendable {
    private static let hrrRandom = Data([
        0xCF, 0x21, 0xAD, 0x74, 0xE5, 0x9A, 0x61, 0x11,
        0xBE, 0x1D, 0x8C, 0x02, 0x1E, 0x65, 0xB8, 0x91,
        0xC2, 0xA2, 0x11, 0x16, 0x7A, 0xBB, 0x8C, 0x5E,
        0x07, 0x9E, 0x09, 0xE2, 0xC8, 0xA8, 0x33, 0x9C,
    ])

    private struct State: Sendable {
        var rawBuffer = Data()
        var appReadBuffer = Data()
        var handshakeBuffer = Data()
        var readKeys: TLS13TrafficKeys?
        var writeKeys: TLS13TrafficKeys?
        var isApplicationDataEstablished = false
        var handshakeCCSCount = 0
        var handshakeDeadline: Date?
        var isClosed = false
    }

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

    private struct UncheckedSendableBox<Value>: @unchecked Sendable {
        let value: Value
    }

    private static let certVerifyQueue = DispatchQueue(
        label: "com.duke486.pixap.tls13ech.verify",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.duke486.pixap.tls13ech", qos: .userInitiated)
    private let ioTimeoutSeconds: TimeInterval
    private let state: OSAllocatedUnfairLock<State>

    private init(
        connection: NWConnection,
        ioTimeoutSeconds: TimeInterval = 30,
        handshakeDeadline: Date? = nil
    ) {
        self.connection = connection
        self.ioTimeoutSeconds = max(1, ioTimeoutSeconds)
        var initialState = State()
        initialState.handshakeDeadline = handshakeDeadline
        self.state = OSAllocatedUnfairLock<State>(initialState: initialState)
    }

    deinit {
        close()
    }

    public func close() {
        let shouldCancel = state.withLock { s -> Bool in
            guard !s.isClosed else { return false }
            s.isClosed = true
            return true
        }
        if shouldCancel {
            connection.cancel()
        }
    }

    /// Connects via TCP to `targetIP:port` and completes a mandatory RFC 9849 handshake
    /// (`requireEch = true`) with full X.509 certificate verification against `innerHost`.
    public static func connect(
        targetIP: String,
        port: UInt16 = 443,
        innerHost: String,
        echConfigs: [ECHConfig],
        alpn: [String] = ["http/1.1"],
        timeoutSeconds: TimeInterval = 15,
        ioTimeoutSeconds: TimeInterval = 30,
        onRetryConfigs: (@Sendable ([ECHConfig]) async -> Void)? = nil
    ) async throws -> TLS13ECHConnection {
        guard let selected = selectECHConfig(from: echConfigs) else {
            throw TLS13ECHError.unsupportedECHSuite
        }
        do {
            return try await performHandshake(
                targetIP: targetIP,
                port: port,
                innerHost: innerHost,
                echConfig: selected.config,
                echSuite: selected.wireSuite,
                hpkeSuite: selected.hpkeSuite,
                alpn: alpn,
                timeoutSeconds: timeoutSeconds,
                ioTimeoutSeconds: ioTimeoutSeconds
            )
        } catch let TLS13ECHError.echRejected(retryConfigs) where !retryConfigs.isEmpty {
            // Single ECH retry using server-provided retry_configs (RFC 9849 §6.1.6)
            guard let retry = selectECHConfig(from: retryConfigs) else {
                throw TLS13ECHError.echRejected(retryConfigs: retryConfigs)
            }
            await onRetryConfigs?(retryConfigs)
            return try await performHandshake(
                targetIP: targetIP,
                port: port,
                innerHost: innerHost,
                echConfig: retry.config,
                echSuite: retry.wireSuite,
                hpkeSuite: retry.hpkeSuite,
                alpn: alpn,
                timeoutSeconds: timeoutSeconds,
                ioTimeoutSeconds: ioTimeoutSeconds
            )
        }
    }

    private static func selectECHConfig(
        from configs: [ECHConfig]
    ) -> (config: ECHConfig, wireSuite: ECHSymmetricCipherSuite, hpkeSuite: HPKE.Ciphersuite)? {
        for cfg in configs {
            if let (wireSuite, hpkeSuite) = cfg.preferredHPKESuite() {
                return (cfg, wireSuite, hpkeSuite)
            }
        }
        return nil
    }

    private static func performHandshake(
        targetIP: String,
        port: UInt16,
        innerHost: String,
        echConfig: ECHConfig,
        echSuite: ECHSymmetricCipherSuite,
        hpkeSuite: HPKE.Ciphersuite,
        alpn: [String],
        timeoutSeconds: TimeInterval,
        ioTimeoutSeconds: TimeInterval
    ) async throws -> TLS13ECHConnection {
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(targetIP),
            port: NWEndpoint.Port(rawValue: port) ?? .https
        )
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.connectionTimeout = max(3, Int(timeoutSeconds))
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        let nwConn = NWConnection(to: endpoint, using: params)
        let handshakeDeadline = Date().addingTimeInterval(max(3, timeoutSeconds))
        let tls = TLS13ECHConnection(
            connection: nwConn,
            ioTimeoutSeconds: ioTimeoutSeconds,
            handshakeDeadline: handshakeDeadline
        )

        do {
            try await tls.startTCP(timeoutSeconds: timeoutSeconds)
            try await tls.runECHHandshake(
                innerHost: innerHost,
                echConfig: echConfig,
                echSuite: echSuite,
                hpkeSuite: hpkeSuite,
                alpn: alpn
            )
            return tls
        } catch {
            tls.close()
            throw error
        }
    }

    // MARK: - Application Read / Write

    public func write(_ data: Data) async throws {
        let wireBytes: Data = try state.withLock { s in
            guard !s.isClosed, var keys = s.writeKeys else {
                throw TLS13ECHError.protocolError("TLS connection not established")
            }
            // Fragment into max 16,384 byte TLS 1.3 records
            var offset = 0
            var encoded = Data()
            while offset < data.count {
                let chunkLen = min(16_384, data.count - offset)
                let start = data.startIndex + offset
                let chunk = Data(data[start..<(start + chunkLen)])
                encoded.append(try keys.encryptRecord(contentType: 0x17, plaintext: chunk))
                offset += chunkLen
            }
            s.writeKeys = keys
            return encoded
        }
        try await sendRaw(wireBytes)
    }

    public func read(maxBytes: Int = 65_536) async throws -> Data {
        if let buffered = state.withLock({ s -> Data? in
            guard !s.appReadBuffer.isEmpty else { return nil }
            let n = min(maxBytes, s.appReadBuffer.count)
            let out = Data(s.appReadBuffer.prefix(n))
            s.appReadBuffer.removeFirst(n)
            return out
        }) {
            return buffered
        }

        var nonDataRecords = 0
        while true {
            let (contentType, payload) = try await readTLSRecord()
            switch contentType {
            case 0x17: // Application Data
                if payload.isEmpty {
                    nonDataRecords += 1
                    if nonDataRecords > 32 { throw TLS13ECHError.protocolError("Excessive empty TLS records") }
                    continue
                }
                if payload.count <= maxBytes {
                    return payload
                }
                let out = Data(payload.prefix(maxBytes))
                let remainder = payload.dropFirst(maxBytes)
                state.withLock { s in
                    s.appReadBuffer.append(remainder)
                }
                return out
            case 0x16: // Post-handshake messages (NewSessionTicket, KeyUpdate)
                nonDataRecords += 1
                if nonDataRecords > 32 { throw TLS13ECHError.protocolError("Excessive post-handshake TLS records") }
                try state.withLock { s in
                    guard s.handshakeBuffer.count + payload.count <= 262_144 else {
                        throw TLS13ECHError.protocolError("Post-handshake buffer overflow")
                    }
                    s.handshakeBuffer.append(payload)
                }
                try await drainPostHandshakeMessages()
            case 0x15: // Alert
                if payload.count >= 2 {
                    let level = payload[payload.startIndex]
                    let desc = payload[payload.startIndex + 1]
                    if desc == 0 { // close_notify
                        close()
                        return Data()
                    }
                    throw TLS13ECHError.alertReceived(level: level, description: desc)
                }
                return Data()
            case 0x14: // ChangeCipherSpec (ignored)
                nonDataRecords += 1
                if nonDataRecords > 32 { throw TLS13ECHError.protocolError("Excessive CCS records") }
                continue
            default:
                throw TLS13ECHError.protocolError("Unexpected inner TLS record type 0x\(String(contentType, radix: 16))")
            }
        }
    }

    private func drainPostHandshakeMessages() async throws {
        let pendingReplies: [Data] = try state.withLock { s in
            var replies: [Data] = []
            while s.handshakeBuffer.count >= 4 {
                let msgType = s.handshakeBuffer[s.handshakeBuffer.startIndex]
                let b0 = Int(s.handshakeBuffer[s.handshakeBuffer.startIndex + 1])
                let b1 = Int(s.handshakeBuffer[s.handshakeBuffer.startIndex + 2])
                let b2 = Int(s.handshakeBuffer[s.handshakeBuffer.startIndex + 3])
                let bodyLen = (b0 << 16) | (b1 << 8) | b2
                guard s.handshakeBuffer.count >= 4 + bodyLen else { break }
                let body = Data(s.handshakeBuffer[(s.handshakeBuffer.startIndex + 4)..<(s.handshakeBuffer.startIndex + 4 + bodyLen)])
                s.handshakeBuffer.removeFirst(4 + bodyLen)

                if msgType == 0x18 { // KeyUpdate
                    s.readKeys?.updateSecret()
                    if let updateRequested = body.first, updateRequested == 1, var wk = s.writeKeys {
                        let reply = Data([0x18, 0x00, 0x00, 0x01, 0x00])
                        let record = try wk.encryptRecord(contentType: 0x16, plaintext: reply)
                        wk.updateSecret()
                        s.writeKeys = wk
                        replies.append(record)
                    }
                }
            }
            return replies
        }
        for record in pendingReplies {
            try await sendRaw(record)
        }
    }

    // MARK: - Handshake Implementation

    private func runECHHandshake(
        innerHost: String,
        echConfig: ECHConfig,
        echSuite: ECHSymmetricCipherSuite,
        hpkeSuite: HPKE.Ciphersuite,
        alpn: [String]
    ) async throws {
        let clientPrivateKey = Curve25519.KeyAgreement.PrivateKey()
        let clientPublicKeyBytes = clientPrivateKey.publicKey.rawRepresentation

        let innerRandom = Self.randomBytes(32)
        let outerRandom = Self.randomBytes(32)
        let outerSessionId = Self.randomBytes(32)

        // HPKE sender setup (RFC 9849 §6.1)
        let recipientKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: echConfig.publicKey)
        let hpkeInfo = Data("tls ech\0".utf8) + echConfig.rawConfigBytes
        var hpkeSender = try HPKE.Sender(recipientKey: recipientKey, ciphersuite: hpkeSuite, info: hpkeInfo)

        // RFC 9849 §5.1:
        // - `EncodedClientHelloInner` (encrypted in HPKE payload) has an EMPTY `legacy_session_id`.
        // - `ClientHelloInner` (used in the TLS 1.3 transcript & ECH accept confirmation) MUST copy
        //   `ClientHelloOuter.legacy_session_id`!
        let encodedInnerHelloBody = Self.buildClientHelloInnerBody(
            random: innerRandom,
            sessionId: Data(),
            innerHost: innerHost,
            x25519PublicKey: clientPublicKeyBytes,
            alpn: alpn
        )
        let transcriptInnerHelloBody = Self.buildClientHelloInnerBody(
            random: innerRandom,
            sessionId: outerSessionId,
            innerHost: innerHost,
            x25519PublicKey: clientPublicKeyBytes,
            alpn: alpn
        )
        let clientHelloInnerMsg = Self.wrapHandshakeMessage(type: 0x01, body: transcriptInnerHelloBody)

        let paddedInner = Self.padEncodedClientHelloInner(
            encodedInner: encodedInnerHelloBody,
            innerHost: innerHost,
            maximumNameLength: Int(echConfig.maximumNameLength)
        )
        let clientHelloOuterBody = try Self.buildClientHelloOuterBody(
            random: outerRandom,
            sessionId: outerSessionId,
            publicName: echConfig.publicName,
            x25519PublicKey: clientPublicKeyBytes,
            alpn: alpn,
            echConfigId: echConfig.configId,
            echSuite: echSuite,
            encapsulatedKey: hpkeSender.encapsulatedKey,
            paddedInner: paddedInner,
            hpkeSender: &hpkeSender
        )
        let clientHelloOuterMsg = Self.wrapHandshakeMessage(type: 0x01, body: clientHelloOuterBody)
        try await sendPlaintextRecord(contentType: 0x16, payload: clientHelloOuterMsg)

        // Read ServerHello (or HelloRetryRequest)
        let firstHS = try await readHandshakeMessage()
        guard firstHS.type == 0x02 else {
            throw TLS13ECHError.protocolError("Expected ServerHello (0x02), got 0x\(String(firstHS.type, radix: 16))")
        }

        var transcript = Data()
        var outerTranscriptPrefix = clientHelloOuterMsg
        var shMessage = firstHS.rawMessage
        var shParsed = try Self.parseServerHello(firstHS.body)

        if shParsed.random == Self.hrrRandom {
            // Handle HelloRetryRequest (RFC 9849 §7.2.1)
            guard let hrrSuite = TLS13CipherSuite(rawValue: shParsed.cipherSuite) else {
                throw TLS13ECHError.protocolError("Unsupported cipher suite in HRR: 0x\(String(shParsed.cipherSuite, radix: 16))")
            }
            guard let hrrEchExt = shParsed.echExtensionData, hrrEchExt.count == 8 else {
                throw TLS13ECHError.echRejected(retryConfigs: [])
            }
            // Build synthetic message_hash(CH1_inner) || HRR (with ECH ext zeroed)
            var hrrZeroed = shMessage
            if let range = shParsed.echExtensionRangeInMessage {
                for idx in range { hrrZeroed[idx] = 0 }
            }
            let ch1Hash = hrrSuite.hash(clientHelloInnerMsg)
            var msgHashHS = Data([0xFE, 0x00, 0x00, UInt8(ch1Hash.count)])
            msgHashHS.append(ch1Hash)

            let hrrTranscriptHash = hrrSuite.hash(msgHashHS + hrrZeroed)
            let hrrExtract = hrrSuite.hkdfExtract(salt: Data(repeating: 0, count: hrrSuite.hashLength), ikm: innerRandom)
            let expectedHrrConfirm = hrrSuite.hkdfExpandLabel(
                secret: hrrExtract,
                label: "hrr ech accept confirmation",
                context: hrrTranscriptHash,
                length: 8
            )
            guard expectedHrrConfirm == hrrEchExt else {
                throw TLS13ECHError.echRejected(retryConfigs: [])
            }

            if let hrrCookie = shParsed.cookie, hrrCookie.count > 16_384 {
                throw TLS13ECHError.protocolError("Oversized HRR cookie (\(hrrCookie.count))")
            }
            // Send CH2 (with cookie if requested, empty `enc`, reusing `hpkeSender`)
            let encodedInner2Body = Self.buildClientHelloInnerBody(
                random: innerRandom,
                sessionId: Data(),
                innerHost: innerHost,
                x25519PublicKey: clientPublicKeyBytes,
                alpn: alpn,
                cookie: shParsed.cookie
            )
            let transcriptInner2Body = Self.buildClientHelloInnerBody(
                random: innerRandom,
                sessionId: outerSessionId,
                innerHost: innerHost,
                x25519PublicKey: clientPublicKeyBytes,
                alpn: alpn,
                cookie: shParsed.cookie
            )
            let ch2InnerMsg = Self.wrapHandshakeMessage(type: 0x01, body: transcriptInner2Body)
            let paddedInner2 = Self.padEncodedClientHelloInner(
                encodedInner: encodedInner2Body,
                innerHost: innerHost,
                maximumNameLength: Int(echConfig.maximumNameLength)
            )
            let outer2Body = try Self.buildClientHelloOuterBody(
                random: outerRandom,
                sessionId: outerSessionId,
                publicName: echConfig.publicName,
                x25519PublicKey: clientPublicKeyBytes,
                alpn: alpn,
                echConfigId: echConfig.configId,
                echSuite: echSuite,
                encapsulatedKey: Data(), // RFC 9849 §5.1: empty enc in CH2
                paddedInner: paddedInner2,
                hpkeSender: &hpkeSender,
                cookie: shParsed.cookie
            )
            let ch2OuterMsg = Self.wrapHandshakeMessage(type: 0x01, body: outer2Body)
            try await sendPlaintextRecord(contentType: 0x16, payload: ch2OuterMsg)

            transcript = msgHashHS + shMessage + ch2InnerMsg
            // RFC 8446 §4.4.1 / RFC 9849 §7.2.1: preserve outer HRR transcript (message_hash(CH1_outer) || HRR || CH2_outer)
            // so EncryptedExtensions can still be decrypted to harvest retry_configs if ECH is rejected on SH2.
            let ch1OuterHash = hrrSuite.hash(clientHelloOuterMsg)
            var outerMsgHashHS = Data([0xFE, 0x00, 0x00, UInt8(ch1OuterHash.count)])
            outerMsgHashHS.append(ch1OuterHash)
            outerTranscriptPrefix = outerMsgHashHS + shMessage + ch2OuterMsg

            let secondHS = try await readHandshakeMessage()
            guard secondHS.type == 0x02 else {
                throw TLS13ECHError.protocolError("Expected second ServerHello after HRR")
            }
            shMessage = secondHS.rawMessage
            shParsed = try Self.parseServerHello(secondHS.body)
        } else {
            transcript = clientHelloInnerMsg
        }

        guard shParsed.selectedVersion == 0x0304 else {
            throw TLS13ECHError.protocolError("Server did not negotiate TLS 1.3")
        }
        guard let suite = TLS13CipherSuite(rawValue: shParsed.cipherSuite) else {
            throw TLS13ECHError.protocolError("Unsupported TLS 1.3 cipher suite: 0x\(String(shParsed.cipherSuite, radix: 16))")
        }
        guard shParsed.keyShareGroup == 0x001D, let serverPubKeyBytes = shParsed.keySharePublicKey else {
            throw TLS13ECHError.protocolError("Server did not provide X25519 key_share")
        }

        // Verify ECH acceptance confirmation (RFC 9849 §7.2)
        var shForConfirm = shMessage
        // Offset in Handshake message: 4 (hs header) + 2 (legacy_version) + 24 (first 24 bytes of random) = 30
        guard shForConfirm.count >= 38 else {
            throw TLS13ECHError.protocolError("ServerHello too short")
        }
        for i in 30..<38 { shForConfirm[shForConfirm.startIndex + i] = 0 }

        let confirmTranscriptHash = suite.hash(transcript + shForConfirm)
        let acceptExtract = suite.hkdfExtract(salt: Data(repeating: 0, count: suite.hashLength), ikm: innerRandom)
        let expectedAccept = suite.hkdfExpandLabel(
            secret: acceptExtract,
            label: "ech accept confirmation",
            context: confirmTranscriptHash,
            length: 8
        )
        let actualAccept = Data(shParsed.random.suffix(8))
        let echAccepted = (expectedAccept == actualAccept)

        // Compute ECDHE shared secret
        let serverPubKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: serverPubKeyBytes)
        let sharedSecret = try clientPrivateKey.sharedSecretFromKeyAgreement(with: serverPubKey)
        let sharedSecretData = sharedSecret.withUnsafeBytes { Data($0) }

        if !echAccepted {
            // RFC 9849 §6.1.6: authenticate outer server against public_name before trusting retry_configs
            let outerTranscript = outerTranscriptPrefix + shMessage
            let retryConfigs = (try? await authenticateOuterServerAndExtractRetryConfigs(
                outerPublicName: echConfig.publicName,
                suite: suite,
                sharedSecret: sharedSecretData,
                outerTranscript: outerTranscript
            )) ?? []
            throw TLS13ECHError.echRejected(retryConfigs: retryConfigs)
        }

        // ECH accepted! Advance inner transcript with full ServerHello
        transcript.append(shMessage)
        let chShHash = suite.hash(transcript)

        // TLS 1.3 Key Schedule (RFC 8446 §7.1)
        let zeroHash = Data(repeating: 0, count: suite.hashLength)
        let emptyHash = suite.hash(Data())
        let earlySecret = suite.hkdfExtract(salt: zeroHash, ikm: zeroHash)
        let derivedEarly = suite.deriveSecret(secret: earlySecret, label: "derived", transcriptHash: emptyHash)
        let handshakeSecret = suite.hkdfExtract(salt: derivedEarly, ikm: sharedSecretData)

        let clientHsSecret = suite.deriveSecret(secret: handshakeSecret, label: "c hs traffic", transcriptHash: chShHash)
        let serverHsSecret = suite.deriveSecret(secret: handshakeSecret, label: "s hs traffic", transcriptHash: chShHash)

        try state.withLock { s in
            guard s.handshakeBuffer.isEmpty else {
                throw TLS13ECHError.protocolError("Handshake record coalesced across plaintext/encrypted key boundary")
            }
            s.readKeys = TLS13TrafficKeys(suite: suite, secret: serverHsSecret)
            s.writeKeys = TLS13TrafficKeys(suite: suite, secret: clientHsSecret)
        }

        // Read server encrypted handshake flight:
        // EncryptedExtensions (0x08), [CertificateRequest (0x0d)], Certificate (0x0b), CertificateVerify (0x0f), Finished (0x14)
        var verifiedLeafKey: SecKey?
        var gotEncryptedExtensions = false
        var gotCertificateRequest = false
        var gotCertificate = false
        var gotCertificateVerify = false
        var gotServerFinished = false

        while !gotServerFinished {
            let hs = try await readHandshakeMessage()
            switch hs.type {
            case 0x08: // EncryptedExtensions
                guard !gotEncryptedExtensions else {
                    throw TLS13ECHError.protocolError("Duplicate EncryptedExtensions")
                }
                gotEncryptedExtensions = true
                transcript.append(hs.rawMessage)

            case 0x0D: // CertificateRequest (not expected for Pixiv, skip cleanly)
                guard gotEncryptedExtensions, !gotCertificate, !gotCertificateRequest else {
                    throw TLS13ECHError.protocolError("Unexpected CertificateRequest ordering")
                }
                gotCertificateRequest = true
                transcript.append(hs.rawMessage)

            case 0x0B: // Certificate
                guard gotEncryptedExtensions, !gotCertificate else {
                    throw TLS13ECHError.protocolError("Unexpected Certificate ordering")
                }
                let certDERs = try Self.parseCertificateMessage(hs.body)
                verifiedLeafKey = try await Self.verifyCertificateChain(certDERs, hostname: innerHost)
                gotCertificate = true
                transcript.append(hs.rawMessage)

            case 0x0F: // CertificateVerify
                guard gotCertificate, !gotCertificateVerify, let pubKey = verifiedLeafKey else {
                    throw TLS13ECHError.protocolError("Unexpected CertificateVerify ordering")
                }
                let preVerifyHash = suite.hash(transcript)
                try Self.verifyCertificateVerify(hs.body, publicKey: pubKey, transcriptHash: preVerifyHash)
                gotCertificateVerify = true
                transcript.append(hs.rawMessage)

            case 0x14: // Server Finished
                guard gotCertificateVerify else {
                    throw TLS13ECHError.protocolError("Server Finished arrived before CertificateVerify")
                }
                let preFinHash = suite.hash(transcript)
                let serverFinKey = suite.hkdfExpandLabel(secret: serverHsSecret, label: "finished", context: Data(), length: suite.hashLength)
                let expectedVerifyData = suite.hmac(key: serverFinKey, data: preFinHash)
                guard hs.body == expectedVerifyData else {
                    throw TLS13ECHError.protocolError("Server Finished MAC mismatch")
                }
                transcript.append(hs.rawMessage)
                gotServerFinished = true

            default:
                throw TLS13ECHError.protocolError("Unexpected handshake type 0x\(String(hs.type, radix: 16))")
            }
        }

        // Derive application traffic secrets from transcript through Server Finished
        let serverFinHash = suite.hash(transcript)
        let derivedHs = suite.deriveSecret(secret: handshakeSecret, label: "derived", transcriptHash: emptyHash)
        let masterSecret = suite.hkdfExtract(salt: derivedHs, ikm: zeroHash)
        let clientApSecret = suite.deriveSecret(secret: masterSecret, label: "c ap traffic", transcriptHash: serverFinHash)
        let serverApSecret = suite.deriveSecret(secret: masterSecret, label: "s ap traffic", transcriptHash: serverFinHash)

        // Send Client Finished encrypted under clientHsSecret
        let clientFinKey = suite.hkdfExpandLabel(secret: clientHsSecret, label: "finished", context: Data(), length: suite.hashLength)
        let clientVerifyData = suite.hmac(key: clientFinKey, data: serverFinHash)
        let clientFinMsg = Self.wrapHandshakeMessage(type: 0x14, body: clientVerifyData)
        let clientFinRecord: Data = try state.withLock { s in
            guard var wk = s.writeKeys else {
                throw TLS13ECHError.protocolError("Missing write keys")
            }
            let record = try wk.encryptRecord(contentType: 0x16, plaintext: clientFinMsg)
            s.writeKeys = wk
            return record
        }
        // Optional ChangeCipherSpec for middlebox compatibility before Client Finished
        var flight = Data([0x14, 0x03, 0x03, 0x00, 0x01, 0x01])
        flight.append(clientFinRecord)
        try await sendRaw(flight)

        // Switch both directions to application traffic keys!
        try state.withLock { s in
            guard s.handshakeBuffer.isEmpty else {
                throw TLS13ECHError.protocolError("Handshake record coalesced across handshake/application key boundary")
            }
            s.writeKeys = TLS13TrafficKeys(suite: suite, secret: clientApSecret)
            s.readKeys = TLS13TrafficKeys(suite: suite, secret: serverApSecret)
            s.isApplicationDataEstablished = true
            s.handshakeDeadline = nil
        }
    }

    func installOuterHandshakeReadKeys(suite: TLS13CipherSuite, serverHsSecret: Data) throws {
        try state.withLock { s in
            guard s.handshakeBuffer.isEmpty else {
                throw TLS13ECHError.protocolError("Handshake record coalesced across outer key boundary")
            }
            s.readKeys = TLS13TrafficKeys(suite: suite, secret: serverHsSecret)
        }
    }

    // MARK: - ClientHello & ECH Builders (internal for unit tests)

    static func padEncodedClientHelloInner(
        encodedInner: Data,
        innerHost: String,
        maximumNameLength: Int
    ) -> Data {
        let sniPad = max(0, maximumNameLength - innerHost.utf8.count)
        let baseLen = encodedInner.count + sniPad
        let extraPad = 31 - ((max(1, baseLen) - 1) % 32)
        let totalPad = sniPad + extraPad
        var out = encodedInner
        if totalPad > 0 {
            out.append(Data(repeating: 0, count: totalPad))
        }
        return out
    }

    static func buildClientHelloInnerBody(
        random: Data,
        sessionId: Data = Data(),
        innerHost: String,
        x25519PublicKey: Data,
        alpn: [String],
        cookie: Data? = nil
    ) -> Data {
        var exts = buildStandardExtensions(sni: innerHost, x25519PublicKey: x25519PublicKey, alpn: alpn, cookie: cookie)
        // RFC 9849 §5: ClientHelloInner carries `encrypted_client_hello` = [0x01] (inner)
        appendExtension(to: &exts, type: ECHConfig.supportedVersion, body: Data([0x01]))
        return buildClientHelloBody(random: random, sessionId: sessionId, extensions: exts)
    }

    static func buildClientHelloOuterBody(
        random: Data,
        sessionId: Data,
        publicName: String,
        x25519PublicKey: Data,
        alpn: [String],
        echConfigId: UInt8,
        echSuite: ECHSymmetricCipherSuite,
        encapsulatedKey: Data,
        paddedInner: Data,
        hpkeSender: inout HPKE.Sender,
        cookie: Data? = nil
    ) throws -> Data {
        let payloadLen = paddedInner.count + 16 // AEAD tag is 16 bytes for AES-GCM & ChaCha20Poly1305
        var exts = buildStandardExtensions(sni: publicName, x25519PublicKey: x25519PublicKey, alpn: alpn, cookie: cookie)

        // Construct ECH outer extension with zeroed payload for ClientHelloOuterAAD
        var echExt = Data()
        echExt.appendUInt8(0x00) // ClientHelloType.outer
        echExt.appendUInt16(echSuite.kdfId)
        echExt.appendUInt16(echSuite.aeadId)
        echExt.appendUInt8(echConfigId)
        echExt.appendUInt16(UInt16(encapsulatedKey.count))
        echExt.append(encapsulatedKey)
        echExt.appendUInt16(UInt16(payloadLen))
        let payloadOffsetInExt = echExt.count
        echExt.append(Data(repeating: 0, count: payloadLen))

        let extStartOffsetInExts = exts.count + 4 // 2-byte ext type + 2-byte ext len
        appendExtension(to: &exts, type: ECHConfig.supportedVersion, body: echExt)

        // Build ClientHelloOuterAAD (ClientHello body without 4-byte handshake header, zeroed payload)
        var outerBody = buildClientHelloBody(random: random, sessionId: sessionId, extensions: exts)
        let payloadOffsetInBody = (outerBody.count - exts.count) + extStartOffsetInExts + payloadOffsetInExt

        let sealedPayload = try hpkeSender.seal(paddedInner, authenticating: outerBody)
        guard sealedPayload.count == payloadLen else {
            throw TLS13ECHError.protocolError("HPKE sealed payload length mismatch (\(sealedPayload.count) != \(payloadLen))")
        }
        outerBody.replaceSubrange(payloadOffsetInBody..<(payloadOffsetInBody + payloadLen), with: sealedPayload)
        return outerBody
    }

    private static func buildClientHelloBody(random: Data, sessionId: Data, extensions: Data) -> Data {
        var body = Data()
        body.appendUInt16(0x0303) // legacy_version = TLS 1.2
        body.append(random)
        body.appendUInt8(UInt8(sessionId.count))
        body.append(sessionId)
        // Cipher suites: TLS_AES_128_GCM_SHA256, TLS_AES_256_GCM_SHA384, TLS_CHACHA20_POLY1305_SHA256
        body.appendUInt16(6)
        body.appendUInt16(0x1301)
        body.appendUInt16(0x1302)
        body.appendUInt16(0x1303)
        // legacy_compression_methods: [null]
        body.appendUInt8(1)
        body.appendUInt8(0)
        // extensions
        body.appendUInt16(UInt16(extensions.count))
        body.append(extensions)
        return body
    }

    private static func buildStandardExtensions(
        sni: String,
        x25519PublicKey: Data,
        alpn: [String],
        cookie: Data?
    ) -> Data {
        var exts = Data()

        // 1) server_name (0x0000)
        let sniBytes = Data(sni.utf8)
        var sniBody = Data()
        sniBody.appendUInt16(UInt16(sniBytes.count + 3))
        sniBody.appendUInt8(0x00) // host_name
        sniBody.appendUInt16(UInt16(sniBytes.count))
        sniBody.append(sniBytes)
        appendExtension(to: &exts, type: 0x0000, body: sniBody)

        // 2) supported_versions (0x002b) -> TLS 1.3 only
        appendExtension(to: &exts, type: 0x002B, body: Data([0x02, 0x03, 0x04]))

        // 3) supported_groups (0x000a) -> x25519
        var groups = Data()
        groups.appendUInt16(2)
        groups.appendUInt16(0x001D)
        appendExtension(to: &exts, type: 0x000A, body: groups)

        // 4) key_share (0x0033) -> x25519
        var keyShareEntry = Data()
        keyShareEntry.appendUInt16(0x001D)
        keyShareEntry.appendUInt16(UInt16(x25519PublicKey.count))
        keyShareEntry.append(x25519PublicKey)
        var keyShareBody = Data()
        keyShareBody.appendUInt16(UInt16(keyShareEntry.count))
        keyShareBody.append(keyShareEntry)
        appendExtension(to: &exts, type: 0x0033, body: keyShareBody)

        // 5) signature_algorithms (0x000d) - RFC 8446 §4.2.3 (ECDSA + RSA-PSS only)
        let sigAlgs: [UInt16] = [0x0403, 0x0804, 0x0503, 0x0805, 0x0603, 0x0806]
        var sigBody = Data()
        sigBody.appendUInt16(UInt16(sigAlgs.count * 2))
        for alg in sigAlgs { sigBody.appendUInt16(alg) }
        appendExtension(to: &exts, type: 0x000D, body: sigBody)

        // 6) ALPN (0x0010)
        if !alpn.isEmpty {
            var alpnList = Data()
            for proto in alpn {
                let bytes = Data(proto.utf8)
                alpnList.appendUInt8(UInt8(bytes.count))
                alpnList.append(bytes)
            }
            var alpnBody = Data()
            alpnBody.appendUInt16(UInt16(alpnList.count))
            alpnBody.append(alpnList)
            appendExtension(to: &exts, type: 0x0010, body: alpnBody)
        }

        // 7) Cookie (0x002c) for HRR
        if let cookie {
            var cookieBody = Data()
            cookieBody.appendUInt16(UInt16(cookie.count))
            cookieBody.append(cookie)
            appendExtension(to: &exts, type: 0x002C, body: cookieBody)
        }

        return exts
    }

    private static func appendExtension(to data: inout Data, type: UInt16, body: Data) {
        data.appendUInt16(type)
        data.appendUInt16(UInt16(body.count))
        data.append(body)
    }

    static func wrapHandshakeMessage(type: UInt8, body: Data) -> Data {
        var msg = Data()
        msg.appendUInt8(type)
        msg.appendUInt24(body.count)
        msg.append(body)
        return msg
    }

    // MARK: - ServerHello & Certificate Parsers

    private struct ParsedServerHello {
        let random: Data
        let cipherSuite: UInt16
        let selectedVersion: UInt16
        let keyShareGroup: UInt16?
        let keySharePublicKey: Data?
        let cookie: Data?
        let echExtensionData: Data?
        let echExtensionRangeInMessage: Range<Int>?
    }

    private static func parseServerHello(_ body: Data) throws -> ParsedServerHello {
        var r = ByteReader(body)
        _ = try r.readUInt16() // legacy_version
        let random = try r.readBytes(32)
        let sessLen = Int(try r.readUInt8())
        _ = try r.readBytes(sessLen)
        let cipherSuite = try r.readUInt16()
        _ = try r.readUInt8() // compression_method

        var selectedVersion: UInt16 = 0
        var keyShareGroup: UInt16?
        var keySharePublicKey: Data?
        var cookie: Data?
        var echExtData: Data?
        var echExtRange: Range<Int>?

        if r.remaining >= 2 {
            let extLen = Int(try r.readUInt16())
            let extEnd = r.offset + extLen
            while r.offset < extEnd {
                let extType = try r.readUInt16()
                let len = Int(try r.readUInt16())
                let valueOffsetInBody = r.offset
                let val = try r.readBytes(len)
                switch extType {
                case 0x002B: // supported_versions
                    var vr = ByteReader(val)
                    selectedVersion = try vr.readUInt16()
                case 0x0033: // key_share
                    var kr = ByteReader(val)
                    keyShareGroup = try kr.readUInt16()
                    if kr.remaining >= 2 {
                        let kLen = Int(try kr.readUInt16())
                        keySharePublicKey = try kr.readBytes(kLen)
                    }
                case 0x002C: // cookie
                    var cr = ByteReader(val)
                    let cLen = Int(try cr.readUInt16())
                    cookie = try cr.readBytes(cLen)
                case ECHConfig.supportedVersion:
                    echExtData = val
                    echExtRange = (4 + valueOffsetInBody)..<(4 + valueOffsetInBody + len)
                default:
                    break
                }
            }
        }

        return ParsedServerHello(
            random: random,
            cipherSuite: cipherSuite,
            selectedVersion: selectedVersion,
            keyShareGroup: keyShareGroup,
            keySharePublicKey: keySharePublicKey,
            cookie: cookie,
            echExtensionData: echExtData,
            echExtensionRangeInMessage: echExtRange
        )
    }

    static func parseCertificateMessage(_ body: Data) throws -> [Data] {
        var r = ByteReader(body)
        let ctxLen = Int(try r.readUInt8())
        _ = try r.readBytes(ctxLen)
        let listLen = try r.readUInt24()
        let end = r.offset + listLen
        var certs: [Data] = []
        while r.offset < end {
            let certLen = try r.readUInt24()
            let certData = try r.readBytes(certLen)
            let extLen = Int(try r.readUInt16())
            _ = try r.readBytes(extLen)
            certs.append(certData)
        }
        return certs
    }

    static func verifyCertificateChain(_ certDERs: [Data], hostname: String) async throws -> SecKey {
        let trimmedHost = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            throw TLS13ECHError.certificateVerificationFailed("Empty verification hostname")
        }
        let boxed: UncheckedSendableBox<SecKey> = try await withCheckedThrowingContinuation { cont in
            certVerifyQueue.async {
                let secCerts: [SecCertificate] = certDERs.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
                guard !secCerts.isEmpty, secCerts.count == certDERs.count else {
                    cont.resume(throwing: TLS13ECHError.certificateVerificationFailed("Invalid or empty certificate chain"))
                    return
                }
                let policy = SecPolicyCreateSSL(true, trimmedHost as CFString)
                var trustRef: SecTrust?
                let status = SecTrustCreateWithCertificates(secCerts as CFArray, policy, &trustRef)
                guard status == errSecSuccess, let trust = trustRef else {
                    cont.resume(throwing: TLS13ECHError.certificateVerificationFailed("SecTrustCreateWithCertificates status=\(status)"))
                    return
                }
                let evalStatus = SecTrustEvaluateAsyncWithError(trust, certVerifyQueue) { evaluatedTrust, ok, cfError in
                    guard ok else {
                        let msg = (cfError as Error?)?.localizedDescription ?? "Untrusted certificate for \(hostname)"
                        cont.resume(throwing: TLS13ECHError.certificateVerificationFailed(msg))
                        return
                    }
                    guard let leafKey = SecTrustCopyKey(evaluatedTrust) else {
                        cont.resume(throwing: TLS13ECHError.certificateVerificationFailed("Unable to extract leaf public key"))
                        return
                    }
                    cont.resume(returning: UncheckedSendableBox(value: leafKey))
                }
                if evalStatus != errSecSuccess {
                    cont.resume(throwing: TLS13ECHError.certificateVerificationFailed("SecTrustEvaluateAsyncWithError status=\(evalStatus)"))
                }
            }
        }
        return boxed.value
    }

    static func verifyCertificateVerify(_ body: Data, publicKey: SecKey, transcriptHash: Data) throws {
        var r = ByteReader(body)
        let scheme = try r.readUInt16()
        let sigLen = Int(try r.readUInt16())
        let signature = try r.readBytes(sigLen)

        let secAlgorithm: SecKeyAlgorithm
        switch scheme {
        case 0x0403: secAlgorithm = .ecdsaSignatureMessageX962SHA256
        case 0x0503: secAlgorithm = .ecdsaSignatureMessageX962SHA384
        case 0x0603: secAlgorithm = .ecdsaSignatureMessageX962SHA512
        case 0x0804: secAlgorithm = .rsaSignatureMessagePSSSHA256
        case 0x0805: secAlgorithm = .rsaSignatureMessagePSSSHA384
        case 0x0806: secAlgorithm = .rsaSignatureMessagePSSSHA512
        default:
            throw TLS13ECHError.signatureVerificationFailed("Unsupported SignatureScheme 0x\(String(scheme, radix: 16))")
        }

        var signedContent = Data(repeating: 0x20, count: 64)
        signedContent.append(Data("TLS 1.3, server CertificateVerify\0".utf8))
        signedContent.append(transcriptHash)

        var cfError: Unmanaged<CFError>?
        let ok = SecKeyVerifySignature(publicKey, secAlgorithm, signedContent as CFData, signature as CFData, &cfError)
        guard ok else {
            let msg = (cfError?.takeRetainedValue() as Error?)?.localizedDescription ?? "Signature mismatch"
            throw TLS13ECHError.signatureVerificationFailed(msg)
        }
    }

    // MARK: - Record & TCP I/O

    func readHandshakeMessage() async throws -> (type: UInt8, body: Data, rawMessage: Data) {
        while true {
            if let message = try state.withLock({ s -> (UInt8, Data, Data)? in
                guard s.handshakeBuffer.count >= 4 else { return nil }
                let msgType = s.handshakeBuffer[s.handshakeBuffer.startIndex]
                let b0 = Int(s.handshakeBuffer[s.handshakeBuffer.startIndex + 1])
                let b1 = Int(s.handshakeBuffer[s.handshakeBuffer.startIndex + 2])
                let b2 = Int(s.handshakeBuffer[s.handshakeBuffer.startIndex + 3])
                let bodyLen = (b0 << 16) | (b1 << 8) | b2
                guard bodyLen <= 262_144 else {
                    throw TLS13ECHError.protocolError("Handshake message exceeds 256 KB (\(bodyLen))")
                }
                guard s.handshakeBuffer.count >= 4 + bodyLen else { return nil }
                let raw = Data(s.handshakeBuffer.prefix(4 + bodyLen))
                let body = Data(raw.dropFirst(4))
                s.handshakeBuffer.removeFirst(4 + bodyLen)
                return (msgType, body, raw)
            }) {
                return message
            }
            let (ct, payload) = try await readTLSRecord()
            switch ct {
            case 0x16:
                try state.withLock { s in
                    guard s.handshakeBuffer.count + payload.count <= 266_240 else {
                        throw TLS13ECHError.protocolError("Handshake buffer overflow")
                    }
                    s.handshakeBuffer.append(payload)
                }
            case 0x14:
                continue // ChangeCipherSpec
            case 0x15:
                if payload.count >= 2 {
                    throw TLS13ECHError.alertReceived(level: payload[payload.startIndex], description: payload[payload.startIndex + 1])
                }
                throw TLS13ECHError.unexpectedEOF
            default:
                throw TLS13ECHError.protocolError("Unexpected record type 0x\(String(ct, radix: 16)) during handshake")
            }
        }
    }

    private func readTLSRecord() async throws -> (contentType: UInt8, payload: Data) {
        let header = try await readExactRaw(5)
        let outerType = header[header.startIndex]
        let length = (Int(header[header.startIndex + 3]) << 8) | Int(header[header.startIndex + 4])
        guard length <= 16_384 + 256 else {
            throw TLS13ECHError.protocolError("TLS record too large (\(length))")
        }
        let body = try await readExactRaw(length)
        return try state.withLock { s in
            if var rk = s.readKeys {
                if outerType == 0x17 {
                    let decrypted = try rk.decryptRecord(recordHeader: header, ciphertextAndTag: body)
                    s.readKeys = rk
                    return decrypted
                }
                if !s.isApplicationDataEstablished,
                   outerType == 0x14,
                   body.count == 1,
                   body[body.startIndex] == 0x01,
                   s.handshakeCCSCount < 4 {
                    s.handshakeCCSCount += 1
                    return (outerType, body)
                }
                throw TLS13ECHError.protocolError("Unexpected plaintext TLS record after encryption established")
            }
            return (outerType, body)
        }
    }

    private func sendPlaintextRecord(contentType: UInt8, payload: Data) async throws {
        var wire = Data()
        var offset = 0
        repeat {
            let chunkLen = min(16_384, payload.count - offset)
            wire.append(contentsOf: [contentType, 0x03, 0x01])
            wire.appendUInt16(UInt16(chunkLen))
            if chunkLen > 0 {
                let start = payload.startIndex + offset
                wire.append(payload[start..<(start + chunkLen)])
            }
            offset += chunkLen
        } while offset < payload.count
        try await sendRaw(wire)
    }

    private func activeIOTimeout() throws -> TimeInterval {
        let (closed, deadline) = state.withLock { ($0.isClosed, $0.handshakeDeadline) }
        if closed {
            throw TLS13ECHError.connectionFailed("TLS connection closed")
        }
        if let deadline {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else {
                close()
                throw TLS13ECHError.connectionFailed("TLS handshake timed out")
            }
            return remaining
        }
        return ioTimeoutSeconds
    }

    private func startTCP(timeoutSeconds: TimeInterval) async throws {
        try Task.checkCancellation()
        let gate = OSAllocatedUnfairLock<PendingOp<Void>>(initialState: PendingOp())
        let conn = self.connection
        let finish: @Sendable (Result<Void, Error>, Bool) -> Void = { [weak self] result, shouldClose in
            let pending = gate.withLock { $0.finish() }
            guard let pending else { return }
            conn.stateUpdateHandler = nil
            if shouldClose {
                self?.close()
            }
            pending.resume(with: result)
        }
        let timeout = CancellableTimeout {
            finish(.failure(TLS13ECHError.connectionFailed("TCP connect timed out")), true)
        }
        defer {
            timeout.cancel()
            conn.stateUpdateHandler = nil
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
                    self.close()
                    cont.resume(throwing: CancellationError())
                    return
                }
                conn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        timeout.cancel()
                        finish(.success(()), false)
                    case .failed(let error):
                        timeout.cancel()
                        finish(.failure(TLS13ECHError.connectionFailed(error.localizedDescription)), true)
                    case .cancelled:
                        timeout.cancel()
                        finish(.failure(TLS13ECHError.connectionFailed("Cancelled")), true)
                    default:
                        break
                    }
                }
                conn.start(queue: queue)
                timeout.schedule(on: queue, after: timeoutSeconds)
            }
        } onCancel: {
            timeout.cancel()
            self.close()
            finish(.failure(CancellationError()), true)
        }
    }

    private func sendRaw(_ data: Data) async throws {
        try Task.checkCancellation()
        let timeoutSeconds = try activeIOTimeout()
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
            finish(.failure(TLS13ECHError.connectionFailed("TLS write timed out")), true)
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
                timeout.schedule(on: queue, after: timeoutSeconds)
                connection.send(content: data, completion: .contentProcessed { error in
                    timeout.cancel()
                    if let error {
                        finish(.failure(TLS13ECHError.connectionFailed(error.localizedDescription)), true)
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

    private func readExactRaw(_ count: Int) async throws -> Data {
        if count == 0 { return Data() }
        let timeoutSeconds = try activeIOTimeout()
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while true {
            try Task.checkCancellation()
            if let out = state.withLock({ s -> Data? in
                guard s.rawBuffer.count >= count else { return nil }
                let prefix = Data(s.rawBuffer.prefix(count))
                s.rawBuffer.removeFirst(count)
                return prefix
            }) {
                return out
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else {
                close()
                throw TLS13ECHError.connectionFailed("TLS read timed out")
            }
            let chunk = try await receiveChunk(timeoutSeconds: remaining)
            if chunk.isEmpty {
                throw TLS13ECHError.unexpectedEOF
            }
            state.withLock { s in
                s.rawBuffer.append(chunk)
            }
        }
    }

    private func receiveChunk(timeoutSeconds: TimeInterval) async throws -> Data {
        try Task.checkCancellation()
        if state.withLock({ $0.isClosed }) {
            throw TLS13ECHError.connectionFailed("TLS connection closed")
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
            finish(.failure(TLS13ECHError.connectionFailed("TLS read timed out")), true)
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
                timeout.schedule(on: queue, after: timeoutSeconds)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                    timeout.cancel()
                    if let error {
                        finish(.failure(TLS13ECHError.connectionFailed(error.localizedDescription)), true)
                    } else if let data, !data.isEmpty {
                        finish(.success(data), false)
                    } else if isComplete {
                        finish(.success(Data()), false)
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

    private static func randomBytes(_ count: Int) -> Data {
        var bytes = Data(count: count)
        _ = bytes.withUnsafeMutableBytes { ptr in
            SecRandomCopyBytes(kSecRandomDefault, count, ptr.baseAddress!)
        }
        return bytes
    }
}

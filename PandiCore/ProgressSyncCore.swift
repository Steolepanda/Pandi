import CryptoKit
import Foundation

// Local-network progress sync, the parts that need no network. Pairing, the
// secure channel and the record format are ported from Pandaw's project sync
// (Pandaw ADR-0222) with Pandi's own labels, so the two apps never accept
// each other's connections.

// MARK: - Messages and records

public struct SyncHello: Codable, Hashable, Sendable {
    public static let protocolVersion = 1
    public var protocolVersion = Self.protocolVersion
    public var deviceID: UUID
    public var deviceName: String
}

enum SyncMessage: Codable, Hashable, Sendable {
    // Before a channel is secure.
    case open(deviceID: UUID, nonce: Data)
    case accept(deviceID: UUID, nonce: Data, proof: Data)
    case confirm(proof: Data)
    case unknownPeer
    case pairRequest(deviceID: UUID, deviceName: String, publicKey: Data)
    case pairKey(deviceID: UUID, deviceName: String, publicKey: Data, commitment: Data)
    case pairNonce(Data)
    case pairReveal(Data)
    case pairConfirmed
    case pairCancelled
    // Inside the secure channel.
    case hello(SyncHello)
    /// The sender's whole event log; the receiver keeps the union.
    case events([DrillEvent])
}

/// A wire record: a JSON message and an optional binary payload.
enum SyncRecordCodec {
    static let maximumRecord = 16 * 1024 * 1024

    static func encode(_ message: SyncMessage, payload: Data = Data()) throws -> Data {
        let header = try JSONEncoder().encode(message)
        var data = Data()
        data.append(bigEndian: UInt32(header.count))
        data.append(header)
        data.append(bigEndian: UInt32(payload.count))
        data.append(payload)
        return data
    }

    static func decode(_ data: Data) throws -> (SyncMessage, Data) {
        var reader = ByteReader(data)
        let header = try reader.read(Int(try reader.uint32()))
        let payload = try reader.read(Int(try reader.uint32()))
        guard reader.isAtEnd else { throw SyncError.malformedRecord }
        return (try JSONDecoder().decode(SyncMessage.self, from: header), payload)
    }
}

/// Splits a TCP byte stream into length-prefixed records.
struct SyncFrameBuffer: Sendable {
    private var buffer = Data()

    static func frame(_ record: Data) -> Data {
        var data = Data()
        data.append(bigEndian: UInt32(record.count))
        data.append(record)
        return data
    }

    mutating func append(_ bytes: Data) throws -> [Data] {
        buffer.append(bytes)
        var records: [Data] = []
        while buffer.count >= 4 {
            let length = Int(buffer.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            guard length <= SyncRecordCodec.maximumRecord else { throw SyncError.malformedRecord }
            guard buffer.count >= 4 + length else { break }
            records.append(Data(buffer.dropFirst(4).prefix(length)))
            buffer = Data(buffer.dropFirst(4 + length))
        }
        return records
    }
}

public enum SyncError: Error, Equatable, Sendable {
    case malformedRecord
    case authenticationFailed
    case commitmentMismatch
    case unexpectedMessage
    case unknownPeer
    }

// MARK: - Pairing

/// Pairing by comparing a code shown on both devices (Pandaw ADR-0222). The
/// responder commits to its nonce before it sees the initiator's, so a
/// device in the middle can't search for keys that make two codes match.
enum SyncPairing {
    static func nonce() -> Data { Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }) }

    static func commitment(responderKey: Data, initiatorKey: Data, responderNonce: Data) -> Data {
        Data(SHA256.hash(data: responderKey + initiatorKey + responderNonce))
    }

    private static func transcript(initiatorKey: Data, responderKey: Data,
                                   initiatorNonce: Data, responderNonce: Data) -> Data {
        Data(SHA256.hash(data: Data("pandi-sync-pair-v1".utf8) + initiatorKey + responderKey + initiatorNonce + responderNonce))
    }

    /// Six digits, shown as "123 456".
    static func code(initiatorKey: Data, responderKey: Data, initiatorNonce: Data, responderNonce: Data) -> String {
        let digest = transcript(initiatorKey: initiatorKey, responderKey: responderKey,
                                initiatorNonce: initiatorNonce, responderNonce: responderNonce)
        let value = digest.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } % 1_000_000
        let digits = String(format: "%06u", value)
        return "\(digits.prefix(3)) \(digits.suffix(3))"
    }

    static func pairKey(privateKey: Curve25519.KeyAgreement.PrivateKey, peerKey: Data,
                        initiatorKey: Data, responderKey: Data,
                        initiatorNonce: Data, responderNonce: Data) throws -> SymmetricKey {
        let shared = try privateKey.sharedSecretFromKeyAgreement(
            with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerKey))
        let salt = transcript(initiatorKey: initiatorKey, responderKey: responderKey,
                              initiatorNonce: initiatorNonce, responderNonce: responderNonce)
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                              sharedInfo: Data("pandi-sync-pair-key".utf8), outputByteCount: 32)
    }
}

// MARK: - Secure channel

/// Mutual proof of the pair key, then one ChaCha20-Poly1305 key per
/// direction with counter nonces, so records can't be read, changed,
/// replayed or reordered.
struct SyncSecureChannel: Sendable {
    enum Role: Sendable { case client, server }

    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0

    private static func context(clientID: UUID, serverID: UUID, clientNonce: Data, serverNonce: Data) -> Data {
        Data(clientID.uuidString.utf8) + Data(serverID.uuidString.utf8) + clientNonce + serverNonce
    }

    static func proof(_ label: String, key: SymmetricKey, clientID: UUID, serverID: UUID,
                      clientNonce: Data, serverNonce: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(
            for: Data(label.utf8) + context(clientID: clientID, serverID: serverID,
                                            clientNonce: clientNonce, serverNonce: serverNonce),
            using: key))
    }

    static func verify(_ proof: Data, _ label: String, key: SymmetricKey, clientID: UUID, serverID: UUID,
                       clientNonce: Data, serverNonce: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(
            proof,
            authenticating: Data(label.utf8) + context(clientID: clientID, serverID: serverID,
                                                       clientNonce: clientNonce, serverNonce: serverNonce),
            using: key)
    }

    init(role: Role, pairKey: SymmetricKey, clientID: UUID, serverID: UUID, clientNonce: Data, serverNonce: Data) {
        let salt = Self.context(clientID: clientID, serverID: serverID, clientNonce: clientNonce, serverNonce: serverNonce)
        func derive(_ label: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: pairKey, salt: salt, info: Data(label.utf8), outputByteCount: 32)
        }
        let clientToServer = derive("pandi-sync c2s"), serverToClient = derive("pandi-sync s2c")
        sendKey = role == .client ? clientToServer : serverToClient
        receiveKey = role == .client ? serverToClient : clientToServer
    }

    private static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        var bytes = Data(repeating: 0, count: 4)
        bytes.append(bigEndian: counter)
        return try ChaChaPoly.Nonce(data: bytes)
    }

    mutating func seal(_ record: Data) throws -> Data {
        let box = try ChaChaPoly.seal(record, using: sendKey, nonce: Self.nonce(sendCounter))
        sendCounter += 1
        // A fresh Data starting at index 0, not a slice of the box.
        return Data(box.ciphertext) + Data(box.tag)
    }

    mutating func open(_ sealed: Data) throws -> Data {
        guard sealed.count >= 16 else { throw SyncError.authenticationFailed }
        do {
            let bytes = Data(sealed)
            let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(receiveCounter),
                                               ciphertext: bytes.prefix(bytes.count - 16), tag: bytes.suffix(16))
            let record = try ChaChaPoly.open(box, using: receiveKey)
            receiveCounter += 1
            return record
        } catch {
            throw SyncError.authenticationFailed
        }
    }
}

// MARK: - Bytes

private struct ByteReader {
    private let data: Data
    private var offset = 0

    init(_ data: Data) { self.data = Data(data) }

    var isAtEnd: Bool { offset == data.count }

    mutating func uint32() throws -> UInt32 {
        try read(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    mutating func read(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= data.count else { throw SyncError.malformedRecord }
        defer { offset += count }
        return data.subdata(in: offset..<(offset + count))
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(bigEndian value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

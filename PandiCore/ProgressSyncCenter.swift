import Combine
import CryptoKit
import Foundation
import Network
import os
#if canImport(UIKit)
import UIKit
#endif

/// A device this one has paired with. Its key is in the keychain.
public struct SyncPairedPeer: Codable, Hashable, Sendable, Identifiable {
    public var deviceID: UUID
    public var name: String
    public var pairedAt: Date
    public var lastSyncedAt: Date?

    public var id: UUID { deviceID }
}

/// Keeps character progress the same on paired devices on the same local
/// network, while Pandi is open on both. No server is involved: devices find
/// each other with Bonjour, pair once by comparing a code, and exchange their
/// event logs over an encrypted connection. Off until turned on.
///
/// The connection logic follows Pandaw's project sync (Pandaw ADR-0222);
/// what is exchanged is Pandi's drill event log, merged as a union.
@MainActor
public final class ProgressSyncCenter: ObservableObject {
    public enum PairingState: Equatable, Sendable {
        case waiting(peerName: String)
        case confirm(code: String, peerName: String, confirmedHere: Bool)
        case paired(peerName: String)
        case failed(String)
    }

    @Published public private(set) var isEnabled: Bool
    @Published public private(set) var peers: [SyncPairedPeer] = []
    @Published public private(set) var nearby: [SyncDiscoveredPeer] = []
    @Published public private(set) var connectedPeers: Set<UUID> = []
    @Published public private(set) var pairing: PairingState?
    /// The system refused local-network access; sync waits until it is allowed.
    @Published public private(set) var isLocalNetworkBlocked = false
    /// Paired here, but the other device no longer knows this one: forget and pair again.
    @Published public private(set) var needsRepairing: Set<UUID> = []
    /// Pair requests are answered only while the sync screen is open.
    public var acceptsPairing = false

    public let deviceID: UUID

    static let deviceIDKey = "Pandi.progressSync.deviceID"
    static let peersKey = "Pandi.progressSync.peers"
    static let enabledKey = "Pandi.progressSync.enabled"
    static let log = Logger(subsystem: "com.pandi", category: "progress-sync")

    private let drill: CharacterDrillController
    private let keys: SyncKeyStoring
    private let defaults: UserDefaults
    private let discovery = SyncDiscovery()
    private var sessions: [ObjectIdentifier: SyncSession] = [:]
    private var active = false
    private var running = false
    private var changeTask: Task<Void, Never>?
    /// Browse results arrive once per network interface; each must not dial again.
    private var dialing: Set<UUID> = []

    public init(drill: CharacterDrillController, keys: SyncKeyStoring = KeychainSyncKeyStore(), defaults: UserDefaults = .standard) {
        self.drill = drill
        self.keys = keys
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.deviceIDKey), let id = UUID(uuidString: raw) {
            deviceID = id
        } else {
            deviceID = UUID()
            defaults.set(deviceID.uuidString, forKey: Self.deviceIDKey)
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        peers = defaults.data(forKey: Self.peersKey)
            .flatMap { try? JSONDecoder().decode([SyncPairedPeer].self, from: $0) } ?? []
        drill.onEventsChanged = { [weak self] in self?.eventsChanged() }
    }

    public var deviceName: String {
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #else
        return UIDevice.current.name
        #endif
    }

    public var unpairedNearby: [SyncDiscoveredPeer] {
        nearby.filter { found in !peers.contains { $0.deviceID == found.deviceID } }
    }

    public func isNearby(_ peer: SyncPairedPeer) -> Bool { nearby.contains { $0.deviceID == peer.deviceID } }

    // MARK: Lifecycle

    public func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        apply()
    }

    /// iOS can't keep connections in the background, so the iOS app passes
    /// its scene phase; the Mac app stays active while it runs.
    public func update(active: Bool) {
        self.active = active
        apply()
        if active { retryIfBlocked() }
    }

    private func apply() {
        let shouldRun = active && isEnabled
        guard shouldRun != running else { return }
        running = shouldRun
        if shouldRun { start() } else { stop() }
    }

    /// Back from Settings, where local-network access may now be on.
    public func retryIfBlocked() {
        guard running, isLocalNetworkBlocked else { return }
        stop()
        start()
    }

    private func start() {
        isLocalNetworkBlocked = false
        Self.log.info("Sync started")
        let id = deviceID, name = deviceName
        Task {
            do {
                try await discovery.start(
                    deviceID: id, name: name,
                    onIncoming: { [weak self] connection in
                        Task { @MainActor in self?.accept(connection) }
                    },
                    onPeers: { [weak self] found in
                        Task { @MainActor in self?.nearbyChanged(found) }
                    },
                    onBlocked: { [weak self] in
                        Task { @MainActor in self?.localNetworkBlocked() }
                    })
            } catch {
                Self.log.error("Sync could not start: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func stop() {
        Task { await discovery.stop() }
        let open = Array(sessions.values)
        sessions.removeAll()
        for session in open { session.close() }
        nearby = []
        dialing = []
        connectedPeers = []
    }

    private func localNetworkBlocked() {
        guard running else { return }
        isLocalNetworkBlocked = true
    }

    private func nearbyChanged(_ found: [SyncDiscoveredPeer]) {
        nearby = found
        for peer in found where keys.key(for: peer.deviceID) != nil && !connectedPeers.contains(peer.deviceID)
            && !dialing.contains(peer.deviceID) {
            // One side dials so the pair doesn't hold two connections.
            if deviceID.uuidString < peer.deviceID.uuidString { connect(to: peer) }
        }
    }

    // MARK: Sessions

    private func accept(_ connection: NWConnection) {
        guard running else { connection.cancel(); return }
        add(SyncSession(center: self, link: SyncLink(connection: connection), role: .server, expectedPeer: nil))
    }

    public func syncNow() {
        for peer in nearby where keys.key(for: peer.deviceID) != nil {
            if connectedPeers.contains(peer.deviceID) {
                sessions.values.first { $0.peerID == peer.deviceID && $0.isSecure }?.sendEvents(force: true)
            } else if !dialing.contains(peer.deviceID) {
                connect(to: peer)
            }
        }
    }

    private func connect(to peer: SyncDiscoveredPeer) {
        guard let key = keys.key(for: peer.deviceID) else { return }
        dialing.insert(peer.deviceID)
        let session = SyncSession(center: self, link: SyncLink(endpoint: peer.endpoint), role: .client,
                                  expectedPeer: peer.deviceID)
        add(session)
        session.openSecure(pairKey: SymmetricKey(data: key))
    }

    private func add(_ session: SyncSession) {
        sessions[ObjectIdentifier(session)] = session
        session.run()
    }

    fileprivate func sessionEnded(_ session: SyncSession) {
        sessions[ObjectIdentifier(session)] = nil
        if let id = session.peerID, !sessions.values.contains(where: { $0.peerID == id && $0.isSecure }) {
            dialing.remove(id)
            connectedPeers.remove(id)
        }
        if case .waiting = pairing, session.isPairing { pairing = .failed("The other device didn’t answer.") }
        if case .confirm = pairing, session.isPairing { pairing = .failed("Pairing was cancelled.") }
    }

    fileprivate func sessionSecured(_ session: SyncSession) {
        guard let id = session.peerID else { return }
        // Two connections to one peer: both sides keep the one the lower device
        // ID dialled, so they never drop different ones and end up with none.
        if let other = sessions.values.first(where: { $0 !== session && $0.peerID == id && $0.isSecure }) {
            let newDialer = session.dialerID(me: deviceID), otherDialer = other.dialerID(me: deviceID)
            if newDialer.uuidString < otherDialer.uuidString {
                other.close()
            } else {
                session.close()
                return
            }
        }
        dialing.remove(id)
        connectedPeers.insert(id)
        needsRepairing.remove(id)
        if let name = session.peerName, let index = peers.firstIndex(where: { $0.deviceID == id }), peers[index].name != name {
            peers[index].name = name
            savePeers()
        }
        session.sendEvents(force: true)
    }

    fileprivate func pairKey(for peer: UUID) -> SymmetricKey? {
        keys.key(for: peer).map { SymmetricKey(data: $0) }
    }

    fileprivate var hello: SyncHello { SyncHello(deviceID: deviceID, deviceName: deviceName) }

    // MARK: Progress

    fileprivate var events: [DrillEvent] { drill.state.events }

    fileprivate func received(_ incoming: [DrillEvent], from peer: UUID) {
        drill.mergeEvents(incoming)
        if let index = peers.firstIndex(where: { $0.deviceID == peer }) {
            peers[index].lastSyncedAt = Date()
            savePeers()
        }
    }

    /// Answers, deliveries and resets reach connected peers once things settle.
    private func eventsChanged() {
        guard running, !connectedPeers.isEmpty else { return }
        changeTask?.cancel()
        changeTask = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            for session in sessions.values where session.isSecure { session.sendEvents(force: false) }
        }
    }

    // MARK: Pairing

    public func beginPairing(with peer: SyncDiscoveredPeer) {
        let session = SyncSession(center: self, link: SyncLink(endpoint: peer.endpoint), role: .client,
                                  expectedPeer: peer.deviceID)
        pairing = .waiting(peerName: peer.name)
        add(session)
        session.startPairing(name: deviceName)
    }

    fileprivate func pairingWaiting(peerName: String) { pairing = .waiting(peerName: peerName) }

    fileprivate func pairingCode(_ code: String, peerName: String) {
        pairing = .confirm(code: code, peerName: peerName, confirmedHere: false)
    }

    public func confirmPairing() {
        guard case .confirm(let code, let name, _) = pairing else { return }
        pairing = .confirm(code: code, peerName: name, confirmedHere: true)
        sessions.values.first { $0.isPairing }?.confirmPairing()
    }

    public func cancelPairing() {
        sessions.values.first { $0.isPairing }?.cancelPairing()
        pairing = nil
    }

    public func dismissPairingResult() { pairing = nil }

    /// Waiting for the other device or comparing codes; a shown result doesn't count.
    public var isPairingInProgress: Bool {
        switch pairing {
        case .waiting?, .confirm?: true
        default: false
        }
    }

    fileprivate func paired(peerID: UUID, name: String, key: SymmetricKey) {
        do {
            try keys.save(key.withUnsafeBytes { Data($0) }, for: peerID)
        } catch {
            pairing = .failed(error.localizedDescription)
            return
        }
        peers.removeAll { $0.deviceID == peerID }
        peers.append(SyncPairedPeer(deviceID: peerID, name: name, pairedAt: Date()))
        savePeers()
        pairing = .paired(peerName: name)
        if let found = nearby.first(where: { $0.deviceID == peerID }), deviceID.uuidString < peerID.uuidString {
            connect(to: found)
        }
    }

    fileprivate func pairingFailed(_ message: String) { pairing = .failed(message) }
    fileprivate func cancelPairingFromPeer() { pairing = .failed("The other device cancelled pairing.") }
    fileprivate func peerForgotUs(_ peer: UUID) { needsRepairing.insert(peer) }

    public func forget(_ peer: SyncPairedPeer) {
        needsRepairing.remove(peer.deviceID)
        keys.remove(for: peer.deviceID)
        peers.removeAll { $0.deviceID == peer.deviceID }
        savePeers()
        for session in Array(sessions.values) where session.peerID == peer.deviceID { session.close() }
    }

    private func savePeers() {
        defaults.set(try? JSONEncoder().encode(peers), forKey: Self.peersKey)
    }
}

/// One connection with a peer: pairing, or the secure handshake then sync.
@MainActor
private final class SyncSession {
    enum Role { case client, server }

    private weak var center: ProgressSyncCenter?
    private let link: SyncLink
    private let role: Role
    private let expectedPeer: UUID?
    private(set) var peerID: UUID?
    private(set) var peerName: String?
    private var channel: SyncSecureChannel?
    private var closed = false

    // Secure handshake.
    private var pairKey: SymmetricKey?
    private var clientNonce = Data()
    private var serverNonce = Data()

    // Pairing.
    private(set) var isPairing = false
    private let agreementKey = Curve25519.KeyAgreement.PrivateKey()
    private var initiatorKey = Data(), responderKey = Data()
    private let ownNonce = SyncPairing.nonce()
    private var peerNonce = Data()
    private var commitment = Data()
    private var confirmedHere = false, confirmedThere = false

    // Sync.
    private var lastSentEventCount = -1

    var isSecure: Bool { channel != nil }

    /// Which device opened this connection.
    func dialerID(me: UUID) -> UUID { role == .client ? me : (peerID ?? me) }

    init(center: ProgressSyncCenter, link: SyncLink, role: Role, expectedPeer: UUID?) {
        self.center = center
        self.link = link
        self.role = role
        self.expectedPeer = expectedPeer
        self.peerID = expectedPeer
    }

    func run() {
        // A connection that neither secures nor pairs doesn't hold a slot forever.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !self.isSecure, !self.isPairing else { return }
            self.close()
        }
        Task {
            await link.start()
            do {
                for try await record in link.records {
                    try handle(record)
                }
            } catch {
                ProgressSyncCenter.log.info("Sync connection ended: \(String(describing: error), privacy: .public)")
            }
            finish()
        }
    }

    func close() {
        guard !closed else { return }
        Task { await link.cancel() }
        finish()
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        Task { await link.cancel() }
        center?.sessionEnded(self)
    }

    func send(_ message: SyncMessage, payload: Data = Data()) {
        guard !closed else { return }
        do {
            var record = try SyncRecordCodec.encode(message, payload: payload)
            if var secure = channel {
                record = try secure.seal(record)
                channel = secure
            }
            enqueue(record)
        } catch {
            close()
        }
    }

    private var outbox: [Data] = []
    private var draining = false
    private var closeWhenSent = false

    /// A last message (a confirmation, a refusal) reaches the peer before the connection goes.
    func closeAfterSending() {
        closeWhenSent = true
        if !draining, outbox.isEmpty { close() }
    }

    /// Records leave in the order they were sealed; the counters depend on it.
    private func enqueue(_ record: Data) {
        outbox.append(record)
        guard !draining else { return }
        draining = true
        Task {
            while !outbox.isEmpty, !closed {
                let next = outbox.removeFirst()
                do { try await link.send(next) } catch { close(); break }
            }
            draining = false
            if closeWhenSent { close() }
        }
    }

    /// Sends the whole log. The log only grows, so an unchanged count means
    /// nothing new for this peer.
    func sendEvents(force: Bool) {
        guard isSecure, let center else { return }
        let events = center.events
        guard force || events.count != lastSentEventCount else { return }
        lastSentEventCount = events.count
        send(.events(events))
    }

    // MARK: Handling

    private func handle(_ record: Data) throws {
        var plain = record
        if var secure = channel {
            plain = try secure.open(record)
            channel = secure
        }
        let (message, payload) = try SyncRecordCodec.decode(plain)
        if channel != nil {
            try handleSecure(message, payload: payload)
        } else {
            try handleOpen(message)
        }
    }

    private func handleOpen(_ message: SyncMessage) throws {
        guard let center else { return }
        switch (role, message) {
        // Secure handshake, server side.
        case (.server, .open(let clientID, let nonce)):
            guard let key = center.pairKey(for: clientID) else {
                send(.unknownPeer)
                closeAfterSending()
                return
            }
            peerID = clientID
            pairKey = key
            clientNonce = nonce
            serverNonce = SyncPairing.nonce()
            send(.accept(deviceID: center.deviceID, nonce: serverNonce,
                         proof: SyncSecureChannel.proof("server", key: key, clientID: clientID, serverID: center.deviceID,
                                                        clientNonce: clientNonce, serverNonce: serverNonce)))
        case (.server, .confirm(let proof)):
            guard let key = pairKey, let clientID = peerID,
                  SyncSecureChannel.verify(proof, "client", key: key, clientID: clientID, serverID: center.deviceID,
                                           clientNonce: clientNonce, serverNonce: serverNonce)
            else { throw SyncError.authenticationFailed }
            channel = SyncSecureChannel(role: .server, pairKey: key, clientID: clientID, serverID: center.deviceID,
                                        clientNonce: clientNonce, serverNonce: serverNonce)
            send(.hello(center.hello))
        // Secure handshake, client side.
        case (.client, .accept(let serverID, let nonce, let proof)):
            guard serverID == expectedPeer, let key = pairKey,
                  SyncSecureChannel.verify(proof, "server", key: key, clientID: center.deviceID, serverID: serverID,
                                           clientNonce: clientNonce, serverNonce: nonce)
            else { throw SyncError.authenticationFailed }
            serverNonce = nonce
            send(.confirm(proof: SyncSecureChannel.proof("client", key: key, clientID: center.deviceID, serverID: serverID,
                                                          clientNonce: clientNonce, serverNonce: serverNonce)))
            channel = SyncSecureChannel(role: .client, pairKey: key, clientID: center.deviceID, serverID: serverID,
                                        clientNonce: clientNonce, serverNonce: serverNonce)
            send(.hello(center.hello))
        case (.client, .unknownPeer):
            if let peer = expectedPeer { center.peerForgotUs(peer) }
            throw SyncError.unknownPeer
        // Pairing, responder side.
        case (.server, .pairRequest(let clientID, let name, let publicKey)):
            guard center.acceptsPairing, !center.isPairingInProgress else {
                send(.pairCancelled)
                closeAfterSending()
                return
            }
            isPairing = true
            peerID = clientID
            peerName = name
            initiatorKey = publicKey
            responderKey = agreementKey.publicKey.rawRepresentation
            center.pairingWaiting(peerName: name)
            send(.pairKey(deviceID: center.deviceID, deviceName: center.deviceName, publicKey: responderKey,
                          commitment: SyncPairing.commitment(responderKey: responderKey, initiatorKey: initiatorKey,
                                                             responderNonce: ownNonce)))
        case (.server, .pairNonce(let nonce)) where isPairing:
            peerNonce = nonce
            send(.pairReveal(ownNonce))
            center.pairingCode(SyncPairing.code(initiatorKey: initiatorKey, responderKey: responderKey,
                                                initiatorNonce: peerNonce, responderNonce: ownNonce),
                               peerName: peerName ?? "")
        // Pairing, initiator side.
        case (.client, .pairKey(let serverID, let name, let publicKey, let commit)) where isPairing:
            guard serverID == expectedPeer else { throw SyncError.unexpectedMessage }
            peerName = name
            responderKey = publicKey
            commitment = commit
            send(.pairNonce(ownNonce))
        case (.client, .pairReveal(let nonce)) where isPairing:
            guard SyncPairing.commitment(responderKey: responderKey, initiatorKey: initiatorKey,
                                         responderNonce: nonce) == commitment
            else { throw SyncError.commitmentMismatch }
            peerNonce = nonce
            center.pairingCode(SyncPairing.code(initiatorKey: initiatorKey, responderKey: responderKey,
                                                initiatorNonce: ownNonce, responderNonce: peerNonce),
                               peerName: peerName ?? "")
        // Pairing, both sides.
        case (_, .pairConfirmed) where isPairing:
            confirmedThere = true
            completePairingIfReady()
        case (_, .pairCancelled):
            if isPairing { center.cancelPairingFromPeer() }
            close()
        default:
            throw SyncError.unexpectedMessage
        }
    }

    private func handleSecure(_ message: SyncMessage, payload: Data) throws {
        guard let center, let peer = peerID else { return }
        switch message {
        case .hello(let hello):
            guard hello.deviceID == peer else { throw SyncError.authenticationFailed }
            peerName = hello.deviceName
            center.sessionSecured(self)
        case .events(let incoming):
            center.received(incoming, from: peer)
        default:
            throw SyncError.unexpectedMessage
        }
    }

    // MARK: Starting

    func openSecure(pairKey key: SymmetricKey) {
        guard let center else { return }
        pairKey = key
        clientNonce = SyncPairing.nonce()
        send(.open(deviceID: center.deviceID, nonce: clientNonce))
    }

    func startPairing(name: String) {
        guard let center else { return }
        isPairing = true
        initiatorKey = agreementKey.publicKey.rawRepresentation
        send(.pairRequest(deviceID: center.deviceID, deviceName: name, publicKey: initiatorKey))
    }

    func confirmPairing() {
        confirmedHere = true
        send(.pairConfirmed)
        completePairingIfReady()
    }

    func cancelPairing() {
        send(.pairCancelled)
        isPairing = false
        closeAfterSending()
    }

    private func completePairingIfReady() {
        guard confirmedHere, confirmedThere, let center, let peer = peerID else { return }
        let initiatorNonce = role == .client ? ownNonce : peerNonce
        let responderNonce = role == .client ? peerNonce : ownNonce
        let peerKey = role == .client ? responderKey : initiatorKey
        do {
            let key = try SyncPairing.pairKey(privateKey: agreementKey, peerKey: peerKey,
                                              initiatorKey: initiatorKey, responderKey: responderKey,
                                              initiatorNonce: initiatorNonce, responderNonce: responderNonce)
            isPairing = false
            center.paired(peerID: peer, name: peerName ?? "", key: key)
        } catch {
            center.pairingFailed(error.localizedDescription)
        }
        closeAfterSending()
    }
}

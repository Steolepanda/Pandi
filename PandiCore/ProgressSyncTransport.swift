import Foundation
import Network
import Security

// Local-network progress sync transport: Bonjour to find peers, TCP to carry
// length-prefixed records. Security is above this, in `SyncSecureChannel`;
// these types only move bytes. Ported from Pandaw's project sync.

public struct SyncDiscoveredPeer: Hashable, Sendable, Identifiable {
    public var deviceID: UUID
    public var name: String
    public var endpoint: NWEndpoint

    public var id: UUID { deviceID }
}

/// One TCP connection, delivering whole records in order.
actor SyncLink {
    nonisolated let connection: NWConnection
    nonisolated let records: AsyncThrowingStream<Data, Error>
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private var frames = SyncFrameBuffer()
    private var started = false

    init(connection: NWConnection) {
        self.connection = connection
        (records, continuation) = AsyncThrowingStream.makeStream(of: Data.self)
    }

    init(endpoint: NWEndpoint) {
        self.init(connection: NWConnection(to: endpoint, using: .tcp))
    }

    func start() {
        guard !started else { return }
        started = true
        let continuation = continuation
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed(let error): continuation.finish(throwing: error)
            case .cancelled: continuation.finish()
            default: break
            }
        }
        connection.start(queue: .global(qos: .utility))
        receiveNext()
    }

    func send(_ record: Data) async throws {
        // A send can be queued before the receive loop starts the connection.
        start()
        let framed = SyncFrameBuffer.frame(record)
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: framed, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    func cancel() {
        connection.cancel()
        continuation.finish()
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            // The next receive starts only after this chunk is handled, so records stay in order.
            Task { await self.handle(data, isComplete: isComplete, error: error) }
        }
    }

    private func handle(_ data: Data?, isComplete: Bool, error: NWError?) {
        if let data, !data.isEmpty {
            do {
                for record in try frames.append(data) { continuation.yield(record) }
            } catch {
                continuation.finish(throwing: error)
                connection.cancel()
                return
            }
        }
        if let error {
            continuation.finish(throwing: error)
            connection.cancel()
        } else if isComplete {
            continuation.finish()
            connection.cancel()
        } else {
            receiveNext()
        }
    }
}

/// Advertises this device and lists the others on the local network.
actor SyncDiscovery {
    static let serviceType = "_pandi-sync._tcp"
    private static let deviceIDKey = "id"

    private var listener: NWListener?
    private var browser: NWBrowser?

    func start(
        deviceID: UUID,
        name: String,
        onIncoming: @escaping @Sendable (NWConnection) -> Void,
        onPeers: @escaping @Sendable ([SyncDiscoveredPeer]) -> Void,
        onBlocked: @escaping @Sendable () -> Void
    ) throws {
        stop()
        let listener = try NWListener(using: .tcp)
        listener.service = NWListener.Service(
            name: name, type: Self.serviceType, domain: nil,
            txtRecord: NWTXTRecord([Self.deviceIDKey: deviceID.uuidString]))
        listener.newConnectionHandler = onIncoming
        listener.stateUpdateHandler = { state in Self.report(state: "\(state)", onBlocked: onBlocked) }
        listener.start(queue: .global(qos: .utility))
        self.listener = listener

        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { results, _ in
            var peers: [UUID: SyncDiscoveredPeer] = [:]
            for result in results {
                guard case .service(let serviceName, _, _, _) = result.endpoint,
                      case .bonjour(let txt) = result.metadata,
                      let raw = txt[Self.deviceIDKey], let id = UUID(uuidString: raw), id != deviceID
                else { continue }
                peers[id] = SyncDiscoveredPeer(deviceID: id, name: serviceName, endpoint: result.endpoint)
            }
            onPeers(peers.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
        browser.stateUpdateHandler = { state in Self.report(state: "\(state)", onBlocked: onBlocked) }
        browser.start(queue: .global(qos: .utility))
        self.browser = browser
    }

    /// NoAuth (-65555) and PolicyDenied (-65570) mean local-network access is
    /// off for Pandi; listener and browser failures are otherwise silent.
    private static func report(state: String, onBlocked: @Sendable () -> Void) {
        if state.contains("-65555") || state.contains("-65570") { onBlocked() }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil
    }
}

/// Pair keys live in the keychain, one per paired device.
public protocol SyncKeyStoring: Sendable {
    func key(for peer: UUID) -> Data?
    func save(_ key: Data, for peer: UUID) throws
    func remove(for peer: UUID)
}

public struct KeychainSyncKeyStore: SyncKeyStoring {
    static let service = "com.pandi.progress-sync"

    public init() {}

    private func query(_ peer: UUID) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: peer.uuidString
        ]
        #if os(iOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        // The Mac app is not sandboxed and has no keychain entitlement, so it
        // uses the login keychain.
        return query
    }

    public func key(for peer: UUID) -> Data? {
        var query = query(peer)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    public func save(_ key: Data, for peer: UUID) throws {
        remove(for: peer)
        var insert = query(peer)
        insert[kSecValueData as String] = key
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "The pairing key could not be saved in the keychain (\(status))."
            ])
        }
    }

    public func remove(for peer: UUID) {
        SecItemDelete(query(peer) as CFDictionary)
    }
}

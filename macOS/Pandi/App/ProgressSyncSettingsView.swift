import PandiCore
import SwiftUI

/// The Sync part of Settings → Characters: pair with an iPhone or another Mac
/// on the same network and keep character progress the same.
struct ProgressSyncSettingsView: View {
    @ObservedObject var sync: ProgressSyncCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Sync progress on local network", isOn: Binding(get: { sync.isEnabled }, set: { sync.setEnabled($0) }))
            if sync.isEnabled && sync.isLocalNetworkBlocked {
                note("Local network access is off for Pandi. Turn it on in System Settings → Privacy & Security → Local Network. A build run from Xcode can't use Bonjour; install Pandi in /Applications.")
                    .foregroundStyle(.orange)
            }
            if let pairing = sync.pairing { pairingCard(pairing) }
            if sync.isEnabled {
                ForEach(sync.peers) { peer in
                    HStack {
                        Image(systemName: sync.connectedPeers.contains(peer.deviceID) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(sync.connectedPeers.contains(peer.deviceID) ? .green : .secondary)
                        VStack(alignment: .leading) {
                            Text(peer.name)
                            note(status(of: peer))
                        }
                        Spacer()
                        Button("Forget") { sync.forget(peer) }
                    }
                }
                ForEach(sync.unpairedNearby) { peer in
                    HStack {
                        Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.secondary)
                        Text(peer.name)
                        Spacer()
                        Button("Pair…") { sync.beginPairing(with: peer) }
                            .disabled(sync.isPairingInProgress)
                    }
                }
                if sync.peers.isEmpty && sync.unpairedNearby.isEmpty {
                    note("Looking for devices… Open Pandi on your iPhone, go to Characters → Sync with other devices, and turn sync on.")
                }
                if !sync.peers.isEmpty {
                    Button("Sync Now") { sync.syncNow() }
                }
            }
            note("Progress goes straight between your devices on the same network, encrypted. No server or account is involved. Notification settings stay separate on each device.")
        }
        .onAppear { sync.acceptsPairing = true }
        .onDisappear { sync.acceptsPairing = false }
    }

    @ViewBuilder
    private func pairingCard(_ pairing: ProgressSyncCenter.PairingState) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                switch pairing {
                case .waiting(let name):
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Waiting for \(name)…")
                        Spacer()
                        Button("Cancel") { sync.cancelPairing() }
                    }
                case .confirm(let code, let name, let confirmedHere):
                    Text("Check that \(name) shows the same code.")
                    Text(code)
                        .font(.system(size: 28, weight: .semibold, design: .monospaced))
                        .frame(maxWidth: .infinity)
                    HStack {
                        if confirmedHere {
                            note("Waiting for \(name) to confirm…")
                        } else {
                            Button("The Codes Match") { sync.confirmPairing() }
                                .keyboardShortcut(.defaultAction)
                        }
                        Spacer()
                        Button("Cancel") { sync.cancelPairing() }
                    }
                case .paired(let name):
                    HStack {
                        Label("Paired with \(name).", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Spacer()
                        Button("OK") { sync.dismissPairingResult() }
                    }
                case .failed(let message):
                    HStack {
                        Label(message, systemImage: "xmark.octagon").foregroundStyle(.red)
                        Spacer()
                        Button("OK") { sync.dismissPairingResult() }
                    }
                }
            }
            .padding(4)
        }
        .frame(maxWidth: 420)
    }

    private func status(of peer: SyncPairedPeer) -> String {
        if sync.needsRepairing.contains(peer.deviceID) { return "Forgot this Mac. Forget it here and pair again." }
        if sync.connectedPeers.contains(peer.deviceID) { return "Connected" }
        if let last = peer.lastSyncedAt {
            return "Last synced \(last.formatted(.relative(presentation: .named)))" + (sync.isNearby(peer) ? "" : " · not nearby")
        }
        return sync.isNearby(peer) ? "Nearby" : "Not nearby"
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

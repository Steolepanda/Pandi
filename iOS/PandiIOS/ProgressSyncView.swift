import PandiCore
import SwiftUI
import UIKit

/// Pairs this device with others on the same Wi-Fi and keeps character
/// progress the same on all of them.
struct ProgressSyncView: View {
    @ObservedObject var sync: ProgressSyncCenter

    var body: some View {
        Form {
            Section {
                Toggle("Sync on local network", isOn: Binding(get: { sync.isEnabled }, set: { sync.setEnabled($0) }))
                if sync.isEnabled && sync.isLocalNetworkBlocked {
                    Label("Local network access is off for Pandi.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            } footer: {
                Text("Progress goes straight between your devices on the same Wi-Fi, encrypted, while Pandi is open on both. No server or account is involved. Notification settings stay separate on each device.")
            }

            if let pairing = sync.pairing {
                Section("Pairing") { pairingCard(pairing) }
            }

            if sync.isEnabled {
                Section("This device") {
                    LabeledContent("Name", value: sync.deviceName)
                }

                Section {
                    if sync.peers.isEmpty {
                        Text("No paired devices yet.").foregroundStyle(.secondary)
                    }
                    ForEach(sync.peers) { peer in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(peer.name)
                            Text(status(of: peer)).font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Forget", role: .destructive) { sync.forget(peer) }
                        }
                    }
                    if !sync.peers.isEmpty {
                        Button("Sync Now") { sync.syncNow() }
                    }
                } header: {
                    Text("Paired devices")
                }

                Section {
                    if sync.unpairedNearby.isEmpty {
                        Text("Looking for devices…").foregroundStyle(.secondary)
                    }
                    ForEach(sync.unpairedNearby) { peer in
                        HStack {
                            Text(peer.name)
                            Spacer()
                            Button("Pair") { sync.beginPairing(with: peer) }
                                .disabled(sync.isPairingInProgress)
                        }
                    }
                } header: {
                    Text("Nearby")
                } footer: {
                    Text("Open this screen (or Pandi Settings → Characters on a Mac) on both devices, tap Pair, and check that both show the same code.")
                }
            }
        }
        .navigationTitle("Sync")
        .onAppear { sync.acceptsPairing = true }
        .onDisappear { sync.acceptsPairing = false }
    }

    @ViewBuilder
    private func pairingCard(_ pairing: ProgressSyncCenter.PairingState) -> some View {
        switch pairing {
        case .waiting(let name):
            HStack {
                ProgressView()
                Text("Waiting for \(name)…")
            }
            Button("Cancel", role: .cancel) { sync.cancelPairing() }
        case .confirm(let code, let name, let confirmedHere):
            VStack(alignment: .leading, spacing: 8) {
                Text("Check that \(name) shows the same code.")
                Text(code)
                    .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Code \(code)")
            }
            if confirmedHere {
                Text("Waiting for \(name) to confirm…").foregroundStyle(.secondary)
            } else {
                Button("The Codes Match") { sync.confirmPairing() }
            }
            Button("Cancel", role: .destructive) { sync.cancelPairing() }
        case .paired(let name):
            Label("Paired with \(name).", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            Button("OK") { sync.dismissPairingResult() }
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon").foregroundStyle(.red)
            Button("OK") { sync.dismissPairingResult() }
        }
    }

    private func status(of peer: SyncPairedPeer) -> String {
        if sync.needsRepairing.contains(peer.deviceID) { return "Forgot this device. Forget it here and pair again." }
        if sync.connectedPeers.contains(peer.deviceID) { return "Connected" }
        if let last = peer.lastSyncedAt {
            return "Last synced \(last.formatted(.relative(presentation: .named)))" + (sync.isNearby(peer) ? "" : " · not nearby")
        }
        return sync.isNearby(peer) ? "Nearby" : "Not nearby"
    }
}

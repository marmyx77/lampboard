import CryptoKit
import Foundation
import LampBoardCore
import LampBoardNodeLink
import Observation
import UIKit

/// Pairing with a Mac (§2.4): the `pair` account with the one-time code, the
/// host key pinned to the one the QR code carries (or, from Bonjour and a typed
/// code, to the key whose fingerprint Bonjour announced), this phone's two
/// public keys and its relay capability sent, then the Mac's answer once the
/// person there compared the fingerprints and said yes.
@MainActor
@Observable
final class MacPairer {

    enum Step: Equatable {
        case idle
        /// Reaching the Mac at an address.
        case connecting(String)
        /// The Mac has the keys and asks its person: these are the fingerprints
        /// it shows next to this phone's name.
        case waitingForMac(read: String, action: String)
        case paired(Machine)
        case failed(String)
    }

    private(set) var step: Step = .idle
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Pairs with the Mac a QR code (or a `lampboard://pair` link) names.
    func pair(_ invitation: MacPairingInvitation, resolved: String? = nil, store: LightsStore) {
        task?.cancel()
        task = Task { [weak self] in await self?.run(invitation, resolved: resolved, store: store) }
    }

    /// Pairs with a Mac Bonjour found, with the code typed from its screen.
    func pair(found: FoundMac, code: String, store: LightsStore) {
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            let mac = await MacBrowser.shared.resolve(found)
            guard let host = mac.host, let port = mac.port else {
                self.step = .failed(MacPairingPlan.PairingProblem.notResolved.localizedDescription)
                return
            }
            self.step = .connecting(host)
            let presented: NodeHostKey
            do {
                presented = try await NodeLink.presentedHostKey(NodeEndpoint(host: host, port: port, user: MacBridge.pairUser),
                                                                 deadlines: NodeDeadlines(connect: 8))
            } catch {
                self.step = .failed("\(mac.name) did not answer at \(host): \(MachineFailure.words(error)).")
                return
            }
            switch MacPairingPlan.invitation(found: mac, code: code, presented: presented) {
            case .success(let invitation): await self.run(invitation, resolved: host, store: store)
            case .failure(let problem): self.step = .failed(problem.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        step = .idle
    }

    private func run(_ invitation: MacPairingInvitation, resolved: String?, store: LightsStore) async {
        let request: MacPairingRequest
        do {
            request = PairingRequestMaker.request(name: UIDevice.current.name, readKey: try ReadKeyStore.shared.publicKey(),
                                                  actionKey: try ActionKeyStore.shared.publicKey(),
                                                  capability: Self.capability())
        } catch {
            step = .failed("This phone's keys are not ready: \(error.localizedDescription)")
            return
        }
        let addresses = MacPairingPlan.addresses(invitation, resolved: resolved)
        guard !addresses.isEmpty else {
            step = .failed("The code names no address for \(invitation.name): show a new one on the Mac.")
            return
        }
        var last = "it did not answer"
        for (index, address) in addresses.enumerated() {
            guard !Task.isCancelled else { return }
            step = .connecting(address)
            let quick = index < addresses.count - 1 ? NodeDeadlines(connect: 4) : NodeDeadlines(connect: 10)
            let waiting = Task { [weak self] in
                // The Mac shows its question as soon as the keys arrive: so does the phone.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, let self, case .connecting = self.step else { return }
                self.step = .waitingForMac(read: Self.fingerprint(request.readKey), action: Self.fingerprint(request.actionKey))
            }
            do {
                let reply = try await NodeLink.pair(invitation, address: address, request: request, deadlines: quick)
                waiting.cancel()
                switch MacPairingPlan.machine(invitation, reply: reply, answeredAt: address, existing: store.machines) {
                case .success(let machine):
                    store.addOrReplaceMachine(machine)
                    // The nodes the Mac carried this phone's keys to (§2.4).
                    for node in MacPairingPlan.nodes(reply, existing: store.machines) { store.addMachine(node) }
                    step = .paired(machine)
                case .failure(let problem):
                    step = .failed(problem.localizedDescription)
                }
                return
            } catch NodeLinkError.hostKeyMismatch {
                waiting.cancel()
                step = .failed(MacPairingPlan.PairingProblem.hostKeyMismatch.localizedDescription)
                return
            } catch {
                waiting.cancel()
                last = MachineFailure.words(error)
            }
        }
        step = .failed("\(invitation.name) did not pair: \(last). The code works once, for two minutes: show a new one if it has gone.")
    }

    /// The relay's capability for this phone's token, when notifications are on:
    /// the Mac sends its own rows' notifications with it (W5).
    static func capability() -> String? {
        guard let capability = PushRegistrar.shared.registration?.capability,
              let data = try? JSONEncoder().encode(capability) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// `SHA256:…` of a public key line, as the Mac shows it next to the device.
    static func fingerprint(_ openSSH: String) -> String {
        let parts = openSSH.split(separator: " ")
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return "SHA256:?" }
        return "SHA256:" + Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }
}

import Foundation
import LampBoardCore
import LampBoardNodeLink

/// A Mac found on this network by Bonjour (§2.5): its name, the short form of
/// its host key's fingerprint from the TXT record, and where it answered.
/// A hint of where a Mac is, never a sign that it can be trusted: the full key
/// decides, at pairing and at every connection (E11).
struct FoundMac: Identifiable, Sendable, Equatable {
    /// The Bonjour service's name: the name the person gave the Mac.
    let name: String
    /// `fp=` from the TXT record: the first eight characters of the fingerprint.
    let fingerprint: String?
    /// `v=`: the protocol it speaks.
    let protocolVersion: Int?
    /// Resolved: an address and a port, once known.
    var host: String?
    var port: Int?

    var id: String { name }
}

/// What Bonjour's TXT record says, read strictly: anything odd is left out.
enum MacBonjourTXT {
    static func parse(_ entries: [String: String]) -> (version: Int?, fingerprint: String?) {
        let version = entries["v"].flatMap(Int.init)
        let fingerprint = entries["fp"].flatMap { value -> String? in
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+/"))
            guard value.count == 8, value.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
            return value
        }
        return (version, fingerprint)
    }

    /// The TXT record's raw bytes, as `NWTXTRecord` or `NetService` give them:
    /// length-prefixed `key=value` strings.
    static func entries(_ raw: Data) -> [String: String] {
        var out: [String: String] = [:]
        var index = raw.startIndex
        while index < raw.endIndex {
            let length = Int(raw[index])
            index = raw.index(after: index)
            guard length > 0, raw.distance(from: index, to: raw.endIndex) >= length else { break }
            let piece = raw[index..<raw.index(index, offsetBy: length)]
            index = raw.index(index, offsetBy: length)
            guard let text = String(data: piece, encoding: .utf8), let equal = text.firstIndex(of: "=") else { continue }
            out[String(text[..<equal])] = String(text[text.index(after: equal)...])
        }
        return out
    }
}

/// From a Mac's QR code, or a found Mac and the code it shows, to a saved
/// machine (§2.4): the decisions, without the network, so the tests can make
/// them all.
enum MacPairingPlan {

    /// A scanned or pasted text: the invitation it holds, or why not.
    static func invitation(from text: String) -> Result<MacPairingInvitation, PairingProblem> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(MacPairingInvitation.scheme + "://pair") else { return .failure(.notACode) }
        guard let invitation = MacPairingInvitation(url: trimmed) else { return .failure(.unreadable) }
        guard (try? NodeHostKey(openSSH: invitation.hostKey)) != nil else { return .failure(.unreadable) }
        return .success(invitation)
    }

    /// A found Mac and the code typed from its screen: an invitation pinned to
    /// the key the Mac presented, once that key's fingerprint starts as Bonjour
    /// said. The person confirms both fingerprints on the Mac before anything is
    /// kept, so a stranger answering at that address gets nothing.
    static func invitation(found: FoundMac, code: String, presented: NodeHostKey) -> Result<MacPairingInvitation, PairingProblem> {
        let typed = code.lowercased().filter { !$0.isWhitespace && $0 != "-" }
        guard MacPairingCode.isWellFormed(typed) else { return .failure(.codeMistyped) }
        guard let host = found.host, let port = found.port else { return .failure(.notResolved) }
        if let short = found.fingerprint, !fingerprintMatches(presented.fingerprint, short: short) {
            return .failure(.hostKeyMismatch)
        }
        return .success(MacPairingInvitation(name: found.name, hostKey: presented.openSSH, addresses: [host],
                                             port: port, code: typed))
    }

    static func fingerprintMatches(_ fingerprint: String, short: String) -> Bool {
        String(fingerprint.dropFirst("SHA256:".count).prefix(8)) == short
    }

    /// Where to try the pairing, in order: an address Bonjour resolved now, then
    /// the code's own.
    static func addresses(_ invitation: MacPairingInvitation, resolved: String?) -> [String] {
        var out: [String] = []
        for one in [resolved].compactMap({ $0 }) + invitation.addresses where !out.contains(one) { out.append(one) }
        return out
    }

    /// The machine kept after the Mac said yes, at the address that answered.
    /// A Mac already paired (the same host key) is replaced, not doubled.
    static func machine(_ invitation: MacPairingInvitation, reply: MacPairingReply, answeredAt address: String,
                        existing: [Machine]) -> Result<Machine, PairingProblem> {
        guard reply.ok else { return .failure(.refusedByMac(reply.error ?? "the Mac said no")) }
        let others = invitation.addresses.filter { $0 != address }
        var machine = Machine(name: String((reply.mac ?? invitation.name).prefix(40)), host: address, port: invitation.port,
                              user: MacBridge.user, hostKey: invitation.hostKey)
        machine.kind = .mac
        machine.extraHosts = others.isEmpty ? nil : others
        machine.device = reply.device
        if let same = existing.first(where: { $0.hostKey == invitation.hostKey }) { machine.id = same.id }
        return .success(machine)
    }

    /// The nodes the Mac put this phone's keys on at pairing (§2.4,
    /// `MacPairingReply.nodes`), as machines of their own: the address and port
    /// the Mac's ssh reaches, its account, and a host key the Mac's
    /// `known_hosts` already trusts — trust carried, never guessed. Left out: a
    /// node this phone already has (the same host key, or the same name), one
    /// with no key this phone can pin, and one the Mac reaches only through
    /// Tailscale SSH (a tailnet address on 22), whose key is not OpenSSH's.
    static func nodes(_ reply: MacPairingReply, existing: [Machine]) -> [Machine] {
        guard reply.ok else { return [] }
        var out: [Machine] = []
        for node in reply.nodes ?? [] {
            let keys = node.hostKeys.compactMap { try? NodeHostKey(openSSH: $0) }.map(\.openSSH)
            guard let key = preferredHostKey(keys), !node.address.isEmpty, !node.user.isEmpty,
                  (1...65535).contains(node.port),
                  !MachineAddressing.isTailscaleSSH(host: node.address, port: node.port) else { continue }
            let known = existing + out
            if known.contains(where: { machine in
                machine.hostKey.map(keys.contains) == true || machine.name.lowercased() == node.name.lowercased()
            }) { continue }
            var machine = Machine(name: String(node.name.prefix(40)), host: node.address, port: node.port,
                                  user: node.user, hostKey: key)
            machine.device = node.device
            out.append(machine)
        }
        return out
    }

    /// The key NodeLink will be shown first: Ed25519, then ECDSA.
    static func preferredHostKey(_ keys: [String]) -> String? {
        for prefix in ["ssh-ed25519 ", "ecdsa-sha2-nistp384 ", "ecdsa-sha2-nistp256 ", "ecdsa-sha2-nistp521 "] {
            if let key = keys.first(where: { $0.hasPrefix(prefix) }) { return key }
        }
        return nil
    }

    enum PairingProblem: Error, Equatable, LocalizedError {
        case notACode
        case unreadable
        case codeMistyped
        case notResolved
        case hostKeyMismatch
        case refusedByMac(String)

        var errorDescription: String? {
            switch self {
            case .notACode: return "This is not a LampBoard code. On the Mac: LampBoard › Settings › iPhone & iPad › Pair."
            case .unreadable: return "This LampBoard code cannot be read. Show a new one on the Mac and scan it again."
            case .codeMistyped: return "The code is the twelve letters and digits under the QR code on the Mac."
            case .notResolved: return "This Mac was seen on the network but has not said where it answers yet. Try again in a moment."
            case .hostKeyMismatch: return "The machine that answered is not the Mac that was found: its key is different. Nothing was sent."
            case .refusedByMac(let why): return "The Mac did not pair: \(why)."
            }
        }
    }
}

/// The phone's two keys and its relay capability, as the pairing sends them.
enum PairingRequestMaker {
    static func request(name: String, readKey: String, actionKey: String, capability: String?) -> MacPairingRequest {
        MacPairingRequest(name: String(name.prefix(60)), readKey: readKey, actionKey: actionKey, relayCapability: capability)
    }
}

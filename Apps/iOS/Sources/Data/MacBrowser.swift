import Foundation
import LampBoardCore
import Network
import Observation

/// The Macs on this network (§2.5): `_lampboard._tcp` browsed with `NWBrowser`,
/// each resolved to an address and a port when asked. Only while a screen that
/// shows them is open: the welcome, Settings › Machines, the pairing sheet.
///
/// What it finds is a hint, never trust: pairing still needs the code the Mac
/// shows, and the host key decides at every connection (E11). A denied Local
/// Network permission is said, with the way to Settings, never an empty list.
@MainActor
@Observable
final class MacBrowser {
    static let shared = MacBrowser()

    enum Permission: Equatable {
        case unknown
        case allowed
        /// iOS refused the browse: Local Network is off for LampBoard.
        case denied
    }

    private(set) var found: [FoundMac] = []
    private(set) var permission: Permission = .unknown
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var results: [String: NWEndpoint] = [:]

    /// A screen that shows the Macs appeared; the browse runs while one does.
    func watch() {
        watchers += 1
        if LaunchOptions.current.uiTesting {
            // The checks see the list without the network: a Mac given at launch.
            if let fake = LaunchOptions.current.foundMac, found.isEmpty { found = [fake]; permission = .allowed }
            return
        }
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: MacBridge.bonjourType, domain: nil), using: parameters)
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.changed(state) }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.update(results) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func unwatch() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        browser?.cancel()
        browser = nil
    }

    private func changed(_ state: NWBrowser.State) {
        switch state {
        case .ready: permission = .allowed
        case .waiting(let error), .failed(let error):
            if Self.isPolicyDenied(error) { permission = .denied }
        default: break
        }
    }

    /// `kDNSServiceErr_PolicyDenied`: what iOS answers a browse with Local Network off.
    static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error { return code == -65570 }
        return false
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var next: [FoundMac] = []
        var endpoints: [String: NWEndpoint] = [:]
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            var txt: [String: String] = [:]
            if case .bonjour(let record) = result.metadata {
                for (key, entry) in record {
                    if case .string(let value) = entry { txt[key] = value }
                }
            }
            let parsed = MacBonjourTXT.parse(txt)
            var mac = FoundMac(name: name, fingerprint: parsed.fingerprint, protocolVersion: parsed.version)
            if let known = found.first(where: { $0.name == name }) { mac.host = known.host; mac.port = known.port }
            next.append(mac)
            endpoints[name] = result.endpoint
        }
        if !results.isEmpty { permission = .allowed }
        self.results = endpoints
        found = next.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The found Mac with its address and port, resolved now (a TCP connection
    /// to the service, closed as soon as it says where it went).
    func resolve(_ mac: FoundMac) async -> FoundMac {
        if mac.host != nil, mac.port != nil { return mac }
        guard let endpoint = results[mac.name] else { return mac }
        let resolved = await Self.resolve(endpoint)
        var out = mac
        out.host = resolved?.host
        out.port = resolved?.port
        if let index = found.firstIndex(where: { $0.name == mac.name }) { found[index] = out }
        return out
    }

    nonisolated static func resolve(_ endpoint: NWEndpoint, within seconds: TimeInterval = 5) async -> (host: String, port: Int)? {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(to: endpoint, using: parameters)
        return await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case .hostPort(let host, let port) = connection.currentPath?.remoteEndpoint {
                        var text = "\(host)"
                        if let percent = text.firstIndex(of: "%") { text = String(text[..<percent]) }
                        once.resume((text, Int(port.rawValue)))
                    } else {
                        once.resume(nil)
                    }
                    connection.cancel()
                case .failed, .cancelled:
                    once.resume(nil)
                default: break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                once.resume(nil)
                connection.cancel()
            }
        }
    }

    /// The address a paired Mac answers on now, found by its fingerprint.
    func address(forFingerprint short: String?) async -> (host: String, port: Int)? {
        guard let short, let mac = found.first(where: { $0.fingerprint == short }) else { return nil }
        let resolved = await resolve(mac)
        guard let host = resolved.host, let port = resolved.port else { return nil }
        return (host, port)
    }
}

/// A continuation resumed once, whichever callback comes first.
private final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) { self.continuation = continuation }

    func resume(_ value: T) {
        lock.lock()
        let taken = continuation
        continuation = nil
        lock.unlock()
        taken?.resume(returning: value)
    }
}

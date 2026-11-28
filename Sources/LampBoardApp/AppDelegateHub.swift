import Combine
import Foundation
import LampBoardCore

/// The Hub's wiring to the server's test routes and the other machines'
/// conversations for ⌘K (M7), apart from the delegate's start.
extension AppDelegate {

    /// The machines' Inboxes; under a fake home, plus the one in
    /// `.lampboard/test-inbox.json` as the machine «test», so the tests and the
    /// screenshots see the Inbox without a `lampd` (D191).
    static func inboxes(_ fleet: AnyPublisher<[String: RegistroInboxJSON.Payload], Never>)
        -> AnyPublisher<[String: RegistroInboxJSON.Payload], Never> {
        guard AppConfig.isUsingHomeOverride else { return fleet }
        let file = AppConfig.homeDirectory.appendingPathComponent(".lampboard/test-inbox.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: file),
              let fixed = try? decoder.decode(RegistroInboxJSON.Payload.self, from: data) else { return fleet }
        return fleet.map { inboxes in inboxes.merging(["test": fixed]) { mine, _ in mine } }.eraseToAnyPublisher()
    }

    /// The Hub's routes on the server: what it shows, opening it, the files
    /// column, and the remote index probe.
    func wireHub(_ server: SignalServer) {
        server.onHubReport = { [weak self] in Self.onMain(timeout: 2) { self?.hub?.report() } }
        server.onHubOpen = { [weak self] id, _ in
            Self.onMain(timeout: 2) {
                self?.hub.map { hub in
                    hub.show(session: id)
                    return true
                }
            } ?? false
        }
        server.onRemoteIndex = { [searchIndex] host, query in
            // One small pass: the newest few transcripts are enough to prove the way,
            // and a test index holds as little of a real machine as it can.
            await AppDelegate.indexRemote(host: host, into: searchIndex, budgetFiles: 5, budgetBytes: 4 << 20)
            let hits = searchIndex.search(query, limit: 20)
            return ["hits": hits.map { ["session": $0.sessionId, "host": $0.host ?? "this Mac"] }]
        }
        server.onHubFiles = { [weak self] body in Self.onMain(timeout: 2) { self?.hub?.applyTest(body) } ?? false }
    }

    /// The other machines' conversations for ⌘K (M7): every two minutes, each
    /// machine's transcripts listed through the panel's ssh and only their new
    /// bytes read, a budget a pass, the newest first.
    func startRemoteIndexing() {
        let index = searchIndex
        remoteIndexTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            while !Task.isCancelled {
                // Read from the defaults, as the line below: no captured self
                // in a task that runs apart (Swift 6's rule, the strict gate's).
                let settings = Preferences()
                let hosts = settings.remoteHosts
                if settings.searchIndexed {
                    for host in hosts { await Self.indexRemote(host: host, into: index) }
                }
                try? await Task.sleep(nanoseconds: 120_000_000_000)
            }
        }
    }

    nonisolated static func indexRemote(host: String, into index: SearchIndex,
                                        budgetFiles: Int = 40, budgetBytes: Int = 8 << 20) async {
        guard let listing = await ProjectSource.ssh(host, RemoteTranscripts.list()) else { return }
        var files = 0, bytes = 0, messages = 0
        for file in RemoteTranscripts.parse(listing) where files < budgetFiles && bytes < budgetBytes {
            guard let start = index.nextOffset(for: file),
                  let script = RemoteTranscripts.read(path: file.path, from: start, limit: 2 << 20),
                  let data = await ProjectSource.sshData(host, script), !data.isEmpty else { continue }
            files += 1; bytes += data.count
            messages += index.ingest(host: host, file: file, from: start, chunk: data) ?? 0
        }
        if files > 0 { Diagnostics.log("index: \(files) transcripts of \(host), \(messages) messages") }
    }

}

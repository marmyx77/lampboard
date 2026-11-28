import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The person's answer carried into the conversation of the agent that asked
/// (§7): one message into the live session's box, Claude Code's own (D81), the
/// same two lines the Mac's panel writes (`PeerBox`).
///
/// Once: a claim is written before the message goes and the result after it,
/// so a restart never sends again, and a claim left without its result is never
/// retried — the conversation is checked instead. A session that is not running
/// gets nothing and nothing is written; the next round tries again, and so the
/// answer arrives when the session next starts. A box that refuses is a failure
/// on the item, tried again on the next round, at most `maxFailures` times. The
/// answer itself is already in the Registro: nothing here can hold it back.
public struct AnswerCourier: Sendable {

    public static let maxFailures = 5
    /// An answer older than this is not carried any more: the question asked
    /// again within it gets the same answer (`RegistroState.answerWindow`).
    public static let window = RegistroState.answerWindow
    /// Who the message is from, in the transcript's `origin.from`.
    public static let sender = "lampboard-registro"

    public let paths: LampDPaths
    let boxes: SessionBoxes

    public init(paths: LampDPaths) {
        self.paths = paths
        boxes = SessionBoxes(directory: paths.claudeDirectory + "/sessions")
    }

    /// What the agent reads: the item, the answer, and what to do with it.
    public static func message(_ entry: RegistroState.Entry) -> String? {
        guard entry.closed?.reason == .answered, let answer = entry.answer?.trimmed, !answer.isEmpty else { return nil }
        let said = entry.item.options.first { $0.id == answer }.map { "\($0.label) (option \($0.id))" } ?? answer
        let title = entry.item.title.split(whereSeparator: \.isNewline).joined(separator: " ")
        let stop = said.last.map { ".!?".contains($0) } == true ? "" : "."
        return "Answer from the person on \(entry.item.id) «\(title)»: \(said)\(stop) "
            + "Act on it; if it no longer applies, say so with lampd item note."
    }

    /// The answers still to carry, and to which session: answered by the
    /// person, never delivered, never left unknown, under the cap, recent, and
    /// with an owner whose conversation is known and still its own.
    public static func due(_ state: RegistroState, now: Date, only: Set<String>? = nil)
        -> [(item: String, session: String, message: String)] {
        state.all.compactMap { entry in
            guard only?.contains(entry.item.id) ?? true,
                  let closed = entry.closed, closed.reason == .answered, now.timeIntervalSince(closed.at) <= window,
                  !entry.delivery.delivered, !entry.delivery.unknown, entry.delivery.failures < maxFailures,
                  entry.ownerGoneTo == nil, let session = entry.item.owner.liveSession,
                  let message = message(entry) else { return nil }
            return (entry.item.id, session, message)
        }
    }

    /// One pass: each due answer whose session has a box now goes, under a
    /// lock of its own so that two processes never both send it.
    @discardableResult
    public func run(now: Date, only: Set<String>? = nil) -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        // Nothing reachable, nothing touched: not even the lock file.
        guard Self.due(store.state(), now: now, only: only).contains(where: { boxes.find($0.session) != nil }) else { return [] }
        return (try? FileLock.with(store.path + ".deliver.lock") { () -> [RegistroEvent] in
            var out: [RegistroEvent] = []
            for due in Self.due(store.state(), now: now, only: only) {
                guard let box = boxes.find(due.session),
                      let wire = PeerBox.wire(token: box.token, content: due.message, from: Self.sender) else { continue }
                let claim = RegistroEvent(at: now, .delivery(item: due.item, session: due.session, outcome: .sending, detail: nil))
                guard (try? store.append(claim)) != nil else { continue }
                out.append(claim)
                let result: RegistroEvent
                switch SessionBoxes.write(wire, to: box.socketPath) {
                case .success:
                    result = RegistroEvent(at: now, .delivery(item: due.item, session: due.session, outcome: .delivered, detail: nil))
                case .failure(let refusal):
                    let why = refusal.reason
                    let tries = (store.state()[due.item]?.delivery.failures ?? 0) + 1
                    let detail = tries >= Self.maxFailures
                        ? "Not delivered after \(tries) tries (\(why)): the agent reads it with lampd item show."
                        : "Not delivered yet (\(why)): tried again on the next round."
                    result = RegistroEvent(at: now, .delivery(item: due.item, session: due.session, outcome: .failed, detail: detail))
                }
                // Unwritten, the claim stands: unknown, and never sent again.
                if (try? store.append(result)) != nil { out.append(result) }
            }
            return out
        }) ?? []
    }
}

/// Claude Code's message boxes on this machine: `<pid>.json` under the
/// sessions folder names the socket, `<pid>.<hex>.key` beside it the key. A box
/// is used only when its process is running and is the one the file was
/// written for (its start time in `/proc`), and the file, the key and the
/// socket are the user's own, never a link — the terms `PeerSender` keeps on
/// the Mac and `RemotePeerScripts` over ssh.
public struct SessionBoxes: Sendable {

    public struct Box: Equatable, Sendable {
        public let socketPath: String
        public let token: String
    }

    /// Why a box did not take the message, in a few words.
    struct Refusal: Error { let reason: String }

    public let directory: String
    public init(directory: String) { self.directory = directory }

    public func find(_ session: String) -> Box? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return nil }
        for name in names where name.hasSuffix(".json") {
            guard let data = readOwn(name, private: false),
                  let address = PeerBox.address(fromSessionFile: data), address.sessionId == session,
                  name == "\(address.pid).json", Self.isLive(pid: address.pid, procStart: address.procStart),
                  let keyName = PeerBox.keyFileName(pid: address.pid, in: names),
                  let key = readOwn(keyName, private: true),
                  let token = PeerBox.token(fromKeyFile: key, procStart: address.procStart),
                  Self.isOwnSocket(address.socketPath) else { continue }
            return Box(socketPath: address.socketPath, token: token)
        }
        return nil
    }

    /// Running, and started when the file says: Linux's start time in clock
    /// ticks, field 22 of `/proc/<pid>/stat`, as Claude Code writes it there.
    static func isLive(pid: Int, procStart: String?) -> Bool {
        guard pid > 0, kill(pid_t(pid), 0) == 0, let procStart, let started = startTime(pid: pid) else { return false }
        return started == procStart
    }

    public static func startTime(pid: Int) -> String? {
        guard let stat = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8),
              let close = stat.lastIndex(of: ")") else { return nil }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        return fields.count > 19 ? String(fields[19]) : nil
    }

    private func readOwn(_ name: String, private: Bool) -> Data? {
        let path = directory + "/" + name
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(),
              !`private` || info.st_mode & 0o077 == 0, info.st_size <= 65_536 else { return nil }
        return FileManager.default.contents(atPath: path)
    }

    static func isOwnSocket(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK && info.st_uid == getuid()
    }

    /// Writes the two lines, closes its half and waits a moment for the box to
    /// close its own. The box says nothing back (measured): written whole is
    /// taken, and saying otherwise then would make a second one.
    static func write(_ wire: Data, to path: String, timeout: TimeInterval = 3) -> Result<Void, Refusal> {
        guard let fd = UnixSocket.connect(path) else { return .failure(Refusal(reason: String(cString: strerror(errno)))) }
        defer { close(fd) }
        var limit = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        guard UnixSocket.sendAll(fd, Array(wire)) else { return .failure(Refusal(reason: "the box closed before the message was written")) }
        _ = shutdown(fd, Int32(SHUT_WR))
        let end = Date().addingTimeInterval(timeout)
        while Date() < end, UnixSocket.readable(fd, timeout: end.timeIntervalSinceNow) {
            guard UnixSocket.readSome(fd) != nil else { break }
        }
        return .success(())
    }
}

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
/// answer arrives when the session next starts. Which session is `ItemReach.route`'s
/// answer at that moment, the one the item's page shows. A box that refuses is a failure
/// on the item, tried again on the next round, at most `maxFailures` times. The
/// answer itself is already in the Registro: nothing here can hold it back.
///
/// An undo goes the same way to the agent that decided, and an item the person
/// gave to an agent goes to that agent's conversation, with a claim of its own
/// (`handed`): the item leaves the list when the conversation has it.
public struct AnswerCourier: Sendable {

    public static let maxFailures = RegistroState.AnswerDelivery.maxFailures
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
    /// One that comes late says when it was given: the world may have moved since.
    public static func message(_ entry: RegistroState.Entry, now: Date? = nil, pictures: [String] = [], resolve: Bool = false) -> String? {
        let late = entry.closed.flatMap { closed -> String? in
            guard let now, now.timeIntervalSince(closed.at) > lateAfter else { return nil }
            return " It was given at \(ISO8601DateFormatter().string(from: closed.at)) and could not reach you before."
        } ?? ""
        if entry.closed?.reason == .undone {
            return "Undo from the person on \(entry.item.id) «\(Self.title(entry))». Put it back as it was; "
                + "if it cannot be put back, say why with lampd item note." + late + closing(entry.item.id, resolve: resolve)
        }
        guard entry.closed?.reason == .answered, let answer = entry.answer?.trimmed, !answer.isEmpty else { return nil }
        let said = entry.item.options.first { $0.id == answer }.map { "\($0.label) (option \($0.id))" } ?? answer
        let title = Self.title(entry)
        let with = pictures.isEmpty ? "" : "\nPictures: " + pictures.joined(separator: ", ")
        let stop = said.last.map { ".!?".contains($0) } == true ? "" : "."
        return "Answer from the person on \(entry.item.id) «\(title)»: \(said)\(stop) "
            + "Act on it; if it no longer applies, say so with lampd item note." + late + with + closing(entry.item.id, resolve: resolve)
    }

    /// What every message of the person's ends with: how to answer it, how to say
    /// it is settled, and in which language.
    /// Never with a command the guard denies where that agent works.
    static func closing(_ id: String, resolve: Bool) -> String {
        "\nTo reply: lampd item say --item \(id) --text \"…\" (add --back if it is the person's turn again)."
            + (resolve ? " When it is settled: lampd item resolve --item \(id) --text \"what came of it\"." : "")
            + "\nReply in the language of their message."
    }

    /// A message of the person's in an item's conversation, or an answer taken back.
    static func note(_ message: ItemMessage, in entry: RegistroState.Entry, paths: LampDPaths, resolve: Bool = false) -> String {
        let id = entry.item.id
        if message.what == "takeback" {
            return "The person took their answer back on \(id) «\(title(entry))». Stop what it started and wait for the next one; "
                + "if something cannot be put back, say so." + closing(id, resolve: resolve)
        }
        let files = ItemFiles(paths: paths)
        let pictures = (message.files ?? []).compactMap { files.path(item: id, file: $0.id) }
        return "Message from the person on \(id) «\(title(entry))»: \(message.text)"
            + (pictures.isEmpty ? "" : "\nPictures: " + pictures.joined(separator: ", ")) + closing(id, resolve: resolve)
    }

    /// The messages still to carry: the person's words and what takes an answer back.
    public static func messages(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [(entry: RegistroState.Entry, word: RegistroState.Word)] {
        state.all.filter { only?.contains($0.item.id) ?? true }.flatMap { entry in
            entry.thread.filter { word in
                word.message.by == "you" && (word.message.what == nil || word.message.what == "takeback")
                    && now.timeIntervalSince(max(word.message.at, word.way.from ?? word.message.at)) <= window
                    && !word.way.delivered && !word.way.unknown && word.way.failures < maxFailures
            }.map { (entry, $0) }
        }
    }

    /// A delivery later than this says so to the agent.
    static let lateAfter: TimeInterval = 3600

    static func title(_ entry: RegistroState.Entry) -> String {
        entry.item.title.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    /// What the agent an item is given to reads: the item, what it says, and
    /// what to do with it.
    public static func gift(_ entry: RegistroState.Entry) -> String {
        let item = entry.item
        var parts = ["From the person's Inbox, given to you: \(item.id) «\(title(entry))» [\(item.owner.project)]."]
        if let detail = item.detail?.trimmed.nilIfEmpty { parts.append(String(detail.prefix(2000))) }
        if let step = item.step { parts.append("The step: \(step)") }
        if let link = item.link { parts.append("The link: \(link.url)") }
        parts.append(item.kind == .problem
            ? "It leaves the Inbox when its check passes, not on your word."
            : "Decide it under the project's rules and write the decision in the Registro (lampd item new --kind decided); "
                + "if only the person can, ask them with lampd item new.")
        return parts.joined(separator: "\n")
    }

    /// The gifts still to carry: given, not delivered, not left unknown, under
    /// the cap. A problem that came back, or an item closed meanwhile, is not.
    public static func gifts(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [RegistroState.Entry] {
        state.all.filter { entry in
            only?.contains(entry.item.id) ?? true && entry.isOpen && entry.givenTo != nil && entry.givenTo != "you"
                && !entry.gift.delivered && !entry.gift.unknown && entry.gift.failures < maxFailures
                && now.timeIntervalSince(entry.givenAt ?? now) <= window
        }
    }

    /// The answers and undos still to carry: the person's, never delivered, never
    /// left unknown, under the cap, recent, and not put away.
    public static func due(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [RegistroState.Entry] {
        state.all.filter { entry in
            guard only?.contains(entry.item.id) ?? true,
                  let closed = entry.closed, closed.reason == .answered || closed.reason == .undone else { return false }
            return now.timeIntervalSince(max(closed.at, entry.delivery.from ?? closed.at)) <= window && !entry.delivery.delivered && !entry.delivery.unknown
                && !entry.delivery.dropped && entry.delivery.failures < maxFailures && message(entry) != nil
        }
    }

    /// One pass: each due answer and gift whose session has a box now goes,
    /// under a lock of its own so that two processes never both send it.
    @discardableResult
    public func run(now: Date, only: Set<String>? = nil) -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        // Nothing reachable, nothing touched: not even the lock file.
        let state = store.state()
        guard answerTrips(state, now: now, only: only).contains(where: { boxes.find($0.session) != nil })
                || giftTrips(state, now: now, only: only).contains(where: { boxes.find($0.session) != nil })
                || messageTrips(state, now: now, only: only).contains(where: { boxes.find($0.session) != nil })
                || nudges(state, now: now, only: only).contains(where: { boxes.find($0.session) != nil }) else { return [] }
        return (try? FileLock.with(store.path + ".deliver.lock") { () -> [RegistroEvent] in
            var out: [RegistroEvent] = []
            for due in answerTrips(store.state(), now: now, only: only) {
                out += carry(due.message, to: due.session, in: store, now: now,
                             tries: { $0[due.item]?.delivery.failures ?? 0 }) { outcome, detail in
                    .delivery(item: due.item, session: due.session, outcome: outcome, detail: detail)
                }
            }
            for trip in messageTrips(store.state(), now: now, only: only) {
                out += carry(trip.message, to: trip.session, in: store, now: now,
                             tries: { $0[trip.item]?.thread.first { $0.message.id == trip.id }?.way.failures ?? 0 },
                             gaveUp: "send it again, or say it there.") { outcome, detail in
                    .carried(item: trip.item, message: trip.id, session: trip.session, outcome: outcome, detail: detail)
                }
            }
            for nudge in nudges(store.state(), now: now, only: only) {
                // Once: written before it goes, whatever comes of it.
                guard let box = boxes.find(nudge.session), let wire = PeerBox.wire(token: box.token, content: nudge.message, from: Self.sender) else { continue }
                let event = RegistroEvent(at: now, .nudged(item: nudge.item, session: nudge.session))
                guard (try? store.append(event)) != nil else { continue }
                _ = SessionBoxes.write(wire, to: box.socketPath)
                out.append(event)
            }
            for trip in giftTrips(store.state(), now: now, only: only) {
                out += carry(trip.message, to: trip.session, in: store, now: now, tries: { $0[trip.item]?.gift.failures ?? 0 },
                             gaveUp: "give it to another agent.") { outcome, detail in
                    .handed(item: trip.item, session: trip.session, outcome: outcome, detail: detail)
                }
            }
            return out
        }) ?? []
    }

    /// Each answer and the conversation it goes to, when this machine knows one:
    /// the route its page shows.
    public func answerTrips(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [(item: String, session: String, message: String)] {
        let due = Self.due(state, now: now, only: only)
        guard !due.isEmpty else { return [] }
        let reach = ItemReach(paths: paths, state: state)
        return due.compactMap { entry in
            let route = reach.route(entry)
            guard let session = route.session,
                  let message = Self.message(entry, now: now, pictures: pictures(entry), resolve: resolves(route)) else { return nil }
            return (entry.item.id, session, message)
        }
    }

    private func resolves(_ route: ItemRoute) -> Bool { GuardPresence.allows("resolve", folder: route.folder, paths: paths) }

    /// The pictures sent with the answer that stands.
    private func pictures(_ entry: RegistroState.Entry) -> [String] {
        guard let at = entry.closed?.at else { return [] }
        let files = ItemFiles(paths: paths)
        return entry.thread.filter { $0.message.what == "files" && $0.message.at == at }.flatMap { $0.message.files ?? [] }
            .compactMap { files.path(item: entry.item.id, file: $0.id) }
    }

    /// Each message and the conversation it goes to.
    private func messageTrips(_ state: RegistroState, now: Date, only: Set<String>?) -> [(item: String, id: String, session: String, message: String)] {
        let due = Self.messages(state, now: now, only: only)
        guard !due.isEmpty else { return [] }
        let reach = ItemReach(paths: paths, state: state)
        return due.compactMap { entry, word in
            let route = reach.route(entry)
            guard let session = route.session else { return nil }
            return (entry.item.id, word.message.id, session, Self.note(word.message, in: entry, paths: paths, resolve: resolves(route)))
        }
    }

    /// The agents to remind, once: words picked up, nothing said since, its
    /// conversation running.
    func nudges(_ state: RegistroState, now: Date, only: Set<String>? = nil) -> [(item: String, session: String, message: String)] {
        let due = state.all.filter { entry in
            guard only?.contains(entry.item.id) ?? true, entry.isWithAgent, let way = entry.way, way.nudged == nil,
                  let picked = way.picked else { return false }
            return now.timeIntervalSince(picked) >= ItemTrip.nudgeAfter && now.timeIntervalSince(picked) <= Self.window
        }
        guard !due.isEmpty else { return [] }
        let reach = ItemReach(paths: paths, state: state)
        return due.compactMap { entry in
            let route = reach.route(entry)
            guard route.kind == .live, let session = route.session else { return nil }
            return (entry.item.id, session, "The person is still waiting on \(entry.item.id) «\(Self.title(entry))»: you took their words up and nothing has settled it."
                + Self.closing(entry.item.id, resolve: resolves(route)))
        }
    }

    /// Each gift and the conversation it goes to, when this machine knows one.
    private func giftTrips(_ state: RegistroState, now: Date, only: Set<String>?) -> [(item: String, session: String, message: String)] {
        let gifts = Self.gifts(state, now: now, only: only)
        guard !gifts.isEmpty else { return [] }
        let reach = ItemReach(paths: paths, state: state)
        return gifts.compactMap { entry in
            guard let to = entry.givenTo, let session = reach.conversation(of: to, project: entry.item.owner.project) else { return nil }
            return (entry.item.id, session, Self.gift(entry))
        }
    }

    /// One message into one box: the claim, the send, the result.
    private func carry(_ message: String, to session: String, in store: RegistroStore, now: Date,
                       tries: (RegistroState) -> Int, gaveUp: String = "the agent reads it with lampd item show.",
                       _ event: (DeliveryOutcome, String?) -> RegistroEvent.Change) -> [RegistroEvent] {
        guard let box = boxes.find(session),
              let wire = PeerBox.wire(token: box.token, content: message, from: Self.sender) else { return [] }
        let claim = RegistroEvent(at: now, event(.sending, nil))
        guard (try? store.append(claim)) != nil else { return [] }
        let result: RegistroEvent
        switch SessionBoxes.write(wire, to: box.socketPath) {
        case .success:
            result = RegistroEvent(at: now, event(.delivered, nil))
        case .failure(let refusal):
            let why = refusal.reason
            let count = tries(store.state()) + 1
            result = RegistroEvent(at: now, event(.failed, count >= Self.maxFailures
                ? "Not delivered after \(count) tries (\(why)): \(gaveUp)"
                : "Not delivered yet (\(why)): tried again on the next round."))
        }
        // Unwritten, the claim stands: unknown, and never sent again.
        return (try? store.append(result)) != nil ? [claim, result] : [claim]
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

    /// A process of this pid is there: said from the file's name, before the file is read.
    static func exists(_ pid: Int) -> Bool { pid > 0 && kill(pid_t(pid), 0) == 0 }

    func readOwn(_ name: String, private: Bool) -> Data? {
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

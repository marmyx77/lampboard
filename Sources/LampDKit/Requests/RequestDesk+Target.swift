// Follows Paperclip's server/src/services/issue-thread-interactions.ts at dadbc495,
// `assertRequestConfirmationTargetIsCurrent`, `expireStaleRequestConfirmationTarget`,
// `buildStaleTargetResult` and `withAcceptanceReadiness`. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: files and commits read by `lampd`; see Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A request about a thing at a version (A-I09): bound when it is asked, looked at when it is
/// answered, expired when the thing moved under the person's eyes (A-I10).
extension RequestDesk {

    static let staleOutcome = "stale_target"
    /// The word of a thread that tells an agent its question was answered too late.
    static let changedWord = "changed"
    /// What a choice came to, beside its answer; by an agent, words the person let it say.
    static let outcomeWord = "outcome"

    enum Binding {
        case bound(RequestBound)
        case refused(String)
    }

    // theirs: server/src/services/issue-thread-interactions.ts#assertRequestConfirmationTargetIsCurrent at dadbc495
    /// Each target at its version now. One its author read at another version is refused: it
    /// is not what the person would judge.
    func bind(_ request: ItemRequest, of project: String, by asker: RequestAsker) -> Binding {
        let place = WorkFolder(paths: paths, asker: asker, project: project)
        var rows: [RequestBound.Row] = []
        for placed in request.targets {
            var target = placed.target
            guard target.isLookedAt else { rows.append(.init(place: placed.place, target: target)); continue }
            if let why = target.folder.flatMap(place.refusal) { return .refused("\(placed.place): \(why)") }
            // The time first: a file changed while it is read has another one after.
            let stamp = Self.stamp(target)
            switch reader.look(target) {
            case .cannotTell(let why): return .refused("\(placed.place): \(why)")
            case .gone: return .refused("\(placed.place): \(target.name) is not there")
            case .at(let version):
                if let read = target.revision, read != version {
                    return .refused("\(placed.place): \(target.name) is at \(Self.short(version)) now, and not at \(Self.short(read)): read it again, then ask")
                }
                target.revision = version
                rows.append(.init(place: placed.place, target: target, isKept: keep(target), stamp: stamp))
            }
        }
        return .bound(RequestBound(rows: rows))
    }

    /// The bytes as the person is shown them; a copy that cannot be kept binds all the same.
    private func keep(_ target: ItemTarget) -> Bool {
        guard target.kind == .file, let folder = target.folder, let path = target.path, let data = TargetReader.file(folder, path),
              TargetReader.sha256(data) == target.revision else { return false }
        return (try? TargetCopies(paths: paths).keep(data)) ?? false
    }

    static func stamp(_ target: ItemTarget) -> String? {
        guard target.kind == .file, let folder = target.folder, let path = target.path, let real = TargetReader.inside(folder, path),
              let facts = try? FileManager.default.attributesOfItem(atPath: real), let size = facts[.size] as? NSNumber, let at = facts[.modificationDate] as? Date else { return nil }
        return "\(size) \(at.timeIntervalSince1970)"
    }

    static func short(_ version: String) -> String { String(version.prefix(12)) }

    // MARK: looked at again

    enum Look: Equatable {
        case same
        case moved(now: String?)
        case cannotTell(String)
    }

    func look(_ row: RequestBound.Row) -> Look {
        guard row.target.isLookedAt else { return .same }
        switch reader.look(row.target) {
        case .at(let version): return version == row.target.revision ? .same : .moved(now: version)
        case .gone: return .moved(now: nil)
        case .cannotTell(let why): return .cannotTell(why)
        }
    }

    /// Why an answer is not taken for what it is about, before it is read: what moved expires
    /// the request, with the verdicts already given.
    func targetRefusal(_ row: Engine.Request, _ store: Store, now: Date) throws -> String? {
        guard let bound = RequestBound(row.bound), let whole = bound.whole else { return nil }
        switch look(whole) {
        case .same: return nil
        case .cannotTell(let why): return "what it is about cannot be looked at now: \(why)"
        case .moved(let version):
            _ = try expireStale(row, bound, whole, now: version, store, at: now)
            return Self.words(whole.target, now: version) + ": its agent is told to ask again"
        }
    }

    /// One thing of a list that moved: its verdict is not taken, the others' are.
    func thingRefusal(_ row: Engine.Request, _ things: [String]) -> String? {
        guard let bound = RequestBound(row.bound) else { return nil }
        let problems = things.compactMap { id -> String? in
            guard let thing = bound.thing(id) else { return nil }
            switch look(thing) {
            case .same: return nil
            case .cannotTell(let why): return "\(id) cannot be looked at now: \(why)"
            case .moved(let version): return "\(id): " + Self.words(thing.target, now: version)
            }
        }
        return problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    static func words(_ target: ItemTarget, now version: String?) -> String {
        let was = target.revision.map { " at \(short($0))" } ?? ""
        return version.map { "\(target.name) changed since it was asked: it was asked of it\(was), it is at \(short($0)) now" } ?? "\(target.name) was asked of\(was) and is no more"
    }

    // theirs: server/src/services/issue-thread-interactions.ts#expireStaleRequestConfirmationTarget at dadbc495
    @discardableResult
    func expireStale(_ row: Engine.Request, _ bound: RequestBound, _ whole: RequestBound.Row, now version: String?, _ store: Store, at now: Date) throws -> Bool {
        let result = Self.closing(over: row.result, ["outcome": .string(Self.staleOutcome), "staleTarget": whole.target.json])
        var current = bound
        if let at = current.rows.firstIndex(of: whole) { current.rows[at].target.revision = version }
        let won = try store.write { tx -> Bool in
            guard try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: .expire, by: "target moved", change: {
                $0.result = result
                $0.bound = current.json
                $0.resolvedBy = "lampd"
                $0.resolvedAt = now
            }).won != nil else { return false }
            // Told once, and only here: the person answered, and its agent would wait for ever.
            let told = ItemMessage(id: "m-" + UUID().uuidString.lowercased(), by: "rule", name: "lampd", text: Self.words(whole.target, now: version), at: now, what: Self.changedWord)
            try tx.post(RegistroEvent(at: now, .said(item: row.item, message: told, back: nil)))
            try tx.post(RegistroEvent(at: now, .closed(item: row.item, reason: .staleTarget, by: "lampd")))
            return true
        }
        _ = try? store.flush([.registro])
        return won
    }

    /// Which of the pending ones moved, written beside what they are bound to, so that a row
    /// says so before the person answers. Nothing closes here and nobody is told: the question
    /// is the person's until they answer it. A file that kept its size and time is not read.
    /// - Returns: the items whose word changed.
    @discardableResult
    public func markMoved(_ state: RegistroState) throws -> [String] {
        guard Store.exists(paths) else { return [] }
        let store = try Store.open(paths)
        var out: [String] = []
        for row in try store.read({ try $0.all(Engine.Request.self, where: "state = 'pending' AND bound IS NOT NULL", order: "createdAt, item") }) {
            guard state[row.item]?.isOpen == true, var bound = RequestBound(row.bound), let before = row.bound else { continue }
            for at in bound.rows.indices {
                let (changed, now) = moved(bound.rows[at])
                bound.rows[at].isChanged = changed
                bound.rows[at].now = changed ? now : nil
                bound.rows[at].nowStamp = changed ? Self.stamp(bound.rows[at].target) : nil
            }
            guard bound.json != before else { continue }
            let won = try? store.write { tx in
                try tx.claim(Engine.Request.self, row.item, column: "bound", seen: .text(try Self.text(before)), set: ["bound": .text(try Self.text(bound.json))], by: "target moved")
            }
            if won == true { out.append(row.item) }
        }
        return out
    }

    /// Whether it moved, and the version it is at now.
    private func moved(_ row: RequestBound.Row) -> (Bool, String?) {
        if let stamp = row.stamp, Self.stamp(row.target) == stamp { return (false, nil) }
        // One that cannot be looked at is as it was said last.
        switch look(row) {
        case .same: return (false, nil)
        case .moved(let now): return (true, now)
        case .cannotTell: return (row.isChanged, row.now)
        }
    }

    // MARK: the version that was asked of

    public enum Revision: Equatable {
        case bytes(Data)
        case refused(String)
    }

    /// The bytes a request was asked of, whatever the file is now (A-I09).
    /// - Parameter sha: of which of its targets; its own, or its only one, when nil.
    public func revision(_ item: String, sha: String? = nil) throws -> Revision {
        if let sha, !ItemTarget.isHex(sha, 64) { return .refused("--sha is sixty-four hexadecimal digits") }
        guard RegistroStore(paths: paths).state()[item] != nil else { return .refused("no such item: \(item)") }
        guard let row = try load(item)?.row, let bound = RequestBound(row.bound) else { return .refused("\(item) is about nothing that is kept") }
        // As it was asked of, which a request that expired keeps in its result.
        let asked = Self.asked(row, bound).filter { $0.target.kind == .file }
        guard let one = sha.map({ sha in asked.first { $0.target.revision == sha } }) ?? (asked.first { $0.place == PlacedTarget.whole } ?? (asked.count == 1 ? asked[0] : nil)) else {
            return .refused(sha == nil ? "say which with --sha" : "\(item) was not asked of that version")
        }
        guard one.isKept, let data = one.target.revision.flatMap({ TargetCopies(paths: paths).read($0) }) else { return .refused("that version's bytes are not kept") }
        return .bytes(data)
    }

    private static func asked(_ row: Engine.Request, _ bound: RequestBound) -> [RequestBound.Row] {
        guard case .object(let fields)? = row.result, let old = fields["staleTarget"].flatMap(ItemTarget.read) else { return bound.rows }
        return bound.rows.map { $0.place == PlacedTarget.whole ? .init(place: $0.place, target: old, isKept: $0.isKept) : $0 }
    }

    // MARK: readiness

    // theirs: server/src/services/issue-thread-interactions.ts#withAcceptanceReadiness at dadbc495
    /// Whether the run that asks is still at work: what it asks a yes of may still change
    /// (A-I28). A no, a verdict, an answer and work proposed wait for nothing.
    static func isPreparing(_ row: Engine.Request, _ tx: StoreTransaction) throws -> Bool {
        guard row.state == .pending, row.kind == .requestConfirmation || row.kind == .requestCheckboxConfirmation,
              let run = try row.sourceRun.flatMap({ try tx.get(Engine.Run.self, $0) }) else { return false }
        return [.running, .stopping, .settling].contains(run.state)
    }

    /// The pending ones whose yes waits for their run.
    public func preparing() -> Set<String> {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        return (try? store.read { tx in
            Set(try tx.all(Engine.Request.self, where: "state = 'pending' AND sourceRun IS NOT NULL").filter { try Self.isPreparing($0, tx) }.map(\.item))
        }) ?? []
    }

    static let preparingWords = "the run that asks is still at work: what it asks of may still change. Try again when it ends; a no is taken now"
}

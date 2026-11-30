import Foundation
import LampBoardCore

/// `lampd task live|log|quiet`: a run followed, and what the person says of one
/// that is quiet. `--json` is what the Mac reads; the phone reads the same over `v1`.
///
///   lampd task live [--id <task> [--run <n>]] [--json]
///   lampd task log --id <task> [--run <n>] [--try <n>] [--from <place> | --before <place>] [--limit <n>]
///                  [--show all|tools|errors] [--find <words>] [--follow] [--json | --raw]
///   lampd task quiet --id <task> [--run <n>] --wait <minutes> | --fine
public struct RunCommand {

    public struct Output: Equatable {
        public var text: String
        public var code: Int32
        public init(_ text: String, code: Int32 = 0) {
            self.text = text
            self.code = code
        }
    }

    let paths: LampDPaths
    let environment: [String: String]

    public init(paths: LampDPaths, environment: [String: String]) {
        self.paths = paths
        self.environment = environment
    }

    /// The run named, or the task's last.
    func name(_ options: Options) -> Result<RunName, Refused> {
        guard let id = options.value("id"), RunName("\(id)#1") != nil else { return .failure(Refused("--id <task>")) }
        if let n = options.value("run") {
            guard let name = RunName("\(id)#\(n)") else { return .failure(Refused("--run <n>")) }
            return .success(name)
        }
        let last = RunLogReader(paths: paths).known(id).runs.last?.n
        return .success(RunName(execution: id, n: last ?? 1))
    }

    struct Refused: Error, Equatable {
        let why: String
        init(_ why: String) { self.why = why }
    }

    static func json<T: Encodable>(_ value: T) -> String {
        (try? V1Codec.encoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    // MARK: live

    /// `lampd task live|log|quiet`.
    public func run(_ verb: String, _ arguments: [String], now: Date = Date(), write: (String) -> Bool) -> Output {
        switch verb {
        case "live": return live(arguments, now: now)
        case "quiet": return quiet(arguments, now: now)
        default: return log(arguments, write: write)
        }
    }

    public func live(_ arguments: [String], now: Date) -> Output {
        let options = Options(arguments)
        var query = RunsQuery()
        if options.value("id") != nil || options.flag("id") {
            switch name(options) {
            case .success(let name): query.run = name.text
            case .failure(let refused): return Output(refused.why, code: 2)
            }
        }
        switch RunBoard(paths: paths).payload(query, now: now) {
        case .failure(let failure): return Output(failure.message, code: 1)
        case .success(let payload):
            if options.flag("json") { return Output(Self.json(payload)) }
            return Output(payload.runs.isEmpty ? "no run is going" : payload.runs.map(Self.line).joined(separator: "\n"))
        }
    }

    static func line(_ row: RunRow) -> String {
        var out = "\(row.run)  \(row.state)"
        if let project = row.project { out += "  [\(project)\(row.role.map { "/" + $0 } ?? "")]" }
        if row.tries > 1 { out += "  try \(row.attempt) of \(row.tries)" }
        if let live = row.live {
            out += "  \(live.tool ?? live.message)"
            if let words = live.words { out += "  «\(words)»" }
        }
        if let seconds = row.quiet.seconds, row.quiet.level == .suspicious || row.quiet.level == .critical { out += "  quiet for \(seconds / 60) min" }
        if let until = row.quiet.snoozedUntil { out += "  looked at again at \(RunLogStamp.text(until))" }
        if let text = row.finalText { out += "\n" + text }
        return out
    }

    // MARK: log

    /// - Parameter write: to standard output; false when nobody reads it any more.
    public func log(_ arguments: [String], now: () -> Date = Date.init, pause: TimeInterval = 0.5, write: (String) -> Bool) -> Output {
        let options = Options(arguments)
        let name: RunName
        switch self.name(options) {
        case .success(let found): name = found
        case .failure(let refused): return Output(refused.why, code: 2)
        }
        func number(_ key: String) -> Int?? { options.value(key).map { Int($0) } }
        for key in ["try", "from", "before", "limit"] {
            if let value = number(key), value == nil { return Output("--\(key) is a number", code: 2) }
        }
        let reader = RunLogReader(paths: paths)
        if options.flag("raw") {
            let there = reader.raw(name, attempt: number("try") ?? nil, from: (number("from") ?? nil) ?? 0) { write(String(decoding: $0, as: UTF8.self)) }
            return there ? Output("") : Output("no log of \(name.text)", code: 1)
        }
        var show: RunLogQuery.Show?
        if let said = options.value("show") {
            guard let read = RunLogQuery.Show(rawValue: said) else { return Output("--show all|tools|errors", code: 2) }
            show = read
        }
        var query = RunLogQuery(run: name.text, attempt: number("try") ?? nil, from: number("from") ?? nil, before: number("before") ?? nil,
                                limit: number("limit") ?? nil, show: show, find: options.value("find"))
        if let problem = query.problem { return Output(problem, code: 2) }
        while true {
            switch reader.page(query, now: now()) {
            case .failure(let failure): return Output(failure.message, code: 1)
            case .success(let page):
                let text = options.flag("json") ? Self.json(page) + "\n" : Self.text(page)
                if !text.isEmpty, !write(text) { return Output("") }
                guard options.flag("follow"), page.more || page.state == .live || page.state == .none else { return Output("") }
                // The same attempt to its end, whatever begins meanwhile.
                query.attempt = page.state == .none ? query.attempt : page.attempt
                query.before = nil
                query.from = page.next
                if !page.more { Thread.sleep(forTimeInterval: pause) }
            }
        }
    }

    static func text(_ page: RunLogPage) -> String {
        var lines = page.entries.map(line)
        for gap in page.gaps { lines.append("          the log has nothing between \(gap.after) and \(gap.before)") }
        for damage in page.damaged { lines.append("          \(damage.bytes) bytes after \(damage.after) cannot be read") }
        if page.state == .cut { lines.append("          it ended without a last word" + (page.torn > 0 ? ": \(page.torn) bytes of a record that was not finished" : "")) }
        if page.state == .gone { lines.append("          the log was kept for \(page.keptDays) days") }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    static func line(_ entry: RunLogEntry) -> String {
        let time = RunLogStamp.text(entry.at).dropFirst(11).prefix(8)
        let words = entry.tool.map { entry.text.isEmpty ? $0 : "\($0) \(entry.text)" } ?? entry.text
        let mark = [.error: "! ", .stderr: "! ", .tool: "> ", .output: "< ", .thinking: "~ ", .note: "- "][entry.kind] ?? "  "
        return "\(time)  \(mark)\(words)" + (entry.cut.map { " … \($0) characters more" } ?? "")
    }

    // MARK: quiet

    public func quiet(_ arguments: [String], now: Date) -> Output {
        // A run does not speak for the person about itself, nor about another.
        if environment[RunEnvironment.mark] != nil || environment["CLAUDECODE"] != nil {
            return Output("only the person says a quiet run is to be left alone", code: 3)
        }
        let options = Options(arguments)
        let name: RunName
        switch self.name(options) {
        case .success(let found): name = found
        case .failure(let refused): return Output(refused.why, code: 2)
        }
        let quiet: RunQuiet
        if options.flag("fine"), options.value("wait") == nil { quiet = RunQuiet(run: name.text, decision: .dismissed) } else {
            guard !options.flag("fine"), let minutes = options.value("wait").flatMap(Int.init), (1...10_080).contains(minutes) else {
                return Output("--wait <minutes> or --fine", code: 2)
            }
            quiet = RunQuiet(run: name.text, decision: .goOn, until: now.addingTimeInterval(Double(minutes) * 60))
        }
        if let failure = RunBoard(paths: paths).decide(quiet, by: options.value("device") ?? "lampd task quiet", now: now) {
            return Output(failure.message, code: 1)
        }
        return Output(quiet.until.map { "looked at again at \(RunLogStamp.text($0))" } ?? "not raised again for \(name.text)")
    }
}

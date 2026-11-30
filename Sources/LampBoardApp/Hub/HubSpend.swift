import Combine
import Foundation
import LampBoardCore

/// The Usage page's link to the machines (D293): each machine keeps its own ledger and
/// its own caps; the page shows them together, and says which did not answer.
@MainActor
final class HubSpend: ObservableObject {

    struct Wish: Equatable {
        var tab = SpendPage.Tab.overview
        var period = SpendPage.Period.days7
        var from = HubClock.now().addingTimeInterval(-5 * 86_400)
        var to = HubClock.now()
        var by = CostGrouping.role
        var project: String?
    }

    @Published var wish = Wish()
    @Published private(set) var caps: [String: SpendCaps] = [:]
    @Published private(set) var usage: [String: SpendUsage] = [:]
    @Published private(set) var accounts: [String: [SpendAccount]] = [:]
    @Published private(set) var gaps: [String: CostQuality] = [:]
    /// The machines that did not answer, and why.
    @Published private(set) var problems: [String: String] = [:]
    @Published private(set) var loading = false
    @Published var refused: String?
    @Published var toast: (text: String, undo: (() -> Void)?)?
    /// A cap being changed, or a new one: its id, or its scope.
    @Published var editing: String?
    @Published var adding = false
    @Published var opened: String?
    @Published var day: String?
    @Published var table = false
    @Published var fee: String?
    @Published private(set) var parts: [String: [SpendPage.Line.Part]] = [:]
    /// What is typed for a raise, by cap.
    @Published var raise: [String: String] = [:]

    /// The machines whose lampd answers now.
    var hosts: () -> [String] = { [] }
    private let send: (MacToNode, String) -> Bool
    private var waiting: [String: CheckedContinuation<SpendAnswer?, Never>] = [:]
    private var watch: AnyCancellable?
    private var toastTask: Task<Void, Never>?

    static let patience: TimeInterval = 12

    init(answers: AnyPublisher<SpendAnswer, Never>, send: @escaping (MacToNode, String) -> Bool) {
        self.send = send
        watch = answers.receive(on: RunLoop.main).sink { [weak self] answer in self?.waiting.removeValue(forKey: answer.id)?.resume(returning: answer) }
    }

    func ask(_ ask: SpendAsk, host: String) async -> SpendAnswer? {
        var ask = ask
        ask.zone = ask.zone ?? TimeZone.current.identifier
        return await withCheckedContinuation { continuation in
            waiting[ask.id] = continuation
            guard send(MacToNode(spend: ask, at: Date()), host) else {
                waiting.removeValue(forKey: ask.id)?.resume(returning: nil)
                return
            }
            let id = ask.id
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.patience))
                self?.waiting.removeValue(forKey: id)?.resume(returning: nil)
            }
        }
    }

    // MARK: reading

    /// Every machine that answers or ever did: one that went quiet is said, not forgotten.
    var known: [String] { Set(hosts()).union(caps.keys).sorted() }

    private func each(_ ask: SpendAsk, _ take: (String, SpendAnswer) -> Void) async {
        for host in known {
            var mine = ask
            mine.id = UUID().uuidString
            if let answer = await self.ask(mine, host: host), answer.ok { take(host, answer); problems[host] = nil }
            else { problems[host] = hosts().contains(host) ? "\(host)'s lampd did not answer: it may be older than this LampBoard." : "\(host) does not answer." }
        }
    }

    func reloadCaps() async { await each(SpendAsk(.caps)) { if caps[$0] != $1.caps { caps[$0] = $1.caps } } }

    private var spanned: SpendAsk {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let custom = wish.period == .custom
        return SpendAsk(.usage, period: custom ? nil : wish.period.rawValue, from: custom ? day.string(from: wish.from) : nil, to: custom ? day.string(from: wish.to) : nil,
                        by: wish.by, project: wish.project)
    }

    var datesWrong: Bool { wish.period == .custom && Calendar.current.startOfDay(for: wish.from) > Calendar.current.startOfDay(for: wish.to) }

    func reload() async {
        loading = true
        defer { loading = false }
        await reloadCaps()
        switch wish.tab {
        case .overview:
            guard !datesWrong else { return }
            let asked = wish
            await each(spanned) { if asked == wish { usage[$0] = $1.usage } }
            await each(SpendAsk(.gaps, period: "month")) { gaps[$0] = $1.gaps }
        case .caps: break
        case .accounts: await each(SpendAsk(.accounts, period: "month")) { accounts[$0] = $1.accounts }
        case .gaps: await each(SpendAsk(.gaps, period: "month")) { gaps[$0] = $1.gaps }
        }
    }

    /// A line opened, by model where it is split that way.
    func open(_ line: SpendPage.Line) async {
        opened = opened == line.id ? nil : line.id
        guard opened == line.id, parts[line.id] == nil, [.role, .project, .account].contains(wish.by) else { return }
        var ask = spanned
        ask.verb = .split
        ask.by = nil
        let key = String(line.id.drop { $0 != ":" }.dropFirst())
        switch wish.by {
        case .role:
            let cut = key.lastIndex(of: "/")
            ask.project = cut.map { String(key[..<$0]) } ?? key
            ask.role = cut.map { String(key[key.index(after: $0)...]) }
        case .project: ask.project = key
        default: ask.account = key
        }
        var rows: [[CostReport.Row]] = []
        await each(ask) { rows.append($1.split ?? []) }
        let most = total?.report.rows.map(\.totals.tokens).max() ?? 1
        parts[line.id] = SpendPage.parts(SpendMath.rows(rows), of: most)
    }

    func forgetParts() { parts = [:]; opened = nil }

    /// Every machine's, as one.
    var total: SpendUsage? { SpendMath.usage(hosts().compactMap { usage[$0] }) }
    var cards: [(host: String, card: SpendCaps.Card)] { caps.keys.sorted().flatMap { host in (caps[host]?.cards ?? []).map { (host, $0) } } }
    var gapCount: Int { gaps.values.reduce(0) { $0 + SpendPage.gapCount($1) } }
    var scopes: [(host: String, scope: BudgetScope)] { caps.keys.sorted().flatMap { host in (caps[host]?.scopes ?? []).compactMap { BudgetScope($0).map { (host, $0) } } } }

    // MARK: doing

    @discardableResult
    func act(_ ask: SpendAsk, host: String, said: String? = nil) async -> Bool {
        refused = nil
        let answer = await self.ask(ask, host: host)
        let ok = answer?.ok == true
        if ok { if let said { show(said) } } else { refused = answer?.words ?? "Not done: \(host) does not answer. Nothing changed." }
        await reload()
        return ok
    }

    func show(_ text: String, undo: (() -> Void)? = nil) {
        toast = (text, undo)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}

import AppKit
import Combine
import LampBoardCore
import SwiftUI

/// The tab History: each firing, what became of it and why.
struct RecurHistory: View {
    @ObservedObject var recurring: HubRecurring
    let ref: RecurringRef

    var body: some View {
        let past = recurring.past[ref]
        HStack(spacing: 6) {
            RecSelect(options: [(value: String?.none, title: "Everything")] + RecurringPage.filters.map { (value: String?.some($0), title: $0) },
                      value: $recurring.only, least: 106, id: "hub.routine.filter")
            RecHint("last 50 kept in view")
        }
        .padding(.top, 12).padding(.bottom, 8)
        .onAppear { recurring.history(ref) }
        if let why = past?.why { RecNote(tone: .bad, icon: .know, title: "The history could not be read", text: why) {
            Button("Try again") { recurring.history(ref) }.buttonStyle(RecButtonStyle())
        }.padding(.bottom, 8) }
        if let past {
            if past.loading, past.runs.isEmpty { RecSkeleton(rows: 4) } else { rows(past) }
        }
    }

    private func rows(_ past: HubRecurring.Past) -> some View {
        let lines = RecurringPage.lines(past.runs, only: recurring.only, now: recurring.now, here: .current)
        return RecBox(most: 760) {
            LazyVStack(alignment: .leading, spacing: 0) {
                if lines.isEmpty {
                    Text(past.runs.isEmpty ? "It has not run yet." : "None of these.").css(12.5).foregroundStyle(HubPalette.muted)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                }
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    if index > 0 { RecRule() }
                    HStack(alignment: .top, spacing: 10) {
                        Text(line.when).monospacedDigit().css(12.5).foregroundStyle(HubPalette.muted).frame(width: 118, alignment: .leading)
                        Text(line.text).wraps(12.5).frame(maxWidth: .infinity, alignment: .leading)
                        RecTag(text: line.tag, tone: line.tone)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
            }
            if past.more {
                RecRule()
                Button("Show older") { recurring.history(ref, older: true) }.buttonStyle(RecButtonStyle(size: .small)).padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
        .accessibilityIdentifier("hub.routine.history")
    }
}

/// The tab Changes: each one, seen and gone back to.
struct RecurChanges: View {
    @ObservedObject var recurring: HubRecurring
    let ref: RecurringRef
    let machine: RecurringMachine

    var body: some View {
        let past = recurring.past[ref]
        VStack(alignment: .leading, spacing: 0) {
            if let changes = past?.changes {
                RecBox {
                    ForEach(Array(changes.enumerated()), id: \.element.revision) { index, change in
                        if index > 0, recurring.openChange != changes[index - 1].revision { RecRule() }
                        row(change, first: index == 0)
                        if recurring.openChange == change.revision { diff(change) }
                    }
                }
                RecHint("Restore adds a new change. An address for calls from outside gets a new key.").padding(.top, 8)
            } else if past?.loading == true {
                RecSkeleton(rows: 3)
            } else {
                RecNote(tone: .plain, icon: .know, title: "\(ref.host) does not keep its changes yet", text: "What it is now is on Edit.") { EmptyView() }
            }
        }
        .padding(.top, 14)
        .onAppear { recurring.history(ref) }
    }

    private func row(_ change: RoutineChange, first: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(change.what).wraps(13)
                Text("\(change.by), \(RecurringWords.day(change.at, now: recurring.now, zone: .current))").css(12).foregroundStyle(HubPalette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("See") { recurring.openChange = recurring.openChange == change.revision ? nil : change.revision }
                .buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
            if first { RecTag(text: "now") } else {
                Button("Restore") { recurring.back(ref, to: change.revision) }.buttonStyle(RecButtonStyle(size: .small))
                    .why(RecurringPage.why(machine, .back, now: recurring.now))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func diff(_ change: RoutineChange) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(change.lines, id: \.self) { line in
                Text(line).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).frame(height: 16.1).foregroundStyle(line.hasPrefix("+") ? HubPalette.greenInk : RecInk.redInk)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// The tab Edit, and the sheet that makes a new one.
struct RecurEdit: View {
    @ObservedObject var recurring: HubRecurring
    let host: String
    let roles: [String]
    let cancel: () -> Void
    let saved: (RecurringRef) -> Void

    private var form: RecurringForm { recurring.form ?? RecurringForm(project: "", zone: "UTC") }
    private func bind<V>(_ path: WritableKeyPath<RecurringForm, V>) -> Binding<V> {
        Binding(get: { form[keyPath: path] }, set: { recurring.form?[keyPath: path] = $0 })
    }
    /// Of one that is there, only what its machine changes can be changed.
    private var fixed: String? {
        guard form.of != nil else { return nil }
        return recurring.machine(host).flatMap { RecurringPage.why($0, .edit, now: recurring.now) }
    }
    private var timeFixed: String? {
        guard form.of != nil else { return nil }
        return recurring.machine(host).flatMap { RecurringPage.why($0, .reschedule, now: recurring.now) }
    }
    private var unsaid: String { "lampd on \(host) does not do this yet" }

    var body: some View {
        if recurring.form != nil { sheet }
    }

    @ViewBuilder private var sheet: some View {
        if let refused = recurring.refused { refusal(refused).padding(.top, 12) }
        if let fixed, !fixed.hasSuffix("answer now") {
            RecNote(tone: .plain, icon: .know, title: "Only its time can be changed here",
                    text: "lampd on \(host) does not change the words of one that is there yet. Duplicate makes another.") { EmptyView() }.padding(.top, 12)
        }
        HStack(alignment: .top, spacing: 12) {
            RecField(label: "Name") { RecInput(placeholder: "Name", text: bind(\.name), wide: true, id: "hub.routine.name") }
            RecField(label: "Who does it") {
                RecSelect(options: [(value: String?.none, title: "Nobody yet")] + offered.map { (value: String?.some($0), title: $0) }, value: bind(\.role), wide: true, id: "hub.routine.role")
            }
        }
        .why(fixed).frame(maxWidth: 640).padding(.top, 12)
        RecField(label: "What to do. Write {{word}} for what changes each time.") { RecArea(text: bind(\.text), id: "hub.routine.text") }
            .why(fixed).frame(maxWidth: 640, alignment: .leading).padding(.top, 10)
        if !form.lines.isEmpty { variables.why(fixed).padding(.top, 14) }
        if form.timed { time.why(timeFixed) }
        if let hook = form.of?.hook { RecurHookEdit(recurring: recurring, ref: RecurringRef(host: host, id: form.of?.id ?? ""), hook: hook) }
        inTheWay
        HStack(spacing: 6) {
            Button("Save") { recurring.save(host, saved) }.buttonStyle(RecButtonStyle(kind: .primary))
                .disabled(!form.problems(now: recurring.now).isEmpty || !recurring.asking.isEmpty || (fixed != nil && form.changesWords))
                .help(form.problems(now: recurring.now).first ?? "").accessibilityIdentifier("hub.routine.save")
            Button("Cancel", action: cancel).buttonStyle(RecButtonStyle(kind: .ghost)).accessibilityIdentifier("hub.routine.cancel")
        }
        .padding(.top, 14)
    }

    private var offered: [String] {
        let own = form.role.map { [$0] } ?? []
        return own.filter { !roles.contains($0) } + roles
    }

    private func refusal(_ refused: HubRecurring.Refused) -> some View {
        Group {
            if refused.conflict {
                RecNote(refused.note) {
                    Button("Load that one") { recurring.loadAgain(refused.ref) }.buttonStyle(RecButtonStyle())
                    Button("Keep mine") { refused.ref.map { recurring.keepMine($0, saved) } }.buttonStyle(RecButtonStyle(kind: .primary))
                }
            } else if let retry = refused.retry {
                RecNote(refused.note) { Button("Try that one again", action: retry).buttonStyle(RecButtonStyle(kind: .primary)) }
            } else { RecNote(refused.note) }
        }
    }

    // MARK: variables

    private var variables: some View {
        RecBox {
            ForEach(Array(form.lines.enumerated()), id: \.element.id) { index, line in
                if index > 0, form.lines[index - 1].wrong == nil { RecRule() }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(line.name).css(13)
                        Text(line.said).wraps(12).foregroundStyle(HubPalette.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if line.builtin { RecTag(text: "built in") } else { controls(line.name) }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                if let wrong = line.wrong { RecWrong(text: wrong).padding(.horizontal, 12).padding(.bottom, 9) }
            }
        }
    }

    private func controls(_ name: String) -> some View {
        let v = form.variable(name)
        return HStack(spacing: 6) {
            RecSelect(options: RoutineVariable.Kind.allCases.map { (value: $0, title: RecurringForm.title($0)) },
                      value: Binding(get: { v.kind }, set: { kind in var next = v; next.kind = kind; recurring.form?.set(next) }), least: 97)
            RecInput(placeholder: v.kind == .select ? "One, another" : "Usually",
                     text: Binding(get: { v.usual }, set: { said in var next = v; next.usual = said; recurring.form?.set(next) }), width: 130,
                     id: "hub.routine.usual.\(name)")
        }
    }

    // MARK: when

    @ViewBuilder private var time: some View {
        let now = recurring.now, wrong = form.timeProblem(now: now)
        RecHeading("When")
        HubFlow(spacing: 10, lineSpacing: 10) {
            RecField(label: "Repeat") { RecSelect(options: RecurringForm.Repeat.allCases.map { (value: $0, title: $0.title) }, value: bind(\.repeats), least: 134, id: "hub.routine.repeat") }
            if form.repeats == .week {
                RecField(label: "On") { RecSelect(options: RecurringWords.days.enumerated().map { (value: $0.offset, title: $0.element) }, value: bind(\.weekday), least: 113) }
            }
            if form.repeats == .month { RecField(label: "Day") { RecInput(text: bind(\.monthDay), width: 70, id: "hub.routine.monthDay") } }
            if form.repeats == .own {
                RecField(label: "Minute, hour, day, month, weekday") { RecInput(text: bind(\.own), width: 170, wrong: RecurringWords.next(form.cron, zone: form.zone, count: 1, after: now) == nil, mono: true, id: "hub.routine.own") }
            } else {
                RecField(label: "At") { RecInput(placeholder: "09:00", text: bind(\.at), width: 88.6, wrong: form.repeats != .month && wrong != nil, id: "hub.routine.at") }
            }
            RecField(label: "Time of") {
                RecSelect(options: RecurringForm.zones(here: TimeZone.current.identifier, own: form.zone).map { (value: $0, title: RecurringWords.city($0)) }, value: bind(\.zone), least: 100)
                    .why(fixed)
            }
        }
        if let wrong { RecWrong(text: wrong).padding(.top, 4).accessibilityIdentifier("hub.routine.wrong") } else { RecChips(form.moments(now: now)).padding(.top, 8) }
        if let jump = form.jump(now: now) { RecHint(jump).padding(.top, 6) }
    }

    // MARK: in the way

    private var inTheWay: some View {
        let way = form.of != nil ? fixed : recurring.machine(host)?.wire?.can.contains("create.way") == true ? nil : unsaid
        return VStack(alignment: .leading, spacing: 0) {
            RecHeading("If something is in the way")
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    RecField(label: "If its machine was off at that time") {
                        RecSelect(options: [(value: Schedule.CatchUp.skip, title: "Skip it"), (value: .each, title: "Do the ones missed, up to 25")], value: bind(\.catchUp), wide: true)
                    }
                    .why(fixed)
                    RecField(label: "If the last one is still going") {
                        RecSelect(options: [(value: RoutineWire.Busy.join, title: "Join it"), (value: .skip, title: "Skip this one"), (value: .another, title: "Start another")], value: bind(\.busy), wide: true)
                    }
                    .why(way)
                }
                GridRow {
                    RecField(label: "Only if something changed") {
                        RecSelect(options: [(value: RoutineWire.Gate.always, title: "No, always"), (value: .project, title: "In this project"), (value: .anywhere, title: "Anywhere")], value: bind(\.gate), wide: true)
                    }
                    .why(way)
                    RecField(label: "Secrets it may read, by name") { RecInput(placeholder: "SHOP_TOKEN", text: bind(\.env), wide: true, id: "hub.routine.env") }.why(fixed)
                }
            }
            .frame(maxWidth: 640)
        }
    }
}

/// Calls from outside, on Edit: the address, who is trusted, the key.
struct RecurHookEdit: View {
    @ObservedObject var recurring: HubRecurring
    let ref: RecurringRef
    let hook: RoutineHook
    private var machine: RecurringMachine? { recurring.machine(ref.host) }
    /// Where the machine hears calls from outside, when it does (R08).
    private var road: String? { machine?.wire?.calls }
    private var address: String { RecurringWords.callAddress(hook.address, road: road) }
    private var now: Date { recurring.now }
    private func why(_ verb: RoutineAction.Verb) -> String? { machine.map { RecurringPage.why($0, verb, now: now) } ?? "no machine answers now" }
    private func copy(_ words: String) {
        // Under a fake home nothing leaves the app.
        guard !AppConfig.isUsingHomeOverride else { return recurring.say("Address copied") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(words, forType: .string)
        recurring.say("Copied")
    }

    static func title(_ t: RoutineHook.Trust) -> String {
        switch t {
        case .key: return "A key in the call"
        case .signature: return "A signature with its time"
        case .github: return "GitHub's signature"
        case .fireflies: return "Fireflies' signature"
        case .nothing: return "Nothing, anyone can call"
        }
    }

    var body: some View {
        RecHeading("Calls from outside")
        HStack(spacing: 8) {
            Text(address).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(RecInk.accentInk).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Copy") { copy(address) }.buttonStyle(RecButtonStyle(size: .small))
        }
        .padding(EdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 5))
        .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.window))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(HubPalette.line, lineWidth: 1))
        RecHint(RecurringWords.callReach(road: road, machine: machine?.host ?? "its machine")).padding(.top, 4)
        HStack(alignment: .bottom, spacing: 10) {
            RecField(label: "Trusted by") {
                RecSelect(options: RoutineHook.Trust.allCases.map { (value: $0, title: Self.title($0)) }, value: Binding(get: { hook.trust }, set: { recurring.call(ref, .trust, hook, trust: $0) })).why(why(.trust))
            }
            Button(recurring.newKey == nil ? "New key" : "New key, shown once: copy it") { recurring.newKey == nil ? recurring.call(ref, .key, hook) : copy(recurring.newKey ?? "") }.buttonStyle(RecButtonStyle()).why(why(.key))
            Button(hook.test ? "Go live" : "Back to test mode") { recurring.call(ref, hook.test ? .live : .test, hook) }.buttonStyle(RecButtonStyle(kind: .ghost)).why(why(hook.test ? .live : .test))
        }
        .padding(.top, 10)
        if let key = recurring.newKey {
            Text(key).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).foregroundStyle(RecInk.accentInk).padding(.top, 6)
            RecHint("The old key is refused from now.").padding(.top, 2)
        }
        if hook.trust == .nothing {
            RecNote(tone: .warn, icon: .know, title: RecurringWords.anyoneCalls(road: road), text: "Only you can choose this, an agent cannot.") { EmptyView() }.padding(.top, 12)
        } else {
            RecHint("The key stays on \(machine?.host ?? "its machine"). A call older than 5 minutes, or sent twice, is refused or joined.").padding(.top, 6)
        }
    }
}

/// New recurring work at the centre: the sheet on its own, its project chosen first.
struct HubNewRoutinePage: View {
    @ObservedObject var recurring: HubRecurring
    let projects: [(name: String, host: String)]
    let roles: (String) -> [String]
    let list: () -> Void
    let saved: (RecurringRef) -> Void
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        let host = projects.first { $0.name == recurring.form?.project }?.host
        VStack(spacing: 0) {
            RecCrumb {
                Button("Recurring work", action: list).buttonStyle(MockLinkStyle(size: 12, weight: .regular))
                Text("/").css(13).foregroundStyle(HubPalette.muted)
                Text(recurring.form?.name ?? "").css(13, .bold)
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        RecLamp(lamp: .draft, size: 12)
                        Text(recurring.form?.name ?? "").tracking(-0.2).css(20, .bold)
                    }
                    if let host, let form = recurring.form {
                        HubFlow(spacing: 10, lineSpacing: 4) {
                            Text("\(RecurringWords.schedule(form.cron)), \(RecurringWords.city(form.zone)) time").css(12.5).foregroundStyle(HubPalette.muted)
                            Text("\(form.role ?? "no role") in \(form.project)").css(12.5).foregroundStyle(HubPalette.muted)
                        }
                        .padding(.top, 4).padding(.bottom, 10)
                        RecField(label: "Project") {
                            RecSelect(options: projects.map { (value: $0.name, title: $0.name) },
                                      value: Binding(get: { form.project }, set: { recurring.form?.project = $0; recurring.form?.role = nil }), id: "hub.routine.project")
                        }
                        RecurEdit(recurring: recurring, host: host, roles: roles(form.project), cancel: list, saved: saved)
                        RecHint("It is made paused: nothing runs until you resume it.").padding(.top, 8)
                    } else {
                        RecNote(tone: .warn, icon: .know, title: "No machine to keep it", text: "Recurring work is kept by lampd, on a machine that answers and has a project with a team.") { EmptyView() }
                            .padding(.top, 12)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .modifier(RecPageFrame(recurring: recurring, tick: tick))
        .accessibilityIdentifier("hub.routine.new")
    }
}

/// The pages of recurring work, at the centre.
struct HubRecurringSwitch: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams

    var body: some View {
        if let recurring = model.deps.recurring {
            switch teams.page {
            case .routine(let ref)?:
                HubRoutinePage(recurring: recurring, ref: ref, roles: roles, list: { teams.page = .recurring }, open: { open($0, recurring) }, duplicate: { r in
                    recurring.opened(nil)
                    recurring.form = RecurringForm(copyOf: r, zone: TimeZone.current.identifier)
                    teams.page = .newRoutine
                }, openRun: { r in openRun(r, ref.host) })
                .id(ref)
            case .newRoutine?:
                HubNewRoutinePage(recurring: recurring, projects: projects(recurring), roles: roles, list: { teams.page = .recurring }, saved: { open($0, recurring) })
                    .onAppear { if recurring.form?.of != nil || recurring.form == nil { start(recurring) } }
            default:
                HubRecurringPage(recurring: recurring, open: { open($0, recurring) }, create: { start(recurring); teams.page = .newRoutine })
            }
        }
    }

    private func open(_ ref: RecurringRef, _ recurring: HubRecurring) {
        recurring.opened(ref)
        teams.page = .routine(ref)
    }

    private func openRun(_ r: RoutineWire, _ host: String) -> (() -> Void)? {
        guard let role = r.role, let team = teams.nodes[host]?.teams.first(where: { $0.project == r.project }), team.roles.contains(where: { $0.slug == role }) else { return nil }
        return { teams.page = .roleRun(HubProjectRef(root: team.folder, host: host == HubRecurringTestMachine.host ? nil : host), role) }
    }

    private func start(_ recurring: HubRecurring) {
        recurring.opened(nil)
        recurring.form = projects(recurring).first.map { RecurringForm(project: $0.name, zone: TimeZone.current.identifier) }
    }

    /// The projects with a team, on a machine that keeps recurring work and answers.
    private func projects(_ recurring: HubRecurring) -> [(name: String, host: String)] {
        recurring.machines.filter { $0.wire?.does(.create) == true && !$0.far(recurring.now) }.flatMap { m in
            Set((teams.nodes[m.host]?.teams ?? []).map(\.project) + (m.wire?.routines ?? []).map(\.project)).sorted().map { ($0, m.host) }
        }
    }

    private func roles(_ project: String) -> [String] {
        teams.nodes.values.flatMap(\.teams).first { $0.project == project }?.roles.map(\.slug) ?? []
    }
}

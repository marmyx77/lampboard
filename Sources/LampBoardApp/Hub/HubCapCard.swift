import LampBoardCore
import SwiftUI

/// The bar (`.meter`): what is spent, what is held or going, where it tells.
struct CrewMeter: View {
    let fill: Double
    var reserve: Double = 0
    var mark: Double?
    var look = SpendPage.Look.plain

    private var color: Color { look == .over ? HubPalette.red : look == .near ? HubPalette.amber : HubPalette.accent }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(HubPalette.soft).frame(height: 8)
                UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4, bottomTrailingRadius: reserve > 0 ? 0 : 4, topTrailingRadius: reserve > 0 ? 0 : 4)
                    .fill(color).frame(width: w * min(1, max(0, fill)), height: 8)
                if reserve > 0 { stripes(w * reserve).frame(width: w * reserve, height: 8).offset(x: w * fill) }
                if let mark { Rectangle().fill(HubPalette.inkSoft).frame(width: 2, height: 14).offset(x: w * mark, y: -3).help("Tells you at \(Int(mark * 100))%") }
            }
        }
        .frame(height: 8)
        .accessibilityElement().accessibilityLabel("\(Int(fill * 100)) percent")
    }

    private func stripes(_ width: CGFloat) -> some View {
        Canvas { context, size in
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                context.stroke(p, with: .color(color.opacity(0.75)), lineWidth: 2)
                x += 7
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 4, topTrailingRadius: 4))
    }
}

/// «Raise and resume», with a number to start from; less than what is spent is refused
/// here, and by the machine.
struct HubRaiseForm: View {
    @ObservedObject var spend: HubSpend
    let host: String
    let card: SpendCaps.Card

    var body: some View {
        let text = spend.raise[card.id] ?? SpendPage.field(card.suggested, card.policy.metric)
        let problem = SpendPage.raiseProblem(text, card)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 10) {
                CrewLabelled(label: "New cap \(SpendPage.window(card.policy.window))" + (card.policy.metric == .tokens ? ", thousands of tokens" : "")) {
                    CrewField(label: "New cap", text: Binding(get: { text }, set: { spend.raise[card.id] = $0 }), width: 130, wrong: problem != nil) { raise(text) }
                }
                .fixedSize()
                Button("Raise and resume") { raise(text) }.crew(.primary).disabled(problem != nil).accessibilityIdentifier("hub.cap.raise")
                Button("Keep it paused") { keep() }.crew().accessibilityIdentifier("hub.cap.keep")
            }
            if let problem { Text(problem).crewWords(12).foregroundStyle(CrewInk.redInk).padding(.top, 4) }
            else { Text(SpendPage.resumes(card)).crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 6) }
        }
        .padding(.top, 10)
    }

    private func raise(_ text: String) {
        guard SpendPage.raiseProblem(text, card) == nil, let typed = SpendPage.typed(text, card.policy.metric), let incident = card.incident else { return }
        let name = SpendPage.name(card.policy.scope).name
        Task {
            if await spend.act(.init(.raise, incident: incident, amount: typed.words), host: host, said: card.pausedByYou ? "Raised. \(name) is still paused by you" : "\(name) runs again") {
                spend.raise[card.id] = nil
            }
        }
    }

    private func keep() {
        guard let incident = card.incident else { return }
        Task { await spend.act(.init(.keep, incident: incident), host: host, said: "Kept paused" + (card.policy.window.rolls ? "" : " until \(CrewWords.Clock().again(card.observed.windowEnd, window: card.policy.window, now: HubClock.now()))")) }
    }
}

/// `.capc`: one cap, its numbers, and its change.
struct HubCapCard: View {
    @ObservedObject var spend: HubSpend
    let host: String
    let card: SpendCaps.Card
    /// Beside the name, when more than one machine keeps caps.
    var machine: String?

    var body: some View {
        let shown = SpendPage.card(card, now: HubClock.now())
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(shown.name).css(13, .semibold)
                Text(shown.kind + (machine.map { ", \($0)" } ?? "")).css(12).foregroundStyle(HubPalette.muted)
                CrewTag(text: shown.tag, look: shown.tagLook)
                Spacer(minLength: 8)
                if !shown.isGone {
                    Button(shown.isOff ? "Turn on" : "Change") { spend.editing = spend.editing == card.id ? nil : card.id }.crew(.ghost, .small).accessibilityIdentifier("hub.cap.change")
                }
            }
            if !shown.isOff || shown.isGone { CrewMeter(fill: shown.fill, reserve: shown.reserve, mark: shown.mark, look: shown.look).padding(.top, 7) }
            HubFlow(spacing: 14, lineSpacing: 6) {
                number(shown.spent, shown.of)
                if let live = shown.live { number(live, "in the run going now") }
                if let held = shown.held { number(held, "held for runs about to start") }
                Text(shown.ends).css(12)
                if shown.onlyTells { Text("only tells you").css(12) }
                if let blind = shown.blind { Text(blind).css(12).foregroundStyle(HubPalette.amberInk) }
            }
            .foregroundStyle(HubPalette.muted).monospacedDigit().padding(.top, 8)
            if shown.asks { HubRaiseForm(spend: spend, host: host, card: card) }
            if let kept = shown.keptWords {
                HStack(spacing: 6) {
                    Button("Change the cap") { spend.editing = card.id }.crew(.plain, .acts)
                    Text(kept).css(12).foregroundStyle(HubPalette.muted)
                }
                .padding(.top, 8)
            }
            if shown.isGone { Text("Kept to read. It cannot be resumed: the role is gone.").crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 6) }
            if spend.editing == card.id { HubCapForm(spend: spend, host: host, scope: card.policy.scope, card: card, form: .init(card.policy)) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(shown.look == .over ? CrewInk.redLine : shown.look == .near ? CrewInk.amberLine : HubPalette.line, lineWidth: 1))
        .opacity(shown.look == .off && spend.editing != card.id ? 0.75 : 1)
        .frame(maxWidth: 760, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.cap.\(card.id)")
    }

    private func number(_ value: String, _ words: String) -> some View {
        (Text(value).font(.system(size: 12, weight: .semibold)).foregroundColor(HubPalette.inkSoft) + Text(" " + words)).css(12)
    }
}

/// A cap's form: its amount, what it is counted in, its window, when it tells and what
/// it does. Nothing is saved before Save.
struct HubCapForm: View {
    @ObservedObject var spend: HubSpend
    let host: String
    let scope: BudgetScope
    let card: SpendCaps.Card?
    @State var form: SpendPage.Form
    @State private var saving = false

    var body: some View {
        let problem = form.problem(scope)
        VStack(alignment: .leading, spacing: 10) {
            CrewRule()
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    CrewLabelled(label: "Cap") { CrewField(label: "Cap", text: $form.amount, wrong: problem != nil) }
                    CrewLabelled(label: "Counted in") {
                        CrewPick(label: "Counted in", value: Binding(get: { form.metric }, set: { form.metric = $0; if !SpendPage.windows($0).contains(where: { $0.value == form.window }) { form.window = SpendPage.windows($0)[0].value } }),
                                 choices: SpendPage.metrics.filter { scope.kind == .account || $0.value != .percent })
                    }
                    CrewLabelled(label: "Window") { CrewPick(label: "Window", value: $form.window, choices: SpendPage.windows(form.metric)) }
                }
                GridRow {
                    CrewLabelled(label: "Tell me at") { CrewPick(label: "Tell me at", value: $form.warn, choices: warns) }
                    CrewLabelled(label: "When reached") { CrewPick(label: "When reached", value: $form.stops, choices: [(true, "Stop, and ask me"), (false, "Only tell me")]) }
                    CrewLabelled(label: "Runs without a price") { CrewPick(label: "Runs without a price", value: $form.blocksUnpriced, choices: [(true, "Do not start others"), (false, "Go on")]) }
                }
            }
            if let problem { Text(problem).crewWords(12).foregroundStyle(CrewInk.redInk) }
            else if let says = form.says(card) { Text(says.text).crewWords(12).foregroundStyle(says.amber ? HubPalette.amberInk : HubPalette.muted) }
            HStack(spacing: 6) {
                Button("Save") { save() }.crew(.primary, .acts).disabled(problem != nil || saving).accessibilityIdentifier("hub.cap.save")
                Button("Cancel") { spend.editing = nil; spend.adding = false }.crew(.ghost, .acts).keyboardShortcut(.cancelAction)
                Text("Only you can change a cap. An agent can ask.").css(12).foregroundStyle(HubPalette.muted)
            }
        }
        .padding(.top, 11)
    }

    private var warns: [(value: Int, label: String)] {
        let known: [(value: Int, label: String)] = [(70, "70%"), (80, "80%"), (90, "90%"), (100, "never before")]
        let other: [(value: Int, label: String)] = [(form.warn, "\(form.warn)%")]
        return known.contains { $0.value == form.warn } ? known : other + known
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            let off = SpendPage.typed(form.amount, form.metric)?.value == 0
            if await spend.act(.init(.set, cap: form.words(scope)), host: host, said: off ? "Cap off. Its numbers stay." : "Saved") { spend.editing = nil; spend.adding = false }
        }
    }
}

/// The project page's caps (approved mock 5).
struct HubProjectCaps: View {
    @ObservedObject var spend: HubSpend
    let project: String
    let host: String?
    let usage: () -> Void
    @State private var adding = false

    var body: some View {
        let mine = spend.cards.filter { $0.host == host && $0.card.policy.scope.project == project }
        VStack(alignment: .leading, spacing: 0) {
            MockSectionHeading(title: "Caps") {
                Button("Usage", action: usage).buttonStyle(MockLinkStyle()).accessibilityIdentifier("hub.project.usage")
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(SpendPage.ordered(mine.map(\.card))) { HubCapCard(spend: spend, host: host ?? "", card: $0) }
                if mine.isEmpty { Text("No cap on this project.").css(12.5).foregroundStyle(HubPalette.muted).padding(.vertical, 6) }
                if let refused = spend.refused { Text(refused).crewWords(12).foregroundStyle(CrewInk.redInk) }
                if adding, let host {
                    HubCapForm(spend: spend, host: host, scope: .project(project), card: nil, form: .init(scope: .project(project)))
                        .padding(.horizontal, 14).padding(.bottom, 12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
                }
                Button("Add a cap") { adding.toggle() }.crew(.plain, .small).disabled(host == nil)
            }
            .frame(maxWidth: 760, alignment: .leading)
        }
        .frame(maxWidth: 760, alignment: .leading)
        .padding(.bottom, 16)
        .task(id: project) { await spend.reloadCaps() }
        .onChange(of: spend.editing) { _, now in if now == nil { adding = false } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.project.caps")
    }
}

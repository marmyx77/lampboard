import Combine
import LampBoardCore
import SwiftUI

/// «Routines» at the centre (mock 6, the list): every routine of every
/// machine by project, with its time, its next moment and what came of it.
struct HubRecurringPage: View {
    @ObservedObject var recurring: HubRecurring
    let open: (RecurringRef) -> Void
    let create: () -> Void
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        let list = recurring.list
        VStack(spacing: 0) {
            RecCrumb { Text(RecurringList.heading).css(13, .bold) }
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(RecurringList.heading).tracking(-0.2).css(20, .bold)
                    RecHint("Work that comes back by itself, across all projects.")
                    ForEach(RecurringList.clocks(recurring.machines)) { c in
                        HStack(spacing: 10) {
                            Text(c.words).wraps(12.5).foregroundStyle(c.on ? HubPalette.ink : HubPalette.muted).frame(maxWidth: .infinity, alignment: .leading)
                            Button(c.button) { recurring.clock(c.host, on: !c.on) }
                                .buttonStyle(RecButtonStyle(kind: c.on ? .ghost : .primary, size: .small))
                                .disabled(!c.can).why(c.can ? nil : "lampd on \(c.host) does not take this from here yet")
                        }
                        .padding(.top, 12)
                    }
                    ForEach(list.notes) { note in
                        Group {
                            if note.again { RecNote(note) { Button("Try again") { recurring.readAgain() }.buttonStyle(RecButtonStyle()) } } else { RecNote(note) }
                        }
                        .padding(.top, 12)
                    }
                    switch list.shape {
                    case .loading: RecSkeleton()
                    case .empty: empty
                    case .list: if !list.projects.isEmpty { filters(list); rows(list) }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .modifier(RecPageFrame(recurring: recurring, tick: tick))
        .background(RecKeys { key in
            guard key == "j" || key == "k", let first = list.sections.first?.rows.first else { return false }
            open(first.ref)
            return true
        })
        .accessibilityIdentifier("hub.recurring")
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Text("Nothing comes back by itself").css(16, .bold)
            Text("When an agent finishes work that looks like it, it offers once to repeat it.").wraps(13).foregroundStyle(HubPalette.muted)
            Button("New routine", action: create).buttonStyle(RecButtonStyle(kind: .primary)).padding(.top, 10)
                .accessibilityIdentifier("hub.recurring.newFirst")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    private func filters(_ list: RecurringList) -> some View {
        // New and Pause all at the end of the line, or under when it is too narrow.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                narrow(list)
                Spacer(minLength: 6)
                all
            }
            .frame(maxWidth: .infinity)
            HubFlow(spacing: 6, lineSpacing: 6) {
                narrow(list)
                all
            }
        }
        .padding(.top, 12)
    }

    @ViewBuilder private func narrow(_ list: RecurringList) -> some View {
        RecInput(placeholder: "Search", text: $recurring.look.query, width: 140, id: "hub.recurring.search")
        RecSelect(options: [(value: String?.none, title: "All projects")] + list.projects.map { (value: String?.some($0), title: $0) },
                  value: $recurring.look.project, least: 111, id: "hub.recurring.project")
        ForEach(RecurringList.Filter.allCases, id: \.self) { filter in
            Button(filter.title) { recurring.look.filter = filter }
                .buttonStyle(RecButtonStyle(kind: recurring.look.filter == filter ? .on : .plain, size: .small))
                .padding(.vertical, 4)
                .accessibilityIdentifier("hub.recurring.filter.\(filter.rawValue)")
                .accessibilityAddTraits(recurring.look.filter == filter ? .isSelected : [])
        }
    }

    @ViewBuilder private var all: some View {
        Button("New", action: create).buttonStyle(RecButtonStyle(kind: .primary, size: .small)).padding(.vertical, 4)
            .accessibilityIdentifier("hub.recurring.new")
        Button(recurring.allPaused ? "Resume all" : "Pause all") { recurring.allPaused ? recurring.resumeAll() : recurring.pauseAll() }
            .buttonStyle(RecButtonStyle(size: .small)).padding(.vertical, 4)
            .disabled(!recurring.allPaused && RecurringList.toPause(recurring.machines, now: recurring.now).isEmpty)
            .accessibilityIdentifier("hub.recurring.all")
    }

    @ViewBuilder private func rows(_ list: RecurringList) -> some View {
        if list.sections.isEmpty { Text("Nothing matches.").css(12.5).foregroundStyle(HubPalette.muted).padding(.vertical, 10) }
        ForEach(list.sections) { section in
            Text(section.project).css(13, .medium).foregroundStyle(HubPalette.muted).padding(.top, 20).padding(.bottom, 8)
            ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                RecFramed(first: index == 0, last: index == section.rows.count - 1) { RecRow(row: row) { open(row.ref) } }
            }
        }
        if list.more > 0 {
            Button("Show the other \(list.more)") { recurring.look.all = true }.buttonStyle(RecButtonStyle(size: .small)).padding(.top, 14)
        }
        if list.left > 0 { RecHint("\(list.left) more are on the machine: too many for one line to carry.").padding(.top, 8) }
    }
}

/// `.crumb`: where the page is.
struct RecCrumb<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(spacing: 8) {
            content()
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) { RecRule().offset(y: 1) }
        .padding(.bottom, 1)
    }
}

/// What the recurring pages share: the window's colour, the clock, the toast.
struct RecPageFrame: ViewModifier {
    @ObservedObject var recurring: HubRecurring
    let tick: Publishers.Autoconnect<Timer.TimerPublisher>
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(HubPalette.window)
            .foregroundStyle(HubPalette.ink)
            .overlay(alignment: .bottom) {
                if let toast = recurring.toast { RecToastView(toast: toast) { recurring.toast = nil } }
            }
            .onAppear { recurring.appeared() }
            .onReceive(tick) { recurring.look(at: $0) }
    }
}

/// `.rlist` of `.rt`.
struct RecRows: View {
    let rows: [RecurringList.Row]
    let open: (RecurringRef) -> Void
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { RecRule() }
                RecRow(row: row) { open(row.ref) }
            }
        }
        .padding(1)
        .background(HubPalette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
        .frame(maxWidth: 760, alignment: .leading)
    }
}

/// One row of a framed list, drawn alone: five hundred of them are laid out as they come.
struct RecFramed<Content: View>: View {
    let first: Bool
    let last: Bool
    @ViewBuilder let content: () -> Content
    var body: some View {
        let outer = UnevenRoundedRectangle(topLeadingRadius: first ? 10 : 0, bottomLeadingRadius: last ? 10 : 0, bottomTrailingRadius: last ? 10 : 0, topTrailingRadius: first ? 10 : 0)
        let inner = UnevenRoundedRectangle(topLeadingRadius: first ? 9 : 0, bottomLeadingRadius: last ? 9 : 0, bottomTrailingRadius: last ? 9 : 0, topTrailingRadius: first ? 9 : 0)
        content()
            .background(HubPalette.panel)
            .clipShape(inner)
            .padding(EdgeInsets(top: first ? 1 : 0, leading: 1, bottom: 1, trailing: 1))
            .background(outer.fill(HubPalette.line))
            .frame(maxWidth: 760, alignment: .leading)
    }
}

struct RecRow: View {
    let row: RecurringList.Row
    let open: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 10) {
                RecLamp(lamp: row.lamp).padding(.top, 4).frame(width: 16, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).css(13, .semibold)
                    Text(row.sub).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 0) {
                    if !row.next.isEmpty { Text(row.next).css(12, .medium).foregroundStyle(HubPalette.inkSoft) }
                    Text(row.last).css(12).foregroundStyle(row.tone == .good ? HubPalette.muted : RecInk.tone(row.tone)).truncationMode(.tail)
                }
                .layoutPriority(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(hovering ? RecInk.hover : .clear)
            .opacity(row.faded ? 0.5 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hub.recurring.row.\(row.ref.id)")
    }
}

/// The project page's own part (mock 6): what comes back here, and an offer.
struct HubRecurringSection: View {
    @ObservedObject var recurring: HubRecurring
    let project: String
    let stopped: Bool
    /// Pauses the project with the question it already has, or resumes it; nil when no team runs.
    let pause: (() -> Void)?
    let all: () -> Void
    let open: (RecurringRef) -> Void

    var body: some View {
        let rows = recurring.rows(project)
        let stopped = stopped || recurring.machines.contains { $0.wire?.stopped.contains(project) == true }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(recurring.offers(project), id: \.offer.id) { host, offer in
                RecNote(RecurringList.offer(offer)) {
                    Button("Repeat it") { recurring.offer(host, offer, yes: true) }.buttonStyle(RecButtonStyle(kind: .primary)).why(why(host))
                    Button("No, once was enough") { recurring.offer(host, offer, yes: false) }.buttonStyle(RecButtonStyle()).why(why(host))
                }
                .padding(.bottom, 14)
            }
            MockSectionHeading(title: RecurringList.heading) {
                if let pause {
                    Button(stopped ? "Resume the project" : "Pause the project", action: pause).buttonStyle(MockLinkStyle())
                        .accessibilityIdentifier("hub.project.recurring.pause")
                }
                Button("All projects", action: all).buttonStyle(MockLinkStyle()).padding(.leading, 6)
                    .accessibilityIdentifier("hub.project.recurring.all")
            }
            if stopped {
                RecNote(tone: .warn, icon: .pause, title: "Project paused",
                        text: "Its times pass and are written down as skipped. They are not made up later.") { EmptyView() }
                    .padding(.top, 12)
            }
            Group {
                if rows.isEmpty {
                    RecBox(most: 760) { Text("No routines here.").css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 16).padding(.vertical, 10) }
                } else {
                    RecRows(rows: rows, open: open)
                }
            }
            .padding(.top, 8)
        }
        .padding(.bottom, 18)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.project.recurring")
    }

    private func why(_ host: String) -> String? {
        guard let m = recurring.machine(host) else { return "\(host) does not answer now" }
        return RecurringPage.why(m, .offer, now: recurring.now)
    }
}

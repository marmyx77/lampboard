import LampBoardCore
import SwiftUI

/// A role's page: what it is at, what holds it, what it costs, what waits for it.
struct PocketRoleView: View {
    let slug: String
    let project: String
    let desk: PocketDesk
    let press: (Pocket.Verb) -> Void
    let show: (PocketSheet) -> Void

    @Environment(\.pocketWide) private var wide

    var body: some View {
        if let role = desk.role(slug, in: project) {
            page(role, Pocket.page(role, machines: desk.project(project)?.machines ?? [], now: desk.source.now, cannot: desk.source.cannot))
        } else if desk.project(project) == nil {
            PocketSkeleton(lines: 6)
        } else {
            Text("\(slug) is not in the team any more.").ink(13).foregroundStyle(InboxInk.muted).accessibilityIdentifier("pocket.role.gone")
        }
    }

    private func page(_ role: Pocket.Role, _ page: Pocket.RolePage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                PocketLamp(lamp: page.said.lamp)
                Text(slug).tracking(-0.22).ink(22, .bold).foregroundStyle(InboxInk.ink).accessibilityAddTraits(.isHeader).accessibilityIdentifier("pocket.title")
            }
            InboxFlow(spacing: 10, lineSpacing: 4) {
                ForEach([page.said.text, page.machine, page.heard].compactMap { $0 }, id: \.self) { Text($0).ink(12.5).foregroundStyle(InboxInk.muted) }
            }
            .padding(.top, 4).padding(.bottom, 10)
            .accessibilityElement(children: .combine).accessibilityIdentifier("pocket.said")
            if let machine = desk.project(project)?.machines.first(where: { $0.id == role.machine }) { PocketBanner(machines: [machine], now: desk.source.now) }
            if role.proposal == nil {
                PocketButtons(buttons: page.buttons, press: press).padding(.bottom, 14)
                holds(page)
                if let run = page.run { PocketRunCard(card: run, working: role.run != nil && role.run?.stopAsked == nil, press: press).padding(.bottom, 14) }
                notes(page)
                if let cap = page.cap { PocketCapCard(cap: cap, press: press).padding(.bottom, 16) }
                line(page)
                sheets(page)
                Text("Settings are changed on the Mac.").ink(12).foregroundStyle(InboxInk.muted)
            } else {
                proposal(page)
            }
        }
    }

    @ViewBuilder private func holds(_ page: Pocket.RolePage) -> some View {
        if !page.holds.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                InboxFlow(spacing: 6, lineSpacing: 6) { ForEach(page.holds, id: \.self) { PocketHold(hold: $0) } }.padding(.bottom, 6)
                if let note = page.holdsNote { Text(note).ink(12).foregroundStyle(InboxInk.muted).accessibilityIdentifier("pocket.holds.note") }
            }
            .padding(.bottom, 10)
        }
    }

    private func proposal(_ page: Pocket.RolePage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let why = page.why { Text(why).ink(14, line: 1.5).foregroundStyle(InboxInk.ink).padding(.top, 14).padding(.bottom, 10).accessibilityIdentifier("pocket.why") }
            PocketList {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(page.charter, id: \.name) { fact in
                        HStack(alignment: .top, spacing: 12) {
                            Text(fact.name).ink(12.5).foregroundStyle(InboxInk.muted).frame(width: wide ? 150 : 104, alignment: .leading)
                            Text(fact.value).ink(12.5).foregroundStyle(InboxInk.ink).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 10).padding(.horizontal, 12)
            }
            PocketButtons(buttons: page.buttons, press: press).padding(.top, 16)
        }
    }

    private func notes(_ page: Pocket.RolePage) -> some View {
        ForEach(page.notes, id: \.title) { note in
            Group {
                if note.buttons.isEmpty {
                    PocketNote(kind: note.kind == .bad ? .bad : .plain, icon: note.kind == .bad ? .know : .wait, title: note.title, text: note.text)
                } else {
                    PocketNote(kind: note.kind == .bad ? .bad : .plain, icon: note.kind == .bad ? .know : .wait, title: note.title, text: note.text) {
                        PocketButtons(buttons: note.buttons, press: press)
                    }
                }
            }
            .padding(.bottom, 14)
            .accessibilityIdentifier("pocket.note")
        }
    }

    @ViewBuilder private func line(_ page: Pocket.RolePage) -> some View {
        if !page.line.isEmpty {
            PocketHeading(title: "In line").padding(.bottom, 7)
            PocketList {
                ForEach(Array(page.line.enumerated()), id: \.offset) { place, row in
                    if place > 0 { PocketRule() }
                    PocketLine(title: row.title, text: row.why) {
                        if let out = row.out { PocketButton(button: out, small: true, press: press) }
                    }
                }
            }
            .padding(.bottom, 16)
        }
    }

    private func sheets(_ page: Pocket.RolePage) -> some View {
        PocketList {
            ForEach(Array(page.sheets.enumerated()), id: \.offset) { place, sheet in
                if place > 0 { PocketRule() }
                PocketRow(title: sheet.title, text: sheet.text, id: "pocket.sheet.\(sheet.kind.rawValue)") {
                    switch sheet.kind {
                    case .instructions: show(.instructions(slug))
                    case .runs: show(.runs(slug))
                    case .changes: show(.changes(slug))
                    }
                }
            }
        }
        .padding(.bottom, 16)
    }
}

/// `.hold`: one reason it is still.
private struct PocketHold: View {
    let hold: Pocket.Hold

    var body: some View {
        let cap = hold == .cap
        HStack(spacing: 6) {
            PocketIconView(cap ? .gauge : .pause, size: 12)
            Text(Pocket.words(hold)).inkLine(12)
        }
        .foregroundStyle(cap ? InboxInk.amberInk : InboxInk.accentInk)
        .padding(.vertical, 4).padding(.horizontal, 10)
        .inboxBox(cap ? InboxInk.amberSoft : InboxInk.accentSoft, cap ? PocketInk.amberLine : InboxInk.accentLine, radius: 7)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pocket.hold.\(hold.rawValue)")
    }
}

/// `.runc`: the run it is at, or how the last one ended.
private struct PocketRunCard: View {
    let card: Pocket.RunCard
    let working: Bool
    let press: (Pocket.Verb) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if working { PocketLamp(lamp: .working, size: 9) }
                Text(card.title).ink(14, .semibold).foregroundStyle(InboxInk.ink).accessibilityIdentifier("pocket.run.title")
                if let minutes = card.minutes { Text(minutes).inkLine(12).foregroundStyle(InboxInk.muted) }
                Spacer(minLength: 0)
            }
            if let live = card.live {
                Text(live).ink(11.5, mono: true).foregroundStyle(PocketInk.termInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 7).padding(.horizontal, 9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(PocketInk.termBox))
                    .padding(.top, 8)
                    .accessibilityIdentifier("pocket.run.live")
            }
            if let text = card.text { Text(text).ink(12.5).foregroundStyle(InboxInk.muted).padding(.top, 6).accessibilityIdentifier("pocket.run.text") }
            PocketButtons(buttons: card.buttons, small: true, press: press).padding(.top, 9)
        }
        .padding(.vertical, 13).padding(.horizontal, 14)
        .inboxBox(card.bad ? InboxInk.badBox : InboxInk.panel, card.bad ? InboxInk.redLine : InboxInk.line2, radius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pocket.run")
    }
}

private struct PocketCapCard: View {
    let cap: Pocket.CapCard
    let press: (Pocket.Verb) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(cap.spent ?? "Not counted yet").ink(17, .semibold).monospacedDigit().foregroundStyle(InboxInk.ink)
                Text(cap.of).ink(12.5).foregroundStyle(InboxInk.muted)
            }
            .accessibilityElement(children: .combine)
            if let bar = cap.bar { PocketMeter(share: bar, color: PocketInk.bar(cap.heat), warnAt: 0.8).padding(.top, 7) }
            PocketButtons(buttons: cap.buttons, small: cap.buttons.first?.look != .primary, press: press).padding(.top, 10)
        }
        .pocketCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pocket.cap")
    }
}

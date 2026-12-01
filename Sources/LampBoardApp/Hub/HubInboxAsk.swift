import AppKit
import LampBoardCore
import SwiftUI

/// What an item asks and the buttons under it: a decision already taken, options,
/// steps, named slots, what can be done, and the sheets those open.
struct HubInboxAsk: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    var body: some View {
        if let prior = item.prior { self.prior(prior) }
        if let card = feed.card(item.row) {
            // A plain page's choices are the form's own: one of the two is drawn.
            HubCard(feed: feed, desk: feed.cards, item: item)
            // Opened again, its form settled: the item as ever.
            if !feed.isCardDrawn(item, card), !card.isPending {
                if !item.options.isEmpty { options }
                if !item.actions.isEmpty { HubInboxButtons(feed: feed, buttons: item.actions) }
            }
            // Its form is on its way: what a plain page has can be pressed meanwhile.
            if feed.isCardDrawn(item, card), card.body == .coming, !item.options.isEmpty { options }
        } else if !item.options.isEmpty { options }
        if let comes = item.comes { HubCardComes(comes: comes) }
        if !item.links.isEmpty { HubInboxButtons(feed: feed, buttons: item.links) }
        if !item.steps.isEmpty { HubInboxSteps(feed: feed, item: item) }
        if !item.slots.isEmpty { HubInboxSlots(feed: feed, item: item) }
        if let note = item.slotsNote { Text(note).words(13).foregroundStyle(HubPalette.muted).padding(.top, 10) }
        if feed.card(item.row) == nil, !item.actions.isEmpty { HubInboxButtons(feed: feed, buttons: item.actions) }
        check
        HubInboxSheet(feed: feed, item: item)
        ForEach(item.visits, id: \.button.id) { says, other in
            HStack(spacing: 0) {
                Text(says + " ").ink(13).foregroundStyle(HubPalette.muted)
                Button(other.title) { feed.press(other) }.buttonStyle(InboxLinkStyle(size: 13)).accessibilityIdentifier("hub.inbox.related")
            }
            .padding(.top, 10)
        }
    }

    private func prior(_ prior: (text: String, button: ItemButton?)) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("You may have decided this already").ink(13, .semibold).padding(.bottom, 2)
            Text(prior.text).words(13)
            if let button = prior.button {
                Button(button.title) { feed.press(button) }.buttonStyle(InboxButtonStyle(kind: .primary)).padding(.top, 8)
                    .accessibilityIdentifier("hub.inbox.action.prior")
            }
        }
        .foregroundStyle(HubPalette.ink)
        .padding(.horizontal, 13).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox()
        .padding(.top, 14)
    }

    private var options: some View {
        VStack(spacing: 8) {
            // The proposal is not the one to take where a decision was taken already.
            ForEach(item.options) { option in
                // A card's step is marked as a proposal is, with no word for it while it is the one choice.
                let step = item.cardStep != nil && option.button.act == .step
                HubInboxOption(option: option, marked: (option.proposed || step) && item.prior == nil) { feed.press(option.button) }.measured("option " + option.button.title)
            }
        }
        .padding(.top, 16)
    }

    @ViewBuilder private var check: some View {
        switch feed.card(item.row)?.isTidy == true ? nil : item.check {
        case .line(let text)?:
            Text(text).words(13).foregroundStyle(HubPalette.muted).padding(.top, 10).accessibilityIdentifier("hub.inbox.check")
        case .notYet(let text)?:
            HubInboxTripBox(box: InboxTripBox(.bad, title: "Not yet", text: text)) { _ in }.padding(.top, -6)
                .accessibilityIdentifier("hub.inbox.check")
        case nil: EmptyView()
        }
    }
}

/// The mock's `.opt`.
struct HubInboxOption: View {
    let option: InboxItem.Option
    let marked: Bool
    let press: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: press) {
            HStack(alignment: .top, spacing: 10) {
                Group { if let key = option.key { InboxKey(key, width: 22) } }.frame(width: 22, height: InboxLine.box(13.5))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 10) {
                        Text(option.button.title).words(13.5, .semibold).frame(maxWidth: .infinity, alignment: .leading)
                        if option.proposed { Text("agent's proposal").ink(11).foregroundStyle(InboxInk.accentInk).fixedSize() }
                        if option.onlyYou { Text("Touch ID").ink(11).foregroundStyle(HubPalette.muted).fixedSize() }
                    }
                    if let detail = option.detail { Text(detail).words(12).foregroundStyle(marked ? InboxInk.proposedDetail : HubPalette.muted) }
                }
            }
            .foregroundStyle(HubPalette.ink)
            .padding(.horizontal, 13).padding(.vertical, 11)
            .inboxBox(fill, marked ? InboxInk.accentLine : HubPalette.line2)
            .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityIdentifier("hub.inbox.action.\(option.button.id)")
        .accessibilityLabel(([option.button.title, option.detail, option.proposed ? "agent's proposal" : option.onlyYou ? "Touch ID" : nil])
            .compactMap { $0 }.joined(separator: ", "))
    }

    private var fill: Color { marked ? (hovering ? InboxInk.accentHover : HubPalette.accentSoft) : hovering ? HubPalette.soft : HubPalette.panel }
}

/// The mock's `.acts`: buttons that wrap.
struct HubInboxButtons: View {
    @ObservedObject var feed: HubInboxFeed
    let buttons: [ItemButton]

    var body: some View {
        MockFlow(spacing: 6) {
            // Two addresses are two buttons of the same kind.
            ForEach(buttons, id: \.drawn) { button in
                if button.act == .popMore {
                    Button { feed.press(button) } label: { InboxDots() }.buttonStyle(InboxButtonStyle.acts(.ghost, bare: true))
                        .accessibilityLabel("More").accessibilityIdentifier("hub.inbox.action.more")
                } else {
                    Button(button.title) { feed.press(button) }.buttonStyle(InboxButtonStyle.acts(button.kind)).disabled(!button.enabled)
                        .accessibilityIdentifier("hub.inbox.action.\(button.id)")
                }
            }
        }
        .padding(.top, 14)
    }
}

/// The mock's `.steps`: each with its tick, its command and Copy, its link.
struct HubInboxSteps: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    var body: some View {
        VStack(spacing: 0) {
            ForEach(item.steps) { step in
                if step.index > 0 { Rectangle().fill(HubPalette.line).frame(height: 1) }
                HubInboxLine {
                    HubInboxTick(text: item.steps.count > 1 ? "\(step.index + 1)" : "", done: step.done == "you", agents: step.done == "agent") {
                        feed.press(ItemButton(.tick(step.index, step.done != "you"), ""))
                    }
                    .disabled(!step.tickable)
                    .accessibilityIdentifier("hub.inbox.tick.\(step.index)").accessibilityLabel("Step \(step.index + 1)")
                    .accessibilityValue(step.done == "you" ? "done" : step.done == "agent" ? "done by its agent" : "not done")
                } words: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(step.text).strikethrough(step.done == "you").words(13.5, line: 1.45)
                            .foregroundStyle(step.done == "you" ? InboxInk.faint : HubPalette.ink).textSelection(.enabled)
                        if let note = step.note { Text(note).words(12, line: 1.45).foregroundStyle(HubPalette.muted) }
                    }
                    // The grid's row is as tall as its mark.
                    .frame(minHeight: 20, alignment: .top)
                    if step.command != nil || step.link != nil {
                        HStack(spacing: 6) {
                            if let command = step.command {
                                HubInboxCommand(command: command, copied: feed.copied == step.index) { feed.press(ItemButton(.copy(step.index), "")) }
                            }
                            if let link = step.link {
                                Button(link.title) { feed.press(link) }.buttonStyle(InboxButtonStyle(kind: .link)).accessibilityIdentifier("hub.inbox.step.\(step.index).link")
                            }
                        }
                        .padding(.top, 6)
                    }
                }
            }
        }
        .padding(1)
        .inboxBox(HubPalette.panel, HubPalette.line, radius: 10)
        .padding(.top, 16)
    }
}

/// A line of steps: its mark, its words.
struct HubInboxLine<Mark: View, Words: View>: View {
    @ViewBuilder let mark: () -> Mark
    @ViewBuilder let words: () -> Words
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            mark().frame(width: 22, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) { words() }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
    }
}

/// The mock's `.tick`.
struct HubInboxTick: View {
    let text: String
    let done: Bool
    var agents = false
    var press: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        Button { press?() } label: {
            Group {
                if done { InboxIconView(.check) } else { Text(text).font(.system(size: 11, weight: .semibold)).monospacedDigit() }
            }
            .foregroundStyle(done ? HubPalette.greenInk : HubPalette.muted)
            .frame(width: 20, height: 20)
            .background(Circle().fill(done ? InboxInk.greenSoft : .clear))
            .overlay(Circle().strokeBorder(edge, style: StrokeStyle(lineWidth: 1.5, dash: agents ? [3, 2.5] : [])))
            .contentShape(Circle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }

    private var edge: Color { hovering && press != nil ? HubPalette.green : done ? InboxInk.greenLine : HubPalette.line2 }
}

/// The mock's `.cmd`: the command, whole, and its Copy.
struct HubInboxCommand: View {
    let command: String
    let copied: Bool
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(command).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(InboxInk.accentInk).textSelection(.enabled).fixedSize()
                    .frame(height: 24.1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? "Copied" : "Copy", action: copy).buttonStyle(InboxButtonStyle()).accessibilityIdentifier("hub.inbox.copy")
        }
        .padding(EdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 5))
        .inboxBox(HubPalette.window, HubPalette.line, radius: 7)
    }
}

/// The pictures it asks for, by name: chosen, dropped or pasted, then sent together.
struct HubInboxSlots: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    var body: some View {
        VStack(spacing: 0) {
            ForEach(item.slots) { slot in
                if slot.index > 0 { Rectangle().fill(HubPalette.line).frame(height: 1) }
                HubInboxLine {
                    HubInboxTick(text: "\(slot.index + 1)", done: slot.file != nil)
                } words: {
                    Text(slot.text).strikethrough(slot.file != nil).words(13.5, line: 1.45)
                        .foregroundStyle(slot.file != nil ? InboxInk.faint : HubPalette.ink).frame(minHeight: 20, alignment: .top)
                    HStack(spacing: 10) {
                        if let file = slot.file { InboxThumb(image: feed.files.here(file)) }
                        Button(slot.file == nil ? "Choose or drop a screenshot" : "Replace") {
                            feed.attach(feed.hands.pictures(false), to: item.row.id, slot: slot.index)
                        }
                        .buttonStyle(InboxButtonStyle(kind: .quiet)).accessibilityIdentifier("hub.inbox.slot.\(slot.index)")
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 9).fill(HubPalette.window))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(HubPalette.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    .padding(.top, 6)
                }
                .onDrop(of: [.fileURL, .image], isTargeted: nil) { feed.drop($0, on: item.row.id, slot: slot.index) }
            }
        }
        .padding(1)
        .inboxBox(HubPalette.panel, HubPalette.line, radius: 10)
        .padding(.top, 16)
    }
}

/// The mock's `.sheet`: what a button opened under it.
struct HubInboxSheet: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    var body: some View {
        switch feed.opened {
        case .snooze?: sheet("Bring it back") { snooze }
        case .give?:
            sheet("Who takes it") {
                ForEach(item.give, id: \.id) { target in
                    line(ItemButton(.give(target.id), target.name, small: Self.place(target, item.row.project)),
                         lamp: feed.hands.status(target.id.split(separator: "#").last.map(String.init) ?? "") ?? (target.live ? .idle : nil), lamps: true)
                }
            }
        case .more?: sheet(nil) {
            if let card = feed.card(item.row), feed.isCardDrawn(item, card) { HubCardMore(feed: feed, card: card, name: item.name) }
            ForEach(Array(item.more.enumerated()), id: \.offset) { _, button in line(button) }
        }
        case .join?: sheet("Same as") { ForEach(item.joinable, id: \.id) { other in line(ItemButton(.join(other.id), other.title)) } }
        case nil: EmptyView()
        }
    }

    /// «this project», or which; and whether it runs.
    static func place(_ target: GiveTarget, _ project: String) -> String {
        let own = target.id.split(whereSeparator: { $0 == "/" || $0 == "#" }).first.map(String.init) ?? project
        return (own == project ? "this project" : own) + (target.live ? "" : ", not running")
    }

    private func sheet<Lines: View>(_ title: String?, @ViewBuilder lines: () -> Lines) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { Text(title).ink(11.5, .semibold).foregroundStyle(HubPalette.muted).padding(EdgeInsets(top: 4, leading: 6, bottom: 6, trailing: 6)) }
            lines()
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox()
        .padding(.top, 8)
        .accessibilityIdentifier("hub.inbox.sheet")
    }

    private func line(_ button: ItemButton, lamp: SessionStatus? = nil, lamps: Bool = false) -> some View {
        HubInboxSheetLine(button: button, lamp: lamp, lamps: lamps) { feed.press(button) }
    }

    @ViewBuilder private var snooze: some View {
        ForEach(item.snoozes(), id: \.title) { choice in
            HubInboxSheetLine(button: ItemButton(.snooze(choice.until), choice.title, small: choice.small), lamp: nil, lamps: false) { feed.snooze(until: choice.until) }
        }
        HStack(spacing: 6) {
            DatePicker("", selection: $feed.snoozeDay, in: Date()..., displayedComponents: .date)
                .datePickerStyle(.field).labelsHidden().controlSize(.regular).fixedSize()
            Button("On that day, 09:00") { feed.snooze(until: ItemPage.snooze(day: feed.snoozeDay, now: Date())) }
                .buttonStyle(InboxButtonStyle()).accessibilityIdentifier("hub.inbox.snooze.day")
        }
        .padding(6)
    }
}

struct HubInboxSheetLine: View {
    let button: ItemButton
    let lamp: SessionStatus?
    let lamps: Bool
    let press: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: press) {
            HStack(spacing: 8) {
                if lamps { InboxLamp(status: lamp) }
                Text(button.title).ink(12.5).foregroundStyle(HubPalette.ink).truncationMode(.tail)
                Spacer(minLength: 8)
                if let small = button.small { Text(small).ink(11.5).foregroundStyle(HubPalette.muted).fixedSize() }
            }
            .padding(.horizontal, 6).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? HubPalette.soft : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityIdentifier("hub.inbox.\(button.id)")
    }
}

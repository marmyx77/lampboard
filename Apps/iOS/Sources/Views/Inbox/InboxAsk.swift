import LampBoardCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// What an item asks and the buttons under it: a decision already taken, options,
/// steps, named slots, what can be done, and the sheets those open.
struct InboxAsk: View {
    @Environment(LightsStore.self) private var store
    let id: String
    let row: RegistroInboxJSON.RowPayload
    let item: InboxItem
    @Binding var opened: InboxItemView.Opened?
    let copied: Int?
    let press: (ItemButton) -> Void

    private var desk: InboxDesk { store.inboxDesk }

    var body: some View {
        if let prior = item.prior { InboxPrior(prior: prior, press: press) }
        if !item.options.isEmpty {
            VStack(spacing: 8) {
                // The proposal is not the one to take where a decision was taken already.
                ForEach(item.options) { option in InboxOption(option: option, marked: option.proposed && item.prior == nil) { press(option.button) } }
            }
            .padding(.top, 16)
        }
        if !item.links.isEmpty { InboxButtons(buttons: item.links, press: press) }
        if !item.steps.isEmpty { InboxSteps(item: item, copied: copied, press: press) }
        if !item.slots.isEmpty { InboxSlots(id: id, item: item) }
        if let note = item.slotsNote { Text(note).ink(13).foregroundStyle(InboxInk.muted).padding(.top, 10).accessibilityIdentifier("inbox.item.slotsNote") }
        if !item.actions.isEmpty { InboxButtons(buttons: item.actions, press: press).disabled(desk.busy[id] != nil && !desk.checking.contains(id)) }
        InboxCheck(item: item)
        sheet
        ForEach(item.visits, id: \.button.id) { visit in
            InboxFlow(spacing: 4, lineSpacing: 0) {
                Text(visit.says).ink(13).foregroundStyle(InboxInk.muted)
                Button(visit.button.title) { press(visit.button) }.buttonStyle(InboxLinkStyle(size: 13)).accessibilityIdentifier("inbox.item.related")
            }
            .padding(.top, 10)
        }
    }

    @ViewBuilder private var sheet: some View {
        switch opened {
        case .snooze?: InboxSheet(title: "Bring it back") { InboxSnooze(item: item, press: press) }
        case .give?:
            InboxSheet(title: "Who takes it") {
                ForEach(item.give, id: \.id) { target in
                    InboxSheetLine(button: ItemButton(.give(target.id), target.name, small: Self.place(target, item.row.project)),
                                   lamp: .some(status(target)), press: press)
                }
            }
        case .more?: InboxSheet(title: nil) { ForEach(Array(item.more.enumerated()), id: \.offset) { _, button in InboxSheetLine(button: button, press: press) } }
        case .join?: InboxSheet(title: "Same as") { ForEach(item.joinable, id: \.id) { other in InboxSheetLine(button: ItemButton(.join(other.id), other.title), press: press) } }
        case nil: EmptyView()
        }
    }

    private func status(_ target: GiveTarget) -> SessionStatus? {
        store.session(target.id.split(separator: "#").last.map(String.init) ?? "")?.status ?? (target.live ? .idle : nil)
    }

    /// «this project», or which; and whether it runs.
    static func place(_ target: GiveTarget, _ project: String) -> String {
        let own = target.id.split(whereSeparator: { $0 == "/" || $0 == "#" }).first.map(String.init) ?? project
        return (own == project ? "this project" : own) + (target.live ? "" : ", not running")
    }
}

/// What it asks, where this phone may only read: commands are copied, links opened.
struct InboxAskRead: View {
    let item: InboxItem
    let copied: Int?
    let press: (ItemButton) -> Void

    var body: some View {
        if let prior = item.prior { InboxPrior(prior: (prior.text, nil), press: press) }
        if item.isOpen, let options = item.row.options, !options.isEmpty {
            Text("It asks to choose: " + options.map(\.label).joined(separator: "; ") + ".").ink(13).foregroundStyle(InboxInk.muted).padding(.top, 10)
        }
        if !item.links.isEmpty { InboxButtons(buttons: item.links, press: press) }
        if !item.steps.isEmpty { InboxSteps(item: item, copied: copied, press: press) }
        InboxCheck(item: item)
    }
}

private struct InboxPrior: View {
    let prior: (text: String, button: ItemButton?)
    let press: (ItemButton) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("You may have decided this already").ink(13, .semibold).padding(.bottom, 2)
            Text(prior.text).ink(13)
            if let button = prior.button {
                Button(button.title) { press(button) }.buttonStyle(InboxButtonStyle(kind: .primary)).padding(.top, 8)
                    .accessibilityIdentifier("inbox.action.prior")
            }
        }
        .foregroundStyle(InboxInk.ink)
        .padding(.horizontal, 13).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox().padding(.top, 14)
        .accessibilityElement(children: .contain).accessibilityIdentifier("inbox.item.prior")
    }
}

struct InboxCheck: View {
    let item: InboxItem
    var body: some View {
        switch item.check {
        case .line(let text)?:
            Text(text).ink(13).foregroundStyle(InboxInk.muted).padding(.top, 10).accessibilityIdentifier("inbox.item.check")
        case .notYet(let text)?:
            InboxTripBoxView(box: InboxTripBox(.bad, title: "Not yet", text: text)) { _ in }.padding(.top, -6).accessibilityIdentifier("inbox.item.check")
        case nil: EmptyView()
        }
    }
}

/// The mock's `.opt`.
private struct InboxOption: View {
    let option: InboxItem.Option
    let marked: Bool
    let press: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1

    var body: some View {
        Button(action: press) {
            HStack(alignment: .top, spacing: 10) {
                // On the title's own line, as the mock's grid has it.
                if let key = option.key { InboxKey(key).frame(height: 13.5 * 1.4 * unit) }
                VStack(alignment: .leading, spacing: 0) {
                    let beside = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
                    beside {
                        Text(option.button.title).ink(13.5, .semibold).frame(maxWidth: .infinity, alignment: .leading)
                        if option.proposed { Text("agent's proposal").ink(11).foregroundStyle(InboxInk.accentInk) }
                        if option.onlyYou { Text("Face ID").ink(11).foregroundStyle(InboxInk.muted) }
                    }
                    if let detail = option.detail, !detail.isEmpty { Text(detail).ink(12).foregroundStyle(marked ? InboxInk.proposedDetail : InboxInk.muted) }
                }
            }
            .foregroundStyle(InboxInk.ink)
            .padding(.horizontal, 13).padding(.vertical, 11)
            .frame(minHeight: 44)
            .inboxBox(marked ? InboxInk.accentSoft : InboxInk.panel, marked ? InboxInk.accentLine : InboxInk.line2)
            .contentShape(Rectangle())
        }
        .buttonStyle(InboxPressed())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(option.button.title + (option.proposed ? ", agent's proposal" : option.onlyYou ? ", Face ID" : "") + (option.detail.map { ", \($0)" } ?? ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("inbox.action.\(option.button.id)")
    }
}

struct InboxPressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
}

/// The mock's `.acts`: buttons that wrap.
struct InboxButtons: View {
    let buttons: [ItemButton]
    let press: (ItemButton) -> Void

    var body: some View {
        InboxFlow(spacing: 6, lineSpacing: 6) {
            // Two addresses are two buttons of the same kind.
            ForEach(buttons, id: \.drawn) { button in
                if button.act == .popMore {
                    Button { press(button) } label: { InboxDots().frame(minWidth: 18, minHeight: 18) }.buttonStyle(InboxButtonStyle.acts(.ghost))
                        .accessibilityLabel("More").accessibilityIdentifier("inbox.action.more")
                } else {
                    Button(button.title) { press(button) }.buttonStyle(InboxButtonStyle.acts(button.kind)).disabled(!button.enabled)
                        .accessibilityIdentifier("inbox.action.\(button.id)")
                }
            }
        }
        .padding(.top, 14)
    }
}

/// The mock's `.steps`: each with its tick, its command and Copy, its link.
struct InboxSteps: View {
    let item: InboxItem
    let copied: Int?
    let press: (ItemButton) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(item.steps) { step in
                if step.index > 0 { Rectangle().fill(InboxInk.line).frame(height: 1) }
                InboxStepLine {
                    InboxTick(text: item.steps.count > 1 ? "\(step.index + 1)" : "", done: step.done == "you", agents: step.done == "agent") {
                        press(ItemButton(.tick(step.index, step.done != "you"), ""))
                    }
                    .disabled(!step.tickable)
                    .accessibilityIdentifier("inbox.tick.\(step.index)").accessibilityLabel("Step \(step.index + 1): \(step.text)")
                    .accessibilityValue(step.done == "you" ? "done" : step.done == "agent" ? "done by its agent" : "not done")
                } words: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(step.text).strikethrough(step.done == "you").ink(13.5, line: 1.45)
                            .foregroundStyle(step.done == "you" ? InboxInk.faint : InboxInk.ink).textSelection(.enabled)
                        if let note = step.note { Text(note).ink(12, line: 1.45).foregroundStyle(InboxInk.muted) }
                    }
                    .frame(minHeight: 20, alignment: .top)
                    if let command = step.command {
                        InboxCommand(command: command, copied: copied == step.index, step: step.index) { press(ItemButton(.copy(step.index), "")) }.padding(.top, 6)
                    }
                    if let link = step.link {
                        Button(link.title) { press(link) }.buttonStyle(InboxButtonStyle(kind: .link)).padding(.top, 6)
                            .accessibilityIdentifier("inbox.step.\(step.index).link")
                    }
                }
            }
        }
        .padding(1)
        .inboxBox(InboxInk.panel, InboxInk.line, radius: 10)
        .padding(.top, 16)
    }
}

private struct InboxStepLine<Mark: View, Words: View>: View {
    @ViewBuilder let mark: () -> Mark
    @ViewBuilder let words: () -> Words
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            mark().frame(width: 22 * unit, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) { words() }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
    }
}

/// The mock's `.tick`.
private struct InboxTick: View {
    let text: String
    let done: Bool
    var agents = false
    var press: (() -> Void)?
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1

    var body: some View {
        Button { press?() } label: {
            Group {
                if done { InboxIconView(.check) } else { Text(text).font(.system(size: 11 * unit, weight: .semibold)).monospacedDigit() }
            }
            .foregroundStyle(done ? InboxInk.greenInk : InboxInk.muted)
            .frame(width: 20 * unit, height: 20 * unit)
            .background(Circle().fill(done ? InboxInk.greenSoft : .clear))
            .overlay(Circle().strokeBorder(done ? InboxInk.greenLine : InboxInk.line2, style: StrokeStyle(lineWidth: 1.5, dash: agents ? [3, 2.5] : [])))
            .contentShape(Rectangle().inset(by: -12))
        }
        .buttonStyle(.plain)
    }
}

/// The mock's `.cmd`: the command, whole, and its Copy.
private struct InboxCommand: View {
    let command: String
    let copied: Bool
    let step: Int
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(command).ink(11.5, mono: true).fixedSize().foregroundStyle(InboxInk.accentInk).textSelection(.enabled).padding(.vertical, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("inbox.command.\(step)")
            Button(copied ? "Copied" : "Copy", action: copy).buttonStyle(InboxButtonStyle()).accessibilityIdentifier("inbox.copy.\(step)")
        }
        .padding(EdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 5))
        .inboxBox(InboxInk.window, InboxInk.line, radius: 7)
    }
}

/// The pictures it asks for, by name: chosen, dropped or pasted, then sent together.
private struct InboxSlots: View {
    @Environment(LightsStore.self) private var store
    let id: String
    let item: InboxItem

    var body: some View {
        let desk = store.inboxDesk
        VStack(spacing: 0) {
            ForEach(item.slots) { slot in
                if slot.index > 0 { Rectangle().fill(InboxInk.line).frame(height: 1) }
                InboxStepLine {
                    InboxTick(text: "\(slot.index + 1)", done: slot.file != nil).allowsHitTesting(false).accessibilityHidden(true)
                } words: {
                    Text(slot.text).strikethrough(slot.file != nil).ink(13.5, line: 1.45)
                        .foregroundStyle(slot.file != nil ? InboxInk.faint : InboxInk.ink).frame(minHeight: 20, alignment: .top)
                    InboxFlow(spacing: 10, lineSpacing: 6) {
                        if let file = slot.file { InboxThumb(image: desk.pictures.here(file)).accessibilityLabel("Chosen: \(slot.text)") }
                        InboxPick(several: false, id: "inbox.slot.\(slot.index)") { desk.attach($0, to: id, slot: slot.index) } label: {
                            Text(slot.file == nil ? "Choose or drop a screenshot" : "Replace")
                        }
                        .buttonStyle(InboxButtonStyle(kind: .quiet))
                    }
                    .padding(.horizontal, 11).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9).fill(InboxInk.window))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(InboxInk.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    .padding(.top, 6)
                }
                .inboxDrop(takes: true) { desk.attach($0, to: id, slot: slot.index) }
            }
            // What is taken, said before anything is chosen.
            Text("Each at most \(InboxPictures.size(ItemFile.maxBytes)); a photo goes without its place and its date.")
                .ink(11.5).foregroundStyle(InboxInk.faint).padding(.horizontal, 12).padding(.bottom, 11).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("inbox.slots.caps")
        }
        .padding(1)
        .inboxBox(InboxInk.panel, InboxInk.line, radius: 10)
        .padding(.top, 16)
    }
}

/// The mock's `.thumb`.
struct InboxThumb: View {
    let image: UIImage?
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 5).fill(InboxInk.soft).frame(width: 60)
            }
        }
        .frame(height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(InboxInk.line2, lineWidth: 1))
        .accessibilityElement().accessibilityAddTraits(.isImage)
    }
}

/// A picture chosen: from the photo library, from Files, or from the pasteboard.
/// No permission is asked: the system's own pickers hand over only what is chosen.
struct InboxPick<Words: View>: View {
    let several: Bool
    let id: String
    let take: ([Data]) -> Void
    @ViewBuilder let label: () -> Words
    @State private var library = false
    @State private var files = false
    @State private var chosen: [PhotosPickerItem] = []
    @Environment(\.uiTesting) private var uiTesting

    var body: some View {
        Menu {
            Button { library = true } label: { Label("Photo library", systemImage: "photo.on.rectangle") }.accessibilityIdentifier(id + ".library")
            Button { files = true } label: { Label("Files", systemImage: "folder") }.accessibilityIdentifier(id + ".files")
            Button { take(Array(InboxPictures.pasted().prefix(several ? ItemFile.maxPerMessage : 1))) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                .disabled(!UIPasteboard.general.hasImages).accessibilityIdentifier(id + ".paste")
            if uiTesting {
                // The tests cannot drive the system's pickers: a picture of their own.
                Button("Test picture") { take([InboxPictures.sample]) }.accessibilityIdentifier(id + ".test")
            }
        } label: { label() }
            .accessibilityIdentifier(id)
            .photosPicker(isPresented: $library, selection: $chosen, maxSelectionCount: several ? ItemFile.maxPerMessage : 1, matching: .images)
            .fileImporter(isPresented: $files, allowedContentTypes: [.png, .jpeg, .heic, .gif, .webP], allowsMultipleSelection: several) { result in
                guard case .success(let urls) = result else { return }
                take(urls.prefix(ItemFile.maxPerMessage).compactMap { url in
                    let reading = url.startAccessingSecurityScopedResource()
                    defer { if reading { url.stopAccessingSecurityScopedResource() } }
                    return try? Data(contentsOf: url)
                })
            }
            .onChange(of: chosen) { _, items in
                guard !items.isEmpty else { return }
                chosen = []
                Task {
                    var found: [Data] = []
                    for item in items { if let data = try? await item.loadTransferable(type: Data.self) { found.append(data) } }
                    take(found)
                }
            }
    }
}

extension View {
    /// Pictures let go on it, from another app or beside it.
    func inboxDrop(takes: Bool, _ take: @escaping ([Data]) -> Void) -> some View {
        onDrop(of: takes ? [.image] : [], isTargeted: nil) { providers in
            guard takes else { return false }
            let pictures = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }.prefix(ItemFile.maxPerMessage)
            for provider in pictures {
                let type = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true } ?? UTType.image.identifier
                provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in take([data]) }
                }
            }
            return !pictures.isEmpty
        }
    }
}

/// The mock's `.sheet`: what a button opened under it.
private struct InboxSheet<Lines: View>: View {
    let title: String?
    @ViewBuilder let lines: () -> Lines
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { Text(title).ink(11.5, .semibold).foregroundStyle(InboxInk.muted).padding(EdgeInsets(top: 4, leading: 6, bottom: 6, trailing: 6)) }
            lines()
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox()
        .padding(.top, 8)
        .accessibilityElement(children: .contain).accessibilityIdentifier("inbox.item.sheet")
    }
}

private struct InboxSheetLine: View {
    let button: ItemButton
    /// The outer nil draws no lamp at all; the inner one, a lamp that does not run.
    var lamp: SessionStatus??
    let press: (ItemButton) -> Void

    var body: some View {
        Button { press(button) } label: {
            InboxTopLayout(spacing: 8) {
                if let lamp { InboxLamp(status: lamp) }
                Text(button.title).ink(12.5).foregroundStyle(InboxInk.ink)
                if let small = button.small, !small.isEmpty {
                    Text(small).ink(11.5).foregroundStyle(InboxInk.muted).layoutValue(key: InboxTopLayout.Trailing.self, value: true)
                }
            }
            .padding(.horizontal, 6).padding(.vertical, 7)
            .frame(minHeight: 38).contentShape(Rectangle())
        }
        .buttonStyle(InboxPressed())
        .accessibilityIdentifier("inbox.sheet.\(button.id)")
    }
}

private struct InboxSnooze: View {
    @Environment(LightsStore.self) private var store
    let item: InboxItem
    let press: (ItemButton) -> Void
    @State private var day = Date().addingTimeInterval(2 * 86400)

    var body: some View {
        ForEach(item.snoozes(), id: \.title) { choice in
            InboxSheetLine(button: ItemButton(.snooze(choice.until), choice.title, small: choice.small), press: press)
        }
        InboxFlow(spacing: 6, lineSpacing: 6) {
            DatePicker("Day", selection: $day, in: Date()..., displayedComponents: .date).labelsHidden().accessibilityIdentifier("inbox.snooze.date")
            Button("On that day, 09:00") { press(ItemButton(.snooze(ItemPage.snooze(day: day, now: store.inboxClock())), "day")) }
                .buttonStyle(InboxButtonStyle()).accessibilityIdentifier("inbox.snooze.day")
        }
        .padding(6)
    }
}

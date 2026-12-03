import LampBoardCore
import SwiftUI

/// What a role watches (A-M15): each piece of work, the person's words for it and whether it was
/// woken for a stop yet; set from here and taken off. The watch is the person's alone (lampd item
/// watchdog), so the Mac sends it as the person's act.
struct HubRoleWatches: View {
    @ObservedObject var crew: HubCrew
    let context: HubRoleContext
    @State private var adding = false
    @State private var item = ""
    @State private var words = ""
    @State private var showResolved = false

    private var slug: String { context.slug }
    private var project: String { context.ref.name }

    var body: some View {
        let watches = context.page?.watches ?? []
        if context.page?.watches != nil {
            CrewBox {
                CrewBoxHead(title: "Watches", hint: "woken once when the whole work stops") {
                    Text(watches.isEmpty ? "nothing" : "\(watches.count) piece\(watches.count == 1 ? "" : "s") of work").css(12).foregroundStyle(HubPalette.muted)
                    Button("Watch a piece of work…") { adding.toggle() }.crew(.ghost, .small).disabled(!context.canAct).accessibilityIdentifier("hub.role.watch")
                }
                let fold = CrewWatch.fold(watches)
                ForEach(Array(fold.watching.enumerated()), id: \.offset) { index, watch in row(watch, first: index == 0) }
                // Its work closed, a watch has nothing left to look at: folded, as Paperclip folds a source-resolved run (A-M15).
                if !fold.resolved.isEmpty {
                    Button(showResolved ? "Hide \(fold.resolved.count) source-resolved" : "\(fold.resolved.count) source-resolved") { showResolved.toggle() }
                        .crew(.ghost, .small).padding(.horizontal, 12).padding(.vertical, 6).accessibilityIdentifier("hub.role.watchesResolved")
                    if showResolved {
                        ForEach(Array(fold.resolved.enumerated()), id: \.offset) { index, watch in row(watch, first: index == 0 && fold.watching.isEmpty) }
                    }
                }
            }
            .padding(.top, 14)
            if adding { form }
        }
    }

    private func row(_ watch: CrewWatch, first: Bool) -> some View {
        CrewRow(title: watch.title, small: line(watch), first: first) {
            if watch.resolved == true {
                Text("Source-resolved").css(11, .semibold).foregroundStyle(HubPalette.greenInk)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).stroke(HubPalette.greenInk.opacity(0.4)))
                    .help("Its work is closed: the watch has nothing left to look at.")
            }
            Button("Stop watching") {
                act(.init(.watchdog, project: project, role: slug, path: watch.item, on: false), "\(context.role.name) no longer watches \u{201C}\(watch.title)\u{201D}")
            }
            .crew(.ghost, .small).disabled(!context.canAct)
        }
    }

    private func line(_ watch: CrewWatch) -> String {
        [watch.item, watch.instructions.map { "\u{201C}\($0)\u{201D}" }, watch.lastStop == nil ? "no stop yet" : "woken for its last stop"].compactMap { $0 }.joined(separator: " · ")
    }

    private var form: some View {
        CrewBox {
            VStack(alignment: .leading, spacing: 8) {
                CrewLabelled(label: "The piece of work") { CrewField(label: "Its item", text: $item, onSubmit: watch) }
                CrewLabelled(label: "What to look for") { CrewField(label: "Your words, under its mandate", text: $words, onSubmit: watch) }
                HStack(spacing: 6) {
                    Button("Watch it", action: watch).crew(.primary, .small).disabled(item.trimmed.isEmpty || !context.canAct).accessibilityIdentifier("hub.role.watchGo")
                    Button("Cancel") { adding = false }.crew(.ghost, .small).keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
    }

    private func watch() {
        let id = item.trimmed
        guard !id.isEmpty else { return }
        act(.init(.watchdog, project: project, role: slug, text: words.trimmed.isEmpty ? nil : words.trimmed, path: id, on: true),
            "\(context.role.name) watches \(id) and all its parts")
        item = ""; words = ""; adding = false
    }

    private func act(_ ask: CrewAsk, _ said: String) {
        guard let host = context.host else { return }
        Task { await crew.act(ask, host: host, said: said) }
    }
}

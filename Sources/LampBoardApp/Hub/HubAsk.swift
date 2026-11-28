import LampBoardCore
import SwiftUI

/// When the panel gives no command bar (the tests' Hub without a panel): an idle one.
@MainActor
enum HubNoBar {
    static let bar = CommandBarModel()
}

/// The mock's `.askrow`: «Search or ask…» with ⌘K, and «+». The field is the
/// panel's own command bar — the same search of the conversations and the same
/// question to LampMaster —; a conversation found opens in the Hub, LampMaster's
/// answer comes over the centre (`HubAnswerBand`). «+» starts a session, makes a
/// project, or attaches one.
struct HubAskRow: View {
    @ObservedObject var model: HubModel
    @ObservedObject var bar: CommandBarModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 8) {
                    Path { p in
                        p.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 9, height: 9))
                        p.move(to: CGPoint(x: 10.5, y: 10.5)); p.addLine(to: CGPoint(x: 13.5, y: 13.5))
                    }
                    .applying(CGAffineTransform(scaleX: 14 / 16, y: 14 / 16))
                    .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(width: 14, height: 14)
                    TextField("", text: $bar.text, prompt: Text("Search or ask…").foregroundColor(HubPalette.muted))
                        .textFieldStyle(.plain).css(12, box: 18.8).padding(.leading, 2).foregroundStyle(HubPalette.ink)
                        .focused($focused)
                        .onSubmit(submit)
                        .onKeyPress(.downArrow) { bar.move(1); return .handled }
                        .onKeyPress(.upArrow) { bar.move(-1); return .handled }
                        .onKeyPress(.escape) { bar.clear(); focused = false; return .handled }
                        .accessibilityIdentifier("hub.ask")
                    // `kbd`: 10.5 points, a frame one point wide and two at the bottom.
                    Text("⌘K").css(10.5).foregroundStyle(HubPalette.muted)
                        .padding(.horizontal, 5).padding(.top, 1).padding(.bottom, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(HubPalette.line2))
                        .overlay(RoundedRectangle(cornerRadius: 4).fill(HubPalette.soft).padding(.horizontal, 1).padding(.top, 1).padding(.bottom, 2))
                        .overlay(Text("⌘K").css(10.5).foregroundStyle(HubPalette.muted).padding(.top, 1).padding(.bottom, 2))
                }
                .foregroundStyle(HubPalette.muted)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(HubPalette.window))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(HubPalette.line, lineWidth: 1))
                Menu {
                    Button("New session…") { model.openNewSession?(nil, nil) }
                    Button("New project…") { model.deps.teams?.page = .newProject }
                    Button("Attach a project…") { model.deps.teams?.page = .attach }
                } label: {
                    Text("+").font(.system(size: 13)).foregroundStyle(HubPalette.ink)
                        .frame(width: 32).frame(maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 8).fill(HubPalette.soft))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(HubPalette.line2, lineWidth: 1))
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .help("New session, new project, attach a project")
                .accessibilityIdentifier("hub.plus")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            // ⌘K: into the field, from anywhere in the Hub.
            Button("") { focused = true }.keyboardShortcut("k", modifiers: .command).opacity(0).frame(width: 0, height: 0)
            if !bar.shownResults.isEmpty { results }
        }
        .onChange(of: focused) { _, on in if on { bar.focus() } else { bar.blurred() } }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(bar.shownResults.prefix(8).enumerated()), id: \.element.id) { index, result in
                Button { choose(result) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(result.title).css(12.5).foregroundStyle(HubPalette.ink)
                        if !result.detail.isEmpty { Text(result.detail).css(11).foregroundStyle(HubPalette.muted) }
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(index == bar.selected ? HubPalette.soft : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line2, lineWidth: 1))
        .padding(.horizontal, 10).padding(.bottom, 6)
        .accessibilityIdentifier("hub.ask.results")
    }

    private func submit() {
        guard bar.shownResults.indices.contains(bar.selected) else { return }
        choose(bar.shownResults[bar.selected])
    }

    /// A conversation opens here, in the Hub; the rest is the bar's own.
    private func choose(_ result: CommandBar.Result) {
        if result.kind == .session, let id = result.sessionId {
            model.selected = id
            bar.clear()
            focused = false
        } else {
            bar.choose(result)
        }
    }
}

/// The mock's `.answer`: LampMaster's answer over the centre, until closed.
struct HubAnswerBand: View {
    @ObservedObject var bar: CommandBarModel

    var body: some View {
        if let answer = bar.answer {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold))
                        Text("LampMaster").css(13, .semibold)
                    }
                    .foregroundStyle(Color(hub: 0x40C7B8))
                    Text(answer).css(13, lines: nil).foregroundStyle(HubPalette.ink).frame(maxWidth: 560, alignment: .leading)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button("Close") { bar.clear() }.buttonStyle(MockButtonStyle(kind: .ghost))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color(hub: 0x141C1E))
                Rectangle().fill(HubPalette.line).frame(height: 1)
            }
            .accessibilityIdentifier("hub.answer")
        }
    }
}

/// What LampMaster's row used to say, where the mock puts LampMaster: the band
/// over the centre — its cards waiting, or its last round failing — with Open.
struct HubLampMasterBand: View {
    @ObservedObject var service: LampMasterService
    let open: () -> Void

    var body: some View {
        let snapshot = service.snapshot
        let failed = snapshot.lastRound?.failure != nil
        if snapshot.enabled, failed || !snapshot.open.isEmpty {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold))
                        Text("LampMaster").css(13, .semibold)
                    }
                    .foregroundStyle(Color(hub: 0x40C7B8))
                    Text(failed ? "Its last round did not finish. Open it to see why."
                                : "\(snapshot.open.count) card\(snapshot.open.count == 1 ? "" : "s") for you.")
                        .css(13).foregroundStyle(failed ? Color(hub: 0xF7C2BB) : HubPalette.ink)
                    Spacer(minLength: 0)
                    Button("Open", action: open).buttonStyle(MockButtonStyle(kind: .ghost))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color(hub: 0x141C1E))
                Rectangle().fill(HubPalette.line).frame(height: 1)
            }
            .accessibilityIdentifier("hub.lampmaster.band")
        }
    }
}

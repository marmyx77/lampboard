import SwiftUI
import LampBoardCore

/// The last answer to read (decision Q4), and the messages before it: the last twelve,
/// with how many earlier ones are not shown. Not a chat: nothing is written from here
/// (D162). The answer is set as text to be read, the steps before it quieter; the
/// terminal is one tap away at the thumb. While it is on screen with the app active,
/// the answer is read (D172).
struct ReadingView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    let sessionId: String
    let openTerminal: () -> Void

    @State private var slice: TranscriptSlice?
    @State private var failure: String?

    var body: some View {
        Group {
            if let session = store.session(sessionId) {
                ScrollView {
                    content(session)
                        .frame(maxWidth: 640, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { terminalBar(session) }
            } else {
                ContentUnavailableView("This session is gone", systemImage: "circle.dashed",
                                       description: Text("It ended, or its machine no longer reports it."))
            }
        }
        .background(Theme.window.ignoresSafeArea())
        .navigationTitle(store.session(sessionId)?.displayName ?? "Reading")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            if let session = store.session(sessionId) {
                ToolbarItem(placement: .principal) {
                    SessionTitle(session: session, machine: store.machineName(for: session.sourceId))
                }
            }
            // The iPad's column already says it; a phone's pushed screen has no column.
            if store.isDemo && sizeClass != .regular {
                DemoToolbarItem()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.reading")
        .task(id: sessionId) { await load() }
        .onAppear { store.readingAppeared(sessionId, active: store.isAppActive) }
        .onDisappear { store.readingDisappeared(sessionId) }
    }

    /// The answer first, where the eye lands: that is what the green lamp was about.
    /// What led to it follows, in order, quieter.
    @ViewBuilder
    private func content(_ session: LightSession) -> some View {
        if let slice {
            let lastAnswer = slice.messages.lastIndex { $0.role == .assistant }
            let before = Array(slice.messages.prefix(lastAnswer ?? slice.messages.count))
            let after = lastAnswer.map { Array(slice.messages.suffix(from: $0 + 1)) } ?? []
            VStack(alignment: .leading, spacing: 14) {
                if let lastAnswer {
                    LastAnswer(message: slice.messages[lastAnswer],
                               age: ShortSpan.label(since: session.updatedAt, now: store.now))
                }
                ForEach(after) { MessageView(message: $0) }
                if !before.isEmpty || slice.omitted > 0 {
                    Text("Before this answer")
                        .font(.system(.headline, design: .rounded))
                        .foregroundStyle(Theme.ink)
                        .padding(.top, 22)
                        .accessibilityAddTraits(.isHeader)
                    if slice.omitted > 0 {
                        Text("\(slice.omitted) earlier \(slice.omitted == 1 ? "message" : "messages") not shown")
                            .font(.system(.footnote, design: .rounded))
                            .foregroundStyle(Theme.muted)
                            .accessibilityIdentifier("reading.omitted")
                    }
                    ForEach(before) { MessageView(message: $0) }
                }
            }
        } else if let failure {
            Text(failure)
                .font(.system(.body, design: .rounded))
                .foregroundStyle(Theme.muted)
                .accessibilityIdentifier("reading.failure")
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        }
    }

    /// At the thumb: the terminal, or why there is none. Where the terminal cannot open
    /// (off on that Mac, a machine that does not answer) the button stays in its place,
    /// dimmed, under the reason: a door that only leads to «it's off» is not a door.
    private func terminalBar(_ session: LightSession) -> some View {
        let availability = store.terminalAvailability(for: session)
        return VStack(alignment: .leading, spacing: 8) {
            if let note = availability.explanation {
                Label {
                    Text(note)
                } icon: {
                    Image(systemName: availability == .offOnThisMac ? "lock.fill" : "wifi.exclamationmark")
                }
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("reading.terminalOff")
            }
            Button(action: openTerminal) {
                Label(availability == .available ? "Open Terminal" : "Terminal", systemImage: "terminal")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AskButtonStyle(prominent: availability == .available))
            .disabled(availability != .available)
            .opacity(availability == .available ? 1 : 0.45)
            .keyboardShortcut("t", modifiers: .command)
            .accessibilityIdentifier("reading.terminal")
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Theme.panel.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func load() async {
        do {
            slice = try await store.transcript(sessionId)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// The answer the green lamp was about: set to be read, with how long ago it came.
struct LastAnswer: View {
    let message: TranscriptMessage
    let age: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                LampView(status: .ready, size: 8, calm: true, glowScale: 0.5)
                Text("Last answer · \(age) ago")
                    .font(.system(.footnote, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
            MarkdownText(text: message.text, size: .body)
        }
        .padding(.bottom, 8)
    }
}

/// One message: the person's prompts quiet, the answers in full, tool calls in mono.
struct MessageView: View {
    let message: TranscriptMessage

    var body: some View {
        switch message.role {
        case .user:
            VStack(alignment: .leading, spacing: 4) {
                Text("You")
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.accent)
                Text(MarkdownSplit.attributed(message.text))
                    .font(.system(.callout, design: .rounded))
                    .foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accentSoft))
            .accessibilityElement(children: .combine)
        case .tool:
            Label {
                Text(message.text)
            } icon: {
                Image(systemName: "chevron.right.square")
            }
            .font(.system(.footnote, design: .monospaced))
            .foregroundStyle(Theme.muted)
            .lineLimit(3)
        case .assistant:
            MarkdownText(text: message.text, size: .callout)
                .opacity(0.88)
        }
    }
}

/// Markdown as the Hub's reading shows it: paragraphs and lists with inline styles,
/// fenced code in mono. Enough for an answer; tables wait for the Core's `MarkdownBlocks`.
struct MarkdownText: View {
    let text: String
    var size: Font.TextStyle = .body

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(MarkdownSplit.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .code(let code):
                    Text(code)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(Theme.ink)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
                case .prose(let prose):
                    Text(MarkdownSplit.attributed(prose))
                        .font(.system(size))
                        .lineSpacing(size == .body ? 5 : 3)
                        .foregroundStyle(Theme.ink)
                        .tint(Theme.accent)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

/// Splits fenced code from prose. Pure, so a test can hold it.
enum MarkdownSplit {
    enum Block: Equatable { case prose(String), code(String) }

    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var prose: [String] = []
        var code: [String]?
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if let open = code {
                    blocks.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    if !prose.isEmpty { blocks.append(.prose(prose.joined(separator: "\n"))); prose = [] }
                    code = []
                }
            } else if code != nil {
                code?.append(line)
            } else {
                prose.append(line)
            }
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        if !prose.isEmpty { blocks.append(.prose(prose.joined(separator: "\n"))) }
        return blocks.filter { block in
            if case .prose(let text) = block { return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return true
        }
    }

    static func attributed(_ prose: String) -> AttributedString {
        // Inline Markdown only; a list item keeps its line and gets a bullet.
        let prose = prose.components(separatedBy: "\n").map { line in
            line.hasPrefix("- ") || line.hasPrefix("* ") ? "•  " + String(line.dropFirst(2)) : line
        }.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: prose, options: options)) ?? AttributedString(prose)
    }
}

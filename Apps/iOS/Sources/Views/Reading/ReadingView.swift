import SwiftUI

/// The Hub's header for a session: its lamp, its name, and «machine · surface · mode · letter».
struct SessionHeader: View {
    let session: LightSession
    let machine: String

    var body: some View {
        HStack(spacing: 10) {
            LampView(status: session.status, size: 11, calm: true, glowScale: 0.5)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.displayName)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(meta)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("session.header")
    }

    private var meta: String {
        [machine, session.surface ?? session.agent.displayName, session.permissionMode, session.context?.modelInitial]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// The last answer to read (decision Q4), and the messages before it: the last twelve,
/// with how many earlier ones are not shown. Not a chat: nothing is written from here
/// (D162). While it is on screen with the app active, the answer is read (D172).
struct ReadingView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    let sessionId: String
    let openTerminal: () -> Void

    @State private var slice: TranscriptSlice?
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            if let session = store.session(sessionId) {
                SessionHeader(session: session, machine: store.machineName(for: session.sourceId))
                if let note = store.terminalAvailability(for: session).explanation, session.status != .ready {
                    Text(note)
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.ink)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accentSoft)
                        .accessibilityIdentifier("reading.terminalOff")
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if let slice {
                                if slice.omitted > 0 {
                                    Text("\(slice.omitted) earlier \(slice.omitted == 1 ? "message" : "messages") not shown")
                                        .font(.system(size: 12, design: .rounded))
                                        .foregroundStyle(Theme.muted)
                                        .frame(maxWidth: .infinity)
                                        .accessibilityIdentifier("reading.omitted")
                                }
                                ForEach(slice.messages) { message in
                                    MessageView(message: message).id(message.id)
                                }
                            } else if let failure {
                                Text(failure).foregroundStyle(Theme.muted)
                            } else {
                                ProgressView().frame(maxWidth: .infinity)
                            }
                        }
                        .padding(16)
                    }
                    .onChange(of: slice) { _, slice in
                        if let last = slice?.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            } else {
                ContentUnavailableView("This session is gone", systemImage: "circle.dashed",
                                       description: Text("It ended, or its machine no longer reports it."))
            }
        }
        .background(Theme.window.ignoresSafeArea())
        .navigationTitle("Reading")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: openTerminal) {
                    Label("Terminal", systemImage: "terminal")
                        .labelStyle(.titleAndIcon)
                }
                .accessibilityIdentifier("reading.terminal")
            }
        }
        .accessibilityIdentifier("screen.reading")
        .task(id: sessionId) { await load() }
        .onAppear { store.readingAppeared(sessionId, active: scenePhase == .active) }
        .onDisappear { store.readingDisappeared(sessionId) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.appBecameActive() }
        }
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

/// One message: the person's prompts quiet, the answers in full, tool calls in mono.
struct MessageView: View {
    let message: TranscriptMessage

    var body: some View {
        switch message.role {
        case .user:
            Text(message.text)
                .font(.system(size: 14))
                .foregroundStyle(Theme.ink)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.accentSoft))
        case .tool:
            Text(message.text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.muted)
                .lineLimit(3)
        case .assistant:
            MarkdownText(text: message.text)
        }
    }
}

/// Markdown as the Hub's reading shows it: paragraphs and lists with inline styles,
/// fenced code in mono. Enough for an answer; tables wait for the Core's `MarkdownBlocks`.
struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(MarkdownSplit.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .code(let code):
                    Text(code)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.ink)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
                case .prose(let prose):
                    Text(MarkdownSplit.attributed(prose))
                        .font(.system(size: 15))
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
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: prose, options: options)) ?? AttributedString(prose)
    }
}

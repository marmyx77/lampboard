import LampBoardCore
import SwiftUI

/// A project's first conversation (mock 7, `talkHTML`): the band that says nothing
/// is made before a yes, what the person said, the role's questions or proposal,
/// and the composer. Each card is drawn from the machine's stage, never guessed.
struct HubInterviewPage: View {
    @ObservedObject var interview: HubInterview
    let host: String
    let task: String
    let project: (String) -> Void
    /// A file it made, opened where it is (machine, folder, path).
    var openFile: (String, String, String) -> Void = { _, _, _ in }

    private func openMade(_ path: String, _ w: InterviewWire) { openFile(host, w.folder ?? (path as NSString).deletingLastPathComponent, path) }

    var body: some View {
        let w = interview.wire
        VStack(spacing: 0) {
            RecCrumb {
                Text(w?.project ?? "").css(13).foregroundStyle(HubPalette.muted)
                Text("/").css(13).foregroundStyle(HubPalette.muted)
                Text(w?.role ?? "").css(13, .bold)
            }
            if w?.stage != .made {
                HStack(spacing: 8) {
                    RecIconView(.lock)
                    Text("Nothing is created before you say yes to a proposal.").css(12.5)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(RecInk.accentInk).padding(.horizontal, 24).padding(.vertical, 8)
                .background(Color(hub: 0x1B2733)).overlay(alignment: .bottom) { Rectangle().fill(RecInk.accentLine).frame(height: 1) }
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    if let why = interview.why { RecNote(tone: .bad, icon: .know, title: "Not done", text: why) { EmptyView() } }
                    if let w {
                        // Fixed words, no model's (T-O02): the greeting, its name dropped cleanly when it has none.
                        VStack(alignment: .leading, spacing: 2) {
                            Text(w.role).css(12, .semibold).foregroundStyle(HubPalette.inkSoft)
                            Text(InterviewText.greeting(agent: w.role == "chief" ? nil : w.role, project: w.project, picked: true)).wraps(13.5).foregroundStyle(HubPalette.inkSoft)
                                .accessibilityIdentifier("hub.interview.greeting")
                        }
                    }
                    // The person's answers to its questions, once sent: theirs, as the machine keeps them.
                    if let answered = w?.answered { you(answered, nil).accessibilityIdentifier("hub.interview.answered") }
                    ForEach(Array(interview.said.enumerated()), id: \.offset) { _, line in you(line.text, line.at) }
                    if let w { card(w) } else { RecSkeleton(rows: 3) }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            compose(w)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(HubPalette.window).foregroundStyle(HubPalette.ink)
        .onAppear { interview.open(host, task) }
        .onDisappear { interview.close() }
        .accessibilityIdentifier("hub.interview")
    }

    private func you(_ text: String, _ at: Date?) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let at { Text(RecurringWords.time(at, zone: .current)).css(12).foregroundStyle(RecInk.faint) }
            Text(text).wraps(13.5).foregroundStyle(Color(hub: 0xE3EEF8)).padding(.horizontal, 12).padding(.vertical, 8)
                .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: 3, topTrailingRadius: 12).fill(HubPalette.accentSoft))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private func card(_ w: InterviewWire) -> some View {
        switch w.stage {
        case .open:
            if let hold = w.hold { held(hold, w) } else if let said = w.run?.words(role: w.role) { failed(said, w) } else {
                // «Reading» only while its run is queued or going (J2); a lampd that does not say reads as before.
                CraftTalkCard(title: "\(w.role) is reading") { RecHint("Its questions come here, in one card. Or just write below.") }
            }
        case .questions: questions(w)
        case .proposal, .aside: proposal(w)
        case .refused:
            RecNote(tone: .plain, icon: .cross, title: "You said no", text: "Nothing was created. \(w.role) stays here if you want to talk.") { EmptyView() }
        case .making, .made:
            if w.stage == .making, let hold = w.hold { held(hold, w) }
            // A run that failed while it made what was approved says so, with «Try again» (J2).
            if case .failed(let said) = w.card { failed(said, w) } else {
                CraftTalkCard(title: w.madeCard.title) {
                    ForEach(w.rows.filter { w.chosen.isEmpty || w.chosen.contains($0.id) }, id: \.id) { row in
                        HStack(spacing: 10) {
                            RecIconView(w.stage == .made ? .tick : .wait).foregroundStyle(RecInk.faint).frame(width: 18)
                            Text(row.name).css(13)
                            Spacer(minLength: 6)
                            RecHint(row.kind ?? "")
                        }
                        .padding(.vertical, 6)
                    }
                    RecHint(w.madeCard.hint).accessibilityIdentifier("hub.interview.madeHint")
                    // What it made, each opened where it is (real use, 4 December 2026: never shown).
                    ForEach(w.madeFiles, id: \.path) { file in
                        HStack(spacing: 10) {
                            RecIconView(.folder).foregroundStyle(RecInk.faint).frame(width: 18)
                            Text(file.title).css(13, .semibold)
                            Spacer(minLength: 6)
                            Button("Open") { openMade(file.path, w) }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
                                .help(file.path).accessibilityIdentifier("hub.interview.made.open")
                        }
                        .padding(.vertical, 4)
                    }
                    if w.stage == .made {
                        Button("Open the project") { project(w.project) }.buttonStyle(RecButtonStyle(kind: .primary)).padding(.top, 8)
                    }
                }
            }
        }
    }

    /// What holds the role's run, in place of «reading» (J7): why, when it goes on, and the step.
    private func held(_ hold: InterviewHold, _ w: InterviewWire) -> some View {
        let said = hold.words(role: w.role, now: Date())
        return CraftTalkCard(title: said.title) {
            RecHint(said.text).accessibilityIdentifier("hub.interview.hold")
            switch said.step {
            case .pickAccount?:
                HStack(alignment: .top, spacing: 8) {
                    HubAccountChoice(host: host, account: $interview.account, id: "hub.interview.account").frame(maxWidth: 420, alignment: .leading)
                    Button("Go on with it") { interview.act(.account) }.buttonStyle(RecButtonStyle(kind: .primary))
                        .disabled(interview.asking || interview.account == hold.account).accessibilityIdentifier("hub.interview.useAccount")
                }
                .padding(.top, 8)
            case .raiseCap?, .resume?, .openTeam?:
                Button(said.button ?? "Open the project") { project(w.project) }.buttonStyle(RecButtonStyle()).padding(.top, 8)
            case .liftStop?, nil: EmptyView()
            }
        }
        .onAppear { if let a = hold.account { interview.account = a } }
    }

    /// Its run failed, or ended asking nothing (J2): why, in the person's words, «Try again», and
    /// the account beside it when a login or a credit is the cause.
    private func failed(_ said: InterviewRun.Words, _ w: InterviewWire) -> some View {
        CraftTalkCard(title: said.title) {
            RecHint(said.text).accessibilityIdentifier("hub.interview.failed")
            HStack(alignment: .top, spacing: 8) {
                if said.pickAccount {
                    HubAccountChoice(host: host, account: $interview.account, id: "hub.interview.account").frame(maxWidth: 420, alignment: .leading)
                    Button("Go on with it") { interview.act(.account) }.buttonStyle(RecButtonStyle())
                        .disabled(interview.asking || interview.account.isEmpty).accessibilityIdentifier("hub.interview.useAccount")
                }
                if said.tryAgain {
                    Button("Try again") { interview.act(.retry) }.buttonStyle(RecButtonStyle(kind: .primary))
                        .disabled(interview.asking).accessibilityIdentifier("hub.interview.retry")
                }
            }
            .padding(.top, 8)
        }
    }

    private func questions(_ w: InterviewWire) -> some View {
        CraftTalkCard(title: "\(w.questions.count == 3 ? "Three" : "\(w.questions.count)") questions, one send") {
            ForEach(w.questions, id: \.id) { q in
                Text(q.text).css(13, .semibold).padding(.top, 10)
                ForEach(Array(q.options.enumerated()), id: \.offset) { i, option in
                    CraftPick(on: interview.answers[q.id] == i, round: true, title: option) { interview.answers[q.id] = i }
                }
            }
            HStack(spacing: 6) {
                Button("Send") { interview.act(.answer) }.buttonStyle(RecButtonStyle(kind: .primary))
                    .disabled(w.questions.contains { interview.answers[$0.id] == nil } || interview.asking).accessibilityIdentifier("hub.interview.send")
                Button("Skip the questions") { interview.act(.skip) }.buttonStyle(RecButtonStyle(kind: .ghost)).disabled(interview.asking)
            }
            .padding(.top, 14)
        }
    }

    private func proposal(_ w: InterviewWire) -> some View {
        let n = w.rows.filter { interview.picked.contains($0.id) }.count
        return CraftTalkCard(title: "Proposal" + ((w.version ?? 1) > 1 ? ", version \(w.version ?? 1)" : "")) {
            if let text = w.text { RecHint(text) }
            VStack(spacing: 2) {
                ForEach(w.rows, id: \.id) { row in
                    CraftPick(on: interview.picked.contains(row.id), title: row.name, right: row.kind ?? "", small: row.about ?? "") {
                        if interview.picked.remove(row.id) == nil { interview.picked.insert(row.id) }
                    }
                }
            }
            .padding(.horizontal, -6).padding(.top, 6)
            HStack(spacing: 6) {
                Button("Yes, create these \(n)") { interview.act(.choose) }.buttonStyle(RecButtonStyle(kind: .primary)).disabled(n == 0 || interview.asking)
                    .accessibilityIdentifier("hub.interview.yes")
                Button("Change something…") { interview.changing.toggle() }.buttonStyle(RecButtonStyle())
                Button("No") { interview.act(.no) }.buttonStyle(RecButtonStyle(kind: .ghost)).disabled(interview.asking)
                if w.stage == .proposal { Button("Later") { interview.act(.later) }.buttonStyle(RecButtonStyle(kind: .ghost)).disabled(interview.asking) }
            }
            .padding(.top, 14)
            if interview.changing {
                HStack(spacing: 6) {
                    RecInput(placeholder: "What to change", text: $interview.changeWords, width: 340, id: "hub.interview.change")
                    Button("Send") { interview.act(.change) }.buttonStyle(RecButtonStyle(kind: .primary))
                        .disabled(interview.changeWords.trimmingCharacters(in: .whitespaces).isEmpty || interview.asking)
                }
                .padding(.top, 8)
            }
            RecHint(w.stage == .aside ? "Set aside. You can still say yes to it." : "Your yes is for this version. A changed one asks again.").padding(.top, 8)
        }
    }

    private func compose(_ w: InterviewWire?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 4) {
                TextField("", text: $interview.words, prompt: Text("Write to \(w?.role ?? "chief")…").foregroundStyle(RecInk.faint), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13.5)).lineLimit(1...5).padding(.vertical, 7)
                    .onSubmit { if !interview.words.isEmpty { interview.act(.say) } }
                    .accessibilityIdentifier("hub.interview.words")
                Button { interview.act(.say) } label: { RecIconView(.send) }.buttonStyle(RecButtonStyle(kind: .primary))
                    .disabled(interview.words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || interview.asking || w == nil || w?.stage == .made)
                    .accessibilityLabel("Send")
            }
            .padding(EdgeInsets(top: 4, leading: 11, bottom: 4, trailing: 4))
            .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line2, lineWidth: 1))
            .frame(maxWidth: 620)
            RecHint("Goes to \(w?.role ?? "chief"), in its first task on \(host).")
        }
        .padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 12)
        .overlay(alignment: .top) { RecRule() }
    }
}

/// `.tcard`.
struct CraftTalkCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).css(14, .bold)
            content()
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(HubPalette.line2, lineWidth: 1))
    }
}

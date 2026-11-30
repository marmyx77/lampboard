import LampBoardCore
import SwiftUI

/// The Log tab: a run's log, followed while it goes; its tools, its errors, words
/// found in it; what came before, and its other tries.
struct HubRoleLog: View {
    @ObservedObject var crew: HubCrew
    let context: HubRoleContext
    @State private var show = RunLogQuery.Show.all
    @State private var find = ""
    @State private var follow = true
    @State private var run: String?
    @State private var attempt: Int?
    @State private var lines: [CrewLog.Line] = []
    @State private var page: RunLogPage?
    @State private var start: Int?
    @State private var failed: String?
    @State private var reading = true

    private var chosen: String? { run ?? context.crew.run?.run ?? context.page?.runs.first?.run }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                CrewSegments(choices: [("all", "All"), ("tools", "Tools"), ("errors", "Errors")], value: show.rawValue, press: { show = RunLogQuery.Show(rawValue: $0) ?? .all }, mark: "log show")
                CrewField(label: "Find in the log", text: $find, width: 150)
                if let tries = page?.tries, tries.count > 1 {
                    CrewSegments(choices: tries.enumerated().map { ("\($0.element.run)/\($0.element.attempt)", CrewLog.tryLabel($0.offset + 1)) }, value: "\(page?.run ?? "")/\(page?.attempt ?? 0)", press: { id in
                        guard let one = tries.first(where: { "\($0.run)/\($0.attempt)" == id }) else { return }
                        run = one.run
                        attempt = one.attempt
                    }, mark: "log try")
                }
                Spacer(minLength: 6)
                Button("Follow") { follow.toggle() }.crew(follow ? .on : .plain, .small).accessibilityAddTraits(follow ? .isSelected : []).clickMark("log Follow")
            }
            .padding(.top, 12)
            if let failed {
                CrewNote(look: .bad, icon: .know, title: "The log of this run cannot be read", text: failed) { Button("Try again") { Task { await read() } }.crew(.plain, .small) }
            } else if chosen == nil || (lines.isEmpty && !reading && find.isEmpty && show == .all) {
                Text(CrewLog.empty).css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 16).padding(.vertical, 10)
            } else if lines.isEmpty, reading {
                CrewSkeleton(rows: 6)
            } else {
                list
            }
            if let page {
                if let damage = CrewLog.damage(page) { Text(damage).crewWords(12).foregroundStyle(CrewInk.redInk).padding(.top, 6) }
                Text(CrewLog.foot(page, reachable: context.canAct)).crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(chosen ?? "")|\(attempt ?? 0)|\(show.rawValue)|\(find)") { await watch() }
    }

    private var list: some View {
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if page?.earlier == true || start.map({ $0 > 0 }) == true {
                        Button("Load earlier") { Task { await earlier() } }.buttonStyle(MockLinkStyle()).clickMark("log Load earlier").padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 6)
                    }
                    ForEach(lines) { line in
                        HStack(alignment: .top, spacing: 8) {
                            Text(line.time).foregroundStyle(CrewInk.faint).frame(width: 62, alignment: .leading)
                            Text(line.text).foregroundStyle(ink(line.look)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }
                        // The mock's line of 1.6: 18.4.
                        .font(.system(size: 11.5, design: .monospaced)).lineSpacing(4.4).frame(minHeight: 18.4)
                        .padding(.horizontal, 12)
                        .id(line.id)
                    }
                    if lines.isEmpty { Text(CrewLog.noMatch).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(HubPalette.muted).padding(.horizontal, 12) }
                }
                .padding(.vertical, 8)
            }
            .frame(height: 340)
            .background(RoundedRectangle(cornerRadius: 9).fill(CrewInk.termBox))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(HubPalette.line, lineWidth: 1))
            .padding(.top, 8)
            .onChange(of: lines.last?.id) { _, last in if follow, let last { reader.scrollTo(last, anchor: .bottom) } }
            .onAppear { if let last = lines.last?.id { reader.scrollTo(last, anchor: .bottom) } }
            .accessibilityIdentifier("hub.role.log")
        }
    }

    private func ink(_ look: CrewLog.Look) -> Color {
        switch look {
        case .say: return CrewInk.termInk
        case .tool: return CrewInk.accentInk
        case .error: return CrewInk.redInk
        case .quiet: return HubPalette.muted
        }
    }

    private func query(_ run: String) -> RunLogQuery {
        RunLogQuery(run: run, attempt: attempt, show: show, find: find.trimmed.nilIfEmpty.map { String($0.prefix(RunLogQuery.maxFind)) })
    }

    /// Read from its end, then followed while somebody writes it.
    private func watch() async {
        if !find.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
        guard !Task.isCancelled else { return }
        await read()
        while !Task.isCancelled, page?.state == .live || page?.state == RunLogState.none {
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
            await more()
        }
    }

    private func ask(_ query: RunLogQuery) async -> RunLogPage? {
        guard let host = context.host else { return nil }
        let answer = await crew.ask(.init(.log, project: context.ref.name, role: context.slug, log: query), host: host)
        if Task.isCancelled { return nil }
        failed = answer?.log == nil ? answer?.words ?? "\(context.machine) does not answer." : nil
        return answer?.log
    }

    private func read() async {
        guard let run = chosen else { reading = false; return }
        reading = true
        defer { reading = false }
        guard let found = await ask(query(run)) else { return }
        page = found
        start = found.start
        lines = (found.entries + found.unfinished).map { CrewLog.line($0) }
    }

    private func more() async {
        guard let run = chosen, let at = page?.next else { return }
        var next = query(run)
        next.from = at
        next.attempt = page?.attempt
        guard let found = await ask(next) else { return }
        let fresh = (found.entries + found.unfinished).map { CrewLog.line($0) }
        let old = page.map { old in lines.filter { line in !old.unfinished.contains { "\($0.seq).\($0.part)" == line.id } } } ?? lines
        let ids = Set(fresh.map(\.id))
        let joined = Array((old.filter { !ids.contains($0.id) } + fresh).suffix(CrewLog.kept))
        if joined != lines { lines = joined }
        page = found
    }

    private func earlier() async {
        guard let run = chosen, let at = start, at > 0 else { return }
        var before = query(run)
        before.before = at
        before.attempt = page?.attempt
        guard let found = await ask(before) else { return }
        follow = false
        start = found.start
        lines = found.entries.map { CrewLog.line($0) } + lines
        page?.earlier = found.earlier
    }
}

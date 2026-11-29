import Foundation
import LampBoardCore
import SwiftUI

/// The person's own ready-made teams: folders of this Mac, read again each time
/// the page opens. What each holds is judged before it is offered.
enum TeamShelf {
    static var folder: URL { AppConfig.homeDirectory.appendingPathComponent(".lampboard/catalog") }

    static func own() -> [(slug: String, files: [String: String])] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted().compactMap { slug in
            let at = folder.appendingPathComponent(slug).path
            guard TeamFolder.hasTeam(at) else { return nil }
            return (slug, TeamFolder.read(folder: at).files)
        }
    }

    /// A team saved as a template: its files with no value, no account, no skill kept elsewhere. nil when it is written.
    static func save(_ files: [String: String], name: String) -> (problem: String?, warnings: [String]) {
        let slug = TeamFormat.slugify(name)
        guard !slug.isEmpty else { return ("It needs a name with letters or digits.", []) }
        let at = folder.appendingPathComponent(slug)
        guard !FileManager.default.fileExists(atPath: at.path) else { return ("You have one called \(slug) already.", []) }
        let made = TeamExport.make(files, name: name)
        let check = TeamFormat.check(files: made.files, folder: slug)
        guard check.team != nil else { return (check.problems.map { "\($0)" }.joined(separator: "\n"), []) }
        do {
            for (path, text) in made.files where !path.hasPrefix("/") && !path.split(separator: "/").contains("..") {
                let to = at.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: to, options: .atomic)
            }
            return (nil, made.warnings)
        } catch {
            return ("Not saved: \(error.localizedDescription)", [])
        }
    }
}

/// «Ready-made teams».
struct HubGalleryPage: View {
    let project: HubProjectRef?
    let back: () -> Void
    let open: (String) -> Void
    @State private var cards: [TeamGallery.Card]?
    @State private var query = ""
    @State private var kind: String?

    var body: some View {
        CraftPage(toast: nil, closeToast: {}) {
            Button(project?.name ?? "New project", action: back).buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            Text("/").css(13).foregroundStyle(HubPalette.muted)
            Text("Ready-made teams").css(13, .bold)
        } content: {
            Text("Ready-made teams").tracking(-0.2).css(20, .bold)
            RecHint("Looked at first, added after. Roles ask you as any other.")
            HubFlow(spacing: 6, lineSpacing: 6) {
                RecInput(placeholder: "Search", text: $query, width: 150, id: "hub.gallery.search")
                filter("All", nil)
                ForEach(TeamGallery.kinds, id: \.self) { filter($0, $0) }
                Button("From a link…") {}.buttonStyle(RecButtonStyle(size: .small)).padding(.vertical, 4)
                    .why("A team from a link is added by `lampd team install` for now: looking at one first is not here yet")
            }
            .padding(.top, 10).padding(.bottom, 12)
            if let cards { grid(TeamGallery.find(cards, query: query, kind: kind)) } else { RecSkeleton(rows: 5) }
        }
        .background(RecKeys { key in
            guard let n = Int(key), let cards, cards.indices.contains(n - 1) else { return false }
            open(cards[n - 1].id)
            return true
        })
        .task { cards = await Task.detached { TeamGallery.cards(own: TeamShelf.own()) }.value }
        .accessibilityIdentifier("hub.gallery")
    }

    private func filter(_ title: String, _ value: String?) -> some View {
        Button(title) { kind = value }.buttonStyle(RecButtonStyle(kind: kind == value ? .on : .plain, size: .small)).padding(.vertical, 4)
    }

    @ViewBuilder private func grid(_ found: [TeamGallery.Card]) -> some View {
        if found.isEmpty {
            Text(kind == "Mine" && query.isEmpty ? "No team of yours yet. Save one from a project." : "Nothing matches.").css(12.5).foregroundStyle(HubPalette.muted).padding(.vertical, 10)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 235), spacing: 10, alignment: .top)], spacing: 10) {
            ForEach(found) { card in
                Button { open(card.id) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(card.name).css(13.5, .semibold)
                        Text(card.about).wraps(12.5).foregroundStyle(HubPalette.muted)
                        HubFlow(spacing: 6, lineSpacing: 6) {
                            RecTag(text: "\(card.roles) role\(card.roles == 1 ? "" : "s")")
                            if card.recurring > 0 { RecTag(text: "\(card.recurring) recurring") }
                            if !card.problems.isEmpty { RecTag(text: "Cannot be used", tone: .bad) } else {
                                let trust = TeamGallery.said(card.trust)
                                RecTag(text: trust.text, tone: trust.warns ? .warn : .plain)
                            }
                        }
                        .padding(.top, 3)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 13)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 11).fill(HubPalette.panel))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(HubPalette.line, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("hub.gallery.\(card.id)")
            }
        }
    }
}

/// One ready-made team: what it brings, its files, or all that is wrong with it.
struct HubReadyTeamPage: View {
    let id: String
    let gallery: () -> Void
    let use: () -> Void
    @State private var card: TeamGallery.Card?
    @State private var tab = "what"
    @State private var file = 0

    var body: some View {
        CraftPage(toast: nil, closeToast: {}) {
            Button("Ready-made teams", action: gallery).buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            Text("/").css(13).foregroundStyle(HubPalette.muted)
            Text(card?.name ?? "").css(13, .bold)
        } content: {
            if let card { page(card) }
        }
        .task(id: id) { card = await Task.detached { TeamGallery.cards(own: TeamShelf.own()).first { $0.id == id } }.value }
        .accessibilityIdentifier("hub.readyTeam")
    }

    @ViewBuilder private func page(_ card: TeamGallery.Card) -> some View {
        let trust = TeamGallery.said(card.trust)
        Text(card.name).tracking(-0.2).css(20, .bold)
        Text(card.about).wraps(13.5).foregroundStyle(HubPalette.inkSoft).frame(maxWidth: 640, alignment: .leading).padding(.top, 4)
        HubFlow(spacing: 10, lineSpacing: 4) {
            RecTag(text: trust.text, tone: trust.warns ? .warn : .good)
            Text(card.mine ? "yours" : "licence MIT").css(12.5).foregroundStyle(HubPalette.muted)
            Text(TeamGallery.size(card)).css(12.5).foregroundStyle(HubPalette.muted)
        }
        .padding(.top, 8).padding(.bottom, 10)
        if card.problems.isEmpty {
            HStack(spacing: 6) {
                Button("Use it…", action: use).buttonStyle(RecButtonStyle(kind: .primary)).accessibilityIdentifier("hub.readyTeam.use")
            }
        } else {
            RecNote(tone: .bad, icon: .know, title: "Cannot be used: \(card.problems.count) thing\(card.problems.count == 1 ? "" : "s") to fix", text: card.problems.joined(separator: "\n")) { EmptyView() }
                .padding(.top, 2)
        }
        RecTabs(tabs: [(value: "what", title: "What it brings"), (value: "files", title: "Files")], value: $tab).padding(.top, 12).padding(.bottom, 10)
        if tab == "files" { files(card) } else { brings(card) }
    }

    private func files(_ card: TeamGallery.Card) -> some View {
        let names = TeamGallery.fileNames(card), name = names.indices.contains(file) ? names[file] : names.first ?? ""
        return RecBox(most: 760) {
            HStack(alignment: .top, spacing: 0) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(names.enumerated()), id: \.offset) { index, path in
                            Button { file = index } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    RecIconView(.file)
                                    Text(path).wraps(12)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 7).fill(index == file ? HubPalette.accentSoft : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
                .frame(width: 200).frame(maxHeight: 330)
                Rectangle().fill(HubPalette.line).frame(width: 1)
                ScrollView(.vertical) {
                    Text(card.files[name] ?? "").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(RecInk.terminalInk).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                .frame(maxWidth: .infinity, maxHeight: 330)
            }
            .frame(minHeight: 230)
        }
    }

    @ViewBuilder private func brings(_ card: TeamGallery.Card) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(TeamGallery.roles(card)) { role in
                HubTreeNode(level: role.level, border: HubPalette.line, fill: HubPalette.window, working: false) {
                    Circle().strokeBorder(RecInk.lampIdle, lineWidth: 2).frame(width: 12, height: 12).padding(.top, 2)
                } content: {
                    (Text(role.name + " ").font(.system(size: 13, weight: .semibold)) + Text(role.agent).font(.system(size: 11.5)).foregroundColor(RecInk.faint)).css(13, .semibold)
                    Text(role.does).wraps(12).foregroundStyle(HubPalette.muted)
                    Text(role.reports).css(11.5).foregroundStyle(RecInk.faint)
                }
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
        let lines = TeamGallery.brings(card)
        RecBox {
            if lines.isEmpty { Text("Roles only.").css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 16).padding(.vertical, 10) }
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                if index > 0 { RecRule() }
                CraftLine(title: line.name, small: line.said) { EmptyView() }
            }
        }
        .padding(.top, 14)
    }
}

/// Before anything is written: what joins, what is left out, where.
struct HubTeamPlanPage: View {
    @ObservedObject var teams: HubTeams
    let id: String
    let project: HubProjectRef?
    /// The sheet of a new project, when the team is for one.
    let fresh: NewProject?
    let gallery: () -> Void
    let team: () -> Void
    let done: (HubProjectRef) -> Void
    @State private var card: TeamGallery.Card?
    @State private var out: Set<String> = []
    @State private var paused = true
    @State private var looked = false
    @State private var adding = false

    private var has: Bool { project.map { teams.team($0) != nil } ?? false }

    var body: some View {
        CraftPage(toast: nil, closeToast: {}) {
            Button("Ready-made teams", action: gallery).buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            Text("/").css(13).foregroundStyle(HubPalette.muted)
            Button(card?.name ?? "", action: team).buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            Text("/").css(13).foregroundStyle(HubPalette.muted)
            Text("Use it").css(13, .bold)
        } content: {
            if let card { page(card) }
        }
        .task(id: id) { card = await Task.detached { TeamGallery.cards(own: TeamShelf.own()).first { $0.id == id } }.value }
        .accessibilityIdentifier("hub.teamPlan")
    }

    private var why: String? {
        if project == nil, fresh == nil { return "Choose it from a project, or from New project" }
        if has { return "\(project?.name ?? "") has a team: on this Mac one is not added to another" }
        if let fresh, !fresh.problems.isEmpty { return fresh.problems[0] }
        return nil
    }

    @ViewBuilder private func page(_ card: TeamGallery.Card) -> some View {
        let trust = TeamGallery.said(card.trust), account = fresh?.account ?? "default"
        let draft = TeamGallery.draft(card, out: out, account: account)
        Text("\(card.name), before anything is written").tracking(-0.2).css(20, .bold)
        CraftCard(title: "Where") {
            CraftField(label: "Project") { Text(project?.name ?? (fresh.map { $0.name.isEmpty ? "A new project" : "A new project: \($0.name)" } ?? "none")).css(12.5) }
            CraftField(label: "Reports to") { Text("you").css(12.5) }
        }
        .padding(.top, 14)
        if has {
            RecNote(tone: .warn, icon: .know, title: "\(project?.name ?? "") has a team already", text: "On this Mac one team is not added to another: Change team… adds roles one by one. On a machine, its lampd merges them.") { EmptyView() }.padding(.bottom, 12)
        }
        RecBox {
            HStack(spacing: 8) {
                Text("What happens").css(12.5, .bold)
                Spacer(minLength: 8)
                RecHint("untick what you do not want")
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            RecRule()
            ForEach(Array(TeamGallery.plan(card, out: out).enumerated()), id: \.element.id) { index, row in
                if index > 0 { RecRule() }
                CraftPick(on: row.on, title: row.name, small: row.said, plain: true) { if out.remove(row.id) == nil { out.insert(row.id) } }
            }
            ForEach(TeamGallery.brings(card)) { line in
                RecRule()
                CraftLine(title: line.name, small: line.kind == "skill" && line.said.hasSuffix("comes with it") ? "Copied into the project" : line.said) {
                    RecTag(text: line.kind, tone: line.said.contains("nowhere") ? .warn : .plain)
                }
            }
        }
        if trust.warns {
            RecBox { CraftPick(on: looked, title: "I have looked at its programs", small: "They are in its files. They are never run by adding the team.") { looked.toggle() } }.padding(.top, 14)
        }
        if project?.host != nil || fresh?.host != nil {
            RecBox { CraftPick(on: paused, title: "Start it paused", small: "Nothing starts there until you resume the team.") { paused.toggle() } }.padding(.top, 14)
        }
        RecNote(tone: .plain, icon: .info, title: "Left out on purpose", text: "Its own commands, other folders and accounts: a team never brings those. Roles without an agent get Claude Code.") { EmptyView() }
            .padding(.top, 12)
        if let result = teams.result, !teams.busy { Text(result).wraps(12).foregroundStyle(RecInk.redInk).padding(.top, 10) }
        let problems = draft?.problems ?? ["Cannot be used"]
        HStack(spacing: 6) {
            Button(teams.busy ? "Adding…" : "Add it") { Task { await add(card) } }.buttonStyle(RecButtonStyle(kind: .primary))
                .why(why ?? problems.first ?? (trust.warns && !looked ? "Look at its programs first" : nil)).disabled(teams.busy).accessibilityIdentifier("hub.teamPlan.add")
            Button("Back", action: team).buttonStyle(RecButtonStyle(kind: .ghost))
            if let first = why ?? problems.first { RecHint(first) }
        }
        .padding(.top, 14)
    }

    private func add(_ card: TeamGallery.Card) async {
        guard let draft = TeamGallery.draft(card, out: out, account: fresh?.account ?? "default") else { return }
        if var new = fresh {
            new.team = draft
            if paused, let host = new.host { teams.act(TeamAction(verb: .stop, project: new.folderName), host: host) }
            if await teams.create(new) { done(HubProjectRef(root: new.folder, host: new.host)) }
        } else if let project {
            if paused, let host = project.host { teams.act(TeamAction(verb: .stop, project: project.name), host: host) }
            if await teams.apply(project, files: draft.files(slug: TeamDraft.slug(folder: project.name))) { done(project) }
        }
    }
}

/// `.fcard`, `.fr`.
struct CraftCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).css(13, .semibold).padding(.horizontal, 13).padding(.vertical, 10)
            RecRule()
            VStack(alignment: .leading, spacing: 0, content: content).padding(.vertical, 5)
        }
        .padding(1)
        .frame(maxWidth: 640, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
        .padding(.bottom, 12)
    }
}

struct CraftField<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label).css(12.5).foregroundStyle(HubPalette.muted).frame(width: 130, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 13).padding(.vertical, 6)
    }
}

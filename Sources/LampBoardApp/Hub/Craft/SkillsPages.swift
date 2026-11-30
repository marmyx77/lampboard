import Combine
import LampBoardCore
import SwiftUI

/// `.pickrow`: a tick, a name, a word on the right, a line under.
struct CraftPick: View {
    let on: Bool
    var round = false
    let title: String
    var right = ""
    var small = ""
    /// A line of a plan: ticked, and no colour of its own.
    var plain = false
    let press: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: press) {
            HStack(alignment: .center, spacing: 10) {
                CraftCheck(on: on, round: round)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 10) {
                        Text(title).css(13)
                        Spacer(minLength: 6)
                        if !right.isEmpty { Text(right).css(12).foregroundStyle(HubPalette.muted) }
                    }
                    if !small.isEmpty { Text(small).wraps(12).foregroundStyle(on && !plain ? Color(hub: 0xB4C9DD) : HubPalette.muted) }
                }
            }
            .padding(.horizontal, plain ? 12 : 10).padding(.vertical, plain ? 9 : 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(on && !plain ? HubPalette.accentSoft : hovering && enabled ? RecInk.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// `.ck`.
struct CraftCheck: View {
    let on: Bool
    var round = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: round ? 9 : 5)
        ZStack {
            shape.fill(on ? HubPalette.accent : HubPalette.window)
            shape.strokeBorder(on ? HubPalette.accent : HubPalette.line2, lineWidth: 1.5)
            if on { RecIconView(.check, size: 12, line: 2.4).foregroundStyle(HubPalette.window) }
        }
        .frame(width: 18, height: 18)
    }
}

/// A page's frame: its crumbs, its content, the toast.
struct CraftPage<Crumbs: View, Content: View>: View {
    let toast: RecToast?
    let closeToast: () -> Void
    @ViewBuilder let crumbs: () -> Crumbs
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            RecCrumb(content: crumbs)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0, content: content)
                    .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(HubPalette.window).foregroundStyle(HubPalette.ink)
        .overlay(alignment: .bottom) { if let toast { RecToastView(toast: toast, close: closeToast) } }
    }
}

/// «Skills»: what a role knows how to do, kept by its machine.
struct HubSkillsPage: View {
    @ObservedObject var skills: HubSkills
    let host: String
    let project: HubProjectRef?
    let back: () -> Void
    let open: (String) -> Void

    var body: some View {
        let m = skills.machine(host)
        CraftPage(toast: skills.toast, closeToast: { skills.toast = nil }) {
            Button(project?.name ?? "Projects", action: back).buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            Text("/").css(13).foregroundStyle(HubPalette.muted)
            Text("Skills").css(13, .bold)
        } content: {
            Text("Skills").tracking(-0.2).css(20, .bold)
            RecHint("What a role knows how to do. They travel with it.")
            if let m {
                ForEach(SkillsScreen.notes(m, now: skills.now, here: .current)) { note in
                    Group {
                        if note.again { RecNote(note) { Button("Try again") { skills.does(host, SkillAsk(verb: .list), "Not read") }.buttonStyle(RecButtonStyle()) } } else { RecNote(note) }
                    }
                    .padding(.top, 12)
                }
                if let refused = skills.refused { RecNote(refused).padding(.top, 12) }
                if m.wire?.broken == nil {
                    top(m)
                    switch skills.adding {
                    case .cat?: carried(m)
                    case .link?: link(m)
                    case .scan?: scan(m)
                    case nil: EmptyView()
                    }
                    list(m)
                }
            } else {
                RecNote(tone: .warn, icon: .know, title: "No machine keeps skills here", text: "lampd on a machine in Settings › Other machines keeps them, from this version on.") { EmptyView() }.padding(.top, 12)
            }
        }
        .accessibilityIdentifier("hub.skills")
    }

    private func top(_ m: SkillsMachine) -> some View {
        HStack(spacing: 6) {
            RecInput(placeholder: "Search", text: $skills.query, width: 150, id: "hub.skills.search")
            Spacer(minLength: 6)
            add("From LampBoard…", .cat, m, .add)
            add("From a link…", .link, m, .look)
            add("Look in the folder", .scan, m, .scan)
            Button("Write one") {
                skills.does(host, SkillAsk(verb: .new, name: "New skill", about: "Write what it is for", text: "Write what it is for."), "Not made") { _ in skills.say("new-skill added") }
            }
            .buttonStyle(RecButtonStyle(size: .small)).why(SkillsScreen.why(m, .new, now: skills.now)).accessibilityIdentifier("hub.skills.new")
        }
        .padding(.top, 10).padding(.bottom, 12)
    }

    private func add(_ title: String, _ what: HubSkills.Adding, _ m: SkillsMachine, _ verb: SkillAsk.Verb) -> some View {
        Button(title) {
            skills.adding = skills.adding == what ? nil : what
            skills.looked = nil
            if skills.adding == .scan, let project { skills.scan(host, project.root) }
        }
        .buttonStyle(RecButtonStyle(kind: skills.adding == what ? .on : .plain, size: .small))
        .why(what == .scan && project == nil ? "Open the skills from a project" : SkillsScreen.why(m, verb, now: skills.now))
        .accessibilityIdentifier("hub.skills.add.\(what.rawValue)")
    }

    private func carried(_ m: SkillsMachine) -> some View {
        RecBox {
            ForEach(Array((m.wire?.carried ?? []).enumerated()), id: \.element.id) { index, c in
                if index > 0 { RecRule() }
                CraftLine(title: c.slug, small: c.description) {
                    Button("Add") { take(SkillAsk(verb: .add, source: c.key), c.slug) }.buttonStyle(RecButtonStyle(size: .small)).disabled(!skills.asking.isEmpty)
                }
            }
            if m.wire?.carried.isEmpty == true { Text("All of them are here.").css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 16).padding(.vertical, 10) }
        }
        .padding(.bottom, 12)
    }

    private func take(_ ask: SkillAsk, _ name: String) {
        skills.does(host, ask, "Not added") { _ in
            skills.adding = nil
            skills.looked = nil
            skills.say("\(name) added. Tick who has it.")
        }
    }

    private func link(_ m: SkillsMachine) -> some View {
        RecBox {
            VStack(alignment: .leading, spacing: 8) {
                RecField(label: "Address of a folder on GitHub, or a skills.sh line") {
                    RecInput(placeholder: "https://github.com/example/skills/seo", text: $skills.address, wide: true, id: "hub.skills.address")
                }
                if let looked = skills.looked {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(SkillsScreen.checks(looked.findings ?? []).enumerated()), id: \.offset) { index, c in
                            if index > 0 { RecRule() }
                            HStack(alignment: .top, spacing: 10) {
                                RecIconView(c.fine ? .check : .cross).foregroundStyle(c.fine ? HubPalette.green : HubPalette.red).frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.words).wraps(13)
                                    if !c.detail.isEmpty { Text(c.detail).wraps(12).foregroundStyle(HubPalette.muted) }
                                }
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
                HStack(spacing: 6) {
                    if let looked = skills.looked, SkillsScreen.passes(looked.findings ?? []) {
                        Button("Add" + (looked.commit.map { ", fixed at \($0.prefix(4))" } ?? "")) { take(SkillAsk(verb: .add, source: skills.address), looked.slug ?? "It") }
                            .buttonStyle(RecButtonStyle(kind: .primary, size: .small)).accessibilityIdentifier("hub.skills.addLooked")
                    } else {
                        Button(skills.asking.isEmpty ? "Look at it" : "Looking…") { skills.look(host) }.buttonStyle(RecButtonStyle(kind: .primary, size: .small))
                            .disabled(skills.address.trimmingCharacters(in: .whitespaces).isEmpty || !skills.asking.isEmpty).accessibilityIdentifier("hub.skills.look")
                    }
                    RecHint("Read, never run.")
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
        }
        .padding(.bottom, 12)
        .onChange(of: skills.address) { _, _ in skills.looked = nil }
    }

    private func scan(_ m: SkillsMachine) -> some View {
        RecBox {
            HStack(spacing: 8) {
                Text(skills.found.map { "\($0.count) found in \(project?.root ?? "")" } ?? "Looking in \(project?.root ?? "")…").css(12.5, .bold)
                RecHint("links to outside are left alone")
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            RecRule()
            ForEach(skills.found ?? []) { f in
                CraftPick(on: skills.chosen.contains(f.folder), title: (f.folder as NSString).lastPathComponent, right: SkillsScreen.said(f)) {
                    if skills.chosen.remove(f.folder) == nil { skills.chosen.insert(f.folder) }
                }
                .disabled(f.state == "kept")
            }
            RecRule()
            Button("Add \(skills.chosen.count)") {
                guard let project else { return }
                skills.does(host, SkillAsk(verb: .take, source: project.root, paths: skills.chosen.sorted()), "Not added") { _ in
                    skills.adding = nil
                    skills.say("Added")
                }
            }
            .buttonStyle(RecButtonStyle(kind: .primary, size: .small)).disabled(skills.chosen.isEmpty).padding(.horizontal, 12).padding(.vertical, 9)
        }
        .padding(.bottom, 12)
    }

    private func list(_ m: SkillsMachine) -> some View {
        let rows = SkillsScreen.rows(m, query: skills.query, known: skills.known)
        return RecBox(most: 760) {
            LazyVStack(alignment: .leading, spacing: 0) {
                if rows.isEmpty {
                    Text(m.wire?.skills.isEmpty == false ? "Nothing matches." : "No skill yet. Add one, or look in the folder.").css(12.5).foregroundStyle(HubPalette.muted)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { RecRule() }
                    Button { open(row.id) } label: {
                        CraftLine(title: row.name, small: row.sub) {
                            if let tag = row.tag { RecTag(text: tag, tone: row.tone, info: row.tone == .plain) } else { RecHint(row.version) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("hub.skills.row.\(row.id)")
                }
            }
        }
        .opacity(m.far(skills.now) ? 0.5 : 1)
    }
}

/// `.li2`.
struct CraftLine<Right: View>: View {
    let title: String
    var small = ""
    @ViewBuilder let right: () -> Right
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).wraps(13)
                if !small.isEmpty { Text(small).wraps(12).foregroundStyle(HubPalette.muted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            right()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
}

/// One skill: its text, who has it, its versions.
struct HubSkillPage: View {
    @ObservedObject var skills: HubSkills
    let host: String
    let id: String
    /// The roles of the machine's teams: `project/role`, its name.
    let roles: [(key: String, name: String)]
    let list: () -> Void
    let gone: () -> Void

    var body: some View {
        let m = skills.machine(host), s = skills.skill(host, id)
        CraftPage(toast: skills.toast, closeToast: { skills.toast = nil }) {
            Button("Skills", action: list).buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            Text("/").css(13).foregroundStyle(HubPalette.muted)
            Text(s?.slug ?? id).css(13, .bold)
        } content: {
            if let m, let s { page(m, s) } else {
                RecNote(tone: .bad, icon: .know, title: "It is not there any more", text: "\(host) does not say it.") { Button("All skills", action: gone).buttonStyle(RecButtonStyle()) }
            }
        }
        .accessibilityIdentifier("hub.skill")
    }

    @ViewBuilder private func page(_ m: SkillsMachine, _ s: SkillWire) -> some View {
        Text(s.slug).tracking(-0.2).css(20, .bold)
        HubFlow(spacing: 10, lineSpacing: 4) {
            Text(s.description).css(12.5, lines: nil).foregroundStyle(HubPalette.muted)
            Text("from \(SkillsScreen.from(s))").css(12.5).foregroundStyle(HubPalette.muted)
        }
        .padding(.top, 4)
        if s.source == "git", skills.known[s.id] == nil {
            Button(skills.asking.isEmpty ? "Look for an update" : "Looking…") { skills.stand(host, id) }.buttonStyle(MockLinkStyle(size: 12, weight: .regular))
                .why(SkillsScreen.why(m, .standing, now: skills.now)).padding(.top, 6).accessibilityIdentifier("hub.skill.standing")
        }
        if let refused = skills.refused {
            Group {
                if skills.conflict {
                    RecNote(refused) {
                        Button("Load that one") { skills.read(host, id); skills.refused = nil }.buttonStyle(RecButtonStyle())
                        Button("Keep mine") { skills.save(host, s) }.buttonStyle(RecButtonStyle(kind: .primary))
                    }
                } else { RecNote(refused) }
            }
            .padding(.top, 12)
        }
        ForEach(SkillsScreen.notes(s, skills.known[s.id])) { note in
            RecNote(note) {
                if note.title == "An update is out" {
                    Button("Update") { skills.does(host, SkillAsk(verb: .update, skill: s.id), "Not updated") { _ in skills.stand(host, id); skills.read(host, id); skills.say("Updated") } }
                        .buttonStyle(RecButtonStyle(kind: .primary)).why(SkillsScreen.why(m, .update, now: skills.now))
                } else if !s.available {
                    Button("Put back") { skills.does(host, SkillAsk(verb: .reset, skill: s.id), "Not put back") { _ in skills.read(host, id); skills.say("Put back") } }
                        .buttonStyle(RecButtonStyle(kind: .primary)).why(SkillsScreen.why(m, .reset, now: skills.now))
                }
            }
            .padding(.top, 12)
        }
        RecTabs(tabs: HubSkills.Tab.allCases.map { (value: $0, title: $0.title) }, value: $skills.tab).padding(.top, 12).padding(.bottom, 10)
        switch skills.tab {
        case .text: text(m, s)
        case .who: who(m, s)
        case .versions: versions(m, s)
        case .tryIt:
            RecNote(tone: .plain, icon: .know, title: "Not here yet", text: "lampd on \(host) does not try a skill yet. When it does, it is tried in a hidden folder.") { EmptyView() }
        }
    }

    @ViewBuilder private func text(_ m: SkillsMachine, _ s: SkillWire) -> some View {
        let fixed = SkillsScreen.fixed(s)
        RecArea(text: $skills.text, lines: 8, id: "hub.skill.text").why(fixed)
        if let fixed { RecHint(fixed + ".").padding(.top, 8) }
        HStack(spacing: 6) {
            Button("Save") { skills.save(host, s) }.buttonStyle(RecButtonStyle(kind: .primary)).why(fixed ?? SkillsScreen.why(m, .edit, now: skills.now)).accessibilityIdentifier("hub.skill.save")
            Button("Rename…") { skills.renaming = skills.renaming == nil ? s.name : nil }.buttonStyle(RecButtonStyle()).why(fixed ?? SkillsScreen.why(m, .rename, now: skills.now))
            Button("Make a copy of mine") { skills.does(host, SkillAsk(verb: .fork, skill: s.id), "Not copied") { _ in skills.say("Copied: it is in the list") } }
                .buttonStyle(RecButtonStyle()).why(SkillsScreen.why(m, .fork, now: skills.now)).accessibilityIdentifier("hub.skill.fork")
            Button("Delete") { skills.delete(host, s, gone) }
                .buttonStyle(RecButtonStyle(kind: .danger)).why(SkillsScreen.why(m, .remove, now: skills.now)).accessibilityIdentifier("hub.skill.delete")
        }
        .padding(.top, 14)
        if let name = skills.renaming {
            HStack(spacing: 6) {
                RecInput(placeholder: "Name", text: Binding(get: { name }, set: { skills.renaming = $0 }), width: 200, id: "hub.skill.name")
                Button("Rename") { skills.does(host, SkillAsk(verb: .rename, skill: s.id, name: name), "Not renamed") { _ in skills.renaming = nil; skills.say("Renamed. Its versions and roles came along.") } }
                    .buttonStyle(RecButtonStyle(kind: .primary, size: .small))
                RecHint("Roles that have it keep it.")
            }
            .padding(.top, 14)
        }
    }

    @ViewBuilder private func who(_ m: SkillsMachine, _ s: SkillWire) -> some View {
        RecBox {
            if roles.isEmpty { Text("No team on \(host) yet.").css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 16).padding(.vertical, 10) }
            ForEach(roles, id: \.key) { role in
                let on = s.usedBy.contains(role.key)
                CraftPick(on: on, title: role.name, right: on ? (s.pins?[role.key].map { "stays on version \($0)" } ?? "version \(s.version)") : "") { skills.assign(host, s, role: role.key, on: !on) }
                    .why(SkillsScreen.why(m, .assign, now: skills.now))
            }
        }
        if let not = skills.notSaved { RecWrong(text: not).padding(.top, 8) } else {
            RecHint("Saved as you tick. Kept for the role: no run is given its skills yet.").padding(.top, 8)
        }
    }

    /// «Keep coder on this»: one role on one version, or back to the newest.
    @ViewBuilder private func keep(_ m: SkillsMachine, _ s: SkillWire, _ n: Int) -> some View {
        let having = roles.filter { s.usedBy.contains($0.key) }
        if having.count == 1, let role = having.first {
            let on = s.pins?[role.key] == n
            Button(on ? "\(role.name) stays here" : "Keep \(role.name) on this") { skills.pin(host, s, role: role.key, to: on ? nil : n) }
                .buttonStyle(RecButtonStyle(kind: on ? .on : .ghost, size: .small)).why(SkillsScreen.why(m, .pin, now: skills.now))
        } else if !having.isEmpty {
            Menu {
                ForEach(having, id: \.key) { role in
                    let on = s.pins?[role.key] == n
                    Button(on ? "\(role.name) follows the newest" : "Keep \(role.name) on this") { skills.pin(host, s, role: role.key, to: on ? nil : n) }
                }
            } label: { Text("Keep a role on this").css(11.5) }
            .menuStyle(.button).buttonStyle(RecButtonStyle(kind: .ghost, size: .small)).menuIndicator(.hidden).fixedSize()
            .why(SkillsScreen.why(m, .pin, now: skills.now))
        }
    }

    private func versions(_ m: SkillsMachine, _ s: SkillWire) -> some View {
        RecBox {
            ForEach(Array(s.versions.reversed().enumerated()), id: \.element.n) { index, v in
                if index > 0 { RecRule() }
                CraftLine(title: "Version \(v.n)", small: (index == 0 ? "now, " : "") + "\(v.why) \(RecurringWords.day(v.at, now: skills.now, zone: .current))") {
                    if index == 0 { RecTag(text: "now") } else {
                        Button("Restore") { skills.restore(host, s, v.n) }.buttonStyle(RecButtonStyle(size: .small)).why(SkillsScreen.why(m, .restore, now: skills.now))
                            .accessibilityIdentifier("hub.skill.restore.\(v.n)")
                    }
                    keep(m, s, v.n)
                }
            }
        }
    }
}

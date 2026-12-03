// Ported from Paperclip (github.com/paperclipai/paperclip),
// ui/src/components/GoalTree.tsx, ui/src/pages/GoalDetail.tsx and ui/src/context/LiveUpdatesProvider.tsx
// at dadbc495 (the goal tree, a goal's sub-goals and its linked projects; every goal page read
// again on a goal's change). MIT, Copyright (c) 2025 Paperclip AI. Changed: one goal per project,
// so a goal's linked projects are the one that keeps it and those whose goals are under it; a
// change made off this Mac is found by an open card's look. See Ported/PAPERCLIP.md.
import Foundation

/// The goals of one machine as a tree (T-G05), from what `lampd ask` lists: each project
/// with its goal, a goal under another by its parent.
public enum GoalTree {
    /// A row of the tree: one project's goal, how deep it sits, whether it is the one shown.
    public struct Node: Equatable, Sendable {
        public var project: String
        public var text: String
        /// Going, Planned, Reached, Dropped: the card's chip.
        public var state: String
        public var percent: String?
        public var depth: Int
        public var here: Bool
    }

    /// A project linked to a goal: the one that keeps it, or one whose goal is under it.
    public struct Linked: Equatable, Sendable {
        public var project: String
        public var percent: String?
        public var why: String
        public init(project: String, percent: String?, why: String) { (self.project, self.percent, self.why) = (project, percent, why) }
    }

    // theirs: ui/src/pages/GoalDetail.tsx#GoalDetail at dadbc495
    /// The goals right under one, as rows of «What works on it»: its sentence, and whose it is.
    public static func under(_ project: String, in projects: [GoalAnswer.Project]) -> [GoalSave.Work] {
        kept(projects).filter { $0.goal.parent == project }.map { one in
            GoalSave.Work(one.goal.text, "\(one.name)'s goal, " + (percent(one.goal) ?? state(one.goal).lowercased()))
        }
    }

    // theirs: ui/src/components/GoalTree.tsx#GoalTree at dadbc495
    /// Every goal of the machine, each under its parent; the roots by name. A goal whose parent
    /// is gone, or that sits in a circle, stands as a root: none is lost and none comes twice.
    public static func nodes(_ projects: [GoalAnswer.Project], here: String) -> [Node] {
        let all = kept(projects)
        let names = Set(all.map(\.name))
        var out: [Node] = [], seen: Set<String> = []
        func walk(_ one: (name: String, goal: ProjectGoal), _ depth: Int) {
            guard seen.insert(one.name).inserted else { return }
            out.append(Node(project: one.name, text: one.goal.text, state: state(one.goal), percent: percent(one.goal), depth: depth, here: one.name == here))
            for child in all where child.goal.parent == one.name { walk(child, depth + 1) }
        }
        for root in all where root.goal.parent.map({ !names.contains($0) }) ?? true { walk(root, 0) }
        // A circle has no root: each of its goals not yet drawn stands as one.
        for left in all where !seen.contains(left.name) { walk(left, 0) }
        return out
    }

    // theirs: ui/src/pages/GoalDetail.tsx#GoalDetail at dadbc495
    /// The projects linked to a project's goal: itself, then those whose goals are under it, at any depth.
    public static func linked(_ project: String, in projects: [GoalAnswer.Project]) -> [Linked] {
        let all = kept(projects)
        guard let own = all.first(where: { $0.name == project }) else { return [] }
        var out = [Linked(project: own.name, percent: percent(own.goal), why: "keeps this goal")], seen: Set<String> = [project]
        func walk(_ parent: String) {
            for child in all where child.goal.parent == parent && seen.insert(child.name).inserted {
                out.append(Linked(project: child.name, percent: percent(child.goal), why: parent == project ? "its goal is under this one" : "its goal is under \(parent)'s"))
                walk(child.name)
            }
        }
        walk(project)
        return out
    }

    /// The projects that keep a goal, by name.
    static func kept(_ projects: [GoalAnswer.Project]) -> [(name: String, goal: ProjectGoal)] {
        projects.compactMap { project in project.goal.map { (name: project.name, goal: $0) } }.sorted { $0.name < $1.name }
    }

    static func state(_ goal: ProjectGoal) -> String { Pocket.words(Pocket.goal(goal).state) }
    static func percent(_ goal: ProjectGoal) -> String? { Pocket.percent(Pocket.goal(goal)) }
}

// theirs: ui/src/context/LiveUpdatesProvider.tsx (entityType "goal") at dadbc495
/// The goals changed on each machine (T-G05). Paperclip drops its goal list on any goal's
/// change, so every goal page reads it again: here a set lampd takes makes every goal card
/// of that machine read its goals again, the new parent's and the old one's with them. A
/// change made elsewhere (the phone, another Mac, `lampd goal`) is found by an open card's
/// next look.
public struct GoalChanges: Equatable, Sendable {
    private let counts: [String: Int]
    public init() { counts = [:] }
    private init(_ counts: [String: Int]) { self.counts = counts }

    /// Seconds between two looks of an open goal card.
    public static let look: Double = 3

    /// After lampd's answer to an ask of a machine: a set it took is a change of its goals.
    public func after(_ ask: GoalAsk, _ answer: GoalAnswer?, host: String) -> GoalChanges {
        guard ask.verb == .set, answer?.ok == true else { return self }
        return GoalChanges(counts.merging([host: count(host: host) + 1]) { _, new in new })
    }

    /// How many changes of a machine's goals were seen: a card reads again when it moves.
    public func count(host: String) -> Int { counts[host] ?? 0 }
}

extension GoalSave {
    /// A row of m8's «What works on it».
    public struct Work: Equatable, Sendable {
        public var title: String
        public var why: String
        public init(_ title: String, _ why: String) { (self.title, self.why) = (title, why) }
    }

    /// A number as the goal's form shows it: «143», «24.5»; empty for none.
    public static func field(_ value: Double?) -> String { value.map(Pocket.number) ?? "" }
}

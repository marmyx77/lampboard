// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, `routineRevisionSnapshotRoutine`, `routineRevisionSnapshotTrigger`
// and `snapshotsMatch`, and packages/shared/src/validators/routine.ts,
// `routineRevisionSnapshotV1Schema`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a key this does not know is refused, whoever wrote it; no secret has a name here.
// See Ported/PAPERCLIP.md.
import Foundation

/// What a routine was at one time: its words and its triggers, and never a secret.
public struct RoutineSnapshot: Codable, Sendable, Equatable {

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    public struct Words: Codable, Sendable, Equatable {
        public var id: String
        public var project: String
        public var title: String
        public var description: String?
        public var role: String?
        public var priority: String
        public var state: String
        public var concurrency: Engine.Routine.Concurrency
        public var catchUp: Engine.Routine.CatchUp
        public var activityGate: Engine.Routine.ActivityGate
        public var activityScope: RoutineActivity.Scope
        public var variables: [RoutineVariable]
        public var env: [String]
    }

    public struct Trigger: Codable, Sendable, Equatable {
        public var id: String
        public var kind: Engine.RoutineTrigger.Kind
        public var label: String?
        public var enabled: Bool
        public var cron: String?
        public var timezone: String?
        public var publicId: String?
        public var mode: WebhookAuth.Mode?
        public var replayWindow: Int?
        public var testing: Bool?
        public var standing: Bool?

        public init(id: String, kind: Engine.RoutineTrigger.Kind, label: String? = nil, enabled: Bool = true, cron: String? = nil, timezone: String? = nil,
                    publicId: String? = nil, mode: WebhookAuth.Mode? = nil, replayWindow: Int? = nil, testing: Bool? = nil, standing: Bool? = nil) {
            self.id = id
            self.kind = kind
            self.label = label
            self.enabled = enabled
            self.cron = cron
            self.timezone = timezone
            self.publicId = publicId
            self.mode = mode
            self.replayWindow = replayWindow
            self.testing = testing
            self.standing = standing
        }
    }

    public var version = 1
    public var routine: Words
    public var triggers: [Trigger]

    public init(_ r: Engine.Routine, scope: RoutineActivity.Scope, triggers: [Trigger]) {
        let inputs = RoutineInputs(r.variables)
        routine = Words(id: r.id, project: r.project, title: r.title, description: r.description, role: r.role, priority: r.priority, state: r.state.rawValue,
                        concurrency: r.concurrency, catchUp: r.catchUp, activityGate: r.activityGate, activityScope: scope, variables: inputs.declared, env: inputs.env)
        self.triggers = triggers
    }

    static let routineKeys: Set<String> = ["id", "project", "title", "description", "role", "priority", "state", "concurrency", "catchUp", "activityGate", "activityScope", "variables", "env"]
    static let triggerKeys: Set<String> = ["id", "kind", "label", "enabled", "cron", "timezone", "publicId", "mode", "replayWindow", "testing", "standing"]

    /// One that was kept, read again: a gate nobody wrote yet is «always, everywhere».
    public static func read(_ data: Data) throws -> RoutineSnapshot {
        guard case .object(var root)? = try? JSONDecoder().decode(Engine.JSON.self, from: data), case .object(var words)? = root["routine"], case .array(let triggers)? = root["triggers"],
              case .number(1)? = root["version"] else { throw Problem("not a routine's snapshot") }
        for (name, keys, object) in [("the routine", routineKeys, words)] + triggers.map({ t in ("a trigger", triggerKeys, { if case .object(let o) = t { return o } else { return [:] } }()) }) {
            if let odd = Set(object.keys).subtracting(keys).sorted().first { throw Problem("\(name) has \(odd), which a snapshot may not keep") }
        }
        words["activityGate"] = words["activityGate"] ?? .string(Engine.Routine.ActivityGate.always.rawValue)
        words["activityScope"] = words["activityScope"] ?? .string(RoutineActivity.Scope.everywhere.rawValue)
        root["routine"] = .object(words)
        do { return try JSONDecoder().decode(RoutineSnapshot.self, from: JSONEncoder().encode(Engine.JSON.object(root))) } catch { throw Problem("not a routine's snapshot") }
    }

    public var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// The lines that changed from one to the next: what a list of changes shows.
    public static func changes(from old: RoutineSnapshot?, to new: RoutineSnapshot) -> [String] {
        func lines(_ s: RoutineSnapshot) -> [String] {
            let r = s.routine
            return ["Name: \(r.title)", "Text: \(r.description ?? "")", "Role: \(r.role ?? "nobody")", "State: \(r.state)", "Project: \(r.project)", "If still going: \(r.concurrency.rawValue)",
                    "If it was off: \(r.catchUp.rawValue)", "Only if changed: \(r.activityGate.rawValue), \(r.activityScope.rawValue)"]
                + r.variables.map { "Word \($0.name): \($0.type.rawValue)\($0.defaultValue.map { ", usually " + $0.words } ?? "")" } + r.env.map { "Secret by name: \($0)" }
                + s.triggers.map { "\($0.kind.rawValue)\($0.label.map { " " + $0 } ?? ""): " + [$0.cron, $0.timezone, $0.mode?.rawValue, $0.enabled ? nil : "off", $0.testing == true ? "test" : nil].compactMap { $0 }.joined(separator: " ") }
        }
        let before = old.map(lines) ?? [], after = lines(new)
        return before.filter { !after.contains($0) }.map { "- \($0)" } + after.filter { !before.contains($0) }.map { "+ \($0)" }
    }
}

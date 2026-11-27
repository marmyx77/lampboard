import Foundation
@testable import LampBoardMobile

/// A fixed moment, so every label is the same on every run.
let t0 = Date(timeIntervalSince1970: 1_760_000_000)

func session(
    _ id: String,
    _ status: LightStatus,
    project: String = "~/work/api",
    source: String = "mac",
    since: TimeInterval = 0,
    updated: TimeInterval? = nil,
    title: String? = nil
) -> LightSession {
    LightSession(id: id, sourceId: source, project: project, title: title, status: status,
                 statusSince: t0.addingTimeInterval(since), updatedAt: t0.addingTimeInterval(updated ?? since))
}

func row(_ sessions: [LightSession]) -> LightRow {
    LightRow(id: sessions[0].projectKey, sessions: sessions.sorted(by: LightLayout.urgencyFirst))
}

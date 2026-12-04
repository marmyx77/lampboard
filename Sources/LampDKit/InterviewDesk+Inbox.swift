import Foundation
import LampBoardCore

/// The first conversations the Inbox puts in To do (J2): the person stayed on a project page with
/// questions and a proposal waiting, and no row led to the conversation.
extension InterviewDesk {

    /// The stages in which a first conversation waits on the person.
    static let waitsOnPerson: Set<InterviewWire.Stage> = [.questions, .proposal]

    /// The tasks of the open first conversations, among the Registro's open items, that wait on the person.
    static func waitingOnPerson(_ paths: LampDPaths, state: RegistroState) -> Set<String> {
        let candidates = state.all.filter { $0.isOpen && $0.item.source.via == PersonsWords.firstTask }.map(\.item.id)
        guard !candidates.isEmpty, Store.exists(paths), let desk = try? InterviewDesk(paths: paths) else { return [] }
        return Set(candidates.filter { task in (try? desk.wire(task)).map { waitsOnPerson.contains($0.stage) } ?? false })
    }
}

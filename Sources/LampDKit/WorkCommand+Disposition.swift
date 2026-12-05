// The disposition gate ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/routes/issues.ts (`assertAgentInReviewDisposition`, the valid review paths) at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: lampd's paths — a review the person
// must give, a question or request this run asked or one asked about it, the person's own work, a check set on it, the
// work itself a question to the person that they did not hand over (their pending interaction).
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A run may send its work to review only where somebody has the next step (A-M07).
extension WorkCommand {

    static let reviewPaths = ["a review the person must give, each thing it asks with its card waiting for them (lampd item require, then lampd item new --request with payload.qualityReview)", "a question or request of this run's, or one asked about it (lampd item new --request … --cause <it>)",
                              "the person's own work", "a check set on it (lampd item monitor)", "the work itself a question to the person, which only their answer settles"]

    /// Why a run may not send this to review; nil when somebody has the next step.
    static func noReviewPath(_ tx: StoreTransaction, _ item: String, run id: String, state: RegistroState) throws -> String? {
        // A review the person must give is a way only once each thing it asks waits for their verdict on a
        // card: asked and never put to them, their Approve could never be taken (J4). Theirs counts no
        // requirement as a path at all: only what waits for somebody's word.
        // theirs: server/src/routes/issues.ts (validReviewPaths) at dadbc495
        var unasked: [RequiredReview.Missing] = []
        if let review = try RequiredReviewDesk.requirement(item, tx) {
            unasked = try RequiredReviewDesk.missing(item, review, tx, TargetReader()).filter { $0.reason != .pending }
            if unasked.isEmpty { return nil }
        }
        if try !tx.query("SELECT 1 FROM itemMonitors WHERE item = ?", [.text(item)]).isEmpty { return nil }
        // What comes of the person's yes is theirs to look at: their look is its way (J4).
        if PersonsYes.origin(tx, item, state: state) != nil { return nil }
        // The person's own task too, done by the run their yes started: its manual sends what it made to their look (97).
        if unasked.isEmpty, PersonsYes.firstTask(tx, item) || PersonsYes.isTheirs(state[item]) { return nil }
        if try !tx.query("SELECT 1 FROM requests WHERE sourceRun = ? AND state IN ('pending', 'accepted', 'answered')", [.text(id)]).isEmpty { return nil }
        let entry = state[item]
        // A request about it (asked with --cause it), whichever run asked it: theirs counts any pending interaction on the issue.
        if let project = entry?.item.owner.project, try tx.query("SELECT item FROM requests WHERE project = ? AND state = 'pending'", [.text(project)])
            .contains(where: { $0["item"]?.text.flatMap { state[$0] }?.item.related?.contains(item) == true }) { return nil }
        if entry?.item.owner.role == nil { return nil }
        // It asks the person and they did not hand it over: their answer is the next step (WorkCloser).
        let handed = try tx.fact(item)["assignedBy"]?.text == WorkCaller.person.name
        if let entry, entry.isOpen, entry.asksThePerson, entry.settleRefusal(holder: true, handedOver: handed) != nil { return nil }
        if let run = try tx.get(Engine.Run.self, id), let role = run.role, let from = run.startedAt,
           state.all.contains(where: { $0.isOpen && $0.item.author == role && $0.openedAt >= from && [ItemKind.question, .onlyYou].contains($0.item.kind) }) { return nil }
        let wanting = unasked.isEmpty ? "" : " The review the person must give has nothing waiting for them on "
            + unasked.map(\.words).joined(separator: "; ")
            + #": for each, ask with a request_confirmation whose payload has "qualityReview":{"key":"<key>","task":"\#(item)"} and the file as its target."#
        return "invalid_issue_disposition: nobody would look at \(item) in review.\(wanting) First make one of these, then send it: " + reviewPaths.joined(separator: "; ")
            + ". Or say where it stands: done (lampd item resolve), blocked (lampd work block), or back to be done (lampd work release)."
    }
}

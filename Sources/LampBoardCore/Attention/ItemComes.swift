import Foundation

/// One obligation, one card (A-A22, D363): on the page of the row that leads it, what comes with
/// it, in the mock's words; a row that only comes with another says nothing here, its list folds it.
extension InboxItem {

    public struct Comes: Equatable, Sendable {
        public struct Row: Equatable, Sendable {
            public var id: String
            /// What it is: the evidence's title.
            public var text: String
            /// Under it: what it is to the lead, and its detail.
            public var small: String
        }
        public var title = "Comes with it"
        /// Each counts once, under the lead.
        public var hint = "counted once"
        public var rows: [Row]
    }

    public var comes: Comes? {
        guard let obligation = facts?.obligation, obligation.lead == row.id, !obligation.evidence.isEmpty else { return nil }
        // The mock's words, as the list says them (ui-lists' InboxList.comesLines): one line per evidence.
        let lines = InboxList.comesLines(row)
        guard lines.count == obligation.evidence.count else {
            return Comes(rows: obligation.evidence.map { one in
                Comes.Row(id: one.id, text: one.title, small: [one.label, one.detail.flatMap(InboxList.evidenceLine)].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", "))
            })
        }
        return Comes(rows: zip(obligation.evidence, lines).map { one, line in Comes.Row(id: one.id, text: line.title, small: line.detail) })
    }
}

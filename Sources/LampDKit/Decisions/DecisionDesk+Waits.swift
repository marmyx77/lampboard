import Foundation
import LampBoardCore

/// What a piece of work a choice made waits for (A-D02): kept beside it, taken off by the
/// person's choice, and said when it is done. Nothing is started by it.
extension DecisionDesk {

    /// The waits whose item is done, taken off; a piece left waiting for nothing is told so once,
    /// and stays as it is until the person moves it.
    /// - Returns: the pieces that wait for nothing any more.
    @discardableResult
    public func freeWaiting(_ state: RegistroState, now: Date) throws -> [String] {
        guard Store.exists(paths) else { return [] }
        let store = try Store.open(paths)
        let rows = try store.read { try $0.query("SELECT item, waitsFor FROM workWaits ORDER BY item, waitsFor") }
        var out: [String] = []
        for row in rows {
            guard let item = row["item"]?.text, let waited = row["waitsFor"]?.text else { continue }
            let freed = try store.write { tx -> Bool in
                let done = try tx.get(Engine.Work.self, waited).map { $0.state == .done } ?? (state[waited]?.closed?.reason == .done)
                guard done else { return false }
                try tx.query("DELETE FROM workWaits WHERE item = ? AND waitsFor = ?", [.text(item), .text(waited)])
                guard try tx.query("SELECT 1 FROM workWaits WHERE item = ? LIMIT 1", [.text(item)]).isEmpty, state[item]?.isOpen == true else { return false }
                let told = ItemMessage(id: "w-\(item)", by: "rule", name: "lampd", text: "\(waited) is done: nothing it waited for is left. It can be taken up.", at: now, what: RequestDesk.outcomeWord)
                try tx.post(RegistroEvent(at: now, .said(item: item, message: told, back: nil)))
                return true
            }
            if freed { out.append(item) }
        }
        _ = try? store.flush([.registro])
        return out
    }
}

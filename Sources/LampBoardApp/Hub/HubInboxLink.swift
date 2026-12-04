import Combine
import Foundation
import LampBoardCore

/// The machines as the Inbox reaches them: what they send, and the lines that go.
struct HubInboxLink {
    var inboxes: AnyPublisher<[String: RegistroInboxJSON.Payload], Never>
    var refusals: AnyPublisher<(host: String, refused: ItemRefusal), Never> = Empty().eraseToAnyPublisher()
    var pages: AnyPublisher<(host: String, page: DonePage), Never> = Empty().eraseToAnyPublisher()
    var pieces: AnyPublisher<(host: String, piece: ItemPiece), Never> = Empty().eraseToAnyPublisher()
    /// One line to a machine; false when no link to it is up and nothing went.
    var send: (MacToNode, String) -> Bool = { _, _ in false }
    /// Whether a machine answers now.
    var isConnected: (String) -> Bool = { _ in true }
    /// A machine that sends an Inbox is being reached, and none has come yet.
    var expects: () -> Bool = { false }
    /// The machines whose link has not spoken yet since launch, or went quiet a moment ago
    /// (`LinkHearing`): connecting, not «can't check» (item 45).
    var connecting: () -> Set<String> = { [] }
}

/// The machine «test» under a fake home (D191): what it sends is what the tests say
/// it sends, and what it was sent is kept for them to read. It never runs a thing.
@MainActor
final class HubInboxTestMachine {
    static let host = "test"
    static let shared = HubInboxTestMachine()

    let payload = CurrentValueSubject<RegistroInboxJSON.Payload?, Never>(nil)
    let refusals = PassthroughSubject<(host: String, refused: ItemRefusal), Never>()
    let pages = PassthroughSubject<(host: String, page: DonePage), Never>()
    let pieces = PassthroughSubject<(host: String, piece: ItemPiece), Never>()
    var isOnline = true
    /// Reached, and its first Inbox not come.
    var isReading = false
    /// Its link connecting: launched, or quiet a moment ago.
    var isConnecting = false
    /// Rows no Inbox carries: put away, expired, stopped.
    var kept: [RegistroInboxJSON.RowPayload] = []
    /// The system's own panel opens: only on an instance that may come in front.
    var choosesForReal = false
    /// A piece of a picture is not taken, with this reason.
    var refusesPictures: String?
    private(set) var actions: [RegistroAction] = []
    /// The items told seen, which `actions` leaves out.
    private(set) var seen: [String] = []
    private(set) var lines: [String] = []
    private(set) var asked: [DoneQuery] = []
    private(set) var uploads: [String: Int] = [:]
    private var pictures: [String: Data] = [:]
    private var arriving: [String: Data] = [:]

    static func decode<T: Decodable>(_ type: T.Type, _ object: Any) -> T? {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    func take(_ line: MacToNode) -> Bool {
        guard isOnline else { return false }
        if let action = line.item, action.verb == .seen { seen.append(action.item) }
        if let action = line.item, action.verb != .seen {
            actions.append(action)
            // The line as the link would carry it, for a real `lampd mac-link` to take.
            if let text = MacNodeLink.encode(line) { lines.append(text) }
        }
        if let query = line.done {
            asked.append(query)
            let rows = (InboxList.rows(payload.value) + kept).filter {
                $0.view.rawValue == query.view ?? "done" && (query.project == nil || $0.project == query.project)
                    && (query.outcome == nil || DoneOutcome.of($0)?.rawValue == query.outcome)
                    && InboxList.matches($0, query: query.query ?? "", by: query.by ?? "all")
            }
            later { $0.pages.send((Self.host, DonePage(rows: rows, next: nil, total: rows.count))) }
        }
        if let upload = line.upload { later { $0.piece(upload) } }
        if let fetch = line.fetch, fetch.product != nil {
            later { $0.pieces.send((Self.host, $0.product(fetch))) }
        } else if let fetch = line.fetch {
            later { machine in
                let data = machine.pictures[fetch.file]
                machine.pieces.send((Self.host, ItemPiece(item: fetch.item, file: ItemFile(id: fetch.file, name: "", type: "image/png", bytes: data?.count ?? 0),
                                                          offset: fetch.offset, data: data?.base64EncodedString(), last: true, why: data == nil ? "not here" : nil)))
            }
        }
        return true
    }

    private func piece(_ upload: ItemUpload) {
        if let refusesPictures { return pieces.send((Self.host, ItemPiece(id: upload.id, item: upload.item, why: refusesPictures))) }
        arriving[upload.id, default: Data()].append(Data(base64Encoded: upload.data) ?? Data())
        guard upload.last else { return pieces.send((Self.host, ItemPiece(id: upload.id, item: upload.item))) }
        guard let data = arriving.removeValue(forKey: upload.id) else { return }
        let id = String(upload.id.replacingOccurrences(of: "-", with: "").prefix(32)) + ".png"
        pictures[id] = data
        uploads[id] = data.count
        pieces.send((Self.host, ItemPiece(id: upload.id, item: upload.item, file: ItemFile(id: id, name: upload.name, type: "image/png", bytes: data.count), last: true)))
    }

    /// A product's bytes as the machine «test» keeps them: `.lampboard/test-products/<id>` of the
    /// fake home, a piece at a time, as `lampd`'s `ProductBytes` gives them.
    private func product(_ fetch: ItemFetch) -> ItemPiece {
        let id = fetch.product ?? ""
        let file = AppConfig.homeDirectory.appendingPathComponent(".lampboard/test-products/" + id)
        guard fetch.problem == nil, let data = try? Data(contentsOf: file), fetch.offset <= data.count else {
            return ItemPiece(item: fetch.item, why: "its bytes are not kept here", product: id)
        }
        let piece = data.dropFirst(fetch.offset).prefix(ItemUpload.maxPiece)
        return ItemPiece(item: fetch.item, offset: fetch.offset, data: piece.base64EncodedString(), last: fetch.offset + piece.count >= data.count, product: id)
    }

    private func later(_ run: @escaping @MainActor (HubInboxTestMachine) -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { run(self) } }
    }
}

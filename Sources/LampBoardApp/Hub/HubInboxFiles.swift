import AppKit
import Combine
import Foundation
import LampBoardCore

/// The pictures between this Mac and the machine that keeps an item: up in pieces
/// before the words that carry them, down when a page shows them.
@MainActor
final class HubInboxFiles: ObservableObject {

    /// The pictures of a conversation, small, by their id.
    @Published private(set) var shown: [String: NSImage] = [:]

    private let link: HubInboxLink
    private let store: HubInboxStore
    private var local: [String: NSImage] = [:]

    private struct Up {
        let item: String
        let host: String
        let name: String
        let data: Data
        var offset = 0
        var index = 0
        let done: (Result<ItemFile, HubInboxProblem>) -> Void
        let giveUp: DispatchWorkItem
    }
    private var up: [String: Up] = [:]
    /// Coming down: what has arrived of each, in order.
    private var down: [String: Data] = [:]
    private var asked: Set<String> = []
    private var watch: AnyCancellable?
    /// How long a machine has to answer for a picture.
    static let patience: TimeInterval = 60

    init(link: HubInboxLink, store: HubInboxStore) {
        self.link = link
        self.store = store
        watch = link.pieces.receive(on: RunLoop.main).sink { [weak self] host, piece in self?.arrived(host, piece) }
    }

    /// Every picture up, in order, then what the machine calls them.
    func send(_ names: [String], item: String, host: String, then done: @escaping (Result<[String], HubInboxProblem>) -> Void) {
        var left = names, ids: [String] = []
        func next() {
            guard let name = left.first else { return done(.success(ids)) }
            left.removeFirst()
            upload(name, item: item, host: host) { result in
                switch result {
                case .failure(let problem): done(.failure(problem))
                case .success(let file):
                    ids.append(file.id)
                    next()
                }
            }
        }
        next()
    }

    private func upload(_ name: String, item: String, host: String, then done: @escaping (Result<ItemFile, HubInboxProblem>) -> Void) {
        guard let data = store.data(name) else { return done(.failure(.init("the picture is not on this Mac any more"))) }
        let id = UUID().uuidString.lowercased()
        let giveUp = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.finish(id, .failure(.init("\(host) did not answer for the picture"))) }
        }
        up[id] = Up(item: item, host: host, name: name, data: data, done: done, giveUp: giveUp)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: giveUp)
        piece(id)
    }

    /// The next piece: one at a time, so that a picture never fills the link.
    private func piece(_ id: String) {
        guard var going = up[id] else { return }
        let end = min(going.offset + ItemUpload.maxPiece, going.data.count)
        let piece = ItemUpload(id: id, item: going.item, name: going.name, index: going.index, last: end == going.data.count,
                               data: going.data.subdata(in: going.offset..<end).base64EncodedString())
        guard link.send(MacToNode(upload: piece, at: Date()), going.host) else {
            return finish(id, .failure(.init("\(going.host) is not connected")))
        }
        going.offset = end
        going.index += 1
        up[id] = going
    }

    private func finish(_ id: String, _ result: Result<ItemFile, HubInboxProblem>) {
        guard let going = up.removeValue(forKey: id) else { return }
        going.giveUp.cancel()
        going.done(result)
    }

    /// A picture of a conversation, asked once, drawn when it has come.
    func need(_ file: ItemFile, item: String, host: String) {
        guard shown[file.id] == nil, !asked.contains(file.id), link.isConnected(host) else { return }
        asked.insert(file.id)
        down[file.id] = Data()
        if !link.send(MacToNode(fetch: ItemFetch(item: item, file: file.id), at: Date()), host) { asked.remove(file.id) }
    }

    /// One that is still here, by its name.
    func here(_ name: String) -> NSImage? {
        if let known = local[name] { return known }
        guard let image = store.data(name).flatMap(Self.small) else { return nil }
        local[name] = image
        return image
    }

    private func arrived(_ host: String, _ piece: ItemPiece) {
        if let id = piece.id, let going = up[id] {
            if let why = piece.why { return finish(id, .failure(.init(why))) }
            if let file = piece.file { return finish(id, .success(file)) }
            // A piece taken: the next one.
            if going.offset < going.data.count { self.piece(id) }
            return
        }
        guard piece.id == nil, let file = piece.file?.id, let offset = piece.offset, var data = down[file], data.count == offset,
              let bytes = piece.data.flatMap({ Data(base64Encoded: $0) }) else {
            if let file = piece.file?.id { asked.remove(file) }
            return
        }
        data.append(bytes)
        down[file] = data
        if piece.last == true || data.count >= ItemFile.maxBytes {
            down[file] = nil
            shown[file] = Self.small(data)
        } else if !link.send(MacToNode(fetch: ItemFetch(item: piece.item, file: file, offset: data.count), at: Date()), host) {
            asked.remove(file)
        }
    }

    /// As tall as it is ever drawn, twice over: a whole screenshot is not kept in memory.
    static func small(_ data: Data) -> NSImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 480,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}

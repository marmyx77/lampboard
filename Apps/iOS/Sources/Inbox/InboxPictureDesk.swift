import Foundation
import LampBoardCore
import Observation
import UIKit

/// The pictures between this phone and the machine that keeps an item: up before
/// the words that carry them, down when a page shows them.
@MainActor
@Observable
final class InboxPictureDesk {

    /// The pictures of a conversation, small, by their id.
    private(set) var shown: [String: UIImage] = [:]
    @ObservationIgnored private var local: [String: UIImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private let store: InboxDraftStore
    @ObservationIgnored var reach = InboxReach()

    init(store: InboxDraftStore) { self.store = store }

    /// One that is still here, by its name.
    func here(_ name: String) -> UIImage? {
        if let known = local[name] { return known }
        guard let image = store.data(name).flatMap({ InboxPictures.small($0) }) else { return nil }
        local[name] = image
        return image
    }

    /// What is beside the words being written, in all.
    func bytes(_ names: [String]) -> Int { names.reduce(0) { $0 + (store.data($1)?.count ?? 0) } }

    /// Up, and what the machine calls it. The same picture twice is one there.
    func put(_ name: String, item: String, source: any LightsSource) async throws -> String {
        guard let data = store.data(name) else { throw ItemFailure(.notSent, "the picture is not on this device any more") }
        return try await source.putPicture(data, named: name, item: item)
    }

    /// A picture of a conversation, asked once, drawn when it has come.
    func need(_ file: ItemFile, of id: String) {
        guard shown[file.id] == nil, !asked.contains(file.id), let (sourceId, item) = InboxDesk.split(id), let source = reach.source(sourceId) else { return }
        asked.insert(file.id)
        Task {
            if let data = await source.picture(item: item, file: file), let image = InboxPictures.small(data) {
                shown[file.id] = image
            } else {
                asked.remove(file.id)
            }
        }
    }
}

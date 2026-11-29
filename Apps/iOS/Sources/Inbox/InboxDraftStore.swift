import Foundation
import LampBoardCore

/// What this phone keeps of the Inbox: what is being written, what was pressed and
/// has not left, the pictures beside it. Written when it happens, so that a phone
/// that dies in the six seconds loses no word and sends none. Kept on the device,
/// out of its backups, and readable only once it has been unlocked.
@MainActor
final class InboxDraftStore {

    /// Why something of the person's was not taken, in words for them.
    struct Problem: Error, Equatable { let why: String }

    private let folder: URL
    private var file: URL { folder.appendingPathComponent("drafts.json") }
    private var pending: Task<Void, Never>?

    static var standard: URL {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("inbox-drafts", isDirectory: true)
    }

    init(folder: URL? = nil) { self.folder = folder ?? Self.standard }

    /// What is read back after a kill or a restart: nothing leaves by itself.
    func load() -> InboxDrafts {
        guard let data = try? Data(contentsOf: file), let drafts = try? Self.decoder.decode(InboxDrafts.self, from: data) else { return InboxDrafts() }
        return drafts.recovered()
    }

    /// At once: what was pressed. False when it could not be written down.
    @discardableResult
    func save(_ drafts: InboxDrafts) -> Bool {
        pending?.cancel()
        pending = nil
        guard !drafts.isEmpty || FileManager.default.fileExists(atPath: file.path) else { return true }
        do {
            try makeFolder()
            try Self.encoder.encode(drafts).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    /// A moment later: the words as they are typed.
    func saveSoon(_ drafts: @escaping @MainActor () -> InboxDrafts) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.save(drafts())
        }
    }

    // MARK: - Pictures

    /// A picture copied beside the drafts: its name here, or why it is not taken.
    func keep(_ data: Data) -> Result<String, Problem> {
        guard let kind = ItemFile.kind(data.prefix(16)) else { return .failure(Problem(why: "Not a picture this takes: PNG, JPEG, GIF, WebP or HEIC.")) }
        guard data.count <= ItemFile.maxBytes else { return .failure(Problem(why: "A picture is at most \(InboxPictures.size(ItemFile.maxBytes)).")) }
        let name = UUID().uuidString.lowercased() + "." + kind.ext
        do {
            try makeFolder()
            try data.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return .success(name)
        } catch {
            return .failure(Problem(why: "The picture could not be kept here: \(error.localizedDescription)"))
        }
    }

    func data(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent((name as NSString).lastPathComponent)) }

    /// What nothing needs any more goes.
    func prune(_ kept: Set<String>) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name != "drafts.json" && !kept.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    func reset() { try? FileManager.default.removeItem(at: folder) }

    private func makeFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}

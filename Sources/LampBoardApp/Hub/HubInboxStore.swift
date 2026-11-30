import AppKit
import Foundation
import LampBoardCore

/// What this Mac keeps of the Inbox: what is being written, what was pressed and
/// has not left, the pictures beside it. Written when it happens, so that a crash
/// in the six seconds loses no word and sends none.
@MainActor
final class HubInboxStore {

    private let folder: URL
    private var file: URL { folder.appendingPathComponent("drafts.json") }
    private var view: URL { folder.appendingPathComponent("view.json") }
    private var pending: DispatchWorkItem?

    init(folder: URL = AppConfig.supportDirectory.appendingPathComponent("inbox-drafts", isDirectory: true)) {
        self.folder = folder
    }

    func load() -> InboxDrafts {
        guard let data = try? Data(contentsOf: file), let drafts = try? Self.decoder.decode(InboxDrafts.self, from: data) else { return InboxDrafts() }
        return drafts.recovered()
    }

    /// At once: what was pressed.
    func save(_ drafts: InboxDrafts) {
        pending?.cancel()
        pending = nil
        guard !drafts.isEmpty || FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            try makeFolder()
            try Self.encoder.encode(drafts).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            Diagnostics.log("inbox: the drafts were not kept: \(error)")
        }
    }

    /// A moment later: the words as they are typed.
    func saveSoon(_ drafts: @escaping () -> InboxDrafts) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save(drafts()) } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: - How they look at it

    func loadView() -> InboxView {
        (try? Data(contentsOf: view)).flatMap { try? Self.decoder.decode(InboxView.self, from: $0) } ?? InboxView()
    }

    func save(_ looking: InboxView) {
        do {
            try makeFolder()
            try Self.encoder.encode(looking).write(to: view, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: view.path)
        } catch {
            Diagnostics.log("inbox: the view was not kept: \(error)")
        }
    }

    // MARK: - Pictures

    /// A picture copied beside the drafts: its name here, or why it is not taken.
    func keep(_ data: Data) -> Result<String, HubInboxProblem> {
        guard let kind = ItemFile.kind(data.prefix(16)) else { return .failure(.init("Not a picture this takes: PNG, JPEG, GIF, WebP or HEIC.")) }
        guard data.count <= ItemFile.maxBytes else { return .failure(.init("A picture is at most \(ItemFile.maxBytes / 1024 / 1024) MB.")) }
        let name = UUID().uuidString.lowercased() + "." + kind.ext
        do {
            try makeFolder()
            let url = folder.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return .success(name)
        } catch {
            return .failure(.init("The picture could not be kept here: \(error.localizedDescription)"))
        }
    }

    func data(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent((name as NSString).lastPathComponent)) }

    /// What nothing needs any more goes.
    func prune(_ kept: Set<String>) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !["drafts.json", "view.json"].contains(name) && !kept.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private func makeFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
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

/// Why something of the person's was not taken, in words for them.
struct HubInboxProblem: Error {
    let why: String
    init(_ why: String) { self.why = why }
}

/// The pictures of a pasteboard, as a paste or a drop brings them: files first,
/// else the image itself.
@MainActor
enum HubInboxPictures {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff]

    static func read(_ pasteboard: NSPasteboard) -> [Data] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let files = urls.prefix(ItemFile.maxPerMessage).compactMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
        if !files.isEmpty { return files }
        if let png = pasteboard.data(forType: .png) { return [png] }
        // A screenshot kept as TIFF travels as PNG.
        guard let tiff = pasteboard.data(forType: .tiff), let image = NSBitmapImageRep(data: tiff),
              let png = image.representation(using: .png, properties: [:]) else { return [] }
        return [png]
    }

    static func has(_ pasteboard: NSPasteboard) -> Bool { pasteboard.availableType(from: types) != nil && !read(pasteboard).isEmpty }

    /// The system's own panel, for pictures only.
    static func choose(several: Bool) -> [Data] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .webP, .heic]
        panel.allowsMultipleSelection = several
        panel.message = several ? "Up to \(ItemFile.maxPerMessage) pictures" : "A picture"
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.prefix(several ? ItemFile.maxPerMessage : 1).compactMap { try? Data(contentsOf: $0) }
    }
}

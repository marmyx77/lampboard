//
// Vendored patch 4 (LampBoard): drops on the terminal, from the iPad's other
// windows and apps. Upstream's iOS view takes none, as its Mac view took none
// before LampBoard's own patch 4. Text is put in as a paste (bracketed when the
// program asked for it), so nothing runs until Return: a session's mention, an
// `@path` dragged from a project's files. Files go to the host first: a path on
// the iPad means nothing to the machine the session runs on, so the host copies
// them there and pastes what to cite instead.
//
#if os(iOS) || os(visionOS)
import UIKit
import UniformTypeIdentifiers

extension TerminalView {
    /// Takes drops on the terminal from now on. `files` receives the dropped
    /// items that are not plain text; text is pasted here.
    public func acceptDrops(files: @escaping @MainActor ([NSItemProvider]) -> Void) {
        let delegate = TerminalDropDelegate(view: self, files: files)
        dropDelegate = delegate
        addInteraction(UIDropInteraction(delegate: delegate))
    }

    /// What a drop of text does: the same as pasting it.
    public func insertDroppedText(_ text: String) {
        guard !text.isEmpty else { return }
        pasteText(text)
    }
}

@MainActor
final class TerminalDropDelegate: NSObject, UIDropInteractionDelegate {
    private weak var view: TerminalView?
    private let files: @MainActor ([NSItemProvider]) -> Void

    init(view: TerminalView, files: @escaping @MainActor ([NSItemProvider]) -> Void) {
        self.view = view
        self.files = files
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.hasItemsConforming(toTypeIdentifiers: [UTType.plainText.identifier, UTType.item.identifier])
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        let providers = session.items.map(\.itemProvider)
        let text = providers.filter { Self.isText($0) }
        let other = providers.filter { !Self.isText($0) }
        for provider in text {
            _ = provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
                guard let string = (object as? NSString).map(String.init) else { return }
                Task { @MainActor in self?.view?.insertDroppedText(string) }
            }
        }
        if !other.isEmpty { files(other) }
    }

    /// Plain text with no file behind it: a mention, an `@path`, a selection.
    nonisolated static func isText(_ provider: NSItemProvider) -> Bool {
        provider.canLoadObject(ofClass: NSString.self)
            && !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            && !provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
    }
}
#endif

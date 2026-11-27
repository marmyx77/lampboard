import LampBoardCore
import SwiftUI

/// «Browse…» (H1.4-2): a machine's folders, one level at a time, read with the
/// Core's own listing (`RemoteFolders`); «Use This Folder» hands the folder back.
struct BrowseView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let sourceId: String
    /// Where it starts; the home folder when `nil`.
    let start: String?
    let use: (String) -> Void

    @State private var path: String?
    @State private var listing: RemoteFolders.Listing?
    @State private var problem: String?

    init(sourceId: String, start: String?, use: @escaping (String) -> Void) {
        self.sourceId = sourceId
        self.start = start
        self.use = use
        _path = State(initialValue: start)
    }

    var body: some View {
        List {
            if let listing {
                Section {
                    if let parent = listing.parent {
                        Button { go(parent) } label: { Label("Up to \((parent as NSString).lastPathComponent.isEmpty ? "/" : (parent as NSString).lastPathComponent)", systemImage: "arrow.up") }
                            .accessibilityIdentifier("browse.up")
                    }
                    ForEach(listing.folders, id: \.self) { folder in
                        Button { go(listing.child(folder)) } label: {
                            Label(folder, systemImage: "folder").foregroundStyle(Theme.ink)
                        }
                        .accessibilityIdentifier("browse.folder.\(folder)")
                    }
                } header: {
                    Text(listing.path).font(.system(.footnote, design: .monospaced)).textCase(nil)
                        .accessibilityIdentifier("browse.path")
                }
            } else if let problem {
                Text(problem).foregroundStyle(Theme.muted).accessibilityIdentifier("browse.problem")
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.window)
        .navigationTitle("Browse \(store.machineName(for: sourceId))")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Use This Folder") {
                    if let listing { use(listing.path) }
                    dismiss()
                }
                .disabled(listing == nil)
                .accessibilityIdentifier("browse.use")
            }
        }
        .task(id: path) { await load() }
    }

    private func go(_ next: String) {
        listing = nil
        path = next
    }

    private func load() async {
        guard let actions = store.actions(forSource: sourceId) else {
            problem = "\(store.machineName(for: sourceId)) takes no actions from here."
            return
        }
        do {
            listing = try await actions.browse(path)
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

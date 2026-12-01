import Foundation
import LampBoardCore
import SwiftUI

/// The New project sheet's «Choose…»: the folders of this Mac or of a machine,
/// one folder at a time; a machine's are read by its `lampd folders`. Read only:
/// it never makes or moves a folder. The same flow for this Mac and a machine.
@MainActor
final class HubFolders: ObservableObject {
    @Published private(set) var listing: FolderListing?
    @Published private(set) var loading = false
    /// Why the machine said nothing that could be shown.
    @Published private(set) var problem: String?
    private var asked = 0

    /// One folder's folders; nil: where projects go there.
    @discardableResult
    func open(host: String?, path: String?, local: [String]) async -> FolderListing? {
        asked += 1
        let mine = asked
        loading = true
        let (read, why) = await Self.list(host: host, path: path, local: local)
        guard mine == asked else { return nil }
        loading = false
        (listing, problem) = (read, why)
        return read
    }

    func forget() { (listing, problem, loading) = (nil, nil, false); asked += 1 }

    /// This Mac's from its disk, with its projects; a machine's from its lampd.
    nonisolated static func list(host: String?, path: String?, local: [String]) async -> (FolderListing?, String?) {
        guard let host else {
            return await Task.detached {
                let home = AppConfig.homeDirectory.path
                let projects = FolderBrowse.projectsFolder(home: home, known: local) { path in
                    var directory: ObjCBool = false
                    return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
                }
                return (FolderBrowse.read(path, home: home, projects: projects), nil)
            }.value
        }
        guard let script = FolderBrowse.script(path) else { return (nil, "That is not an absolute path.") }
        guard let out = await ProjectSource.sshData(host, script) else { return (nil, "\(host) did not answer.") }
        if let listing = FolderBrowse.decode(out) { return (listing, nil) }
        let said = String(decoding: out, as: UTF8.self).split(separator: "\n").first.map(String.init) ?? ""
        return (nil, "lampd on \(host) cannot show its folders" + (said.isEmpty ? "." : ": " + said))
    }
}

/// The folders of one folder, to go into or to take; «Up» goes to the one it is in.
struct HubFolderBrowser: View {
    @ObservedObject var folders: HubFolders
    let host: String?
    let local: [String]
    let take: (String) -> Void

    var body: some View {
        RecBox(most: 640) {
            HStack(spacing: 8) {
                Text(folders.listing?.path ?? "…").font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("hub.np.browse.path")
                if let up = folders.listing?.parent {
                    Button("Up") { go(up) }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small)).accessibilityIdentifier("hub.np.browse.up")
                }
                if let here = folders.listing?.path {
                    Button("Use this folder") { take(here) }.buttonStyle(RecButtonStyle(kind: .primary, size: .small)).accessibilityIdentifier("hub.np.browse.use")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            RecRule()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if folders.loading && folders.listing == nil { RecHint("Reading the folders of \(host ?? "this Mac")…").padding(12) }
                    if let problem = folders.problem ?? folders.listing?.problem { RecWrong(text: problem).padding(12) }
                    if let listing = folders.listing {
                        if listing.folders.isEmpty, listing.problem == nil { RecHint("No folders in it.").padding(12) }
                        ForEach(listing.folders, id: \.self) { name in
                            Button { go(listing.child(name)) } label: {
                                HStack(spacing: 8) {
                                    RecIconView(.folder).frame(width: 16)
                                    Text(name).css(12.5).lineLimit(1)
                                    Spacer(minLength: 0)
                                    if listing.child(name) == listing.projects { Text("projects").css(11).foregroundStyle(HubPalette.muted) }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 5).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("hub.np.browse.folder.\(name)")
                        }
                        if listing.more { RecHint("More folders than are shown: type the path above.").padding(12) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 190)
            RecRule()
            RecHint("Read only: \(host.map { "its lampd lists the folders of \($0)" } ?? "the folders of this Mac"). The project's own folder is made inside the one you use.")
                .padding(.horizontal, 12).padding(.vertical, 7)
        }
        .accessibilityIdentifier("hub.np.browse")
    }

    private func go(_ path: String) { Task { await folders.open(host: host, path: path, local: local) } }
}

/// What a test does on the New project sheet (fake home only), as hands would:
/// `{"machine", "name", "parent", "choose", "go", "up", "use", "door", "create"}`.
@MainActor
final class HubStartTest: ObservableObject {
    static let shared = HubStartTest()
    @Published var wish: [String: String] = [:]

    func apply(_ o: [String: Any]) {
        guard AppConfig.isUsingHomeOverride else { return }
        wish = o.compactMapValues { ($0 as? String) ?? (($0 as? Bool) == true ? "1" : nil) }
    }
}

/// New project, opened by itself once where there is no project and no team at all
/// (T-O15, the wizard's auto-open). Under a fake home only when a test asks for it.
@MainActor
enum HubAutoOpen {
    static let key = "hub.newProjectOffered"
    static var allowed: Bool { !AppConfig.isUsingHomeOverride || ProcessInfo.processInfo.environment["LAMPBOARD_TEST_AUTOOPEN"] == "1" }

    /// Asked a few seconds after the Hub is made: the machines have said their teams by then.
    static func later(_ teams: HubTeams) {
        guard allowed else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            maybe(teams)
        }
    }

    static func maybe(_ teams: HubTeams) {
        guard allowed, !Preferences.sharedDefaults.bool(forKey: key), teams.page == nil, teams.projects.attached.isEmpty, teams.local.isEmpty,
              teams.nodes.values.allSatisfy({ $0.teams.isEmpty }) else { return }
        Preferences.sharedDefaults.set(true, forKey: key)
        teams.page = .newProject
    }
}

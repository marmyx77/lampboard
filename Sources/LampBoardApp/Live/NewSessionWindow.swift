import AppKit
import LampBoardCore
import SwiftUI

/// «New session…» (D133): a machine, a folder chosen, typed or browsed there, a
/// name, and the start's three choices, the same as every form's (D188): kept
/// running or not, the account (D187), skipping permissions (D185). The session
/// opens in the Hub (hub-terminale R4): kept running, inside tmux, on this Mac or
/// on another machine; on this Mac without tmux, in the background. Opened from
/// the panel's ⋯, the Hub's toolbar, and «New session here…» in a project's or a
/// row's menu, with its machine and folder.
@MainActor
final class NewSessionWindowController: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private let store: StateStore
    private let preferences: Preferences
    private let start: (_ host: String?, _ folder: String, _ name: String?, _ choices: StartChoices) -> Void

    init(store: StateStore, preferences: Preferences,
         start: @escaping (_ host: String?, _ folder: String, _ name: String?, _ choices: StartChoices) -> Void) {
        self.store = store
        self.preferences = preferences
        self.start = start
    }

    func show(host: String? = nil, folder: String? = nil) {
        // Asked again while open: what was typed stays, unless a place is given.
        if let window, window.isVisible, host == nil, folder == nil {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let hosts = preferences.remoteHosts
        let model = NewSessionModel(store: store, hosts: hosts, host: host.flatMap { hosts.contains($0) ? $0 : nil }, folder: folder,
                                    choices: StartChoices(settings: preferences.sessionPermissions))
        let view = NewSessionView(model: model) { [weak self] host, folder, name, choices in
            self?.window?.close()
            self?.start(host, folder, name, choices)
        } cancel: { [weak self] in
            self?.window?.close()
        }
        let window = self.window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 600),
                                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "New session"
        window.isReleasedWhenClosed = false
        // Its height follows what it shows: the browser, the hints that change.
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]
        window.contentViewController = hosting
        window.delegate = self
        if self.window == nil { window.center() }
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class NewSessionModel: ObservableObject {
    /// `""` is this Mac.
    @Published var host: String {
        didSet {
            recent = NewSession.recentFolders(in: store.state, host: isRemote ? host : nil)
            folder = recent.first ?? ""
            browsing = false
        }
    }
    @Published var folder: String {
        didSet {
            // A name typed by hand stays; one LampBoard suggested follows the folder.
            if name == suggested { name = suggestion() }
            suggested = suggestion()
        }
    }
    @Published var name = ""
    /// Kept running, the account, skipping permissions (D188); Settings' to begin with.
    @Published var choices: StartChoices
    /// The other machine's folders shown, for «Browse…».
    @Published var browsing = false
    @Published private(set) var recent: [String]
    let hosts: [String]
    private let store: StateStore
    private var suggested = ""

    init(store: StateStore, hosts: [String], host: String?, folder: String?, choices: StartChoices) {
        self.store = store
        self.choices = choices
        self.hosts = hosts
        self.host = host ?? ""
        let recent = NewSession.recentFolders(in: store.state, host: host)
        self.recent = recent
        self.folder = folder ?? recent.first ?? ""
        suggested = suggestion()
        name = suggested
    }

    var isRemote: Bool { !host.isEmpty }

    private func suggestion() -> String {
        folder.isEmpty ? "" : (isRemote ? NewSession.tmuxName(for: folder, taken: []) : (folder as NSString).lastPathComponent)
    }

    /// What Start may run with: an absolute folder (on this Mac, one that
    /// exists), and on another machine a name tmux can take (a typed one is
    /// made into one; that machine checks its folder itself).
    var ready: (host: String?, folder: String, name: String?)? {
        let folder = folder.trimmingCharacters(in: .whitespaces)
        guard folder.hasPrefix("/"), folder != "/" else { return nil }
        let typed = name.trimmingCharacters(in: .whitespaces)
        if isRemote { return (host, folder, NewSession.tmuxName(for: "/" + (typed.isEmpty ? folder : typed), taken: [])) }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        return (nil, folder, typed.isEmpty ? nil : typed)
    }
}

struct NewSessionView: View {
    @ObservedObject var model: NewSessionModel
    let start: (String?, String, String?, StartChoices) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Machine", selection: $model.host) {
                Text("This Mac").tag("")
                ForEach(model.hosts, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.menu)

            Text("Folder").font(.headline)
            if model.browsing {
                RemoteFolderBrowser(host: model.host, path: $model.folder, id: "newSession")
            } else if model.recent.isEmpty {
                Text(model.isRemote ? "No sessions there yet: type the folder below, or browse." : "No sessions here yet: type the folder below, or choose it.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                List(model.recent, id: \.self, selection: Binding(get: { model.folder }, set: { model.folder = $0 ?? "" })) { path in
                    VStack(alignment: .leading, spacing: 1) {
                        Text((path as NSString).lastPathComponent)
                        Text(path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .tag(path)
                }
                .frame(minHeight: 140)
            }
            HStack {
                TextField("/path/to/project", text: $model.folder).textFieldStyle(.roundedBorder)
                if model.isRemote {
                    Button(model.browsing ? "Recent" : "Browse…") { model.browsing.toggle() }
                        .accessibilityIdentifier("newSession.browse")
                } else {
                    Button("Choose…") { choose() }
                }
            }
            HStack {
                Text("Name").font(.headline)
                TextField(model.isRemote ? "tmux session" : "optional", text: $model.name).textFieldStyle(.roundedBorder)
            }
            StartChoicesForm(choices: $model.choices, host: model.isRemote ? model.host : nil, id: "newSession")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
                Button("Start") {
                    if let ready = model.ready { start(ready.host, ready.folder, ready.name, model.choices) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.ready == nil)
            }
            if model.ready == nil { Text(DisabledReason.folder).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(18)
        .frame(width: 460)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { model.folder = url.path }
    }
}

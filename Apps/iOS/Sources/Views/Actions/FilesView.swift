import LampBoardCore
import UIKit
import SwiftUI

/// A project's tree on its machine (H1.7-1), folder by folder, held inside the
/// project by the Core's scripts (`RemoteProject`). A file opens as text, or as
/// Markdown drawn by the Core's blocks (H1.7-2); from a session's terminal it can
/// be cited there, `@path`, without Enter (H1.7-3).
struct FilesView: View {
    @Environment(LightsStore.self) private var store
    let sourceId: String
    let root: String
    let relative: String?
    /// Puts a citation into the session's terminal, when opened from one.
    let cite: ((String) -> Void)?

    @State private var entries: [MachineActions.Entry]?
    @State private var problem: String?

    var body: some View {
        List {
            if let entries {
                if entries.isEmpty { Text("Empty.").foregroundStyle(Theme.muted) }
                ForEach(entries) { entry in
                    let path = relative.map { $0 + "/" + entry.name } ?? entry.name
                    NavigationLink {
                        if entry.isFolder {
                            FilesView(sourceId: sourceId, root: root, relative: path, cite: cite)
                        } else {
                            FileView(sourceId: sourceId, root: root, relative: path, cite: cite)
                        }
                    } label: {
                        Label(entry.name, systemImage: entry.isFolder ? "folder" : Self.symbol(entry.name))
                            .foregroundStyle(Theme.ink)
                    }
                    .accessibilityIdentifier("files.\(entry.name)")
                    // iPad: a file dragged onto the terminal is its citation there (patch 4).
                    .modifier(DragsText(enabled: UIDevice.current.userInterfaceIdiom == .pad,
                                        text: ProjectFiles.citation(path: root + "/" + path, root: root)))
                }
            } else if let problem {
                Text(problem).foregroundStyle(Theme.muted).accessibilityIdentifier("files.problem")
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.window)
        .navigationTitle(relative.map { ($0 as NSString).lastPathComponent } ?? (root as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.files")
        .task {
            guard let actions = store.actions(forSource: sourceId) else { return }
            do { entries = try await actions.files(root: root, relative: relative) } catch { problem = error.localizedDescription }
        }
    }

    static func symbol(_ name: String) -> String {
        switch ProjectAccess.kind(of: name) {
        case .markdown: return "doc.richtext"
        case .binary: return "doc"
        case .code: return "doc.plaintext"
        }
    }
}

/// One file of the project: its first megabyte, as text or Markdown.
struct FileView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let sourceId: String
    let root: String
    let relative: String
    let cite: ((String) -> Void)?

    @State private var text: String?
    @State private var blocks: [MarkdownBlocks.Block]?
    @State private var problem: String?
    @State private var asCode = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let blocks, !asCode {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in MarkdownBlockView(block: block) }
                } else if let text {
                    Text(text)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if let problem {
                    Text(problem).foregroundStyle(Theme.muted)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(16)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("file.content")
        }
        .background(Theme.window)
        .navigationTitle((relative as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if blocks != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(asCode ? "Preview" : "Code") { asCode.toggle() }.accessibilityIdentifier("file.mode")
                }
            }
            if let cite {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        cite(ProjectFiles.citation(path: root + "/" + relative, root: root))
                        dismiss()
                    } label: {
                        Label("Cite in the session", systemImage: "at")
                    }
                    .accessibilityIdentifier("file.cite")
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let actions = store.actions(forSource: sourceId) else { return }
        if case .binary = ProjectAccess.kind(of: relative) {
            problem = "Not drawn as text: an image, an archive or another binary file."
            return
        }
        do {
            let data = try await actions.read(root: root, relative: relative)
            guard let read = ProjectFiles.previewText(data) else {
                problem = "Not text, or larger than a megabyte."
                return
            }
            text = read
            if case .markdown = ProjectAccess.kind(of: relative) {
                // Parsed away from the main thread: nothing proportional to the file there (D161).
                blocks = await Task.detached { MarkdownBlocks.parse(read) }.value
            }
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// One block of the Core's Markdown, drawn natively.
struct MarkdownBlockView: View {
    let block: MarkdownBlocks.Block

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(MarkdownSplit.attributed(text))
                .font(.system(level <= 1 ? .title2 : level == 2 ? .title3 : .headline, design: .rounded).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .padding(.top, 4)
        case .paragraph(let text):
            Text(MarkdownSplit.attributed(text)).foregroundStyle(Theme.ink).tint(Theme.accent)
        case .code(_, let text):
            Text(text)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
        case .bullet(let depth, let text):
            (Text("•  ").foregroundStyle(Theme.muted) + Text(MarkdownSplit.attributed(text)).foregroundStyle(Theme.ink))
                .padding(.leading, CGFloat(depth) * 16)
        case .numbered(let depth, let number, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number + ".").foregroundStyle(Theme.muted)
                Text(MarkdownSplit.attributed(text)).foregroundStyle(Theme.ink)
            }
            .padding(.leading, CGFloat(depth) * 16)
        case .quote(let text):
            Text(MarkdownSplit.attributed(text))
                .foregroundStyle(Theme.muted)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 3) }
        case .table(let rows):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    Text(row.joined(separator: "  ·  "))
                        .font(.system(.footnote, design: .monospaced).weight(index == 0 ? .semibold : .regular))
                        .foregroundStyle(Theme.ink)
                }
            }
        case .rule:
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }
}

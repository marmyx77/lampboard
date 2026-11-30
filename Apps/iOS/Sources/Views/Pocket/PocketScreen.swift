import LampBoardCore
import SwiftUI
import UIKit

/// One of a project's pages, with what comes over it: a sheet, a question, the face,
/// what was said. On an iPhone it is a screen of the stack; on an iPad the right side.
struct PocketScreen: View {
    let place: PocketPlace
    let desk: PocketDesk
    let wide: Bool
    let go: (PocketPlace) -> Void
    let open: (_ session: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sheet: PocketSheet?
    /// Where the keyboard's top is on the screen, while it is up.
    @State private var keyboardTop: CGFloat?

    var body: some View {
        GeometryReader { box in
            VStack(alignment: .leading, spacing: 0) {
                header
                ScrollView(.vertical) {
                    page
                        .padding(.horizontal, wide ? 22 : 16).padding(.top, wide ? 16 : 2).padding(.bottom, 30)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .refreshable { await reload() }
                .accessibilityIdentifier("pocket.scroll")
            }
            .overlay(alignment: .bottom) { toast }
            .overlay(alignment: .bottom) { sheetOver(box) }
            .overlay { face }
        }
        // The sheet is lifted by what the keyboard covers, measured: on an iPad the page
        // did not move, and Save was under the keys (PocketUITests, 30 November).
        .ignoresSafeArea(.keyboard)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            keyboardTop = end.height > 0 ? end.minY : nil
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardTop = nil }
        .background(InboxInk.window.ignoresSafeArea())
        .environment(\.pocketWide, wide)
        .toolbar(.hidden, for: .navigationBar)
        // A sheet takes the foot of an iPhone, as in the mock; SwiftUI's own way of
        // hiding the bar does not follow a change while the page is shown (pictures, 30 Nov).
        .background(PocketTabBar(hidden: sheet != nil && !wide))
        .background(wide ? nil : InboxSwipeBack())
        .alert(desk.question?.text ?? "", isPresented: Binding(get: { desk.question != nil }, set: { if !$0 { desk.question = nil } })) {
            Button("Pause", role: .destructive) { desk.confirm() }.accessibilityIdentifier("pocket.confirm")
            Button("Cancel", role: .cancel) { desk.question = nil }
        }
        // What is on screen is as it is now, a few seconds at most behind.
        .task(id: place) {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        .onChange(of: place) { _, _ in sheet = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pocket.screen")
    }

    private func reload() async { if let project = place.project { await desk.load(project) } }

    // MARK: - The head

    /// Where «back» goes, in words; none on an iPad's project.
    private var back: String? {
        switch place {
        case .project: return wide ? nil : "Sessions"
        case .role(_, let project): return project
        case .usage(let from): return from ?? (wide ? nil : "Sessions")
        }
    }

    @ViewBuilder private var header: some View {
        if let back {
            HStack(spacing: 0) {
                Button(action: goBack) {
                    HStack(spacing: wide ? 0 : 2) {
                        PocketIconView(.chevron, size: 16).rotationEffect(.degrees(180))
                        Text(back).inkLine(wide ? 12 : 14)
                    }
                    .foregroundStyle(InboxInk.accent)
                    .padding(.vertical, wide ? 0 : 8).padding(.horizontal, wide ? 0 : 4)
                    .contentShape(Rectangle().inset(by: -10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to \(back)")
                .accessibilityIdentifier("pocket.back")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, wide ? 16 : 12).padding(.vertical, wide ? 0 : 4).padding(.top, wide ? 8 : 0)
            .frame(minHeight: wide ? 0 : 44)
        }
    }

    private func goBack() {
        if wide, let project = place.project { go(.project(project)) } else { dismiss() }
    }

    // MARK: - The page

    @ViewBuilder private var page: some View {
        switch place {
        case .project(let name): PocketProjectView(name: name, desk: desk, show: { sheet = $0 }, go: go, open: open)
        case .role(let slug, let project): PocketRoleView(slug: slug, project: project, desk: desk, press: press, show: { sheet = $0 })
        case .usage(let from): PocketUsageView(desk: desk, machines: from.flatMap { desk.project($0)?.machines } ?? [], show: { sheet = $0 })
        }
    }

    /// What opens something here; the rest is the desk's.
    private func press(_ verb: Pocket.Verb) {
        guard let project = place.project else { return }
        switch verb {
        case .raise(let slug, _): sheet = .cap(slug)
        case .log(let run): sheet = .log(run: run)
        case .askForChanges(let item): sheet = .ask(item: item)
        case .conversation(let session): open(session)
        case .notAdded:
            desk.press(verb, in: project)
            goBack()
        default: desk.press(verb, in: project)
        }
    }

    // MARK: - Over the page

    @ViewBuilder private func sheetOver(_ box: GeometryProxy) -> some View {
        if let sheet {
            ZStack(alignment: .bottom) {
                Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { self.sheet = nil }.accessibilityHidden(true)
                let frame = box.frame(in: .global)
                let lift = keyboardTop.map { max(0, frame.maxY - $0) } ?? 0
                PocketSheetView(sheet: sheet, project: place.project, desk: desk, most: max(120, min(box.size.height - lift, (box.size.height + box.safeAreaInsets.top + box.safeAreaInsets.bottom) * 0.78)),
                                foot: lift > 0 ? 12 : wide ? 20 : max(6, 40 - box.safeAreaInsets.bottom)) { self.sheet = nil }
                    .frame(maxWidth: wide ? 460 : .infinity)
                    .padding(.bottom, lift)
            }
        }
    }

    @ViewBuilder private var toast: some View {
        if let toast = desk.toast {
            HStack(spacing: 12) {
                Text(toast.text).ink(12.5).foregroundStyle(InboxInk.ink).accessibilityIdentifier("pocket.toast")
                if !wide { Spacer(minLength: 0) }
                Button(toast.undo == nil ? "Close" : "Undo") {
                    if toast.undo == nil { desk.hideToast() } else if let project = place.project { desk.undo(in: project) }
                }
                .buttonStyle(PocketButtonStyle(look: .ghost, small: true))
                .accessibilityIdentifier("pocket.toast.button")
            }
            .padding(.vertical, 8).padding(.leading, 14).padding(.trailing, 8)
            .inboxBox(InboxInk.panel, InboxInk.line2, radius: 10)
            .shadow(color: .black.opacity(0.45), radius: 16, y: 12)
            .padding(.horizontal, 14).padding(.bottom, wide ? 18 : 9)
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private var face: some View {
        if let face = desk.face {
            ZStack {
                PocketInk.shade.ignoresSafeArea()
                VStack(spacing: 8) {
                    PocketIconView(.lock, size: 38).foregroundStyle(InboxInk.accent)
                    Text(face == .refused ? "Face ID did not recognise you" : "Face ID").ink(13, .bold).foregroundStyle(InboxInk.ink).accessibilityIdentifier("pocket.face")
                    Text(face == .refused ? "Nothing was sent." : "This is yours alone").ink(12).foregroundStyle(InboxInk.muted)
                    if face == .refused {
                        Button("Close") { desk.closeFace() }.buttonStyle(PocketButtonStyle(small: true)).accessibilityIdentifier("pocket.face.close")
                    }
                }
                .padding(.vertical, 19).padding(.horizontal, 25)
                .inboxBox(InboxInk.panel, InboxInk.line2, radius: 18)
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
}

/// A project's name over its row in Sessions: the way to its page. Drawn only over a
/// project that has one (D310); the row under it is the same as ever.
struct PocketRowHeading: View {
    let head: PocketHead
    let wide: Bool
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: 6) {
                PocketIconView(.folder, size: 13).foregroundStyle(PocketInk.faint)
                Text(head.name).inkLine(12, .semibold).foregroundStyle(InboxInk.ink2)
                Spacer(minLength: 0)
                if !wide {
                    PocketIconView(.chevron, size: 13).foregroundStyle(PocketInk.faint)
                } else if let percent = head.percent {
                    Text(percent).inkLine(11).foregroundStyle(PocketInk.faint)
                }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(PocketInk.headBox))
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .padding(.top, 3)
        .accessibilityLabel("\(head.name), the project's page" + (head.percent.map { ", its goal at \($0)" } ?? ""))
        .accessibilityIdentifier("pocket.head.\(head.name)")
    }
}

/// The tab bar hidden from UIKit, while a sheet is up on an iPhone, and given back.
private struct PocketTabBar: UIViewControllerRepresentable {
    let hidden: Bool

    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ probe: Probe, context: Context) { probe.set(hidden) }

    final class Probe: UIViewController {
        private var hid = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.isHidden = true
        }

        func set(_ hidden: Bool) {
            guard hidden != hid, let bar = tabBarController else { return }
            hid = hidden
            if #available(iOS 18.0, *) { bar.setTabBarHidden(hidden, animated: true) } else { bar.tabBar.isHidden = hidden }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            // Only what this hid is given back.
            set(false)
        }
    }
}

/// A team's roles in the iPad's column, under the project's name (mock 8's `.kids`):
/// lamp, name, machine and what it is at; a tap opens the role's page beside it.
struct PocketColumnRoles: View {
    let project: String
    let desk: PocketDesk
    let selected: PocketPlace?
    let open: (PocketPlace) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let found = desk.project(project), let team = found.team.value, !team.roles.isEmpty {
                ForEach(Pocket.team(team.roles, machines: found.machines, all: true).rows) { row in
                    let on = selected == .role(row.id, in: project)
                    Button { open(.role(row.id, in: project)) } label: {
                        HStack(alignment: .top, spacing: 8) {
                            PocketLamp(lamp: row.said.lamp, size: 9).padding(.top, 4)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(row.id).inkLine(12.5, .medium).foregroundStyle(InboxInk.ink)
                                    Spacer(minLength: 0)
                                    PocketMark(mark: row.mark)
                                }
                                Text(row.said.text).inkLine(12).foregroundStyle(InboxInk.muted)
                            }
                        }
                        .padding(.vertical, 5).padding(.leading, 6).padding(.trailing, 8)
                        .background(RoundedRectangle(cornerRadius: 9).fill(on ? InboxInk.soft : .clear))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? InboxInk.line2 : .clear, lineWidth: 1))
                        .opacity(row.faded ? 0.5 : 1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("pocket.column.\(row.id)")
                }
            }
        }
        .padding(.leading, 15)
        .overlay(alignment: .leading) { Rectangle().fill(InboxInk.line).frame(width: 1).padding(.leading, 11).padding(.vertical, 2) }
        .task(id: project) { await desk.load(project) }
    }
}

import LampBoardCore
import SwiftTerm
import SwiftUI
import UIKit

/// One terminal on screen: the transport behind it, the SwiftTerm view in front,
/// and what the key bar and the keyboard sent.
@MainActor
@Observable
final class TerminalSession {
    let transport: TerminalTransport
    private(set) var lastSent: [UInt8] = []
    private(set) var controlArmed = false
    private(set) var closedReason: String?
    /// «Connecting to build…» while the terminal is on its way.
    private(set) var notice: String?
    /// The screen's last lines, kept only for the UI tests (`-show-sent-bytes`).
    private(set) var screenText = ""
    /// What the background rule of Q7 last did, for the UI tests.
    private(set) var sizeNote = ""
    /// The terminal's columns and rows as the view draws them, and as tmux gives
    /// them to this terminal's client: the same, or the screen is garbled. For the UI tests.
    private(set) var viewSize = ""
    private(set) var tmuxSize = ""
    /// How many clients the session's tmux server has, at the same moment: one, or
    /// a client of this phone was left behind (W3: 0 orphans after 20 trips). For the UI tests.
    private(set) var tmuxClients = ""
    @ObservationIgnored var recordsScreen = false {
        didSet { transport.reportsTmuxSize = recordsScreen }
    }
    @ObservationIgnored private var sizeObserver: NSObjectProtocol?
    @ObservationIgnored private var foregroundObserver: NSObjectProtocol?
    @ObservationIgnored private var tmuxSizeObserver: NSObjectProtocol?
    private(set) var keyboardShown = true
    @ObservationIgnored private var closedByUs = false
    /// The terminal's own view, kept with the session so that its screen is there
    /// at once when a parked terminal comes back (H1.1-5); a controller hosts it.
    @ObservationIgnored private(set) lazy var terminalView: TerminalView = makeView()
    @ObservationIgnored var view: TerminalView? { terminalView }
    /// Whether the transport was opened, and whether it is parked off screen.
    @ObservationIgnored private(set) var opened = false
    @ObservationIgnored private(set) var parked = false
    /// Files dropped on the terminal (iPad, patch 4): the screen copies them to
    /// the session's machine and pastes what to cite.
    @ObservationIgnored var onDroppedFiles: (([NSItemProvider]) -> Void)?
    @ObservationIgnored private var dropsTaken = false
    @ObservationIgnored private var appliedLook: LiveAppearance?
    /// A line the person sent with keys of this terminal's own (D199): never one with
    /// a paste, a file or an answer's button in it.
    @ObservationIgnored var onLine: (() -> Void)? {
        didSet { line = SpokeWatch() }
    }
    @ObservationIgnored private var line = SpokeWatch()
    /// When the attach asked from the foreground (or from a parked terminal shown
    /// again) drew its first bytes: «<count> <milliseconds>», for the UI tests.
    private(set) var firstFrame = ""
    /// The look the view was last drawn in: its id and background. For the UI tests.
    private(set) var lookNote = ""
    @ObservationIgnored private var waitingFrameSince: Date?
    /// How many first frames were timed: two equal timings are still two frames.
    @ObservationIgnored private var frames = 0

    init(transport: TerminalTransport) {
        self.transport = transport
        transport.onClose = { [weak self] reason in self?.closedReason = reason ?? "The session ended." }
        transport.onNotice = { [weak self] text in self?.notice = text }
        transport.onOutput = { [weak self] bytes in self?.received(bytes) }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameToForeground() }
        }
        sizeObserver = NotificationCenter.default.addObserver(forName: .tmuxSizeRule, object: transport, queue: .main) { [weak self] note in
            let text = note.userInfo?["text"] as? String ?? ""
            MainActor.assumeIsolated { self?.sizeNote = text }
        }
        tmuxSizeObserver = NotificationCenter.default.addObserver(forName: .tmuxClientSize, object: transport,
                                                                  queue: .main) { [weak self] note in
            let text = note.userInfo?["text"] as? String ?? ""
            let clients = (note.userInfo?["clients"] as? Int).map(String.init) ?? ""
            MainActor.assumeIsolated {
                self?.tmuxSize = text
                self?.tmuxClients = clients
            }
        }
    }

    private func makeView() -> TerminalView {
        let view = TerminalView(frame: .zero)
        // Meta off, as on the Mac (D138): with it on, € @ # break on an Italian keyboard (S-J).
        view.optionAsMetaKey = false
        // The app's key bar replaces SwiftTerm's own accessory.
        view.inputAccessoryView = nil
        view.accessibilityIdentifier = "terminal.view"
        return view
    }

    private func received(_ bytes: [UInt8]) {
        terminalView.feed(byteArray: bytes[...])
        if let since = waitingFrameSince {
            waitingFrameSince = nil
            frames += 1
            firstFrame = "\(frames) \(Int((Date().timeIntervalSince(since) * 1000).rounded()))"
        }
        screenChanged(String(decoding: terminalView.getBufferAsData(kind: .active, encoding: .utf8), as: UTF8.self))
    }

    /// On screen at this size: the transport opened the first time, attached
    /// again when it was parked.
    func mounted(cols: Int, rows: Int) {
        viewSized(cols: cols, rows: rows)
        if !opened {
            opened = true
            waitingFrameSince = Date()
            transport.open(cols: cols, rows: rows)
        } else {
            transport.resize(cols: cols, rows: rows)
            unpark()
        }
    }

    /// Off screen, kept: the transport gives its tmux client back.
    func park() {
        guard opened, !parked, closedReason == nil else { return }
        parked = true
        transport.park()
    }

    func unpark() {
        guard parked else { return }
        parked = false
        waitingFrameSince = Date()
        transport.unpark()
    }

    /// The app came back to the foreground with this terminal on screen: its
    /// transport attaches again by itself (Q7); the first frame is timed from here.
    func cameToForeground() {
        guard opened, !parked, closedReason == nil else { return }
        waitingFrameSince = Date()
    }

    /// Drops on the terminal, once per session (iPad).
    func takeDrops() {
        guard !dropsTaken else { return }
        dropsTaken = true
        terminalView.acceptDrops { [weak self] providers in self?.onDroppedFiles?(providers) }
    }

    /// The look of Settings › Terminal, applied to the view as the Mac applies it.
    func apply(_ appearance: LiveAppearance) {
        guard appearance != appliedLook else { return }
        appliedLook = appearance
        let view = terminalView
        let theme = appearance.theme
        lookNote = "\(theme.id) \(theme.card)"
        view.font = UIFont.monospacedSystemFont(ofSize: appearance.fontSize, weight: .regular)
        view.lineSpacing = appearance.lineSpacing
        view.characterSpacing = appearance.letterSpacing
        view.nativeBackgroundColor = UIColor(RGBA(liveHex: theme.card))
        view.nativeForegroundColor = UIColor(RGBA(liveHex: theme.text))
        view.caretColor = theme.cursor.map { UIColor(RGBA(liveHex: $0)) }
            ?? (theme.isDark ? UIColor(LightPalette.accent) : UIColor(RGBA(liveHex: theme.text)))
        if let selection = theme.selection { view.selectedTextBackgroundColor = UIColor(RGBA(liveHex: selection)) }
        let palette = (theme.ansi ?? []).compactMap(Self.color)
        view.installColors(palette.count == 16 ? palette : SwiftTerm.Color.defaultInstalledColors)
    }

    private static func color(_ hex: String) -> SwiftTerm.Color? {
        guard let (r, g, b) = LiveTheme.rgb(hex) else { return nil }
        return SwiftTerm.Color(red: UInt16(r * 65535), green: UInt16(g * 65535), blue: UInt16(b * 65535))
    }

    /// The view's columns and rows, as SwiftTerm last laid them out.
    func viewSized(cols: Int, rows: Int) {
        guard recordsScreen else { return }
        viewSize = "\(cols)x\(rows)"
    }

    /// The view drew new bytes: keep the tail of the screen, for the UI tests.
    func screenChanged(_ text: @autoclosure () -> String) {
        guard recordsScreen else { return }
        screenText = String(text().suffix(1_200))
    }

    /// What the keyboard typed: SwiftTerm already applied Control when it was armed.
    func typed(_ bytes: [UInt8]) {
        // The view's answers to tmux's questions are not the person typing: some
        // are never sent, the others go around the keyboard's state (an armed
        // Control stays armed for the person's next key).
        switch TerminalReports.kind(of: bytes) {
        case .dropped: return
        case .reply(let reply):
            deliver(reply, typed: false)
            return
        case .typed: break
        }
        if controlArmed { controlArmed = false }
        heard(bytes)
        deliver(bytes)
    }

    /// What the person's own key was, for the line they are writing.
    private func heard(_ bytes: [UInt8]) {
        switch TypedKey.of(bytes) {
        case .foreign: line.wrote()
        case .key(let key):
            // Into an attach that ended, or one still on its way, nothing reached its agent.
            let attached = opened && !parked && closedReason == nil && notice == nil
            if line.press(key), attached, view?.terminalStateSnapshot().bracketedPasteMode == true { onLine?() }
        }
    }

    func press(_ key: BarKey) {
        if key == .ctrl {
            controlArmed.toggle()
            view?.controlModifier = controlArmed
            return
        }
        // Normal cursor mode, as measured with Claude Code in S-J; the view's
        // application-cursor flag is not public in SwiftTerm 1.99.
        guard let bytes = key.bytes(applicationCursor: false) else { return }
        if controlArmed {
            controlArmed = false
            view?.controlModifier = false
        }
        heard(bytes)
        deliver(bytes)
    }

    /// ⌘. from an iPad keyboard: SwiftTerm drops it, so the escape is sent here (S-J).
    func commandPeriod() {
        deliver(BarKey.commandPeriodBytes)
    }

    /// The permission the session is asking for, answered with the dialog's own keys.
    /// After «No» the keyboard comes up: Claude Code now asks what to do instead.
    private(set) var answeredAsk: Date?

    func answer(_ answer: PermissionAnswer, askedAt: Date) {
        answeredAsk = askedAt
        if controlArmed {
            controlArmed = false
            view?.controlModifier = false
        }
        line.wrote()
        deliver(answer.bytes)
        if answer == .no, let view, !view.isFirstResponder {
            keyboardShown = view.becomeFirstResponder()
        }
    }

    /// Down to read the screen with one hand, up again to answer.
    func toggleKeyboard() {
        guard let view else { return }
        if view.isFirstResponder {
            _ = view.resignFirstResponder()
            keyboardShown = false
        } else {
            keyboardShown = view.becomeFirstResponder()
        }
    }

    /// Gives the connection back. The transport's own close is not a «session ended».
    func close() {
        guard !closedByUs else { return }
        closedByUs = true
        transport.onClose = nil
        transport.onOutput = nil
        transport.onNotice = nil
        transport.close()
    }

    /// Text put into the prompt as a paste, never sent (H1.2-10): a citation, a
    /// mention. Claude Code asks for bracketed paste; before the screen has said
    /// so, it is assumed, as it is the session's own prompt that will read it.
    func paste(_ text: String) {
        line.wrote()
        let bracketed = view?.terminalStateSnapshot().bracketedPasteMode ?? true
        deliver(LiveSurfaceText.bytes(text, bracketed: bracketed))
    }

    func controlWasReset() {
        controlArmed = false
    }

    private func deliver(_ bytes: [UInt8], typed: Bool = true) {
        if typed { lastSent = bytes }
        transport.send(bytes)
    }
}

extension Notification.Name {
    /// A terminal's transport applied the background rule of Q7; `userInfo["text"]` says what.
    static let tmuxSizeRule = Notification.Name("LampBoardTmuxSizeRule")
    /// A terminal's transport read the size tmux gives its client; `userInfo["text"]` is `<cols>x<rows>`.
    static let tmuxClientSize = Notification.Name("LampBoardTmuxClientSize")
}

/// The SwiftTerm view in a controller that owns the keyboard's shortcuts: ⌘. as Esc
/// and ⌘1–9 for the rows, with priority over the system (measured in S-J: the
/// container receives them; the terminal view does not translate ⌘.). The view is
/// the session's own: a controller made again for a kept terminal hosts the same one.
final class TerminalController: UIViewController, TerminalViewDelegate {
    let session: TerminalSession
    var onSlot: ((Int) -> Void)?
    /// ⌘J: the next session that needs you.
    var onNext: (() -> Void)?
    var appearance: LiveAppearance {
        didSet {
            session.apply(appearance)
            view.backgroundColor = UIColor(RGBA(liveHex: appearance.theme.card))
        }
    }
    private var terminalView: TerminalView { session.terminalView }
    private var opened = false
    private var appeared = false
    private var resetObserver: NSObjectProtocol?

    init(session: TerminalSession, appearance: LiveAppearance? = nil) {
        self.session = session
        self.appearance = appearance ?? TerminalLook().appearance(pad: UIDevice.current.userInterfaceIdiom == .pad)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(RGBA(liveHex: appearance.theme.card))
        // A kept terminal's view may still be in a controller given back: it is taken on
        // the next turn, never here (`takeLater`).
        if terminalView.superview == nil { take() } else { takeLater() }
        session.apply(appearance)
        // Drops on the iPad (patch 4); the iPhone attaches from the terminal's menu.
        if UIDevice.current.userInterfaceIdiom == .pad { session.takeDrops() }
        resetObserver = NotificationCenter.default.addObserver(
            forName: .terminalViewControlModifierReset, object: terminalView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.session.controlWasReset() }
        }
    }

    /// This controller's, or another's that had it.
    private var hasTerminal: Bool { terminalView.superview === view }

    /// This is made and laid out inside SwiftUI's update. The view of another controller
    /// may hold the keyboard, which UIKit gives back to it when its tab returns: taking
    /// it here would send the keyboard away, and the keyboard's layout update the same
    /// graph again, for good (the main thread's own stack, iOS 27, 29 November).
    private func takeLater() {
        DispatchQueue.main.async { [weak self] in
            // Only a controller on screen: one made and not shown takes nothing from it.
            guard let self, !self.hasTerminal, self.view.window != nil else { return }
            self.take()
            self.view.layoutIfNeeded()
            if self.appeared { self.typeHere() }
        }
    }

    private func take() {
        terminalView.removeFromSuperview()
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            terminalView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            terminalView.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            terminalView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        terminalView.terminalDelegate = self
        view.setNeedsLayout()
    }

    /// The columns and rows SwiftTerm draws now.
    var drawnSize: TerminalDimensions { terminalView.terminalDimensions }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !opened, hasTerminal, terminalView.bounds.width > 0 else { return }
        // SwiftTerm takes its new size in its own layoutSubviews, which UIKit runs
        // after this: until then it still has the 80×25 it was made with, and tmux
        // would draw 80 columns on a phone's 52 (build 6, the person's iPhone).
        terminalView.layoutIfNeeded()
        opened = true
        let size = terminalView.terminalDimensions
        session.mounted(cols: size.cols, rows: size.rows)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Another window may have shown it meanwhile.
        if !hasTerminal { takeLater() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        appeared = true
        if hasTerminal { typeHere() } else { takeLater() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        appeared = false
    }

    private func typeHere() {
        // With `-hardware-keyboard` the screenshot shows the iPad as it is with its
        // keyboard: no software keyboard over the terminal.
        guard !HardwareKeyboard.shared.forced else { return }
        _ = terminalView.becomeFirstResponder()
    }

    deinit {
        if let resetObserver { NotificationCenter.default.removeObserver(resetObserver) }
    }

    override var keyCommands: [UIKeyCommand]? {
        let slots = (1...9).map { number in
            let command = UIKeyCommand(input: "\(number)", modifierFlags: .command, action: #selector(slot(_:)))
            command.wantsPriorityOverSystemBehavior = true
            command.discoverabilityTitle = "Row \(number)"
            return command
        }
        let escape = UIKeyCommand(input: ".", modifierFlags: .command, action: #selector(escape(_:)))
        escape.wantsPriorityOverSystemBehavior = true
        escape.discoverabilityTitle = "Escape"
        let next = UIKeyCommand(input: "j", modifierFlags: .command, action: #selector(nextWaiting(_:)))
        next.wantsPriorityOverSystemBehavior = true
        next.discoverabilityTitle = "Next session that needs you"
        return slots + [escape, next]
    }

    @objc private func slot(_ command: UIKeyCommand) {
        guard let input = command.input, let number = Int(input) else { return }
        onSlot?(number)
    }

    @objc private func nextWaiting(_ command: UIKeyCommand) {
        onNext?()
    }

    @objc private func escape(_ command: UIKeyCommand) {
        session.commandPeriod()
    }

    // MARK: TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        session.typed(Array(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard opened, source.terminalDelegate === self else { return }
        session.viewSized(cols: newCols, rows: newRows)
        session.transport.resize(cols: newCols, rows: newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), url.scheme == "https" else { return }
        UIApplication.shared.open(url)
    }
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {
        if let text = String(data: content, encoding: .utf8) { UIPasteboard.general.string = text }
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// The controller in SwiftUI.
struct TerminalHost: UIViewControllerRepresentable {
    @Environment(LightsStore.self) private var store
    let session: TerminalSession
    let onSlot: (Int) -> Void
    let onNext: () -> Void

    private var appearance: LiveAppearance {
        store.terminalLook.appearance(pad: UIDevice.current.userInterfaceIdiom == .pad)
    }

    func makeUIViewController(context: Context) -> TerminalController {
        let controller = TerminalController(session: session, appearance: appearance)
        controller.onSlot = onSlot
        controller.onNext = onNext
        return controller
    }

    func updateUIViewController(_ controller: TerminalController, context: Context) {
        controller.onSlot = onSlot
        controller.onNext = onNext
        if controller.appearance != appearance { controller.appearance = appearance }
    }
}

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
    @ObservationIgnored var recordsScreen = false {
        didSet { transport.reportsTmuxSize = recordsScreen }
    }
    @ObservationIgnored private var sizeObserver: NSObjectProtocol?
    @ObservationIgnored private var tmuxSizeObserver: NSObjectProtocol?
    private(set) var keyboardShown = true
    @ObservationIgnored private var closedByUs = false
    @ObservationIgnored weak var view: TerminalView?

    init(transport: TerminalTransport) {
        self.transport = transport
        transport.onClose = { [weak self] reason in self?.closedReason = reason ?? "The session ended." }
        transport.onNotice = { [weak self] text in self?.notice = text }
        sizeObserver = NotificationCenter.default.addObserver(forName: .tmuxSizeRule, object: transport, queue: .main) { [weak self] note in
            let text = note.userInfo?["text"] as? String ?? ""
            MainActor.assumeIsolated { self?.sizeNote = text }
        }
        tmuxSizeObserver = NotificationCenter.default.addObserver(forName: .tmuxClientSize, object: transport,
                                                                  queue: .main) { [weak self] note in
            let text = note.userInfo?["text"] as? String ?? ""
            MainActor.assumeIsolated { self?.tmuxSize = text }
        }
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
        // The view's answers to tmux's questions are not the person typing.
        if TerminalReports.isOnlyReports(bytes) { return }
        if controlArmed { controlArmed = false }
        deliver(bytes)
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
        let bracketed = view?.terminalStateSnapshot().bracketedPasteMode ?? true
        deliver(LiveSurfaceText.bytes(text, bracketed: bracketed))
    }

    func controlWasReset() {
        controlArmed = false
    }

    private func deliver(_ bytes: [UInt8]) {
        lastSent = bytes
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
/// container receives them; the terminal view does not translate ⌘.).
final class TerminalController: UIViewController, TerminalViewDelegate {
    let session: TerminalSession
    var onSlot: ((Int) -> Void)?
    /// ⌘J: the next session that needs you.
    var onNext: (() -> Void)?
    private let terminalView = TerminalView(frame: .zero)
    private var opened = false
    private var resetObserver: NSObjectProtocol?

    init(session: TerminalSession) {
        self.session = session
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(LightPalette.terminalBackground)
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            terminalView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            terminalView.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            terminalView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        terminalView.terminalDelegate = self
        // Meta off, as on the Mac (D138): with it on, € @ # break on an Italian keyboard (S-J).
        terminalView.optionAsMetaKey = false
        // The app's key bar replaces SwiftTerm's own accessory.
        terminalView.inputAccessoryView = nil
        terminalView.nativeBackgroundColor = UIColor(LightPalette.terminalBackground)
        terminalView.nativeForegroundColor = UIColor(LightPalette.terminalForeground)
        terminalView.caretColor = UIColor(LightPalette.accent)
        // 13 on a phone: 45 columns on a 6.3-inch screen, the least Claude Code's boxes
        // draw cleanly in; 15 on an iPad, read from further away.
        terminalView.font = UIFont.monospacedSystemFont(ofSize: UIDevice.current.userInterfaceIdiom == .pad ? 15 : 13,
                                                        weight: .regular)
        terminalView.accessibilityIdentifier = "terminal.view"
        session.view = terminalView
        session.transport.onOutput = { [weak self] bytes in
            guard let self else { return }
            self.terminalView.feed(byteArray: bytes[...])
            self.session.screenChanged(String(decoding: self.terminalView.getBufferAsData(kind: .active, encoding: .utf8),
                                              as: UTF8.self))
        }
        resetObserver = NotificationCenter.default.addObserver(
            forName: .terminalViewControlModifierReset, object: terminalView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.session.controlWasReset() }
        }
    }

    /// The columns and rows SwiftTerm draws now.
    var drawnSize: TerminalDimensions { terminalView.terminalDimensions }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !opened, terminalView.bounds.width > 0 else { return }
        // SwiftTerm takes its new size in its own layoutSubviews, which UIKit runs
        // after this: until then it still has the 80×25 it was made with, and tmux
        // would draw 80 columns on a phone's 52 (build 6, Marco's iPhone).
        terminalView.layoutIfNeeded()
        opened = true
        let size = terminalView.terminalDimensions
        session.viewSized(cols: size.cols, rows: size.rows)
        session.transport.open(cols: size.cols, rows: size.rows)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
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
        next.discoverabilityTitle = "Next Session That Needs You"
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
        guard opened else { return }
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
    let session: TerminalSession
    let onSlot: (Int) -> Void
    let onNext: () -> Void

    func makeUIViewController(context: Context) -> TerminalController {
        let controller = TerminalController(session: session)
        controller.onSlot = onSlot
        controller.onNext = onNext
        return controller
    }

    func updateUIViewController(_ controller: TerminalController, context: Context) {
        controller.onSlot = onSlot
        controller.onNext = onNext
    }
}

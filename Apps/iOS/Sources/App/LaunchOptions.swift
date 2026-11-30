import Foundation
import LampBoardCore

/// What the app was launched with: the demo's frozen second, and the switches the
/// UI tests and the screenshots use.
struct LaunchOptions: Equatable, Sendable {
    /// `-demo-frozen-at <seconds>`: the demo stands still there.
    var frozenAt: TimeInterval?
    /// `-ui-testing`: no blinking and no animation, so the tests never wait on them.
    var uiTesting = false
    /// `-reset-state`: forget the saved order, names and machines first.
    var resetState = false
    /// `-show-sent-bytes`: the terminal says what it last sent, for the tests.
    var showSentBytes = false
    /// `-open-url <lampboard://…>`: open there on launch, for screenshots.
    var openURL: URL?
    /// `-demo`: turn the demo on whatever was saved.
    var forceDemo = false
    /// `-no-demo`: turn the demo off, to see the column with nothing paired.
    var forceNoDemo = false
    /// `-hardware-keyboard`: behave as if a keyboard were attached (iPad screenshots).
    var hardwareKeyboard = false
    /// `-demo-look-takes <seconds>`: pull-to-refresh on the demo waits this long, as a
    /// look over ssh does, so the tests see the list while its refresh is out.
    var demoLookTakes: TimeInterval = 0
    /// `-push-relay <http://…>`: a check's own relay instead of the public one.
    /// Debug builds only: a TestFlight build always talks to push.lampboard.site.
    var pushRelay: URL?
    /// `-push-token <hex>`: the APNs token a simulator without APNs would have
    /// had, for a check that delivers with `simctl push`. Simulator only.
    var pushToken: String?
    /// `-found-mac <name>|<host>|<port>|<fp>`: a Mac Bonjour would have found,
    /// for the checks and the screenshots (no browse runs under `-ui-testing`).
    var foundMac: FoundMac?
    /// `-demo-inbox <words>`: how the demo's Inbox behaves, for the tests: `quiet`
    /// (no agent moves), `older` (a lampd of 2.6), `offline`, `unpaired`, `anew` and
    /// `elsewhere` (the question changes, or is answered, under a held answer),
    /// `slow` (the agents take their time), `fails` (the next check says not yet), `cut` (the link goes while an answer leaves),
    /// `still` (a held answer waits for «Send now», however slow the Mac that tests).
    var demoInbox: Set<String> = []
    /// `-demo-project <words>`: the demo has a project's page, and how its team behaves,
    /// for the tests and the pictures: `on`, `empty`, `loading`, `error`, `stale`, `offline`, `many`, `quiet` (a run
    /// silent for 16 minutes), `noend` (it does not stop), `noface` (the face is refused).
    var demoProject: Set<String> = []

    static func parse(_ arguments: [String]) -> LaunchOptions {
        var options = LaunchOptions()
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            let next = index + 1 < arguments.count ? arguments[index + 1] : nil
            switch argument {
            case "-demo-frozen-at":
                if let next, let value = TimeInterval(next), value >= 0 { options.frozenAt = value; index += 1 }
            case "-ui-testing": options.uiTesting = true
            case "-reset-state": options.resetState = true
            case "-show-sent-bytes": options.showSentBytes = true
            case "-demo": options.forceDemo = true
            case "-no-demo": options.forceNoDemo = true
            case "-hardware-keyboard": options.hardwareKeyboard = true
            case "-demo-look-takes":
                if let next, let value = TimeInterval(next), (0...10).contains(value) { options.demoLookTakes = value; index += 1 }
            case "-push-relay":
                #if DEBUG
                if let next, let url = URL(string: next), url.scheme == "http" || url.scheme == "https" { options.pushRelay = url; index += 1 }
                #endif
            case "-push-token":
                #if targetEnvironment(simulator)
                if let next, next.count >= 64, next.count <= 200, next.allSatisfy(\.isHexDigit) { options.pushToken = next.lowercased(); index += 1 }
                #endif
            case "-found-mac":
                if let next {
                    let parts = next.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                    if parts.count == 4, !parts[0].isEmpty, let port = Int(parts[2]), (1...65535).contains(port) {
                        options.foundMac = FoundMac(name: String(parts[0].prefix(60)), fingerprint: MacBonjourTXT.parse(["fp": parts[3]]).fingerprint,
                                                    protocolVersion: 1, host: parts[1].isEmpty ? nil : parts[1], port: port)
                    }
                    index += 1
                }
            case "-demo-inbox":
                if let next { options.demoInbox = Set(next.split(separator: ",").map(String.init)); index += 1 }
            case "-demo-project":
                if let next { options.demoProject = Set(next.split(separator: ",").map(String.init)); index += 1 }
            case "-open-url":
                if let next, let url = URL(string: next), url.scheme == DeepLink.scheme { options.openURL = url; index += 1 }
            default: break
            }
            index += 1
        }
        return options
    }

    static let current = LaunchOptions.parse(ProcessInfo.processInfo.arguments)
}

/// `lampboard://session/<id>` and `lampboard://session/<id>?view=reading|terminal`:
/// the link notifications and widgets will open (W7), handled from the first version;
/// `lampboard://<tab>` opens a tab (`AppTab`).
enum DeepLink {
    static let scheme = "lampboard"

    static func url(for destination: Destination) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "session"
        components.path = "/" + (destination.sessionId ?? "")
        switch destination {
        case .reading: components.queryItems = [URLQueryItem(name: "view", value: "reading")]
        case .terminal, .live: components.queryItems = [URLQueryItem(name: "view", value: "terminal")]
        case .project, .pocket: break
        }
        return components.url ?? URL(string: "\(scheme)://session")!
    }

    /// `lampboard://inbox`, `lampboard://today`, `lampboard://sessions`: a tab of the window.
    static func url(for tab: AppTab) -> URL { URL(string: "\(scheme)://\(tab.rawValue)")! }

    /// `lampboard://inbox/<source>/<item>`: an item of a machine's Inbox.
    static func item(of url: URL) -> String? {
        guard url.scheme == scheme, url.host == AppTab.inbox.rawValue else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2, parts.allSatisfy(V1Validation.isSessionId) else { return nil }
        return parts.joined(separator: "/")
    }

    /// `lampboard://project/<name>`, `lampboard://project/<name>/<role>`,
    /// `lampboard://usage`: a project's page, where there is one.
    static func place(of url: URL) -> PocketPlace? {
        guard url.scheme == scheme else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.allSatisfy(V1Validation.isSessionId) else { return nil }
        switch (url.host, parts.count) {
        case ("usage", 0): return .usage(from: nil)
        case ("project", 1): return .project(parts[0])
        case ("project", 2): return .role(parts[1], in: parts[0])
        default: return nil
        }
    }

    static func tab(of url: URL) -> AppTab? {
        guard url.scheme == scheme, let host = url.host, url.path.isEmpty || url.path == "/" else { return nil }
        return AppTab(rawValue: host)
    }

    static func destination(of url: URL) -> (sessionId: String, view: String?)? {
        guard url.scheme == scheme, url.host == "session" else { return nil }
        let id = url.pathComponents.dropFirst().first ?? ""
        guard !id.isEmpty, id.count <= 128,
              id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }) else { return nil }
        let view = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "view" }?.value
        return (id, view == "reading" || view == "terminal" ? view : nil)
    }
}

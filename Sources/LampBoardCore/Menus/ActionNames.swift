import Foundation

/// One name per action, on every device (D193): the words a menu, a button, a
/// sheet's title and the phone use for the same thing.
///
/// Before this table a project was *attached* in one menu and *kept* in another,
/// a conversation was *ended* under three names, and the phone called the legend
/// something the Mac did not. The words live here; the suites read the surfaces
/// and compare. «…» is part of the name exactly where something more is asked.
public enum ActionName: String, CaseIterable, Sendable {
    // The app
    case openHub = "Open the Hub"
    case newSession = "New session…"
    case newProject = "New project…"
    case attachProject = "Attach a project…"
    case history = "History"
    case legend = "What the lights mean…"
    case capabilities = "What LampBoard can do…"
    case onlyWaiting = "Show only what's waiting"
    case muteForAnHour = "Mute alerts for an hour"
    case away = "I'm away"
    case settings = "Settings…"
    case quit = "Quit LampBoard"
    case openAtLogin = "Open at login"
    case removeSamples = "Remove the samples"
    // What starts
    case keepsRunning = "Start a session that keeps running"
    case endsWhenClosed = "Start a session that ends when closed"
    case fork = "Fork this conversation"
    case inAuto = "In Auto"
    case skippingPermissions = "Skipping permissions"
    case newSessionHere = "New session here…"
    case newInVSCode = "New conversation in VS Code"
    case talkToLampMaster = "Talk to LampMaster"
    case newWithLampMaster = "New conversation with LampMaster…"
    case askLampMasterNow = "Ask LampMaster now"
    // A conversation
    case openInHub = "Open in the Hub"
    case moveHere = "Move to LampBoard…"
    case endSession = "End session…"
    case rename = "Rename…"
    case peek = "Open without marking as read"
    case markUnread = "Mark as unread"
    case moveUp = "Move up"
    case moveDown = "Move down"
    case removeRow = "Remove this row"
    case readLastAnswer = "Read the last answer"
    case sendMessage = "Send a message…"
    case mention = "Mention in…"
    case files = "Files"
    case focus = "Focus on this session"
    // A project
    case resumePast = "Resume a past conversation…"
    case projectPage = "Project page"
    case team = "Team"
    case addTeam = "Add a team…"
    case changeTeam = "Change team…"
    case howTeamWorks = "How the team works"
    case stopTeam = "Stop this team…"
    case resumeTeam = "Resume this team"
    case hide = "Hide"
    /// A hidden project's way back from the zone «Hidden» (the person's decision, 5 December 2026).
    case show = "Show"
    case dontAlert = "Don't alert me"
    case dontBlink = "Don't blink"
    case revealInFinder = "Show in Finder"
    case removeFromProjects = "Remove from Projects…"
    case keepInProjects = "Keep in Projects"
    case quiet = "Quiet"
    case more = "More"

    /// The name as a menu or a button draws it.
    public var label: String { rawValue }

    /// The same name where nothing more is asked any longer: a sheet's title, the
    /// button that does it.
    public var title: String { rawValue.hasSuffix("…") ? String(rawValue.dropLast()) : rawValue }

    // MARK: - Names that hold a word of their own

    /// Where a session LampBoard has no terminal into is shown: «VS Code», «the
    /// Claude app», «its terminal».
    public static func showIn(_ place: String) -> String { "Show in \(place)" }
    public static func open(_ conversation: String) -> String { "Open “\(conversation)”" }
    public static func copy(_ command: String) -> String { "Copy “\(command)”" }
    public static func addRule(_ repository: String) -> String { "Add a project rule for “\(repository)”…" }
    public static func rules(_ count: Int) -> String { "Project rules (\(count))" }
    public static func removeRule(_ text: String) -> String { "Remove: \(text)" }
    public static func startAs(_ account: String) -> String { "As \(account)" }
    public static func resumeAlerts(until time: String) -> String { "Resume alerts (muted until \(time))" }
    public static func showHidden(_ count: Int) -> String {
        count == 1 ? "Show 1 hidden project" : "Show \(count) hidden projects"
    }
    /// One switch, checked while the session runs lower.
    public static func useModel(_ model: String, until time: String?) -> String {
        "Use \(model) until the window resets" + (time.map { " (\($0))" } ?? "")
    }
}

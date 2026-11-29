import AppKit
import LampBoardCore
import SwiftUI

extension Notification.Name {
    /// The menu bar counter was switched: the lamp draws its title again.
    static let menuBarCounterChanged = Notification.Name("com.lampboard.menuBarCounterChanged")
    /// The bar's shortcut from anywhere was chosen: it is registered again (D77).
    static let barShortcutChanged = Notification.Name("com.lampboard.barShortcutChanged")
    /// The live view's look changed: every open live window takes it (D130).
    static let liveAppearanceChanged = Notification.Name("com.lampboard.liveAppearanceChanged")
}

// The sections of the Settings window (U3). Each one draws the settings
// `SettingsCatalog` lists for it, in that order, with the names and lines it
// gives them; what a switch does is the panel's own action wherever it has one.

private func groupTitle(_ id: SettingsCatalog.ID) -> String {
    SettingsCatalog.section(of: id).groups.first { $0.items.contains { $0.id == id } }?.title ?? ""
}

struct GeneralPane: View {
    @ObservedObject var model: SettingsModel
    private let preferences = Preferences()

    var body: some View {
        if let flags = model.flags {
            SettingsGroupBox(title: groupTitle(.showInDock)) {
                SettingToggle(id: .showInDock, isOn: preferences.showsInDock) { value in
                    preferences.showsInDock = value
                    model.showInDock(value)
                }
            }
            SettingsGroupBox(title: groupTitle(.agentLanguage)) {
                SettingRow(id: .agentLanguage) { AgentLanguagePicker(preferences: preferences) { model.refresh() } }
            }
            SettingsGroupBox(title: groupTitle(.launchAtLogin)) {
                if flags.canLaunchAtLogin {
                    SettingToggle(id: .launchAtLogin, isOn: flags.launchesAtLogin) { _ in
                        model.run { $0.toggleLaunchAtLogin() }
                    }
                } else {
                    SettingRow(id: .launchAtLogin) { Text("From the installed app").foregroundStyle(.secondary) }
                }
            }
        }
    }
}

/// The same as this Mac, or a language: side by side while they are few, each as
/// wide as its words.
struct AgentLanguagePicker: View {
    let preferences: Preferences
    let changed: () -> Void

    var body: some View {
        let chosen = preferences.agentLanguage?.value ?? ItemLanguage.system
        let choices = AgentLanguage.choices(preferred: Preferences.macLanguages, chosen: chosen)
        if choices.count <= 3 {
            HStack(spacing: 0) {
                ForEach(Array(choices.enumerated()), id: \.element.value) { index, choice in
                    if index > 0 { Divider().frame(height: 26) }
                    Button { choose(choice.value) } label: {
                        Text(choice.label).font(.system(size: 12)).fixedSize().padding(.horizontal, 9).padding(.vertical, 5)
                            .background(choice.value == chosen ? Color.accentColor.opacity(0.22) : .clear).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(choice.value == chosen ? [.isSelected, .isButton] : .isButton)
                    .accessibilityIdentifier("settings.agentLanguage.\(choice.value)")
                }
            }
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
            .fixedSize()
        } else {
            Picker("", selection: Binding(get: { chosen }, set: choose)) {
                ForEach(choices, id: \.value) { Text($0.label).tag($0.value) }
            }
            .labelsHidden().fixedSize().accessibilityIdentifier("settings.agentLanguage")
        }
    }

    private func choose(_ value: String) {
        preferences.agentLanguage = RowPreferences.Stamped(value, at: Date())
        changed()
    }
}

struct PanelPane: View {
    @ObservedObject var model: SettingsModel
    private let preferences = Preferences()

    var body: some View {
        if let flags = model.flags {
            SettingsGroupBox(title: groupTitle(.home)) {
                SettingRow(id: .home) {
                    Picker("", selection: Binding(get: { flags.home }, set: { wanted in
                        if wanted != flags.home { model.run { $0.toggleHome() } }
                    })) {
                        Text("Its own window").tag(PanelHome.floating)
                        Text("Menu bar").tag(PanelHome.menuBar)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                SettingToggle(id: .keepFloatingLights, isOn: preferences.keepsFloatingLights,
                              enabled: flags.home == .floating && Presence.current == .regular) { value in
                    preferences.keepsFloatingLights = value
                    model.lightsChanged()
                }
                SettingToggle(id: .lampInMenuBar, isOn: flags.showsMenuBarIcon,
                              enabled: flags.home != .menuBar && !Presence.current.needsLamp) { _ in
                    model.run { $0.toggleMenuBarIcon() }
                }
                SettingToggle(id: .menuBarCounter, isOn: preferences.menuBarCounter) { value in
                    preferences.menuBarCounter = value
                    NotificationCenter.default.post(name: .menuBarCounterChanged, object: nil)
                    model.refresh()
                }
            }
            SettingsGroupBox(title: groupTitle(.width)) {
                SettingRow(id: .width) {
                    Picker("", selection: Binding(get: { flags.compact }, set: { wanted in
                        if wanted != flags.compact { model.run { $0.toggleCompact() } }
                    })) {
                        Text("Full").tag(false)
                        Text("Lights only").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                SettingToggle(id: .onlyWaiting, isOn: flags.onlyWaiting) { _ in model.run { $0.toggleOnlyWaiting() } }
                SettingToggle(id: .terminalSessions, isOn: flags.showsTerminalSessions) { _ in
                    model.run { $0.toggleTerminalSessions() }
                }
                SettingRow(id: .hiddenProjects) {
                    Button(flags.hiddenCount == 0 ? "None hidden" : ActionName.showHidden(flags.hiddenCount)) {
                        model.run { $0.showHiddenAgain() }
                    }
                    .disabled(flags.hiddenCount == 0)
                }
            }
        }
    }
}

struct ClicksPane: View {
    @ObservedObject var model: SettingsModel
    private let preferences = Preferences()

    var body: some View {
        if let flags = model.flags {
            SettingsGroupBox(title: "") {
                SettingRow(id: .accessibility) {
                    if VSCodeFocuser.hasAccessibilityPermission {
                        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Grant…") { model.run { $0.requestAccessibility() } }
                    }
                }
                SettingToggle(id: .sessionTab, isOn: flags.opensSessionTab) { _ in model.run { $0.toggleSessionTab() } }
                SettingRow(id: .barShortcut) {
                    Picker("", selection: Binding(get: { preferences.barShortcut }, set: { value in
                        preferences.barShortcut = value
                        NotificationCenter.default.post(name: .barShortcutChanged, object: nil)
                        model.refresh()
                    })) {
                        ForEach(BarShortcut.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            SettingsGroupBox(title: groupTitle(.liveOpensBackground)) {
                SettingToggle(id: .liveOpensBackground, isOn: preferences.liveOpensBackground) { value in
                    preferences.liveOpensBackground = value
                    model.refresh()
                }
                SettingRow(id: .liveTheme) {
                    Picker("", selection: Binding(get: { preferences.liveTheme }, set: { value in
                        preferences.liveTheme = value
                        NotificationCenter.default.post(name: .liveAppearanceChanged, object: nil)
                        model.refresh()
                    })) {
                        ForEach(LiveTheme.presets, id: \.id) { Text($0.name).tag($0.id) }
                        Text("Like my VS Code").tag(LiveTheme.fromVSCodeId)
                        Text("Custom").tag(LiveTheme.customId)
                    }
                    .labelsHidden().fixedSize()
                }
                if preferences.liveTheme == LiveTheme.customId {
                    SettingRow(id: .liveCustomColors) {
                        LiveCustomColors(preferences: preferences) {
                            NotificationCenter.default.post(name: .liveAppearanceChanged, object: nil)
                            model.refresh()
                        }
                    }
                } else {
                    SettingRow(id: .liveCustomColors) {
                        Menu("Start Custom from…") {
                            ForEach(LiveTheme.presets, id: \.id) { preset in
                                Button(preset.name) {
                                    preferences.startCustom(from: preset)
                                    NotificationCenter.default.post(name: .liveAppearanceChanged, object: nil)
                                    model.refresh()
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
                SettingRow(id: .liveFontSize) {
                    Stepper(value: Binding(get: { preferences.liveFontSize }, set: { value in
                        preferences.liveFontSize = value
                        NotificationCenter.default.post(name: .liveAppearanceChanged, object: nil)
                        model.refresh()
                    }), in: LiveTheme.fontSizes, step: 1) {
                        Text("\(Int(preferences.liveFontSize)) pt").monospacedDigit()
                    }
                    .fixedSize()
                }
                SettingRow(id: .liveFontFamily) {
                    Picker("", selection: Binding(get: { preferences.liveFontFamily }, set: { value in
                        preferences.liveFontFamily = value
                        NotificationCenter.default.post(name: .liveAppearanceChanged, object: nil)
                        model.refresh()
                    })) {
                        Text("System").tag("")
                        ForEach(LiveFonts.families(), id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow(id: .liveLetterSpacing) {
                    Stepper(value: Binding(get: { preferences.liveLetterSpacing }, set: { value in
                        preferences.liveLetterSpacing = value
                        NotificationCenter.default.post(name: .liveAppearanceChanged, object: nil)
                        model.refresh()
                    }), in: LiveTheme.letterSpacings, step: 0.05) {
                        Text("\(Int((preferences.liveLetterSpacing * 100).rounded()))%").monospacedDigit()
                    }
                    .fixedSize()
                }
                SettingRow(id: .liveLineSpacing) {
                    Stepper(value: Binding(get: { preferences.liveLineSpacing }, set: { value in
                        preferences.liveLineSpacing = value
                        NotificationCenter.default.post(name: .liveAppearanceChanged, object: nil)
                        model.refresh()
                    }), in: LiveTheme.lineSpacings, step: 0.1) {
                        Text(String(format: "%.1f×", preferences.liveLineSpacing)).monospacedDigit()
                    }
                    .fixedSize()
                }
                SettingRow(id: .liveLook) {
                    Picker("", selection: Binding(get: { preferences.liveLook }, set: { value in
                        // The helper asks again within five seconds and redraws.
                        preferences.liveLook = value
                        model.refresh()
                    })) {
                        ForEach(ModLook.Reach.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }
}

struct AlertsPane: View {
    @ObservedObject var model: SettingsModel
    private let preferences = Preferences()

    var body: some View {
        if let flags = model.flags {
            SettingsGroupBox(title: groupTitle(.notifications)) {
                SettingToggle(id: .notifications, isOn: flags.notificationsEnabled) { _ in
                    model.run { $0.toggleNotifications() }
                }
                SettingToggle(id: .notifyFinished, isOn: preferences.notifyFinished, enabled: flags.notificationsEnabled) {
                    preferences.notifyFinished = $0
                    model.refresh()
                }
                SettingToggle(id: .speak, isOn: preferences.speakWaiting, enabled: flags.notificationsEnabled) {
                    preferences.speakWaiting = $0
                    model.refresh()
                }
            }
            SettingsGroupBox(title: groupTitle(.mute)) {
                SettingRow(id: .mute) {
                    if let until = flags.mutedUntil {
                        Button(ActionName.resumeAlerts(until: until.formatted(date: .omitted, time: .shortened))) {
                            model.run { $0.clearMute() }
                        }
                    } else {
                        Button(ActionName.muteForAnHour.label) { model.run { $0.muteForAnHour() } }
                    }
                }
                SettingToggle(id: .away, isOn: flags.isAway) { _ in model.run { $0.toggleAway() } }
                SilencedProjects(model: model)
            }
            SettingsGroupBox(title: groupTitle(.presence)) {
                SettingToggle(id: .presence, isOn: flags.presenceEnabled) { _ in model.run { $0.togglePresence() } }
            }
        }
    }
}

/// The projects a row's Quiet menu silenced, each with the way back.
private struct SilencedProjects: View {
    @ObservedObject var model: SettingsModel
    private let preferences = Preferences()

    var body: some View {
        let muted = preferences.mutedWorkspaces.sorted()
        let calm = preferences.calmBlinkWorkspaces.sorted()
        SettingRow(id: .silenced) {
            if muted.isEmpty && calm.isEmpty { Text("None").foregroundStyle(.secondary) }
        }
        ForEach(muted, id: \.self) { path in
            line(path, "no alerts", "Alert again") {
                preferences.mutedWorkspaces = preferences.mutedWorkspaces.subtracting([path])
            }
        }
        ForEach(calm, id: \.self) { path in
            line(path, "no blinking", "Blink again") {
                preferences.calmBlinkWorkspaces = preferences.calmBlinkWorkspaces.subtracting([path])
            }
        }
    }

    private func line(_ path: String, _ what: String, _ undo: String, _ action: @escaping () -> Void) -> some View {
        HStack {
            Text((path as NSString).lastPathComponent).font(.callout.weight(.medium))
            Text(what).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button(undo) { action(); model.redraw() }
        }
        .padding(.leading, 12)
    }
}

struct AgentsPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if let flags = model.flags {
            SettingsGroupBox(title: groupTitle(.connection)) {
                SettingRow(id: .connection) {
                    if flags.hooksInstalled {
                        HStack {
                            Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            Button("Disconnect…") { model.run { $0.uninstallHooks() } }
                        }
                    } else {
                        Button(flags.hooksMissingFrom.isEmpty
                               ? "Connect…" : "Connect \(flags.hooksMissingFrom.joined(separator: " and "))…") {
                            model.run { $0.installHooks() }
                        }
                    }
                }
            }
            SettingsGroupBox(title: groupTitle(.helper)) {
                ModSettings()
                SettingToggle(id: .band, isOn: Preferences().bandEnabled) { value in
                    Preferences().bandEnabled = value
                    model.refresh()
                }
            }
        }
    }
}

struct ActingPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if let flags = model.flags {
            SettingsGroupBox(title: groupTitle(.sendMessages), warns: true) {
                SettingToggle(id: .sendMessages, isOn: flags.messageSendingEnabled) { _ in
                    model.run { $0.toggleMessageSending() }
                }
                let permissions = Preferences().permissionsFromPanel
                SettingToggle(id: .answerPrompts, isOn: permissions, enabled: ModSetup.isInstalled || permissions) { value in
                    Preferences().permissionsFromPanel = value
                    model.refresh()
                }
                SettingToggle(id: .safetyCatch, isOn: Preferences().safetyCatch) { value in
                    Preferences().safetyCatch = value
                    model.refresh()
                }
                SettingRow(id: .sessionPermissions) {
                    Picker("", selection: Binding(get: { Preferences().sessionPermissions }, set: { value in
                        Preferences().sessionPermissions = value
                        model.refresh()
                    })) {
                        Text("Ask, as Claude Code does").tag(NewSession.Permissions.ask)
                        Text("Bypass on Shift+Tab").tag(NewSession.Permissions.allowBypass)
                        Text("Bypass: never ask").tag(NewSession.Permissions.bypass)
                    }
                    .labelsHidden().fixedSize()
                }
                AgentCommandsSetting()
            }
        }
    }
}

/// «Your own agents» (r5.3 §21): the commands offered beside the known agents
/// when a session starts on this Mac, one per line, `Name = command`; a line
/// that is not one is said under the box, and left out.
struct AgentCommandsSetting: View {
    @State private var text = Preferences().agentCommandsText

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingRow(id: .agentCommands) { EmptyView() }
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 54)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                .accessibilityIdentifier("settings.agentCommands")
                .onChange(of: text) { _, value in Preferences().agentCommandsText = value }
            let refused = SessionAgent.commands(fromText: text).refused
            if !refused.isEmpty {
                Text("Not an agent, left out: \(refused.joined(separator: "; "))")
                    .font(.callout).foregroundStyle(.orange).lineLimit(2)
            }
        }
    }
}

struct PrivacyPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if let flags = model.flags {
            SettingsGroupBox(title: groupTitle(.usage)) {
                SettingToggle(id: .usage, isOn: flags.usageEnabled) { _ in model.run { $0.toggleUsage() } }
                SettingRow(id: .updates) { Text("Only when you ask").foregroundStyle(.secondary) }
            }
            SettingsGroupBox(title: groupTitle(.searchIndex)) {
                SettingToggle(id: .searchIndex, isOn: Preferences().searchIndexed) { value in
                    Preferences().searchIndexed = value
                    model.refresh()
                }
            }
        }
    }
}

struct AboutPane: View {
    @ObservedObject var model: SettingsModel

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development build"
    }

    var body: some View {
        SettingsGroupBox(title: "") {
            SettingRow(id: .version) {
                HStack {
                    Text(version).foregroundStyle(.secondary)
                    Button("Check for updates…") { model.run { $0.checkForUpdates() } }
                }
            }
            SettingRow(id: .gettingStarted) {
                Button("Open") { WelcomeWindowController.shared.show() }
            }
            SettingRow(id: .capabilities) {
                Button("Open") { CapabilitiesWindowController.shared.show() }
            }
            SettingRow(id: .samples) {
                Button("Start") { model.startSamples() }
            }
            SettingRow(id: .legend) { Button("Open") { model.run { $0.openLegend() } } }
            SettingRow(id: .clearList) { Button("Clear…") { model.run { $0.clearSessions() } } }
        }
    }
}

/// Look › Custom (D148, D167): every colour the terminal draws Claude Code with,
/// each a picker, the sixteen ANSI colours named with what Claude Code paints
/// with them; «Start from» fills them all from a preset, to change from there.
struct LiveCustomColors: View {
    let preferences: Preferences
    let changed: () -> Void

    var body: some View {
        let theme = preferences.liveCustomTheme
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                picker("Background", theme.card) { preferences.liveCustomBackground = $0 }
                picker("Text", theme.text) { preferences.liveCustomText = $0 }
                picker("Cursor", theme.cursor ?? theme.text) { preferences.liveCustomCursor = $0 }
                picker("Selection", theme.selection ?? (theme.isDark ? "#3a3f58" : "#c8d4f0")) { preferences.liveCustomSelection = $0 }
            }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 6) {
                ForEach(0..<16, id: \.self) { index in
                    let role = LiveTheme.ansiRoles[index]
                    HStack(spacing: 6) {
                        ColorPicker("", selection: binding(theme.ansi?[index] ?? "#000000") { hex in
                            var ansi = preferences.liveCustomTheme.ansi ?? LiveTheme.defaultAnsi(dark: theme.isDark)
                            ansi[index] = hex
                            preferences.liveCustomAnsi = ansi
                        }, supportsOpacity: false).labelsHidden()
                        VStack(alignment: .leading, spacing: 0) {
                            Text(role.name).font(.system(size: 11, weight: .medium))
                            Text(role.use).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Text("Claude Code draws only with these sixteen in its «ANSI colors only» themes (/theme in a session); its own themes add colours no terminal can change.")
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Menu("Start from…") {
                    ForEach(LiveTheme.presets, id: \.id) { preset in
                        Button(preset.name) { preferences.startCustom(from: preset); changed() }
                    }
                }
                .fixedSize()
                Button("Reset the sixteen") {
                    preferences.liveCustomAnsi = nil
                    preferences.liveCustomCursor = nil
                    preferences.liveCustomSelection = nil
                    changed()
                }
            }
        }
    }

    private func picker(_ title: String, _ hex: String, set: @escaping (String) -> Void) -> some View {
        ColorPicker(title, selection: binding(hex, set: set), supportsOpacity: false).fixedSize()
    }

    private func binding(_ hex: String, set: @escaping (String) -> Void) -> Binding<Color> {
        Binding(get: { Color(nsColor: NSColor(liveHex: hex)) }, set: { color in
            set(NSColor(color).liveHex)
            changed()
        })
    }
}

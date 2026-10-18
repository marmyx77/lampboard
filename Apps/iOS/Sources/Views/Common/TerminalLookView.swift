import LampBoardCore
import SwiftUI
import UIKit

/// Settings › Terminal (H1.8-1, H1.8-3, H1.8-4): the Mac's looks, Custom with
/// every colour the person's, and the font's size and spacing. A preview in the
/// look chosen, drawn with the same colours the terminal will use.
struct TerminalLookView: View {
    @Environment(LightsStore.self) private var store
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        let look = store.terminalLook
        Form {
            Section {
                TerminalPreview(look: look, pad: pad)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("look.preview")
            }
            Section("Look") {
                Picker("Look", selection: binding(\.themeId)) {
                    ForEach(TerminalLook.themes, id: \.id) { theme in
                        Text(theme.name).tag(theme.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("look.theme")
            }
            if look.themeId == LiveTheme.customId {
                Section {
                    ColorPicker("Background", selection: hex(\.customBackground), supportsOpacity: false)
                    ColorPicker("Text", selection: hex(\.customText), supportsOpacity: false)
                    DisclosureGroup("The sixteen colours") {
                        ForEach(Array(LiveTheme.ansiRoles.enumerated()), id: \.offset) { index, role in
                            ColorPicker(selection: ansi(index), supportsOpacity: false) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(role.name)
                                    Text(role.use).font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        Button("Back to VS Code's sixteen") { update { $0.customAnsi = nil } }
                    }
                } header: {
                    Text("Custom")
                } footer: {
                    Text("Claude Code draws its syntax, diffs and prompts with the sixteen; the looks above keep the terminal's own, the two VS Code looks bring VS Code's.")
                }
            }
            Section {
                Stepper(value: fontSize, in: LiveTheme.fontSizes, step: 1) {
                    LabeledContent("Text size", value: "\(Int(look.fontSize ?? TerminalLook.defaultFontSize(pad: pad))) pt")
                }
                .accessibilityIdentifier("look.fontSize")
                VStack(alignment: .leading) {
                    LabeledContent("Between lines", value: String(format: "%.2f×", look.lineSpacing))
                    Slider(value: binding(\.lineSpacing), in: LiveTheme.lineSpacings, step: 0.05)
                        .accessibilityIdentifier("look.lineSpacing")
                }
                VStack(alignment: .leading) {
                    LabeledContent("Between letters", value: String(format: "%.2f×", look.letterSpacing))
                    Slider(value: binding(\.letterSpacing), in: LiveTheme.letterSpacings, step: 0.01)
                        .accessibilityIdentifier("look.letterSpacing")
                }
            } header: {
                Text("Text")
            } footer: {
                Text("Tighter letters fit more columns on the screen; below 0.85 the wide letters touch.")
            }
            Section {
                Button("Back to Night") { store.setTerminalLook(TerminalLook()) }
                    .accessibilityIdentifier("look.reset")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.window)
        .navigationTitle("Terminal")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func update(_ change: (inout TerminalLook) -> Void) {
        var look = store.terminalLook
        change(&look)
        store.setTerminalLook(look)
    }

    private func binding<Value>(_ path: WritableKeyPath<TerminalLook, Value>) -> Binding<Value> {
        Binding(get: { store.terminalLook[keyPath: path] }, set: { value in update { $0[keyPath: path] = value } })
    }

    private var fontSize: Binding<Double> {
        Binding(get: { store.terminalLook.fontSize ?? TerminalLook.defaultFontSize(pad: pad) },
                set: { value in update { $0.fontSize = LiveTheme.clampedFontSize(value) } })
    }

    private func hex(_ path: WritableKeyPath<TerminalLook, String>) -> Binding<SwiftUI.Color> {
        Binding(get: { SwiftUI.Color(RGBA(liveHex: store.terminalLook[keyPath: path])) },
                set: { color in update { $0[keyPath: path] = Self.hex(of: color) } })
    }

    private func ansi(_ index: Int) -> Binding<SwiftUI.Color> {
        Binding(get: {
            let palette = store.terminalLook.theme.ansi ?? LiveTheme.defaultAnsi(dark: true)
            return SwiftUI.Color(RGBA(liveHex: palette[index]))
        }, set: { color in
            update { look in
                var palette = look.customAnsi ?? look.theme.ansi ?? LiveTheme.defaultAnsi(dark: true)
                palette[index] = Self.hex(of: color)
                look.customAnsi = palette
            }
        })
    }

    /// `#rrggbb` of a colour picked in sRGB.
    static func hex(of color: SwiftUI.Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
    }
}

/// A few lines as Claude Code draws them, in the look's own colours and font.
private struct TerminalPreview: View {
    let look: TerminalLook
    let pad: Bool

    var body: some View {
        let theme = look.theme
        let ansi = theme.ansi ?? LiveTheme.defaultAnsi(dark: theme.isDark)
        let size = look.fontSize ?? TerminalLook.defaultFontSize(pad: pad)
        func colour(_ hex: String) -> SwiftUI.Color { SwiftUI.Color(RGBA(liveHex: hex)) }
        return VStack(alignment: .leading, spacing: (look.lineSpacing - 1) * size) {
            Text("❯ ").foregroundColor(colour(ansi[5])) + Text("fix the retry policy").foregroundColor(colour(theme.text))
            Text("⏺ ").foregroundColor(colour(ansi[2])) + Text("Update(api/retry.ts)").foregroundColor(colour(theme.text))
            Text("  + backoff: 2 ** attempt").foregroundColor(colour(ansi[2]))
            Text("  - backoff: 1000").foregroundColor(colour(ansi[1]))
            Text("  esc to interrupt").foregroundColor(colour(ansi[8]))
        }
        .font(.system(size: size, design: .monospaced))
        .kerning((look.letterSpacing - 1) * size * 0.6)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colour(theme.card))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview of the terminal in \(theme.name)")
    }
}

import GameController
import SwiftUI
import UIKit

/// A session's name in the navigation bar, with its lamp and the line under it
/// (`build.example.com · Opus 64%`): the Hub's header, folded into the bar so the
/// terminal and the reading keep their height for what they show.
struct SessionTitle: View {
    let session: LightSession
    let machine: String

    var body: some View {
        HStack(spacing: 8) {
            LampView(status: session.status, size: 10, calm: true, glowScale: 0.6)
            VStack(alignment: .leading, spacing: 0) {
                Text(session.displayName)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(SessionMeta.line(for: session, machine: machine))
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.displayName), \(session.status.label), \(SessionMeta.line(for: session, machine: machine))")
        .accessibilityIdentifier("session.header")
    }
}

/// Whether a hardware keyboard is in use: then the terminal needs no key bar (Esc,
/// Control, the arrows are on the keys) and shows the shortcuts instead.
///
/// GameController's word alone is not enough: the simulator always reports the
/// Mac's keyboard, and an attached keyboard can sit in a bag. So a software keyboard
/// seen on screen since the last connection means the person types on glass.
@MainActor
@Observable
final class HardwareKeyboard {
    static let shared = HardwareKeyboard()

    /// `-hardware-keyboard`: screenshots of the iPad as it looks with its keyboard.
    let forced = LaunchOptions.current.hardwareKeyboard
    private var connected = GCKeyboard.coalesced != nil
    private var softwareSeen = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    var isAttached: Bool { forced || (connected && !softwareSeen) }

    /// A software keyboard is at least this tall; the bar iPadOS shows over a
    /// hardware keyboard is not.
    static let softwareHeight: CGFloat = 200

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                HardwareKeyboard.shared.connected = true
                HardwareKeyboard.shared.softwareSeen = false
            }
        })
        observers.append(center.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { HardwareKeyboard.shared.connected = GCKeyboard.coalesced != nil }
        })
        observers.append(center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil,
                                            queue: .main) { note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            MainActor.assumeIsolated {
                if frame.height >= HardwareKeyboard.softwareHeight { HardwareKeyboard.shared.softwareSeen = true }
            }
        })
    }
}

/// The Demo badge in a navigation bar, without the glass iOS 26 puts behind bar items.
struct DemoToolbarItem: ToolbarContent {
    var placement: ToolbarItemPlacement = .topBarTrailing

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: placement) { DemoBadge() }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) { DemoBadge() }
        }
    }
}

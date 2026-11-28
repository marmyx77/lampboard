import SwiftUI
import UIKit

/// The colour of one tab's badge. SwiftUI's `badge` has none, and the Inbox's
/// is red only when something is broken, amber otherwise: the tab bar's item is
/// reached from inside the tab, through UIKit, and given it each time it changes.
struct TabBadgeTint: UIViewControllerRepresentable {
    let index: Int
    let color: UIColor
    let textColor: UIColor
    /// Changes with the badge, so the colour is given again after SwiftUI sets it.
    let count: Int

    func makeUIViewController(context: Context) -> Probe { Probe() }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.index = index
        probe.color = color
        probe.textColor = textColor
        probe.apply()
    }

    final class Probe: UIViewController {
        var index = 0
        var color: UIColor = .systemRed
        var textColor: UIColor = .white

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.isHidden = true
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        func apply() {
            // After SwiftUI's own pass over the items, which sets the badge.
            DispatchQueue.main.async { [weak self] in
                guard let self, let items = self.tabBarController?.tabBar.items, items.indices.contains(self.index) else { return }
                let item = items[self.index]
                // Only a change is written: a write makes the bar lay out again,
                // and an unconditional one would answer every pass with another.
                if item.badgeColor != self.color { item.badgeColor = self.color }
                for state in [UIControl.State.normal, .selected]
                where (item.badgeTextAttributes(for: state)?[.foregroundColor] as? UIColor) != self.textColor {
                    item.setBadgeTextAttributes([.foregroundColor: self.textColor], for: state)
                }
            }
        }
    }
}

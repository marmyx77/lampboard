import SwiftUI

/// The Today tab, before its page: what will be here, said calmly. The page
/// itself comes once its mock is approved (the readings of the day, where the
/// person left off); it never rings and never asks — what needs them is the Inbox's.
struct TodayView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Image(systemName: AppTab.today.systemImage)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
                Text("Today")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Text("Your readings for the day and where you left off. Nothing here ever rings.")
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Anything that needs you is in the Inbox.")
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("today.placeholder")
            .padding(.horizontal, 32)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.window.ignoresSafeArea())
            .navigationTitle("Today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.panel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .accessibilityIdentifier("today.screen")
    }
}

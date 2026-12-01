import LampBoardCore
import SwiftUI

// D420: agents put away the person's cards. The person's word on it, who put each away and why,
// and an agent's proposal of several, chosen card by card (approved mock 2: «tidy», «some»).

extension HubInboxFeed {

    /// The policy of the machine that says one, with the roles it may name.
    var tidyPolicy: (host: String, policy: InboxTidy.Policy, roles: [String])? {
        guard let found = machines.sorted(by: { $0.key < $1.key }).first(where: { $0.value.tidy != nil }), let policy = found.value.tidy else { return nil }
        return (found.key, cards.tidySent[found.key] ?? policy, found.value.tidyRoles ?? [])
    }

    /// The person's word, to the machine that keeps it.
    func setTidy(_ policy: InboxTidy.Policy, host: String) {
        guard link.send(MacToNode(tidy: policy, at: Date()), host) else { return tell("Not sent: \(host) is not connected.", bad: true) }
        cards.tidySent[host] = policy
        objectWillChange.send()
    }

    /// The person's choice on a proposal: the cards it puts away are those ticked, the rest left out.
    func tidy(_ card: RequestCard, putAway: Set<String>, of offered: [String]) {
        let left = offered.filter { !putAway.contains($0) }
        let response: Engine.JSON = .object(["optionId": .string(InboxTidy.archiveOption),
                                             "inputs": .object([InboxTidy.leftOut: .string(left.joined(separator: ","))])])
        say(card.row, .respond, "Put away \(putAway.count)", response: response)
    }

    /// What the card starts with, or what the person ticked since.
    func tidyTicked(_ card: RequestCard, _ effect: DecisionEffect) -> Set<String> {
        cards.tidyChosen[card.row.id] ?? Set(effect.cards.filter(\.ticked).map(\.item))
    }

    func tidyTick(_ item: String, on card: RequestCard, _ effect: DecisionEffect) {
        var next = tidyTicked(card, effect)
        if next.contains(item) { next.remove(item) } else { next.insert(item) }
        cards.tidyChosen[card.row.id] = next
        // The card is drawn from the feed: it is told, as the desk alone tells no page of it.
        objectWillChange.send()
    }

    /// A test's press on the proposal shown: a card ticked or not, «Put away», «None of them».
    func tidyTest(_ wish: [String: Any]) -> Bool {
        guard let card, let effect = HubTidyCard.effect(card) else { return wish["tidyTick"] == nil && wish["tidyGo"] == nil && wish["tidyNone"] == nil }
        if let item = wish["tidyTick"] as? String { tidyTick(item, on: card, effect) }
        if wish["tidyGo"] as? Bool == true { tidy(card, putAway: tidyTicked(card, effect), of: effect.cards.map(\.item)) }
        if wish["tidyNone"] as? Bool == true { tidyNone(card) }
        return true
    }

    func tidyNone(_ card: RequestCard) {
        say(card.row, .respond, "None of them", response: .object(["optionId": .string(InboxTidy.keepOption)]))
    }
}

/// The head of Archived: whether agents may put things away, and which.
struct HubTidyPolicy: View {
    @ObservedObject var feed: HubInboxFeed

    var body: some View {
        if let said = feed.tidyPolicy {
            let host = said.host, policy = said.policy, roles = said.roles
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text("Agents may put things away").words(12.5, .semibold).foregroundStyle(HubPalette.ink)
                    Spacer(minLength: 8)
                    MockFlow(spacing: 4) {
                        mode("Any agent", .open, policy, host)
                        mode("Some", .allowlist, policy, host)
                        mode("Never", .disabled, policy, host)
                    }
                }
                if policy.mode == .allowlist {
                    MockFlow(spacing: 5) {
                        ForEach(roles, id: \.self) { role in
                            let on = policy.allowed.contains(role)
                            Button(role) {
                                let next = on ? policy.allowed.filter { $0 != role } : policy.allowed + [role]
                                feed.setTidy(InboxTidy.Policy(mode: .allowlist, allowed: next), host: host)
                            }
                            .buttonStyle(InboxButtonStyle.filter(on: on)).accessibilityIdentifier("hub.inbox.tidy.role.\(role)")
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                Text(policy.words).words(12).foregroundStyle(HubPalette.muted).accessibilityIdentifier("hub.inbox.tidy.words")
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .inboxBox(HubPalette.panel, HubPalette.line2, radius: 10)
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 2, trailing: 16))
        }
    }

    private func mode(_ title: String, _ mode: InboxTidy.Mode, _ policy: InboxTidy.Policy, _ host: String) -> some View {
        Button(title) { feed.setTidy(InboxTidy.Policy(mode: mode, allowed: policy.allowed), host: host) }
            .buttonStyle(InboxButtonStyle.filter(on: policy.mode == mode)).accessibilityIdentifier("hub.inbox.tidy.\(mode.rawValue)")
            .accessibilityAddTraits(policy.mode == mode ? .isSelected : [])
    }
}

/// Under a card put away by an agent, or on its proposal: who, and why.
struct HubTidyWho: View {
    let facts: ItemFacts?

    var body: some View {
        if let line = Self.line(facts) {
            Text(line).words(12.5).foregroundStyle(HubPalette.inkSoft).padding(.top, 10).accessibilityIdentifier("hub.inbox.archived.by")
        }
    }

    static func line(_ facts: ItemFacts?) -> String? {
        guard let facts, let by = facts.archivedBy, let why = facts.archivedWhy else { return nil }
        if let how = facts.archivedHow, how.hasPrefix(ItemArchive.proposal) {
            return "Put away by you, on \(how.dropFirst(ItemArchive.proposal.count))'s proposal: \(why)"
        }
        let who = by.hasPrefix(ItemActor.agentPrefix) ? String(by.dropFirst(ItemActor.agentPrefix.count)) : by
        return "Put away by \(who)" + (facts.archivedRun.map { " (run \($0))" } ?? "") + ": \(why). It comes back by itself when it changes."
    }
}

/// An agent's proposal to put cards away: each with why, ticked or not, and all of them as
/// they were or none (mock 2 «tidy»).
struct HubTidyCard: View {
    @ObservedObject var feed: HubInboxFeed
    let card: RequestCard
    let effect: DecisionEffect

    /// The archive effect of a pending proposal, when the card is one.
    static func effect(_ card: RequestCard) -> DecisionEffect? {
        guard card.isPending, case .decision(let decision) = card.body else { return nil }
        return decision.effects.first { $0.kind == .archive }
    }

    var body: some View {
        let on = feed.tidyTicked(card, effect)
        let moved = card.movedItems.filter { id in effect.cards.contains { $0.item == id } }
        VStack(alignment: .leading, spacing: 10) {
            if !moved.isEmpty {
                CardNoteBox(note: CardNote(.warn, .know, "\(moved.count == 1 ? "One" : "\(moved.count)") of the \(effect.cards.count) changed since",
                                           "Nothing will be put away: it is proposed again on how they are now.")) { EmptyView() }
                    .accessibilityIdentifier("hub.card.tidy.moved")
            }
            VStack(spacing: 0) {
                ForEach(effect.cards, id: \.item) { one in
                    // Its reason under it, as mock 2 draws it.
                    CardPickRow(id: "tidy.\(one.item)", title: card.title(one.item), detail: one.ticked ? one.reason : one.reason + " · left out before, so it starts unticked",
                                on: on.contains(one.item)) { feed.tidyTick(one.item, on: card, effect) }
                }
            }
            .padding(4)
            .inboxBox(HubPalette.panel, HubPalette.line2, radius: 10)
            HStack(spacing: 8) {
                Button("Put away \(on.count)") { feed.tidy(card, putAway: on, of: effect.cards.map(\.item)) }
                    .buttonStyle(CardButtonStyle(kind: .primary)).disabled(on.isEmpty || !moved.isEmpty || !card.isOpen)
                    .accessibilityIdentifier("hub.card.tidy.go")
                Button("None of them") { feed.tidyNone(card) }
                    .buttonStyle(CardButtonStyle()).disabled(!card.isOpen).accessibilityIdentifier("hub.card.tidy.none")
            }
        }
        .padding(.top, 8)
    }
}

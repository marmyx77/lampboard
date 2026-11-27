import Foundation

/// Invented conversations for the reading view. Nothing here belongs to anybody.
enum DemoTranscripts {

    static func messages(for sessionId: String, lastMessage: String?) -> [TranscriptMessage] {
        var lines: [(TranscriptMessage.Role, String)]
        switch sessionId {
        case "demo-docs-0001":
            lines = [
                (.user, "Build the docs site and check every link."),
                (.assistant, "I'll start with a clean build so stale pages don't hide broken links."),
                (.tool, "Bash: npm ci"),
                (.assistant, "Dependencies installed. Building now."),
                (.tool, "Bash: npm run build"),
                (.assistant, "The build warns about two pages with the same slug: `guide/setup` and `guide/set-up`."),
                (.user, "Keep `guide/setup` and redirect the other one."),
                (.tool, "Edit: docs/redirects.json"),
                (.assistant, "Added a redirect from `/guide/set-up` to `/guide/setup`."),
                (.tool, "Bash: npm run build"),
                (.assistant, "No more duplicate slugs. Checking links next."),
                (.tool, "Bash: npx linkcheck build/"),
                (.assistant, "Three external links answered slowly but all resolved."),
                (.user, "Anything else before I publish?"),
                (.assistant, """
                    The docs build is ready: 42 pages, no broken links.

                    **What changed**
                    - one redirect, `/guide/set-up` → `/guide/setup`
                    - the sidebar now lists *Migration* under **Guides**

                    Run `npm run deploy` when you want it live.
                    """),
            ]
        case "demo-evtz-0010":
            lines = [
                (.user, "Events created in Lisbon show up an hour late in Rome. Find out why."),
                (.assistant, "The calendar stores local times without a zone, so the viewer's offset is applied twice."),
                (.tool, "Edit: src/zones.ts"),
                (.assistant, "I changed the model to store UTC and convert only when drawing."),
                (.tool, "Bash: npm test -- zones"),
                (.assistant, "Fixed the off-by-one-hour bug: events are stored in UTC and shown in the viewer's zone. Two tests added."),
                (.user, "Does the daylight saving change still work?"),
                (.assistant, "Yes: the new tests cover the last Sunday of March and of October, in both zones."),
            ]
        case "demo-api-00002":
            lines = [
                (.user, "Add a retry policy to the client and publish a new version."),
                (.assistant, "Three attempts, backing off from 200 ms, only on 502, 503 and timeouts."),
                (.tool, "Edit: src/retry.ts"),
                (.tool, "Bash: npm test"),
                (.assistant, "All 118 tests pass. I need your permission to run `npm publish`."),
            ]
        case "demo-mobile-04":
            lines = [
                (.user, "Make the booking screen show the next free slot first."),
                (.tool, "Edit: BookingView.swift"),
                (.assistant, "The request limit was reached before the turn finished. Nothing was lost: ask again when it resets."),
            ]
        default:
            lines = [(.assistant, lastMessage ?? "Nothing to read in this conversation yet.")]
        }
        if let lastMessage, let index = lines.lastIndex(where: { $0.0 == .assistant }), lines[index].1 != lastMessage,
           sessionId != "demo-docs-0001" {
            lines.append((.assistant, lastMessage))
        }
        return lines.enumerated().map { TranscriptMessage(id: $0.offset, role: $0.element.0, text: $0.element.1, at: nil) }
    }

    /// The last `count` messages, and how many were left out.
    static func slice(_ messages: [TranscriptMessage], last count: Int) -> TranscriptSlice {
        let kept = Array(messages.suffix(max(0, count)))
        return TranscriptSlice(messages: kept, omitted: messages.count - kept.count)
    }
}

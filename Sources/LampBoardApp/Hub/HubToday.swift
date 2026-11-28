import AppKit
import Combine
import Foundation
import LampBoardCore
import SwiftUI

/// The Today page in the Hub (D4): a row under the Inbox in the column, and a
/// page at the centre. It never rings and never asks; what needs the person is
/// in the Inbox. The page itself is the Core's `Today`, computed again when the
/// readings, the Inbox or the sessions change, and once a minute.
@MainActor
final class HubTodayFeed: ObservableObject {
    @Published private(set) var today: Today
    /// The lines opened by a touch, by their words.
    @Published var expanded: Set<String> = []
    private var watch: AnyCancellable?

    init(todays: AnyPublisher<[String: TodayJSON.Payload], Never>,
         inbox: AnyPublisher<RegistroInboxJSON.Payload?, Never>,
         sessions: AnyPublisher<[Today.Session], Never>) {
        today = Self.page(readings: nil, inbox: nil, sessions: [])
        let minute = Timer.publish(every: 60, on: .main, in: .common).autoconnect().map { _ in () }
            .prepend(()).eraseToAnyPublisher()
        watch = todays.map(TodayJSON.merge)
            .combineLatest(inbox, sessions.throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true), minute)
            .receive(on: RunLoop.main)
            .sink { [weak self] readings, inbox, sessions, _ in
                let next = Self.page(readings: readings, inbox: inbox, sessions: sessions)
                if next != self?.today { self?.today = next }
            }
    }

    static func page(readings: TodayJSON.Payload?, inbox: RegistroInboxJSON.Payload?, sessions: [Today.Session]) -> Today {
        Today(.init(now: Date(), timeZone: .current, readings: readings?.readings ?? [], inbox: inbox, sessions: sessions))
    }

    /// The Mac's own readings folder, `~/.local/state/lampboard-readings` under
    /// LampBoard's home (a fake one in the tests), read once a minute as the
    /// machine «mac»; beside the nodes' `lampd`.
    static func withLocal(_ fleet: AnyPublisher<[String: TodayJSON.Payload], Never>) -> AnyPublisher<[String: TodayJSON.Payload], Never> {
        let folder = AppConfig.homeDirectory.appendingPathComponent(TodayReadings.defaultFolder).path
        let local = Timer.publish(every: 60, on: .main, in: .common).autoconnect().map { _ in () }.prepend(())
            .map { _ -> TodayJSON.Payload in
                let now = Date()
                return TodayJSON.payload(TodayReadings.read(folder: folder, at: now, timeZone: .current), at: now, timeZone: .current)
            }
        return fleet.combineLatest(local).map { nodes, mine in
            mine.readings.isEmpty ? nodes : nodes.merging(["mac": mine]) { node, _ in node }
        }.eraseToAnyPublisher()
    }

    static func sessions(_ store: StateStore) -> AnyPublisher<[Today.Session], Never> {
        store.$state.map { state in
            state.ordered.map { session in
                Today.Session(id: session.id, name: session.displayName, status: session.status.rawValue,
                              lastWords: session.lastMessage, at: session.updatedAt)
            }
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    func toggle(_ key: String) {
        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
    }
}

/// The row under the Inbox: «Today», a grey number that is not a badge, and
/// what the page holds in a few words.
struct HubTodayRow: View {
    @ObservedObject var feed: HubTodayFeed
    let selected: Bool
    let open: () -> Void

    var body: some View {
        let today = feed.today
        Button(action: open) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "sun.max").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HubPalette.accent).padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("Today").font(.system(size: 13, weight: .semibold)).foregroundStyle(HubPalette.ink)
                        Spacer(minLength: 4)
                        if today.count > 0 {
                            // Grey and outlined: something to read, never something to do.
                            Text("\(today.count)").font(.system(size: 10, weight: .medium)).monospacedDigit()
                                .foregroundStyle(HubPalette.muted)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .overlay(Capsule().stroke(HubPalette.muted.opacity(0.45), lineWidth: 1))
                        }
                    }
                    Text(today.columnLine).font(.system(size: 11)).foregroundStyle(HubPalette.muted)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? HubPalette.accentSoft : .clear))
            .overlay(alignment: .leading) {
                if selected { Rectangle().fill(HubPalette.accent).frame(width: 3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.today")
        .accessibilityLabel("Today, \(today.columnLine)")
    }
}

/// The page at the centre, as the mock draws it: the date, one line, the
/// weather, then only the sections that hold something.
struct HubTodayView: View {
    @ObservedObject var feed: HubTodayFeed
    /// A session of «Where you left off», opened in the Hub.
    let openSession: (String) -> Void

    var body: some View {
        let today = feed.today
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                Text(today.date.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(0.7)
                    .foregroundStyle(HubPalette.faint)
                Text(today.headline).font(.system(size: 22, weight: .semibold)).foregroundStyle(HubPalette.ink)
                    .padding(.top, 4).padding(.bottom, 2).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("hub.today.headline")
                if let weather = today.weather { weatherLine(weather) }
                if !today.toRead.isEmpty || today.listen != nil {
                    section("To read", source: today.toReadSource) {
                        if !today.toRead.isEmpty {
                            lines { ForEach(Array(today.toRead.enumerated()), id: \.offset) { index, line in
                                readLine(line, key: "read.\(index)", first: index == 0)
                            } }
                        }
                        actions(today)
                    }
                }
                if !today.sinceYesterday.isEmpty {
                    section("Since yesterday", source: "from your agents") {
                        lines { ForEach(Array(today.sinceYesterday.enumerated()), id: \.offset) { index, line in
                            readLine(line, key: "since.\(index)", first: index == 0)
                        } }
                    }
                }
                if !today.leftOff.isEmpty {
                    section("Where you left off", source: "from your sessions") {
                        lines { ForEach(Array(today.leftOff.enumerated()), id: \.offset) { index, left in
                            leftOffLine(left, first: index == 0)
                        } }
                    }
                }
                Text(Today.footer).font(.system(size: 11.5)).foregroundStyle(HubPalette.faint)
                    .frame(maxWidth: 470, alignment: .leading).padding(.top, 22)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 36)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(HubPalette.window)
        .accessibilityIdentifier("hub.today.page")
    }

    private func weatherLine(_ weather: Today.Line) -> some View {
        let (lead, rest) = HubTodayText.weatherParts(weather.text)
        return HStack(spacing: 8) {
            Image(systemName: "cloud").font(.system(size: 12)).foregroundStyle(HubPalette.inkSoft)
            (Text(lead).fontWeight(.semibold).foregroundColor(HubPalette.ink) + Text(rest).foregroundColor(HubPalette.inkSoft))
                .font(.system(size: 13)).lineLimit(1)
        }
        .padding(.top, 6)
    }

    private func section<Content: View>(_ title: String, source: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6)
                Spacer(minLength: 8)
                Text(source).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(HubPalette.faint)
            content()
        }
        .padding(.top, 22)
    }

    private func lines<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(HubPalette.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func divider(_ first: Bool) -> some View {
        Rectangle().fill(first ? .clear : HubPalette.hairline).frame(height: 1)
    }

    /// One line; its detail only once touched.
    private func readLine(_ line: Today.Line, key: String, first: Bool) -> some View {
        let open = feed.expanded.contains(key)
        return VStack(spacing: 0) {
            divider(first)
            Button { if line.more != nil { feed.toggle(key) } } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(line.text).font(.system(size: 13)).foregroundStyle(HubPalette.ink)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if let meta = line.meta {
                            Text(meta).font(.system(size: 11.5)).foregroundStyle(HubPalette.faint).lineLimit(1)
                        }
                    }
                    if open, let more = line.more {
                        Text(more).font(.system(size: 12.5)).foregroundStyle(HubPalette.inkSoft)
                            .frame(maxWidth: 470, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func actions(_ today: Today) -> some View {
        let digest = today.digestLink.flatMap(URL.init(string:))
        let listen = today.listen?.link.flatMap(URL.init(string:))
        if digest != nil || listen != nil {
            HStack(spacing: 8) {
                if let digest {
                    Button { NSWorkspace.shared.open(digest) } label: { Label("Open the digest", systemImage: "doc.text") }
                        .buttonStyle(HubButtonStyle(kind: .plain))
                }
                if let listen, let label = today.listen?.text {
                    Button { NSWorkspace.shared.open(listen) } label: { Label(label, systemImage: "play") }
                        .buttonStyle(HubButtonStyle(kind: .plain))
                }
            }
            .padding(.top, 2)
        }
    }

    private func leftOffLine(_ left: Today.LeftOff, first: Bool) -> some View {
        VStack(spacing: 0) {
            divider(first)
            Button { openSession(left.id) } label: {
                HStack(alignment: .top, spacing: 9) {
                    HubTodayText.lamp(left.status).frame(width: 12, height: 12).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(left.name).font(.system(size: 12.8, weight: .semibold)).foregroundStyle(HubPalette.ink)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(left.time).font(.system(size: 11)).monospacedDigit().foregroundStyle(HubPalette.faint)
                        }
                        Text(left.words).font(.system(size: 12)).foregroundStyle(HubPalette.muted).lineLimit(2)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// What the page draws, worked out without SwiftUI.
enum HubTodayText {

    /// «8°» and « rain from 15:00»: the first word in bold when it is a
    /// temperature, as the mock draws it.
    static func weatherParts(_ text: String) -> (String, String) {
        guard let space = text.firstIndex(of: " "), text[..<space].contains("°") else { return ("", text) }
        return (String(text[..<space]), String(text[space...]))
    }

    /// The session's lamp, as the column draws it: a ring at rest, a dot otherwise.
    @ViewBuilder static func lamp(_ status: String) -> some View {
        let known = SessionStatus(rawValue: status) ?? .idle
        if known == .idle {
            Circle().stroke(StatusPalette.color(for: .idle), lineWidth: 2).padding(1)
        } else {
            Circle().fill(StatusPalette.color(for: known))
        }
    }
}

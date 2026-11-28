import LampBoardCore
import SwiftUI

/// The Today tab (D4), as the mock's phone draws it: the date, the weather,
/// then only the sections that hold something — To read, Since yesterday,
/// Where you left off. It never rings and never asks: what needs the person is
/// the Inbox's. The page is the Core's `Today`, the same as the Mac's.
struct TodayView: View {
    @Environment(LightsStore.self) private var store
    @State private var expanded: Set<String> = []

    var body: some View {
        let today = store.todayPage(at: store.clock())
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(today.date.uppercased())
                        .font(.system(.caption, design: .rounded).weight(.semibold)).tracking(0.6)
                        .foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("today.date")
                    if let weather = today.weather {
                        Label(weather.text, systemImage: "cloud")
                            .font(.system(.subheadline, design: .rounded))
                            .foregroundStyle(Theme.ink)
                            .padding(.top, 6)
                            .accessibilityIdentifier("today.weather")
                    }
                    if !today.toRead.isEmpty || today.listen != nil {
                        section("To read", source: today.toReadSource, id: "today.toread") {
                            if !today.toRead.isEmpty {
                                box { ForEach(Array(today.toRead.enumerated()), id: \.offset) { index, line in
                                    readLine(line, key: "read.\(index)", first: index == 0)
                                } }
                            }
                            links(today)
                        }
                    }
                    if !today.sinceYesterday.isEmpty {
                        section("Since yesterday", source: "from your agents", id: "today.since") {
                            box { ForEach(Array(today.sinceYesterday.enumerated()), id: \.offset) { index, line in
                                readLine(line, key: "since.\(index)", first: index == 0)
                            } }
                        }
                    }
                    if !today.leftOff.isEmpty {
                        section("Where you left off", source: "from your sessions", id: "today.leftoff") {
                            box { ForEach(Array(today.leftOff.enumerated()), id: \.offset) { index, left in
                                leftOffLine(left, first: index == 0)
                            } }
                        }
                    }
                    if today.toRead.isEmpty, today.listen == nil, today.sinceYesterday.isEmpty, today.leftOff.isEmpty,
                       store.todayLoadedOnce {
                        // Nothing drawn is nothing claimed: said once, in the page's own calm words.
                        Text(Today.footer).font(.system(.footnote, design: .rounded)).foregroundStyle(Theme.muted)
                            .padding(.top, 18).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("today.quiet")
                    }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.window)
            .navigationTitle("Today")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Theme.panel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .refreshable { await reload() }
            .task { await reload() }
        }
        .accessibilityIdentifier("today.screen")
    }

    private func reload() async {
        await store.loadToday()
        await store.loadInbox()
    }

    private func section<Content: View>(_ title: String, source: String, id: String,
                                        @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.uppercased()).tracking(0.6)
                Spacer(minLength: 8)
                Text(source)
            }
            .font(.system(.caption, design: .rounded).weight(.semibold))
            .foregroundStyle(Theme.muted)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(id)
            content()
        }
        .padding(.top, 18)
    }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func readLine(_ line: Today.Line, key: String, first: Bool) -> some View {
        let open = expanded.contains(key)
        return VStack(spacing: 0) {
            if !first { Rectangle().fill(Theme.line).frame(height: 1) }
            Button {
                guard line.more != nil else { return }
                if open { expanded.remove(key) } else { expanded.insert(key) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(line.text).font(.system(.subheadline, design: .rounded)).foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        if let meta = line.meta {
                            Text(meta).font(.system(.caption, design: .rounded)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                    if open, let more = line.more {
                        Text(more).font(.system(.footnote, design: .rounded)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: RowMetrics.minimumTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.line.\(key)")
        }
    }

    @ViewBuilder private func links(_ today: Today) -> some View {
        let digest = today.digestLink.flatMap(URL.init(string:))
        let listen = today.listen?.link.flatMap(URL.init(string:))
        if digest != nil || listen != nil {
            HStack(spacing: 8) {
                if let digest {
                    Link(destination: digest) { Label("Open the digest", systemImage: "doc.text") }
                        .accessibilityIdentifier("today.digest")
                }
                if let listen, let label = today.listen?.text {
                    Link(destination: listen) { Label(label, systemImage: "play") }
                        .accessibilityIdentifier("today.listen")
                }
            }
            .font(.system(.footnote, design: .rounded))
            .buttonStyle(.bordered)
            .tint(Theme.accent)
            .padding(.top, 2)
        }
    }

    private func leftOffLine(_ left: Today.LeftOff, first: Bool) -> some View {
        VStack(spacing: 0) {
            if !first { Rectangle().fill(Theme.line).frame(height: 1) }
            HStack(alignment: .top, spacing: 10) {
                LampView(status: SessionStatus(rawValue: left.status) ?? .idle, size: 11, calm: true)
                    .padding(.top, 3)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(left.name).font(.system(.subheadline, design: .rounded).weight(.semibold))
                            .foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(left.time).font(.system(.caption, design: .rounded)).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    Text(left.words).font(.system(.footnote, design: .rounded)).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("today.left.\(left.id)")
        }
    }
}

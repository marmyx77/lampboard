import ActivityKit
import LampBoardCore
import SwiftUI
import WidgetKit

/// The widgets extension: the traffic light on the Home and Lock Screens, and
/// the Live Activity (Q3: the traffic light always in sight).
@main
struct LampWidgets: WidgetBundle {
    var body: some Widget {
        LampLightsWidget()
        LampLiveActivity()
    }
}

// MARK: - Colours (the panel's, dark only: D43)

enum LampColor {
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.0)
    static let red = Color(red: 1.0, green: 0.27, blue: 0.23)
    static let green = Color(red: 0.2, green: 0.84, blue: 0.29)
    static let yellow = Color(red: 1.0, green: 0.84, blue: 0.04)
    static let grey = Color(white: 0.45)
    static let background = Color(red: 0.08, green: 0.08, blue: 0.09)
}

/// The counts as four lamps with their numbers; grey when the counts are stale.
struct LampsRow: View {
    let lights: LightCounts
    let stale: Bool

    var body: some View {
        HStack(spacing: 10) {
            lamp(lights.counts.waiting, LampColor.amber, "waiting")
            lamp(lights.counts.failed, LampColor.red, "stopped")
            lamp(lights.counts.ready, LampColor.green, "done")
            lamp(lights.counts.working, LampColor.yellow, "working")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stale ? "Not updated recently. " + lights.sentence : lights.sentence)
    }

    private func lamp(_ count: Int, _ color: Color, _ word: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(stale ? LampColor.grey : (count > 0 ? color : color.opacity(0.25))).frame(width: 10, height: 10)
            Text("\(count)").font(.system(.subheadline, design: .rounded).monospacedDigit().weight(.semibold))
        }
    }
}

/// «updated at HH:MM» (§2.11, point 3).
struct UpdatedLine: View {
    let at: Date?
    var body: some View {
        if let at {
            Text("updated at \(at.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundStyle(.secondary)
        } else {
            Text("no machine yet").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - The widget

struct LightsEntry: TimelineEntry {
    let date: Date
    let lights: LightCounts
}

struct LightsProvider: TimelineProvider {
    func placeholder(in context: Context) -> LightsEntry { LightsEntry(date: Date(), lights: .empty) }

    func getSnapshot(in context: Context, completion: @escaping (LightsEntry) -> Void) {
        completion(LightsEntry(date: Date(), lights: LightCounts.current(vault: .shared(), now: Date())))
    }

    /// The vault as it is, again in a quarter of an hour: a background push or
    /// the app asks for a reload sooner when counts change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<LightsEntry>) -> Void) {
        let now = Date()
        let entry = LightsEntry(date: now, lights: LightCounts.current(vault: .shared(), now: now))
        completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

struct LampLightsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "lampboard.lights", provider: LightsProvider()) { entry in
            let stale = entry.lights.at.map { entry.date.timeIntervalSince($0) > 20 * 60 } ?? true
            VStack(alignment: .leading, spacing: 6) {
                Text("LampBoard").font(.caption.weight(.semibold))
                LampsRow(lights: entry.lights, stale: stale)
                UpdatedLine(at: entry.lights.at)
            }
            .containerBackground(LampColor.background, for: .widget)
            .widgetURL(URL(string: "lampboard://lights"))
        }
        .configurationDisplayName("Traffic light")
        .description("Your sessions by colour, on every paired machine.")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}

// MARK: - The Live Activity

struct LampLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LampActivityAttributes.self) { context in
            let lights = LightCounts.of(context.state, vault: .shared(), now: Date())
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.isStale ? "LampBoard · not updated" : "LampBoard").font(.caption.weight(.semibold))
                    UpdatedLine(at: lights.at)
                }
                Spacer()
                LampsRow(lights: lights, stale: context.isStale)
            }
            .padding()
            .activityBackgroundTint(LampColor.background)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let lights = LightCounts.of(context.state, vault: .shared(), now: Date())
            let tint = context.isStale ? LampColor.grey : (lights.counts.waiting > 0 ? LampColor.amber : (lights.counts.failed > 0 ? LampColor.red : LampColor.green))
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text("LampBoard").font(.caption.weight(.semibold)) }
                DynamicIslandExpandedRegion(.trailing) { UpdatedLine(at: lights.at) }
                DynamicIslandExpandedRegion(.bottom) { LampsRow(lights: lights, stale: context.isStale) }
            } compactLeading: {
                Circle().fill(tint).frame(width: 10, height: 10)
            } compactTrailing: {
                Text("\(lights.counts.waiting)").monospacedDigit().foregroundStyle(tint)
            } minimal: {
                Circle().fill(tint).frame(width: 10, height: 10)
            }
            .widgetURL(URL(string: "lampboard://lights"))
        }
    }
}

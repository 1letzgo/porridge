import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Controls (Control Center, Lock Screen, Action button)

struct NewNoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "de.letzgo.porridge.control.newNote") {
            ControlWidgetButton(action: NewNoteIntent()) {
                Label("New Note", systemImage: "square.and.pencil")
            }
        }
        .displayName("New Note")
        .description("Opens Porridge with a new note.")
    }
}

struct StartMeetingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "de.letzgo.porridge.control.startMeeting") {
            ControlWidgetButton(action: StartMeetingIntent()) {
                Label("Start Meeting", systemImage: "mic.fill")
            }
        }
        .displayName("Start Meeting")
        .description("Opens Porridge and starts recording a meeting.")
    }
}

// MARK: - Home Screen widget

/// Nothing changes over time: one entry for good.
struct QuickActionsProvider: TimelineProvider {
    struct Entry: TimelineEntry {
        let date: Date
    }

    func placeholder(in context: Context) -> Entry { Entry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now)], policy: .never))
    }
}

/// Two big buttons: record a meeting, write a note.
struct QuickActionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "de.letzgo.porridge.widget.quickActions", provider: QuickActionsProvider()) { _ in
            QuickActionsView()
        }
        .configurationDisplayName("Meeting & Note")
        .description("Start a meeting or write a new note.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct QuickActionsView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let layout = family == .systemMedium ? AnyLayout(HStackLayout(spacing: Space.m)) : AnyLayout(VStackLayout(spacing: Space.s))
        layout {
            ActionTile(intent: StartMeetingIntent(), title: String(localized: "Meeting"), systemImage: "mic.fill", tint: .widgetMeeting, foreground: .white)
            ActionTile(intent: NewNoteIntent(), title: String(localized: "Note"), systemImage: "square.and.pencil", tint: .widgetNote, foreground: .widgetMeeting)
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }
}

private struct ActionTile<Intent: AppIntent>: View {
    let intent: Intent
    let title: String
    let systemImage: String
    let tint: Color
    let foreground: Color
    /// Tinted and clear Home Screens take the color away: the tile stays a tile, the system tints its symbol.
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var isFullColor: Bool { renderingMode == .fullColor }

    var body: some View {
        Button(intent: intent) {
            HStack(spacing: Space.s) {
                Image(systemName: systemImage)
                    .font(.headline.weight(.bold))
                    .widgetAccentable()
                Text(title)
                    .font(.callout.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isFullColor ? foreground : Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isFullColor ? tint : Color.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private extension Color {
    /// The colors of meetings and notes in the app.
    static let widgetMeeting = Color(red: 0x1F / 255, green: 0x36 / 255, blue: 0x67 / 255)
    static let widgetNote = Color(red: 0x24 / 255, green: 0xB4 / 255, blue: 0xE9 / 255)
}

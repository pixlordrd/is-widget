import AppIntents
import SwiftUI
import WidgetKit
import IDINCore

/// Home Screen widget: start a recent task or finish the running one without
/// opening the app.
///
/// The buttons are `LiveActivityIntent`s, so they run inside the app's process; the
/// app then publishes a fresh `WidgetSnapshot` and the widget redraws from it.
struct IDINHomeWidget: Widget {
    static let kind = "IDINHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: HomeWidgetProvider()) { entry in
            HomeWidgetView(snapshot: entry.snapshot)
                .containerBackground(for: .widget) {
                    Color(uiColor: .systemBackground)
                }
        }
        .configurationDisplayName(Text(Brand.name))
        .description(Text("Start or finish a task without opening the app.", bundle: .main))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Timeline

struct HomeWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

/// One entry at a time: the elapsed time draws itself, and the app reloads the
/// timeline whenever the running task changes. The periodic refresh is only there to
/// pick up what happened on the Mac while the app was asleep.
struct HomeWidgetProvider: TimelineProvider {
    private static let sample = WidgetSnapshot(
        running: nil,
        recentTitles: ["Design review", "Email", "Planning", "Reading"]
    )

    func placeholder(in context: Context) -> HomeWidgetEntry {
        HomeWidgetEntry(date: .now, snapshot: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeWidgetEntry) -> Void) {
        let snapshot = context.isPreview ? Self.sample : WidgetSnapshot.load().correctedFromCloud()
        completion(HomeWidgetEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeWidgetEntry>) -> Void) {
        let entry = HomeWidgetEntry(date: .now, snapshot: WidgetSnapshot.load().correctedFromCloud())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

// MARK: - Views

private struct HomeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot

    var body: some View {
        Group {
            if let running = snapshot.running {
                RunningView(running: running, isWide: family == .systemMedium)
            } else if snapshot.recentTitles.isEmpty {
                EmptyStateView()
            } else if family == .systemMedium {
                RecentGridView(titles: snapshot.recentTitles)
            } else {
                RestartView(title: snapshot.recentTitles[0])
            }
        }
        // Anywhere that isn't a button opens the app, which is where a new task is typed.
        .widgetURL(URL(string: snapshot.running == nil ? "idin://new" : "idin://running"))
    }
}

private struct WidgetHeader: View {
    var isRunning = false

    var body: some View {
        Label {
            Text(Brand.name).fontWeight(.bold)
        } icon: {
            Image(systemName: isRunning ? "record.circle" : "circle")
        }
        .font(.caption)
        .foregroundStyle(isRunning ? Color.red : Color.secondary)
    }
}

/// Solid, filled action button — green to start, red to finish, as in the app.
private struct SolidLabel: View {
    let title: Text
    let systemImage: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
            title.lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background(color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct RunningView: View {
    let running: WidgetSnapshot.Running
    let isWide: Bool

    private var timer: some View {
        Text(timerInterval: running.startTime...Date.distantFuture, countsDown: false)
            .font(.system(isWide ? .title : .title2, design: .monospaced, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.red)
            .minimumScaleFactor(0.6)
            .lineLimit(1)
    }

    private var finishButton: some View {
        Button(intent: FinishTaskIntent()) {
            SolidLabel(title: Text("Done", bundle: .main), systemImage: "stop.fill", color: .red)
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        if isWide {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    WidgetHeader(isRunning: true)
                    Text(running.text)
                        .font(.headline)
                        .lineLimit(2)
                    timer
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                finishButton.frame(width: 110)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                WidgetHeader(isRunning: true)
                Text(running.text)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                timer
                Spacer(minLength: 0)
                finishButton
            }
        }
    }
}

/// Small widget, idle: the last task with a one-tap restart.
private struct RestartView: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetHeader()
            Text("Start again", bundle: .main)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            Spacer(minLength: 0)
            Button(intent: StartTaskIntent(taskTitle: title)) {
                SolidLabel(title: Text("Start", bundle: .main), systemImage: "play.fill", color: .green)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Medium widget, idle: the two most recent tasks as one-tap starts, and a full-width
/// button underneath that opens the app to type a new one.
private struct RecentGridView: View {
    let titles: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Brand.name)
                    .font(.subheadline.weight(.bold))
                Text("Recent tasks", bundle: .main)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            HStack(spacing: 8) {
                ForEach(Array(titles.prefix(2)), id: \.self) { title in
                    Button(intent: StartTaskIntent(taskTitle: title)) {
                        RecentTile(title: title)
                    }
                    .buttonStyle(.plain)
                }
            }

            Link(destination: URL(string: "idin://new")!) {
                SolidLabel(
                    title: Text("Start a new task", bundle: .main),
                    systemImage: "plus",
                    color: .green
                )
            }
        }
    }
}

private struct RecentTile: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color.green, in: Circle())

            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }
}

private struct EmptyStateView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader()
            Spacer(minLength: 0)
            Text("Open IDIN to start your first task.", bundle: .main)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

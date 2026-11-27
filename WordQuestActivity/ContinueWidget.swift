import SwiftUI
import WidgetKit

/// Home Screen and Lock Screen widget: jump straight back into the level you
/// were on. Reads the snapshot the app writes to the shared App Group; the
/// app reloads the timeline whenever that changes, so no polling.
struct ContinueEntry: TimelineEntry {
    let date: Date
    let snapshot: ContinueSnapshot?
}

struct ContinueProvider: TimelineProvider {
    static let sample = ContinueSnapshot(
        mode: "wordSearch", themeId: "animals", themeName: "Animals", themeIcon: "pawprint.fill",
        colorPrimary: "#F4A261", colorSecondary: "#E76F51", nextLevel: 12, totalStars: 31, levelsCompleted: 11)

    func placeholder(in context: Context) -> ContinueEntry { ContinueEntry(date: .now, snapshot: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (ContinueEntry) -> Void) {
        completion(ContinueEntry(date: .now, snapshot: ContinueSnapshot.load() ?? (context.isPreview ? Self.sample : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ContinueEntry>) -> Void) {
        completion(Timeline(entries: [ContinueEntry(date: .now, snapshot: ContinueSnapshot.load())], policy: .never))
    }
}

struct ContinueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WordQuestContinue", provider: ContinueProvider()) { entry in
            ContinueWidgetView(entry: entry)
        }
        .configurationDisplayName("Continue Playing")
        .description("Pick up the level you were on in one tap.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

/// App-icon purple/pink, used before anything has been played.
private let startGradient = LinearGradient(colors: [Color(hex: "#7209B7"), Color(hex: "#EF476F")],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)

struct ContinueWidgetView: View {
    @Environment(\.widgetFamily) private var environmentFamily
    let entry: ContinueEntry
    /// Debug renders only; widgets always use the environment's family.
    var familyOverride: WidgetFamily?
    private var family: WidgetFamily { familyOverride ?? environmentFamily }

    var body: some View {
        content
            .widgetURL(entry.snapshot?.url ?? DeepLinkURL.play(mode: "wordSearch"))
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemMedium: medium
        default: small
        }
    }

    private var gradient: LinearGradient {
        guard let s = entry.snapshot else { return startGradient }
        return LinearGradient(colors: [Color(hex: s.colorPrimary), Color(hex: s.colorSecondary)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: Home Screen

    private var small: some View {
        resume
            .foregroundStyle(.white)
            .containerBackground(for: .widget) { gradient }
    }

    private var resume: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: entry.snapshot?.themeIcon ?? "sparkles")
                    .font(.title2.weight(.semibold))
                Spacer()
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .opacity(0.9)
            }
            Spacer(minLength: 0)
            if let s = entry.snapshot {
                Text("Continue")
                    .font(.caption2.weight(.bold))
                    .textCase(.uppercase)
                    .opacity(0.8)
                Text(s.themeName)
                    .font(.system(.headline, design: .rounded, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("\(s.modeName) · Level \(s.nextLevel)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .opacity(0.9)
            } else {
                Text("WordQuest")
                    .font(.system(.headline, design: .rounded, weight: .heavy))
                Text("Start your first level")
                    .font(.caption.weight(.semibold))
                    .opacity(0.9)
            }
        }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            resume
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 8) {
                if let s = entry.snapshot {
                    HStack(spacing: 10) {
                        stat("\(s.totalStars)", "star.fill", "Stars")
                        stat("\(s.levelsCompleted)", "checkmark.seal.fill", "Levels")
                    }
                }
                HStack(spacing: 8) {
                    modeLink("Search", "square.grid.3x3.fill", DeepLinkURL.play(mode: "wordSearch"))
                    modeLink("Trivia", "questionmark.circle.fill", DeepLinkURL.play(mode: "trivia"))
                    modeLink("Party", "person.2.fill", DeepLinkURL.multiplayer)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .containerBackground(for: .widget) { gradient }
    }

    private func stat(_ value: String, _ icon: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Label(value, systemImage: icon)
                .font(.system(.subheadline, design: .rounded, weight: .heavy))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .textCase(.uppercase)
                .opacity(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
    }

    private func modeLink(_ title: String, _ icon: String, _ url: URL) -> some View {
        Link(destination: url) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.callout.weight(.semibold))
                Text(title).font(.system(size: 9, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: Lock Screen

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: entry.snapshot?.modeIcon ?? "sparkles")
                    .font(.caption.weight(.bold))
                Text(entry.snapshot.map { "\($0.nextLevel)" } ?? "Play")
                    .font(.system(.headline, design: .rounded, weight: .heavy))
                    .minimumScaleFactor(0.6)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label("WordQuest", systemImage: entry.snapshot?.themeIcon ?? "sparkles")
                .font(.caption.weight(.bold))
            if let s = entry.snapshot {
                Text(s.themeName)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .lineLimit(1)
                Text("\(s.modeName) · Level \(s.nextLevel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Start your first level")
                    .font(.system(.body, design: .rounded, weight: .semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
    }

    private var inline: some View {
        Label(entry.snapshot.map { "\($0.themeName) · Level \($0.nextLevel)" } ?? "Play WordQuest",
              systemImage: entry.snapshot?.modeIcon ?? "sparkles")
            .containerBackground(for: .widget) { Color.clear }
    }
}

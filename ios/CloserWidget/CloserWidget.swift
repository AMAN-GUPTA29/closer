// Keeploom home-screen widget (iOS 17+, WidgetKit + App Intents).
//
// Each widget instance is configured with one group through "Edit Widget";
// instances are independent. Data is written by the Flutter app (home_widget)
// into the shared App Group "group.com.keeploom.app":
//   closer.groups          JSON [{id, name, type}]            – group picker
//   closer.signedIn        "true" | "false"
//   closer.group.<id>      JSON {id, name, type, subtitle, updatedAt, imagePath}
// The widget never touches the network.

import AppIntents
import SwiftUI
import WidgetKit

private let appGroup = "group.com.keeploom.app"

struct GroupIndexItem: Decodable {
    let id: String
    let name: String
    let type: String
}

struct GroupSnapshot: Decodable {
    let id: String
    let name: String
    let type: String
    let subtitle: String
    let imagePath: String?
}

enum SharedStore {
    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func groups() -> [GroupIndexItem] {
        guard let raw = defaults?.string(forKey: "closer.groups"),
              let data = raw.data(using: .utf8),
              let items = try? JSONDecoder().decode([GroupIndexItem].self, from: data)
        else { return [] }
        return items
    }

    static func snapshot(_ id: String) -> GroupSnapshot? {
        guard let raw = defaults?.string(forKey: "closer.group.\(id)"),
              let data = raw.data(using: .utf8)
        else { return nil }
        return try? JSONDecoder().decode(GroupSnapshot.self, from: data)
    }

    static var signedIn: Bool { defaults?.string(forKey: "closer.signedIn") == "true" }
}

// MARK: - Configuration (per widget instance)

struct GroupEntity: AppEntity {
    let id: String
    let name: String

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Group")
    static var defaultQuery = GroupQuery()

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct GroupQuery: EntityQuery {
    func entities(for identifiers: [GroupEntity.ID]) async throws -> [GroupEntity] {
        SharedStore.groups().filter { identifiers.contains($0.id) }.map { GroupEntity(id: $0.id, name: $0.name) }
    }

    func suggestedEntities() async throws -> [GroupEntity] {
        SharedStore.groups().map { GroupEntity(id: $0.id, name: $0.name) }
    }
}

struct SelectGroupIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Choose a group"
    static var description = IntentDescription("Each widget shows one of your Keeploom groups.")

    @Parameter(title: "Group")
    var group: GroupEntity?
}

// MARK: - Timeline

enum WidgetState {
    case signedOut
    case unconfigured
    case unavailable
    case group(GroupSnapshot, UIImage?)
}

struct CloserEntry: TimelineEntry {
    let date: Date
    let state: WidgetState
}

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CloserEntry {
        CloserEntry(date: .now, state: .group(
            GroupSnapshot(id: "preview", name: "My Love", type: "couple", subtitle: "182 days", imagePath: nil),
            nil
        ))
    }

    func snapshot(for configuration: SelectGroupIntent, in context: Context) async -> CloserEntry {
        context.isPreview ? placeholder(in: context) : entry(for: configuration)
    }

    func timeline(for configuration: SelectGroupIntent, in context: Context) async -> Timeline<CloserEntry> {
        // No polling: the app asks WidgetKit to reload when something changes.
        Timeline(entries: [entry(for: configuration)], policy: .never)
    }

    private func entry(for configuration: SelectGroupIntent) -> CloserEntry {
        guard SharedStore.signedIn else { return CloserEntry(date: .now, state: .signedOut) }
        // With only one group there is nothing to choose: show it.
        let onlyGroup = SharedStore.groups().count == 1 ? SharedStore.groups().first?.id : nil
        guard let id = configuration.group?.id ?? onlyGroup else {
            return CloserEntry(date: .now, state: .unconfigured)
        }
        // Missing snapshot = access revoked or group deleted: show nothing private.
        guard let snap = SharedStore.snapshot(id) else { return CloserEntry(date: .now, state: .unavailable) }
        let image = snap.imagePath.flatMap { UIImage(contentsOfFile: $0) }
        return CloserEntry(date: .now, state: .group(snap, image))
    }
}

// MARK: - View

struct CloserWidgetView: View {
    let entry: CloserEntry

    private let coral = Color(red: 0.96, green: 0.46, blue: 0.48) // Keeploom coral #F5767A

    var body: some View {
        switch entry.state {
        case .signedOut:
            message("Sign in to Keeploom to see your groups")
        case .unconfigured:
            message("Touch and hold, then Edit Widget to choose a group")
        case .unavailable:
            message("This group is no longer available")
        case let .group(snap, image):
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snap.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                        Text(snap.subtitle).font(.caption).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if snap.type == "couple" {
                        Image(systemName: "heart.fill").foregroundStyle(coral).accessibilityHidden(true)
                    }
                }
                .padding(12)
            }
            .containerBackground(for: .widget) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    sunset
                }
            }
            .widgetURL(URL(string: "com.keeploom.app://group/\(snap.id)"))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(snap.name), \(snap.subtitle)")
        }
    }

    private var sunset: some View {
        LinearGradient(
            colors: [Color(red: 0.43, green: 0.36, blue: 0.60), Color(red: 0.91, green: 0.53, blue: 0.60), Color(red: 0.24, green: 0.23, blue: 0.40)],
            startPoint: .top, endPoint: .bottom
        )
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding()
            .containerBackground(for: .widget) { sunset }
    }
}

struct CloserWidget: Widget {
    let kind = "CloserWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectGroupIntent.self, provider: Provider()) { entry in
            CloserWidgetView(entry: entry)
        }
        .configurationDisplayName("Keeploom")
        .description("The latest photo from one of your groups.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Love note (lock screen)
//
// The partner's latest love note on the lock screen. The app writes it into
// the App Group when a note arrives (push or opening the app):
//   closer.lovenote   JSON {groupId, from, text, at}

struct LoveNoteSnapshot: Decodable {
    let groupId: String
    let from: String
    let text: String
}

struct LoveNoteEntry: TimelineEntry {
    let date: Date
    let note: LoveNoteSnapshot?
    let signedIn: Bool
}

struct LoveNoteProvider: TimelineProvider {
    func placeholder(in context: Context) -> LoveNoteEntry {
        LoveNoteEntry(date: .now, note: LoveNoteSnapshot(groupId: "preview", from: "Emma", text: "Thinking of you"), signedIn: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (LoveNoteEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LoveNoteEntry>) -> Void) {
        // No polling: the app reloads this widget when a note arrives.
        completion(Timeline(entries: [current()], policy: .never))
    }

    private func current() -> LoveNoteEntry {
        let raw = SharedStore.defaults?.string(forKey: "closer.lovenote")
        let note = raw?.data(using: .utf8).flatMap { try? JSONDecoder().decode(LoveNoteSnapshot.self, from: $0) }
        return LoveNoteEntry(date: .now, note: SharedStore.signedIn ? note : nil, signedIn: SharedStore.signedIn)
    }
}

struct LoveNoteWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LoveNoteEntry

    var body: some View {
        content
            .containerBackground(for: .widget) { Color.clear }
            .widgetURL(entry.note.flatMap { URL(string: "com.keeploom.app://group/\($0.groupId)") })
    }

    @ViewBuilder
    private var content: some View {
        if let note = entry.note {
            switch family {
            case .accessoryInline:
                Text("\(Image(systemName: "heart.fill")) \(note.from): \(note.text)")
            default:
                VStack(alignment: .leading, spacing: 1) {
                    Label(note.from, systemImage: "heart.fill")
                        .font(.caption2.weight(.semibold))
                        .widgetAccentable()
                    Text(note.text)
                        .font(.footnote)
                        .lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Love note from \(note.from): \(note.text)")
            }
        } else {
            switch family {
            case .accessoryInline:
                Text("\(Image(systemName: "heart")) No love note yet")
            default:
                Label(entry.signedIn ? "No love note yet" : "Sign in to Keeploom", systemImage: "heart")
                    .font(.footnote)
            }
        }
    }
}

struct LoveNoteWidget: Widget {
    let kind = "LoveNoteWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LoveNoteProvider()) { entry in
            LoveNoteWidgetView(entry: entry)
        }
        .configurationDisplayName("Love note")
        .description("Your partner\u{2019}s latest note, on your lock screen.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline])
    }
}

@main
struct KeeploomWidgets: WidgetBundle {
    var body: some Widget {
        CloserWidget()
        LoveNoteWidget()
    }
}

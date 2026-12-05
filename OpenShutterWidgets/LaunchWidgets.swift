import SwiftUI
import WidgetKit

// Lock Screen widgets. Each is a shortcut into the app, so a tap opens the route's link (ShutterRoute.url) and the
// app's onOpenURL takes it from there.

private let lockScreenFamilies: [WidgetFamily] = [.accessoryCircular, .accessoryRectangular, .accessoryInline]

struct CameraLaunchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ca.katsuma.openshutter.widget.camera", provider: LaunchProvider()) { _ in
            LaunchWidgetView(route: .camera)
        }
        .configurationDisplayName("Camera")
        .description("Opens the camera.")
        .supportedFamilies(lockScreenFamilies)
    }
}

struct NightLaunchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ca.katsuma.openshutter.widget.night", provider: LaunchProvider()) { _ in
            LaunchWidgetView(route: .night)
        }
        .configurationDisplayName("Night")
        .description("Opens the camera in Night.")
        .supportedFamilies(lockScreenFamilies)
    }
}

// MARK: - Timeline

/// Nothing on these widgets changes, so one entry serves until the widget is removed.
struct LaunchEntry: TimelineEntry {
    let date: Date
}

struct LaunchProvider: TimelineProvider {
    func placeholder(in context: Context) -> LaunchEntry {
        LaunchEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (LaunchEntry) -> Void) {
        completion(LaunchEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<LaunchEntry>) -> Void) {
        completion(Timeline(entries: [LaunchEntry(date: .now)], policy: .never))
    }
}

// MARK: - Faces

struct LaunchWidgetView: View {
    let route: ShutterRoute
    @Environment(\.widgetFamily) private var family

    var body: some View {
        face
            .widgetURL(route.url)
            // The Lock Screen draws its own material behind accessory widgets. Without a container background
            // iOS 17 and later show a placeholder in place of the widget.
            .containerBackground(for: .widget) { Color.clear }
    }

    @ViewBuilder
    private var face: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                glyph(size: 26)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenName)
        case .accessoryRectangular:
            HStack(spacing: 8) {
                glyph(size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Open Shutter")
                        .font(.headline)
                        .widgetAccentable()
                    secondLine
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Combined, VoiceOver would read the symbol's name before the two lines.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenName)
        default:
            // The inline size, the only other one these widgets offer. It shares a line with the date, so a long
            // name gives way to a short one.
            ViewThatFits {
                Label { inlineName } icon: { Image(systemName: route.symbol) }
                Label { secondLine } icon: { Image(systemName: route.symbol) }
            }
        }
    }

    private func glyph(size: CGFloat) -> some View {
        Image(systemName: route.symbol)
            .font(.system(size: size, weight: .light))
            .widgetAccentable()
    }

    private var secondLine: Text {
        switch route {
        case .camera: Text("Camera")
        case .night: Text("Night")
        }
    }

    private var inlineName: Text {
        switch route {
        case .camera: Text("Open Shutter")
        case .night: Text("Open Shutter Night")
        }
    }

    private var spokenName: Text {
        switch route {
        case .camera: Text("Open Shutter")
        case .night: Text("Open Shutter, Night")
        }
    }
}

extension ShutterRoute {
    /// The glyph on the widgets and controls: the app's aperture, or the moon NIGHT uses in Settings.
    var symbol: String {
        switch self {
        case .camera: "camera.aperture"
        case .night: "moon.stars"
        }
    }
}

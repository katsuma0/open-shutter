import AppIntents
import Foundation

// This file is built into both the app and the widget extension (see the project's exceptions for the
// OpenShutterWidgets folder). The controls' intent has to exist in the app too, so the system can perform it there
// once it has opened the app, and the route it carries reaches the camera without an App Group.

/// Where a Lock Screen widget or a control opens the app.
enum ShutterRoute: String, AppEnum {
    case camera
    case night

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mode"
    static let caseDisplayRepresentations: [ShutterRoute: DisplayRepresentation] = [
        .camera: "Camera",
        .night: "Night",
    ]

    static let scheme = "openshutter"

    /// The link a Lock Screen widget opens: openshutter://camera or openshutter://night. The app declares the
    /// scheme in its Info.plist.
    var url: URL {
        // Both parts are fixed and valid, so this can't fail.
        URL(string: "\(Self.scheme)://\(rawValue)")!
    }

    /// The route a link names, or nil for any other link.
    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let host = url.host()?.lowercased(),
              let route = ShutterRoute(rawValue: host) else { return nil }
        self = route
    }
}

// MARK: - Handing a route to the app

extension ShutterRoute {
    /// The app sets this at launch. The widget extension never does: it only links to the app.
    @MainActor static var handler: (@MainActor (ShutterRoute) -> Void)? = nil {
        didSet {
            // A control's intent can be performed before the app has set its handler.
            guard let handler, let route = waiting else { return }
            waiting = nil
            handler(route)
        }
    }

    @MainActor private static var waiting: ShutterRoute? = nil

    @MainActor static func open(_ route: ShutterRoute) {
        if let handler {
            handler(route)
        } else {
            waiting = route
        }
    }
}

// MARK: - The controls' intent

/// What a control runs. An OpenIntent opens the app before it is performed, and because this type is also in the
/// app, the system performs it there, where the handler is.
struct OpenShutterIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Shutter"

    @Parameter(title: "Mode")
    var target: ShutterRoute

    init() {}

    init(target: ShutterRoute) {
        self.target = target
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        ShutterRoute.open(target)
        return .result()
    }
}

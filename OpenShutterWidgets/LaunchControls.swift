import SwiftUI
import WidgetKit

// Controls for Control Center, the Lock Screen's two buttons and the Action button. A control runs an intent, and
// OpenURLIntent only opens universal links, which need a website, not openshutter:// links. So each runs
// OpenShutterIntent, which opens the app and hands it the route.

struct CameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ca.katsuma.openshutter.control.camera") {
            ControlWidgetButton(action: OpenShutterIntent(target: .camera)) {
                Label("Open Shutter", systemImage: ShutterRoute.camera.symbol)
            }
        }
        .displayName("Camera")
        .description("Opens the camera.")
    }
}

struct NightControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ca.katsuma.openshutter.control.night") {
            ControlWidgetButton(action: OpenShutterIntent(target: .night)) {
                Label("Night", systemImage: ShutterRoute.night.symbol)
            }
        }
        .displayName("Night")
        .description("Opens the camera in Night.")
    }
}

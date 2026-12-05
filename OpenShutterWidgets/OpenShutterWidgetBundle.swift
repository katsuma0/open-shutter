import SwiftUI
import WidgetKit

@main
struct OpenShutterWidgetBundle: WidgetBundle {
    var body: some Widget {
        CameraLaunchWidget()
        NightLaunchWidget()
        CameraControl()
        NightControl()
    }
}

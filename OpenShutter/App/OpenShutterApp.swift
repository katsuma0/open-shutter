import SwiftUI
import CameraCore

@main
struct OpenShutterApp: App {
    @State private var model: CameraModel

    init() {
        // The model copies the look settings out as it loads them, so the hook comes first: the first frame then
        // already has the person's accent. The model leaves the views' types alone and calls through this.
        CameraModel.onLookChange = { appearance, accessibility in
            AppearanceStore.shared.update(appearance: appearance, accessibility: accessibility)
        }
        let model = CameraModel(backend: OpenShutterApp.makeBackend())
        _model = State(initialValue: model)
        // A Lock Screen widget or a control opened the app, so the camera comes to the front. The gallery closes too,
        // unless its editor holds an edit that closing would lose, and a timer sheet with a draft stays the same way.
        // A NIGHT already up keeps its long exposure scene.
        ShutterRoute.handler = { route in
            model.isSettingsPresented = false
            model.isDrawerOpen = false
            CameraPanels.shared.close()
            model.frontRequests &+= 1
            if !model.library.editorHoldsEdit { model.isReviewPresented = false }
            if route == .night { model.openNightFromShortcut() }
        }
    }

    var body: some Scene {
        WindowGroup {
            CameraScreen(model: model)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    if let route = ShutterRoute(url: url) { ShutterRoute.open(route) }
                }
        }
    }

    /// The Simulator has no camera, so it gets the synthetic one. Launch with "-simulatedCamera" to try
    /// the synthetic camera on a phone too.
    @MainActor
    static func makeBackend() -> CameraBackend {
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        // The fake camera is a development aid; a store build always uses the real one.
        #if DEBUG
        let forced = ProcessInfo.processInfo.arguments.contains("-simulatedCamera")
        #else
        let forced = false
        #endif
        // No device lookup here: it wakes the camera server on the main thread before the first frame, and
        // CameraService already reports a missing camera from its own queue.
        if isSimulator || forced {
            return SimulatedCamera()
        }
        return CameraService()
    }
}

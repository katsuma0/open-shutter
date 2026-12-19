import Foundation
import QuartzCore
import CameraCore

/// The camera as the model sees it. CameraService drives real hardware through AVFoundation;
/// SimulatedCamera renders a synthetic scene so the whole app runs in the iOS Simulator.
///
/// Every method is called on the main actor and returns quickly. Implementations do their
/// AVFoundation work on their own serial queue and report back through `delegate` on the main actor.
@MainActor
protocol CameraBackend: AnyObject {
    var delegate: CameraBackendDelegate? { get set }
    var isSimulated: Bool { get }

    /// Physical cameras, back cameras first, ordered by focal length. Valid after `start`.
    var lenses: [LensInfo] { get }
    /// Lens picker buttons for the back cameras plus the front camera, ascending display zoom.
    var lensPresets: [LensPreset] { get }
    var activeLensID: String? { get }

    func authorizationStatus() -> CameraAuthorization
    func requestAuthorization() async -> CameraAuthorization

    /// Configures the session for `settings` (mode, lens, zoom) and starts it.
    func start(settings: CameraSettings) async
    func stop()

    /// The layer that shows the live image. The UI adds it to its view hierarchy once and keeps it sized
    /// to the preview view. Real backend: an AVCaptureVideoPreviewLayer with .resizeAspect gravity.
    func makePreviewLayer() -> CALayer
    /// Converts a point in the preview layer's coordinates to a device point of interest (0...1).
    func devicePoint(fromLayerPoint point: CGPoint) -> CGPoint?
    /// Inverse of devicePoint(fromLayerPoint:), for drawing the focus reticle where the device is focusing.
    func layerPoint(fromDevicePoint point: CGPoint) -> CGPoint?

    /// Switches lens if needed, then sets the zoom factor. Rebuilds capabilities and re-applies the last
    /// exposure, focus, white balance and device options requests.
    func select(_ preset: LensPreset) async
    /// All lenses. On: in photo mode, on a phone whose capabilities list `allLenses`, the camera moves to Apple's
    /// combined camera, which takes a photo with every back lens on each press, and the preview frames like the main
    /// camera. Off: back to `lens`, at its zoom, like a lens change. `lens` is the lens the app is on, the one
    /// `activeLensID` names while the combined camera runs. Returns whether the camera now runs as asked; it can't when
    /// the combined camera can't deliver a photo from each lens here. Meanwhile `select` of a back lens only moves the
    /// preview to that lens's framing, and makes it the lens to go back to.
    func setAllLenses(_ on: Bool, lens: LensPreset) async -> Bool
    /// Zooms the active lens to a device zoom factor, clamped to capabilities.zoomRange. A positive `rampRate`
    /// (doublings per second, as AVCaptureDevice ramps) glides there; nil sets the factor at once.
    func setZoomFactor(_ factor: Double, rampRate: Double?)
    /// The focus magnifier: enlarges the middle of the frame `power` times with the lens's own zoom, for checking
    /// focus, without changing the zoom photos are taken at; 1 shows the whole frame again. Readings keep reporting
    /// the zoom without it. While it is above 1 the exposure holds where it is and exposure requests wait; they go on
    /// when it returns to 1. A photo, a stack, a recording, a lens change or a zoom request returns it to 1 first,
    /// without telling the delegate: the model ends it itself before any of them.
    func setFocusMagnification(_ power: Double)

    func apply(exposure: ExposureRequest)
    func apply(focus: FocusRequest)
    func apply(whiteBalance: WhiteBalanceRequest)
    func apply(options: DeviceOptions)
    /// Tap to focus / meter at a device point (0...1). Uses the focus and exposure modes from the last requests.
    func setPointOfInterest(_ devicePoint: CGPoint, focus: Bool, exposure: Bool)
    /// nil turns the torch off.
    func setTorch(level: Double?)
    func setAnalysis(_ options: AnalysisOptions)

    /// One photo, or a bracket. Returns one result per saved asset, once all of them are saved. Before that,
    /// `progress` hears on the main actor the shot's first picture and the moment the camera is done with it.
    func capturePhoto(_ request: PhotoRequest,
                      progress: @escaping @MainActor (PhotoProgress) -> Void) async throws -> [CaptureResult]
    /// The photo the next press will most likely take. The camera sets up what it needs now, and again after every
    /// reconfiguration, so the press doesn't wait for it. Only sent when it changes.
    func preparePhotos(_ request: PhotoRequest)
    /// Night mode or long exposure: captures and merges frames, saves the result.
    func captureStack(_ request: StackRequest, progress: @escaping @MainActor (StackProgress) -> Void) async throws -> CaptureResult
    /// Stops a running stack and saves what it has (bulb release, "Stop" button).
    func finishStackEarly()
    /// Stops a running stack and throws CameraError.cancelled from captureStack.
    func cancelStack()

    /// Picks the best format for `settings`, adds audio if wanted. Call when entering video mode
    /// or when a video setting changes.
    func configureForVideo(_ settings: VideoSettings) async
    /// Restores the photo configuration when leaving video mode.
    func configureForPhoto() async
    func startRecording(_ request: VideoRequest) async throws
    func stopRecording() async throws -> CaptureResult
    /// Free space where movies are written and, while one records, how far its file has got. The free space comes
    /// from the file system, which can take a moment, so it is read away from the main actor.
    func readStorage() async -> StorageStatus

    /// iOS 18 Camera Control (the side button on iPhone 16 and later). No-op where unsupported.
    func configureCameraControls(_ state: CameraControlState)
}

@MainActor
protocol CameraBackendDelegate: AnyObject {
    func cameraBackend(_ backend: CameraBackend, didChangeState state: SessionState)
    func cameraBackend(_ backend: CameraBackend, didUpdateCapabilities capabilities: CameraCapabilities)
    func cameraBackend(_ backend: CameraBackend, didUpdateReadings readings: LiveReadings)
    func cameraBackend(_ backend: CameraBackend, didProduceAnalysis frame: AnalysisFrame)
    /// The moment the shutter fires, once per capture, for the flash animation and haptic. The model also frees
    /// the shutter for the next photo here while this one is still processed and saved.
    func cameraBackendWillCapture(_ backend: CameraBackend)
    /// Whether the camera can take another photo at once. While it can't, a photo asked for still gets taken, but
    /// only once the camera has captured or processed the ones before it, which can be a second or more later.
    /// waitsLong: it waits on a photo's capture or processing, which Apple asks to show on the shutter; a momentary
    /// wait isn't.
    func cameraBackend(_ backend: CameraBackend, photoReadinessDidChange isReady: Bool, waitsLong: Bool)
    func cameraBackend(_ backend: CameraBackend, didUpdateRecordingDuration duration: TimeInterval)
    /// A recording ended without stopRecording asking: the storage came down to the reserve the recorder keeps
    /// (storageFull), or an interruption cut it. Its movie is still finished and saved, and stopRecording hands it
    /// over as after a stop.
    func cameraBackendRecordingDidStop(_ backend: CameraBackend, storageFull: Bool)
    func cameraBackend(_ backend: CameraBackend, didReceiveControl change: CameraControlChange)
    /// The Camera Control overlay is taking the screen; hide busy UI while it shows.
    func cameraBackend(_ backend: CameraBackend, controlsFullscreenDidChange isFullscreen: Bool)
    /// A light press brought up the Camera Control's overlay, before any fullscreen appearance. Its zoom slider
    /// reads the device's zoom from then on.
    func cameraBackendControlsDidBecomeActive(_ backend: CameraBackend)
}

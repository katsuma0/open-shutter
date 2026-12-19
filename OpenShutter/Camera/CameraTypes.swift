import Foundation
import CoreGraphics
import CameraCore

// Value types shared by the camera backends (real and simulated), the model and the UI.
// No AVFoundation types cross this boundary, so the UI never touches capture objects
// and the simulator backend can stand in for the real one.

/// One physical camera.
struct LensInfo: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case ultraWide, wide, telephoto, front, external
    }

    /// AVCaptureDevice.uniqueID.
    let id: String
    let kind: Kind
    /// AVCaptureDevice.localizedName, e.g. "Back Ultra Wide Camera".
    let name: String
    /// 35 mm equivalent focal length at zoom 1.
    let equivalentFocalLength: Double
    /// Zoom relative to the back wide camera: 0.5, 1, 4, 5. The front camera is 1.
    let relativeZoom: Double
    /// lensAperture at the default aperture, f-number.
    let aperture: Double

    var isFront: Bool { kind == .front }
}

/// A button in the lens picker: a physical lens at a given device zoom factor.
/// The "2×" button on a 48 MP main camera is the wide lens at factor 2.
struct LensPreset: Identifiable, Hashable, Sendable {
    let lensID: String
    /// Value for AVCaptureDevice.videoZoomFactor on that lens.
    let zoomFactor: Double
    /// What the button says, relative to the back wide camera.
    let displayZoom: Double

    var id: String { "\(lensID)@\(zoomFactor)" }
    var label: String { LensMath.zoomLabel(displayZoom, selected: false) }
    var selectedLabel: String { LensMath.zoomLabel(displayZoom, selected: true) }
}

/// All lenses: one of the back lenses Apple's combined camera takes a photo with on every press.
struct AllLensesLens: Equatable, Sendable {
    /// The lens as its own button shows it: the physical lens at its zoom 1.
    var preset: LensPreset
    /// The combined camera's zoom at which the preview shows what this lens takes.
    var framingZoom: Double

    /// "4×", as the lens buttons and the gallery name the lens.
    var label: String { preset.selectedLabel }

    /// The main camera, 1x: the framing All lenses opens on, and the photo the thumbnail shows.
    static func main(of lenses: [AllLensesLens]) -> AllLensesLens? {
        lenses.first { abs($0.preset.displayZoom - 1) < 0.01 } ?? lenses.first
    }
}

struct PixelSize: Hashable, Sendable, Comparable {
    var width: Int
    var height: Int

    var pixelCount: Int { width * height }
    var megapixelLabel: String { Formatting.megapixels(width: width, height: height) }

    static func < (lhs: PixelSize, rhs: PixelSize) -> Bool { lhs.pixelCount < rhs.pixelCount }
}

/// Which exposure priority modes the hardware runs natively (iOS 27 auto constants).
/// Anything unsupported falls back to the software loop in CameraCore.SoftwareAE.
struct PrioritySupport: Equatable, Sendable {
    var shutter: Bool
    var iso: Bool
    var aperture: Bool

    static let none = PrioritySupport(shutter: false, iso: false, aperture: false)
}

/// Everything the active camera and format can do. Rebuilt after every lens or format change.
struct CameraCapabilities: Equatable, Sendable {
    var lens: LensInfo
    /// "4032×3024 · 1–30 fps" for the settings screen.
    var formatSummary: String
    /// Per-frame hardware limits plus the AE shutter limit, from CameraCore.
    var exposure: ExposureRanges
    /// exposureTargetBias range in EV.
    var biasRange: ClosedRange<Double>
    var supportsCustomExposure: Bool
    var supportsVariableAperture: Bool
    /// Apple's recommended stops on variable-aperture lenses (iOS 27), else empty.
    var apertureStops: [Double]
    var nativePriority: PrioritySupport
    var supportsManualFocus: Bool
    var supportsFocusPointOfInterest: Bool
    var supportsExposurePointOfInterest: Bool
    /// iOS 26 exposure rectangles of interest, which spot and whole frame metering need.
    var supportsMeteringArea: Bool
    /// Closest focus distance in millimetres, nil when the device reports none.
    var minimumFocusDistance: Int?
    var supportsCustomWhiteBalance: Bool
    var maxWhiteBalanceGain: Double
    /// Usable videoZoomFactor range on this lens.
    var zoomRange: ClosedRange<Double>
    var hasFlash: Bool
    var hasTorch: Bool
    /// Supported maximum photo dimensions, ascending.
    var photoDimensions: [PixelSize]
    var heifSupported: Bool
    var rawSupported: Bool
    var proRAWSupported: Bool
    var livePhotoSupported: Bool
    var depthSupported: Bool
    var constantColorSupported: Bool
    var shutterSoundSuppressionSupported: Bool
    var maxBracketCount: Int
    var maxProcessing: ProcessingLevel
    var lowLightBoostSupported: Bool
    var geometricCorrectionSupported: Bool
    var contentAwareCorrectionSupported: Bool
    var globalToneMappingSupported: Bool
    var videoHDRSupported: Bool
    var focusRangeRestrictionSupported: Bool
    var smoothFocusSupported: Bool
    var faceDrivenAutoExposureSupported: Bool
    var faceDrivenAutoFocusSupported: Bool
    /// iOS 26 lens smudge detection.
    var smudgeDetectionSupported: Bool
    /// iOS 27 continuous autofocus tracking.
    var continuousAFTrackingSupported: Bool
    /// iOS 27 low light video noise reduction.
    var lowLightVideoNoiseReductionSupported: Bool
    /// Every format of this lens, for video format choice and the capabilities screen.
    var formats: [FormatDescriptor]
    var videoCodecs: [VideoCodecChoice]
    var stabilizationModes: [StabilizationChoice]
    var colorModes: [VideoColorMode]
    /// The phone has a Camera Control button that can carry the app's own controls.
    var supportsCameraControls: Bool = false
    /// How many of the app's own controls the Camera Control takes (session.maxControlsCount). 0 until a session
    /// has said, and Settings then assumes 6.
    var maxCameraControls: Int = 0
    /// What VIDEO records on this lens; nil outside video mode.
    var activeVideo: ActiveVideoFormat? = nil
    /// All lenses: the back lenses one press takes a photo with, widest first, the same on every camera so Settings
    /// knows without a switch. Empty on phones without Apple's combined camera, which never offer it.
    var allLenses: [AllLensesLens] = []
    /// The combined camera runs for All lenses: the preview shows one lens's framing, and a press takes them all.
    var runsAllLenses = false

    /// Shown before the first real capabilities arrive. Ranges match a typical recent iPhone main camera,
    /// so dials have something sensible to draw for a split second.
    static let placeholder = CameraCapabilities(
        lens: LensInfo(id: "placeholder", kind: .wide, name: "Camera", equivalentFocalLength: 24, relativeZoom: 1, aperture: 1.78),
        formatSummary: "",
        exposure: ExposureRanges(seconds: (1.0 / 16000)...1.0, iso: 50...3200, aperture: 1.78...1.78, maxAutoSeconds: 1.0 / 3),
        biasRange: -8...8,
        supportsCustomExposure: true,
        supportsVariableAperture: false,
        apertureStops: [],
        nativePriority: .none,
        supportsManualFocus: true,
        supportsFocusPointOfInterest: true,
        supportsExposurePointOfInterest: true,
        supportsMeteringArea: false,
        minimumFocusDistance: nil,
        supportsCustomWhiteBalance: true,
        maxWhiteBalanceGain: 4,
        zoomRange: 1...10,
        hasFlash: false,
        hasTorch: false,
        photoDimensions: [PixelSize(width: 4032, height: 3024)],
        heifSupported: true,
        rawSupported: false,
        proRAWSupported: false,
        livePhotoSupported: false,
        depthSupported: false,
        constantColorSupported: false,
        shutterSoundSuppressionSupported: false,
        maxBracketCount: 3,
        maxProcessing: .balanced,
        lowLightBoostSupported: false,
        geometricCorrectionSupported: false,
        contentAwareCorrectionSupported: false,
        globalToneMappingSupported: false,
        videoHDRSupported: false,
        focusRangeRestrictionSupported: false,
        smoothFocusSupported: false,
        faceDrivenAutoExposureSupported: false,
        faceDrivenAutoFocusSupported: false,
        smudgeDetectionSupported: false,
        continuousAFTrackingSupported: false,
        lowLightVideoNoiseReductionSupported: false,
        formats: [],
        videoCodecs: [.hevc, .h264],
        stabilizationModes: [.off, .standard],
        colorModes: [.sdr]
    )
}

extension CameraCapabilities {
    /// All lenses runs on auto. Apple's combined camera takes no shutter speed, ISO, aperture, focus distance or white
    /// balance gains of its own, so the controls for them stay away while it runs.
    mutating func restrictToAllLenses() {
        runsAllLenses = true
        supportsCustomExposure = false
        supportsVariableAperture = false
        apertureStops = []
        nativePriority = .none
        supportsManualFocus = false
        supportsCustomWhiteBalance = false
    }
}

/// The video format a backend set up. A lens that can't record the saved settings records the nearest format it
/// has, and the settings keep asking for theirs, so a lens that can record them gets them back.
struct ActiveVideoFormat: Equatable, Sendable {
    /// The saved resolution, frame rate and color this format answers. Settings changed since are still being set up.
    var requested: VideoRequirement
    var recorded: VideoRequirement
}

enum PressureLevel: Int, Comparable, Sendable {
    case nominal, fair, serious, critical, shutdown

    static func < (lhs: PressureLevel, rhs: PressureLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What the camera is doing right now, polled about 10 times a second.
struct LiveReadings: Equatable, Sendable {
    var exposureSeconds: Double
    var iso: Double
    var aperture: Double
    var bias: Double
    /// exposureTargetOffset in EV. Positive means the image is brighter than the meter's target.
    var meterOffset: Double
    var lensPosition: Double
    var kelvin: Double
    var tint: Double
    /// AVCaptureDevice.videoZoomFactor on the active lens.
    var zoomFactor: Double
    /// Zoom relative to the back wide camera, for the zoom label.
    var displayZoom: Double
    var isAdjustingFocus: Bool
    var isAdjustingExposure: Bool
    var isAdjustingWhiteBalance: Bool
    var pressure: PressureLevel
    var lensSmudged: Bool

    static let initial = LiveReadings(
        exposureSeconds: 1.0 / 60, iso: 100, aperture: 1.78, bias: 0, meterOffset: 0, lensPosition: 0.5,
        kelvin: 5500, tint: 0, zoomFactor: 1, displayZoom: 1, isAdjustingFocus: false, isAdjustingExposure: false,
        isAdjustingWhiteBalance: false, pressure: .nominal, lensSmudged: false
    )
}

enum CameraAuthorization: Equatable, Sendable {
    case notDetermined, authorized, denied, restricted
}

enum SessionState: Equatable, Sendable {
    case idle
    case starting
    case running
    /// Another app took the camera, a phone call, multitasking, or thermal shutdown.
    case interrupted(String)
    case failed(String)
}

/// Histogram plus overlay for the viewfinder, produced about 12 times a second.
struct AnalysisFrame: @unchecked Sendable {
    var histogram: Histogram
    var stats: ExposureStats
    /// Peaking, zebras and false color, already rotated and mirrored to sit exactly over the preview.
    /// nil when no overlay is enabled.
    var overlay: CGImage?
}

struct AnalysisOptions: Equatable, Sendable {
    var histogram: Bool
    var rgbHistogram: Bool
    var zebraThreshold: Double?
    var peakingThreshold: Double?
    var peakingColor: PeakingColor
    var falseColor: Bool

    var isOff: Bool { !histogram && zebraThreshold == nil && peakingThreshold == nil && !falseColor }

    static let off = AnalysisOptions(histogram: false, rgbHistogram: false, zebraThreshold: nil, peakingThreshold: nil, peakingColor: .red, falseColor: false)
}

// MARK: - Requests

struct ExposureRequest: Equatable, Sendable {
    /// Fixed parameters; nil means auto exposure owns it.
    var locks: ExposureLocks
    /// EV compensation. In fully manual exposure it only moves the meter, like a real camera.
    var bias: Double
    /// Freeze auto exposure at its current values.
    var aeLocked: Bool
    /// Longest shutter auto exposure may use. nil = system default.
    var maxAutoSeconds: Double?

    static let auto = ExposureRequest(locks: ExposureLocks(), bias: 0, aeLocked: false, maxAutoSeconds: nil)
}

enum FocusRequest: Equatable, Sendable {
    case continuousAuto
    /// Focus once at the current point of interest, then hold.
    case autoOnce
    /// Hold the lens where it is.
    case locked
    /// Lens position 0 (closest) ... 1 (farthest).
    case manual(Double)
}

enum WhiteBalanceRequest: Equatable, Sendable {
    case auto
    /// Hold the current gains.
    case locked
    case temperature(kelvin: Double, tint: Double)
    /// Lock to the gray world estimate of the current frame, a quick custom white balance.
    case grayWorld
}

/// Device-level preferences from Settings, re-applied after every lens or format change.
struct DeviceOptions: Equatable, Sendable {
    var faceDrivenAE: TriState
    var faceDrivenAF: TriState
    var lowLightBoost: Bool
    var globalToneMapping: Bool
    var videoHDR: TriState
    var focusRange: FocusRange
    var smoothFocus: Bool
    var geometricCorrection: Bool
    var smudgeDetection: Bool
    var continuousAFTracking: Bool
    var apertureRateLimit: Double?
    /// What auto exposure measures around the point of interest (iOS 26).
    var meteringArea: MeteringArea
    /// Photo output features that need a session reconfiguration, so they are set up ahead of the shot.
    var rawFormat: RawFormat
    var livePhoto: Bool
    var depth: Bool
    var constantColor: Bool
    var photoResolution: PhotoResolution
    /// Front camera photos saved the way the preview shows them (mirrored) or the way others see you.
    var mirrorFront: Bool
    /// Shoot faster at some cost in processing, where the photo output allows it.
    var prioritizeSpeed: Bool

    init(settings: CameraSettings) {
        faceDrivenAE = settings.exposure.faceDriven
        faceDrivenAF = settings.focusOptions.faceDriven
        lowLightBoost = settings.exposure.lowLightBoost
        globalToneMapping = settings.exposure.globalToneMapping
        videoHDR = settings.exposure.videoHDR
        focusRange = settings.focusOptions.range
        smoothFocus = settings.focusOptions.smooth
        geometricCorrection = settings.capture.lensCorrection
        smudgeDetection = true
        continuousAFTracking = settings.focusOptions.continuousTracking
        apertureRateLimit = settings.exposure.apertureRateLimit
        meteringArea = settings.exposure.meteringArea
        rawFormat = settings.capture.rawFormat
        // PNG and TIFF carry neither a movie nor depth, so the output doesn't prepare for what no photo would use.
        let lossless = settings.capture.processedFormat.isLossless
        livePhoto = settings.capture.livePhoto && !lossless
        depth = settings.capture.depth && !lossless
        constantColor = settings.capture.constantColor
        photoResolution = settings.capture.resolution
        mirrorFront = settings.capture.mirrorFront
        prioritizeSpeed = settings.capture.prioritizeSpeed
    }
}

/// GPS position for EXIF and Photos, as a value type so CoreLocation stays out of the camera layer. The metadata
/// builder's own fix type, so the location in a request reaches the files without a copy. Its first five
/// initializer arguments are the old struct's, in order.
typealias LocationStamp = GeoTag

struct PhotoRequest: Sendable {
    var processedFormat: ProcessedFormat
    var rawFormat: RawFormat
    var quality: Double
    var resolution: PhotoResolution
    /// Already resolved by the model: manual exposure forces .minimal so the device values are honoured.
    var processing: ProcessingLevel
    var flash: FlashSetting
    var aspect: AspectRatio
    var livePhoto: Bool
    var silentShutter: Bool
    var depth: Bool
    var constantColor: Bool
    var contentAwareCorrection: Bool
    var location: LocationStamp?
    /// .off for a single photo.
    var bracket: BracketPlan
    /// Exposure to bracket around for manual brackets (current readings).
    var bracketBase: ExposureValues?
    /// What the model knew at the press, for the photo's metadata.
    var shot: ShotContext? = nil
    /// All lenses: a photo from every back lens, each saved on its own. Only taken while the combined camera runs;
    /// anywhere else the press takes its one photo.
    var allLenses = false
}

extension PhotoRequest {
    /// All lenses: a plain photo from every lens. The combined camera's photos come without RAW, Live Photo, depth,
    /// constant color or a bracket, so the request asks for none of them, and RAW alone becomes HEIF.
    mutating func takeWithAllLenses() {
        allLenses = true
        rawFormat = .none
        if processedFormat == .none { processedFormat = .heif }
        livePhoto = false
        depth = false
        constantColor = false
        bracket = .off
        shot?.livePhoto = false
        shot?.bracket = nil
    }
}

/// What the camera says about a photo before its results, which only come once every file is cropped and saved.
enum PhotoProgress: @unchecked Sendable {
    /// The shot's first picture as it will be saved, from the small preview the camera embeds in the file, upright and
    /// cut to the shot's shape. It comes as soon as the camera has processed the photo, so the thumbnail needn't wait
    /// for the crop and the save.
    case preview(PhotoPreview)
    /// The camera has handed over every picture of the shot, a Live Photo's movie included. Cropping and saving don't
    /// use the session, so a lens or mode change can go ahead while they run.
    case captured
}

struct PhotoPreview: @unchecked Sendable {
    var image: CGImage
    /// "1/250 · ISO 100 · ƒ/1.8 · 24 mm", from the photo's EXIF.
    var summary: String
    /// When the shutter fired.
    var date: Date
}

struct StackRequest: Sendable {
    var plan: StackPlan
    /// Run until finishStackEarly(); plan.frameCount is then only a cap.
    var isBulb: Bool
    /// .none is treated as HEIF. PNG and TIFF keep 16 bits a channel.
    var processedFormat: ProcessedFormat
    var quality: Double
    var aspect: AspectRatio
    var location: LocationStamp?
    /// 0...1, night mode only.
    var noiseReduction: Double
    /// What the model knew at the press, for the photo's metadata.
    var shot: ShotContext? = nil
}

struct StackProgress: @unchecked Sendable {
    var framesCaptured: Int
    /// 0 for bulb.
    var framesPlanned: Int
    var elapsed: TimeInterval
    /// nil for bulb.
    var estimatedTotal: TimeInterval?
    /// The running result, downscaled and oriented for display over the preview.
    var preview: CGImage?

    var fraction: Double {
        if let total = estimatedTotal, total > 0 { return min(1, elapsed / total) }
        if framesPlanned > 0 { return min(1, Double(framesCaptured) / Double(framesPlanned)) }
        return 0
    }
}

struct VideoRequest: Sendable {
    var settings: VideoSettings
    var location: LocationStamp?
    /// What the model knew at the press, for the movie's metadata.
    var shot: ShotContext? = nil
}

/// Free space where movies are written, and how far the recording in progress has got, for the time left.
struct StorageStatus: Equatable, Sendable {
    /// Bytes free for something the person asked for, which counts what iOS can clear by itself to make room. nil
    /// when the volume didn't say.
    var freeBytes: Int64?
    /// What the recording in progress has written so far; zero while nothing records.
    var recordedBytes: Int64 = 0
    var recordedSeconds: Double = 0

    /// A file system call that can take a moment, so it runs off the main actor and off the session queue.
    static func freeBytes(at directory: URL) -> Int64? {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

struct CaptureResult: @unchecked Sendable, Identifiable {
    enum Kind: String, Sendable {
        case photo, raw, bracket, stack, video
    }

    /// Settable so a saved photo can take over the id of the preview that stood in for it on the thumbnail
    /// (PhotoProgress.preview): to the thumbnail it is the same capture, which has already flown in.
    var id = UUID()
    var kind: Kind
    /// PHAsset.localIdentifier once saved.
    var assetIdentifier: String?
    var thumbnail: CGImage?
    /// "1/250 · ISO 100 · ƒ/1.8".
    var summary: String
    var date: Date
    var savedToLibrary: Bool
    /// All lenses: the press this photo came from, the same on every lens's photo of it. nil for any other capture.
    var lensSet: String? = nil
    /// All lenses: the lens that took this photo, as its button names it ("4×").
    var lens: String? = nil
}

enum CameraError: LocalizedError, Equatable {
    case notAuthorized
    case noCamera
    case busy
    case unsupported(String)
    case configurationFailed(String)
    case captureFailed(String)
    case saveFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notAuthorized: return "Camera access is off. Turn it on in Settings."
        case .noCamera: return "No camera found."
        case .busy: return "The camera is still busy with the last shot."
        case .unsupported(let what): return "\(what) isn't supported on this camera."
        case .configurationFailed(let why): return "Couldn't set up the camera. \(why)"
        case .captureFailed(let why): return "The shot failed. \(why)"
        case .saveFailed(let why): return "Couldn't save to Photos. \(why)"
        case .cancelled: return "Cancelled."
        }
    }
}

// MARK: - Camera Control button (iOS 18)

/// Current values the Camera Control overlay should show.
struct CameraControlState: Equatable, Sendable {
    var items: [CameraControlItem]
    var shutterStops: [Double]
    /// nil = auto. The pickers put "Auto" at index 0.
    var shutter: Double?
    var isoStops: [Double]
    var iso: Double?
    var apertureStops: [Double]
    var aperture: Double?
    var kelvin: Double?
    var lensPosition: Double?
    var mode: CaptureMode
    /// "0.5×", "1×", "2×", "4×": the back lens buttons, for the Lens picker.
    var lensTitles: [String] = []
    /// Index into lensTitles of the active lens button, nil on the selfie camera.
    var lensIndex: Int? = nil
    /// NIGHT's durations in seconds, ascending. The picker puts "Auto" at index 0.
    var durationStops: [Double] = []
    /// nil = Auto, the camera's own night time.
    var duration: Double? = nil
    /// The night scene menu's titles, in LongExposureScene.nightMenuChoices order.
    var sceneTitles: [String] = []
    var sceneIndex: Int? = nil
    /// nil while white balance is auto.
    var tint: Double? = nil
    /// Index into the timer picker's delays, Off first; CaptureSchedule.delayPresets.count, the Custom spot after
    /// them, for a burst, an intervalometer or another delay. nil leaves the picker where it is.
    var timerIndex: Int? = nil
    var flash: FlashSetting = .off
    var histogram: HistogramStyle = .off
    /// Items installed on the Camera Control but not usable in this mode right now, so they show dimmed.
    var disabledItems: Set<CameraControlItem> = []
}

/// A value the user picked on the Camera Control. Zoom and EV use Apple's system controls,
/// which drive the device directly, so they don't appear here.
enum CameraControlChange: Equatable, Sendable {
    case shutter(Double?)
    case iso(Double?)
    case aperture(Double?)
    case kelvin(Double?)
    case focus(Double?)
    case mode(CaptureMode)
    /// Index into CameraControlState.lensTitles.
    case lens(Int)
    /// NIGHT's duration in seconds, nil = Auto.
    case duration(Double?)
    /// Index into CameraControlState.sceneTitles (LongExposureScene.nightMenuChoices order).
    case scene(Int)
    case tint(Double)
    /// Index into the timer picker's delays, Off at 0. The bridge and the model build the list the same way. The
    /// list's count is Custom, which sets nothing: the model sends its state back.
    case timer(Int)
    case flash(FlashSetting)
    case histogram(HistogramStyle)
}

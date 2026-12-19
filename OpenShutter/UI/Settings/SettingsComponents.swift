import SwiftUI
import CoreLocation
import CameraCore

// Building blocks shared by the Settings tabs and the pages they lead to.

extension CameraModel {
    /// Reads the live setting and writes through updateSettings, so every change is saved and re-applied.
    func settingBinding<Value>(_ keyPath: WritableKeyPath<CameraSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { newValue in self.updateSettings { $0[keyPath: keyPath] = newValue } }
        )
    }

    /// Switches a setting that is on or off, through updateSettings, as a switch bound to settingBinding would.
    func flipSetting(_ keyPath: WritableKeyPath<CameraSettings, Bool>) {
        updateSettings { $0[keyPath: keyPath].toggle() }
    }
}

extension TileTone {
    /// Auto is the camera's, on is set, off is off.
    static func of(_ state: TriState) -> TileTone {
        switch state {
        case .automatic: return .auto
        case .on: return .set
        case .off: return .off
        }
    }
}

/// `supported` in the type's own order plus the saved value, even when the current camera lacks it. Without it the
/// picker would show no choice for a setting that is still saved and still applies on other cameras.
func pickerOptions<Value: CaseIterable & Equatable>(_ supported: [Value], current: Value) -> [Value] {
    Value.allCases.filter { supported.contains($0) || $0 == current }
}

func pickerNumbers(_ supported: [Double], current: Double) -> [Double] {
    supported.contains(current) ? supported : (supported + [current]).sorted()
}

/// A value on a scale, offered as `steps`: the step within `tolerance` of the saved value is the one lit, so a value
/// that drifted by a rounding error still lands on it. A saved value between steps, as the sliders before these
/// strips could leave, keeps a choice of its own in order, so the strip still shows what is set. It is clamped to
/// `range` first, and one that isn't a number reads as `fallback`: ForEach can't tell one NaN from another.
func pickerSteps(_ steps: [Double], current: Double, default fallback: Double, range: ClosedRange<Double>,
                 tolerance: Double = 0.005) -> (options: [Double], selection: Double) {
    let value = current.isFinite ? min(max(current, range.lowerBound), range.upperBound) : fallback
    if let step = steps.first(where: { abs($0 - value) <= tolerance }) {
        return (steps, step)
    }
    return ((steps + [value]).sorted(), value)
}

/// Whole percents from `low` to `high` in steps of `by`, as fractions. Divided from whole numbers, so each step is
/// the same Double as the literal a default is written with: 95 / 100 is 0.95 exactly as `0.95` is.
func percentSteps(_ low: Int, through high: Int, by step: Int) -> [Double] {
    stride(from: low, through: high, by: step).map { Double($0) / 100 }
}

extension View {
    /// A section header in the instrument's spaced small capitals, as the info panel and the camera's dial headers
    /// write their labels.
    func settingsHeader() -> some View {
        font(.caption.weight(.semibold))
            .tracking(Theme.smallCapsTracking)
            .textCase(.uppercase)
    }
}

/// A footer made of optional sentences, so each section can assemble its explanation from conditions. The pages
/// Settings pushes, and Photo info, write their footers with it.
struct SettingsFooter: View {
    private let text: String

    init(_ lines: [String?]) {
        text = lines.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var body: some View {
        if !text.isEmpty {
            Text(text)
        }
    }
}

/// A line of text saved when editing ends, never per keystroke: each save re-applies the settings to the camera.
/// Spaces at either end are dropped, so a name typed with a trailing space isn't written into every file with it.
struct SettingsTextRow: View {
    let title: String
    let value: String
    let prompt: String
    let onCommit: (String) -> Void

    /// Text typed but not saved yet; nil shows the saved value.
    @State private var draft: String?
    @FocusState private var isEditing: Bool

    /// Longer would only be cut by the apps that show it.
    static let maxLength = 200

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: Binding(get: { draft ?? value }, set: { draft = String($0.prefix(Self.maxLength)) }),
                      prompt: Text(prompt))
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($isEditing)
                .onSubmit(commit)
        }
        .onChange(of: isEditing) { _, editing in
            if !editing { commit() }
        }
        // Closing Settings with the keyboard still up keeps what was typed.
        .onDisappear(perform: commit)
    }

    private func commit() {
        guard let typed = draft else { return }
        draft = nil
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != value {
            onCommit(trimmed)
        }
    }
}

/// Why a tile is dimmed, in the two or three words it shows in place of its value. A tile that depends on another
/// setting names that setting where it stands ("Sound off"); these are the reasons the phone itself gives, and the
/// ones All lenses gives in several places.
enum TileReason {
    /// The camera in use lacks it, as another lens or iPhone may not.
    static let notOnCamera = "Not on this camera"

    /// What All lenses leaves out of its photos (RAW, Live Photo, depth, constant color, brackets) says this in
    /// Settings, the quick settings, the top bar and the timer, so one setting reads the same wherever it rests.
    static let offWithAllLenses = "Off with All lenses"

    /// Why All lenses can't run, for its tiles in Settings and the quick settings: it needs Apple's combined camera,
    /// which has only the back lenses, and PHOTO, whose plain photos are what it takes. nil where it can.
    @MainActor
    static func allLenses(_ model: CameraModel) -> String? {
        if !model.allLensesOffered { return notOnCamera }
        if model.settings.mode != .photo { return "Photo mode only" }
        return model.capabilities.lens.isFront ? "Back camera only" : nil
    }

    /// Every build compiles iOS 26 features, so only an older system or the camera can be the reason.
    static var fromIOS26: String {
        runsIOS26 ? notOnCamera : "Needs iOS 26"
    }

    /// For iOS 27 features an older system, or a build without them, is the honest reason, not the camera.
    static var fromIOS27: String {
        if !runsIOS27 { return "Needs iOS 27" }
        if !hasIOS27Code { return "Needs app update" }
        return notOnCamera
    }

    static var runsIOS26: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    static var runsIOS27: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    /// iOS 27 features are compiled only by Xcode 27 (Swift 6.4); an Xcode 26 build has none of them on any system.
    static var hasIOS27Code: Bool {
        #if compiler(>=6.4)
        return true
        #else
        return false
        #endif
    }
}

/// What the current camera's formats can record, so the video pickers only offer combinations that exist. Here and
/// not with the Video tab, because Reset all settings fits the default video to them as well.
enum VideoFormatChoices {
    /// Offered before the camera has listed its formats; nothing is filtered or fitted until it has.
    static let fallbackFrameRates: [Double] = [24, 25, 30, 60]

    static func resolutions(colorMode: VideoColorMode, formats: [FormatDescriptor]) -> [VideoResolution] {
        guard !formats.isEmpty else { return VideoResolution.allCases }
        return FormatSelector.availableResolutions(colorMode: colorMode, among: formats)
    }

    static func frameRates(resolution: VideoResolution, colorMode: VideoColorMode, formats: [FormatDescriptor]) -> [Double] {
        guard !formats.isEmpty else { return fallbackFrameRates }
        return FormatSelector.availableFrameRates(resolution: resolution, colorMode: colorMode, among: formats)
    }

    static func isRecordable(_ video: VideoSettings, formats: [FormatDescriptor]) -> Bool {
        guard !formats.isEmpty else { return true }
        let requirement = VideoRequirement(resolution: video.resolution, frameRate: video.frameRate, colorMode: video.colorMode)
        return FormatSelector.bestVideoFormat(for: requirement, among: formats) != nil
    }

    static func fitted(_ video: VideoSettings, formats: [FormatDescriptor]) -> VideoSettings {
        guard !formats.isEmpty else { return video }
        var result = video
        let sizes = resolutions(colorMode: result.colorMode, formats: formats)
        if !sizes.contains(result.resolution), let nearest = nearestResolution(to: result.resolution, in: sizes) {
            result.resolution = nearest
        }
        let rates = frameRates(resolution: result.resolution, colorMode: result.colorMode, formats: formats)
        if !rates.contains(where: { abs($0 - result.frameRate) < 0.01 }),
           let nearest = rates.min(by: { abs($0 - result.frameRate) < abs($1 - result.frameRate) }) {
            result.frameRate = nearest
        }
        return result
    }

    /// Ties go to the larger size: stepping off an unsupported size, people rarely want less detail.
    private static func nearestResolution(to wanted: VideoResolution, in sizes: [VideoResolution]) -> VideoResolution? {
        let order = VideoResolution.allCases
        guard let target = order.firstIndex(of: wanted) else { return sizes.last }
        return sizes.min { a, b in
            let indexA = order.firstIndex(of: a) ?? 0
            let indexB = order.firstIndex(of: b) ?? 0
            let distanceA = abs(indexA - target)
            let distanceB = abs(indexB - target)
            return distanceA != distanceB ? distanceA < distanceB : indexA > indexB
        }
    }
}

/// Whether the app may read location, so the location tile can say why photos carry no place. LocationProvider owns
/// the real updates; this one only watches the permission. The sheet makes one and hands it to the Shoot tab.
@MainActor
@Observable
final class LocationPermissionWatcher: NSObject, CLLocationManagerDelegate {
    private(set) var status: CLAuthorizationStatus = .notDetermined
    private(set) var isPrecise = true

    @ObservationIgnored private let manager = CLLocationManager()

    var isDenied: Bool { status == .denied || status == .restricted }
    var isAuthorized: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    override init() {
        super.init()
        manager.delegate = self
        refresh()
    }

    private func refresh() {
        status = manager.authorizationStatus
        isPrecise = manager.accuracyAuthorization == .fullAccuracy
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.refresh()
        }
    }
}

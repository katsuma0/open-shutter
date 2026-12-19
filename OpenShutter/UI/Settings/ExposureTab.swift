import SwiftUI
import CameraCore

/// EXPOSURE: how far auto exposure may go and what it measures, how it treats faces and dim light, and the long
/// shots: the night shot and the long exposure scenes, with the battery saver that acts during them.
struct ExposureTab: View {
    let model: CameraModel

    var body: some View {
        SettingsTabPage(.exposure) {
            AutoExposureTiles(model: model)
            ToneTiles(model: model)
            NightShotTiles(model: model)
            LongExposureTiles(model: model)
        }
    }
}

// MARK: - Auto exposure

private struct AutoExposureTiles: View {
    let model: CameraModel

    /// Slowest first, the way the limit reads on a camera menu.
    private static let autoExposureLimits: [Double] = [
        1, 1.0 / 2, 1.0 / 4, 1.0 / 8, 1.0 / 15, 1.0 / 30, 1.0 / 60, 1.0 / 125, 1.0 / 250, 1.0 / 500,
    ]

    /// Ratios of aperture area between frames (AVFoundation's unit). At 30 fps, 1.25 crosses an f/1.5 to f/4 iris
    /// in about a third of a second, 1.05 in about one and a half, 1.02 in about three.
    private static let apertureSpeeds: [(ratio: Double, title: String)] = [
        (1.25, "Fast"), (1.05, "Smooth"), (1.02, "Very smooth"),
    ]

    var body: some View {
        let exposure = model.settings.exposure
        let caps = model.capabilities
        let limits = Self.limitChoices(current: exposure.aeMaxShutter, longest: caps.exposure.seconds.upperBound)
        let speeds = Self.speedOptions(current: exposure.apertureRateLimit)
        let speedRatios = Self.speedChoices(speeds)

        SettingsTileSection(.autoExposure) {
            SettingsChoiceTile(.slowestShutter, "Slowest auto shutter", options: limits,
                               selection: exposure.aeMaxShutter, title: { Self.limitTitle($0) },
                               tone: exposure.aeMaxShutter == nil ? .auto : .set) { limit in
                model.updateSettings { $0.exposure.aeMaxShutter = limit }
            }
            SettingsChoiceTile(.metering, "Metering area", options: MeteringArea.allCases,
                               selection: exposure.meteringArea, title: \.title,
                               tone: exposure.meteringArea == .automatic ? .auto : .set,
                               isEnabled: caps.supportsMeteringArea, reason: TileReason.fromIOS26) { area in
                model.updateSettings { $0.exposure.meteringArea = area }
            }
            SettingsChoiceTile(.faceExposure, "Face-driven exposure", options: TriState.allCases,
                               selection: exposure.faceDriven, title: \.title, tone: .of(exposure.faceDriven),
                               isEnabled: caps.faceDrivenAutoExposureSupported,
                               reason: TileReason.notOnCamera) { state in
                model.updateSettings { $0.exposure.faceDriven = state }
            }
            if model.showsApertureSpeed {
                SettingsChoiceTile(.apertureSpeed, "Aperture speed", options: speedRatios,
                                   selection: exposure.apertureRateLimit,
                                   title: { ratio in Self.speedTitle(ratio, among: speeds) },
                                   tone: exposure.apertureRateLimit == nil ? .auto : .set,
                                   isEnabled: caps.supportsVariableAperture,
                                   reason: Self.apertureSpeedReason(allLenses: model.allLensesActive)) { ratio in
                    model.updateSettings { $0.exposure.apertureRateLimit = ratio }
                }
            }
        }
    }

    /// Auto first, then the limits this camera can expose for, plus the saved one so a choice is always shown.
    private static func limitChoices(current: Double?, longest: Double) -> [Double?] {
        [nil] + limitOptions(current: current, longest: longest).map { Optional($0) }
    }

    private static func speedChoices(_ speeds: [(ratio: Double, title: String)]) -> [Double?] {
        [nil] + speeds.map { Optional($0.ratio) }
    }

    private static func limitTitle(_ seconds: Double?) -> String {
        seconds.map { ShutterSpeed(seconds: $0).label } ?? "Auto"
    }

    private static func speedTitle(_ ratio: Double?, among speeds: [(ratio: Double, title: String)]) -> String {
        guard let ratio else { return "Auto" }
        return speeds.first(where: { $0.ratio == ratio })?.title ?? String(format: "%.2f\u{00D7}", ratio)
    }

    /// Why Aperture speed is dimmed. The combined camera All lenses runs on takes no aperture setting, but All lenses
    /// is named only where it is what stands in the way: a system and build that can set an iris, on an iPhone that
    /// has one. Anywhere else the reason stays the one it gives with All lenses off.
    private static func apertureSpeedReason(allLenses: Bool) -> String {
        let reason = TileReason.fromIOS27
        guard allLenses, PhoneModel.variableApertureSeen, reason == TileReason.notOnCamera else { return reason }
        return TileReason.offWithAllLenses
    }

    /// Limits the current camera can expose for, plus the saved one so the strip always shows a choice.
    private static func limitOptions(current: Double?, longest: Double) -> [Double] {
        // The same 2% slack as the shutter dials, so a camera that reports a hair under 1 s still offers 1 s.
        let reachable = autoExposureLimits.filter { $0 <= longest * 1.02 }
        guard let current, !reachable.contains(current) else { return reachable }
        return (reachable + [current]).sorted(by: >)
    }

    private static func speedOptions(current: Double?) -> [(ratio: Double, title: String)] {
        guard let current, !apertureSpeeds.contains(where: { $0.ratio == current }) else { return apertureSpeeds }
        // A saved ratio from elsewhere still needs a choice, or the strip would show none chosen.
        let custom = (ratio: current, title: String(format: "%.2f\u{00D7} per frame", current))
        return (apertureSpeeds + [custom]).sorted { $0.ratio > $1.ratio }
    }
}

extension CameraModel {
    /// Aperture speed belongs to an iPhone whose lenses can have an iris: it shows there, dimmed on a lens without
    /// one or a system that can't set it, and nowhere else. The Exposure tab and the search both ask here, so a
    /// search never leads to a tab without the tile.
    var showsApertureSpeed: Bool {
        capabilities.supportsVariableAperture || allowsManualShutter
    }
}

// MARK: - Tone

private struct ToneTiles: View {
    let model: CameraModel

    var body: some View {
        let exposure = model.settings.exposure
        let caps = model.capabilities

        SettingsTileSection(.tone, notes: [Self.note(caps: caps, toneMapping: exposure.globalToneMapping)]) {
            SettingsToggleTile(.lowLightBoost, "Low light boost", model: model, setting: \.exposure.lowLightBoost,
                               isEnabled: caps.lowLightBoostSupported, reason: TileReason.notOnCamera)
            SettingsToggleTile(.toneMapping, "Global tone mapping", model: model, setting: \.exposure.globalToneMapping,
                               isEnabled: caps.globalToneMappingSupported, reason: TileReason.notOnCamera)
        }
    }

    private static func note(caps: CameraCapabilities, toneMapping: Bool) -> String? {
        toneMapping && caps.globalToneMappingSupported ? "Global tone mapping turns off multi-frame fusion." : nil
    }
}

// MARK: - Night shot

private struct NightShotTiles: View {
    let model: CameraModel

    private static let maxISOChoices: [Double] = [800, 1600, 3200, 6400, 12800]

    var body: some View {
        let night = model.settings.night
        let fresh = CameraSettings.default.night
        let caps = model.capabilities

        SettingsTileSection(.nightShot, notes: [Self.isoNote(night: night, caps: caps)]) {
            // Chosen here and in the quick settings, with the same line under the strip. The top bar's button in
            // NIGHT shows or hides the steady sign instead.
            SettingsChoiceTile(.nightStability, "Tripod or handheld", options: NightStabilityChoice.allCases,
                               selection: night.stability, title: \.title,
                               tone: .of(night.stability, default: fresh.stability, auto: .automatic),
                               detail: NightText.stabilityNote(night.stability)) { stability in
                model.updateSettings { $0.night.stability = stability }
            }
            // A tripod plan never lines frames up, so the switch dims there, in its place.
            SettingsToggleTile(.nightAlign, "Align frames", model: model, setting: \.night.alignFrames,
                               isEnabled: night.stability != .tripod, reason: "Not on tripod")
            SettingsChoiceTile(.nightMaxISO, "Maximum ISO",
                               options: pickerNumbers(Self.maxISOChoices, current: night.maxISO),
                               selection: night.maxISO, title: ISOScale.compactLabel,
                               tone: night.maxISO == fresh.maxISO ? .plain : .set) { iso in
                model.updateSettings { $0.night.maxISO = iso }
            }
            SettingsToggleTile(.batterySaver, "Battery saver", model: model, setting: \.display.dimDuringLongShots,
                               hint: "Dims the screen during shots of 10 seconds or more.")
        }
    }

    /// A limit past what the camera reaches won't apply, so the note says where the camera stops.
    private static func isoNote(night: NightSettings, caps: CameraCapabilities) -> String? {
        let deviceMax = caps.exposure.iso.upperBound
        return night.maxISO > deviceMax ? "This camera goes up to \(ISOScale.label(deviceMax))." : nil
    }
}

// MARK: - Long exposure

private struct LongExposureTiles: View {
    let model: CameraModel

    private static let bulbLimits: [Double] = [60, 120, 300, 600, 900, 1800]

    var body: some View {
        let long = model.settings.longExposure
        let fresh = CameraSettings.default.longExposure

        SettingsTileSection(.longExposure) {
            // The line under the strip says what each way of combining frames does, or, while a scene sets it,
            // that a change leaves the scene, as the quick settings say.
            SettingsChoiceTile(.blend, "Blend", options: StackBlend.allCases, selection: long.blend, title: \.title,
                               tone: long.blend == fresh.blend ? .plain : .set,
                               detail: long.scene == .custom
                                   ? long.blend.detail : NightText.blendLeavesScene(long.scene)) { blend in
                model.setLongExposureBlend(blend)
            }
            SettingsToggleTile(.longAlign, "Align frames", model: model, setting: \.longExposure.align,
                               hint: Self.alignHint(long.scene))
            SettingsChoiceTile(.bulbLimit, "Bulb limit",
                               options: pickerNumbers(Self.bulbLimits, current: long.maxBulbSeconds),
                               selection: long.maxBulbSeconds, title: { Self.durationLabel($0) },
                               tone: long.maxBulbSeconds == fresh.maxBulbSeconds ? .plain : .set) { seconds in
                model.updateSettings { $0.longExposure.maxBulbSeconds = seconds }
            }
        }
    }

    /// An alignment that isn't the scene's own makes the scene Custom (CameraModel.commit), from here as from the
    /// camera, and the scene menu names Custom Manual night. nil while it already is.
    private static func alignHint(_ scene: LongExposureScene) -> String? {
        guard scene != .custom else { return nil }
        return "Changing it turns \(NightText.title(scene)) into \(NightText.manualNightTitle)."
    }

    private static func durationLabel(_ seconds: Double) -> String {
        // A saved value comes back from disk as any Double, and Int(_:) traps on one out of range.
        guard seconds.isFinite, seconds > 0, seconds < 360_000 else { return "Custom" }
        let whole = Int(seconds.rounded())
        return whole >= 60 && whole % 60 == 0 ? "\(whole / 60) min" : Formatting.compactDuration(seconds)
    }
}

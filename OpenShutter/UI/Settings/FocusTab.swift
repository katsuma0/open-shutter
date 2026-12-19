import SwiftUI
import CameraCore

/// FOCUS: where autofocus searches, how gently it moves and what it follows, and the aids for focusing by hand, the
/// magnifier and peaking, as a camera's focus menu keeps them together.
struct FocusTab: View {
    let model: CameraModel

    var body: some View {
        SettingsTabPage(.focus) {
            AutofocusTiles(model: model)
            ManualFocusTiles(model: model)
        }
    }
}

private struct AutofocusTiles: View {
    let model: CameraModel

    var body: some View {
        let focus = model.settings.focusOptions
        let caps = model.capabilities

        SettingsTileSection(.autofocus) {
            SettingsChoiceTile(.focusRange, "Focus range", options: FocusRange.allCases, selection: focus.range,
                               title: \.title, tone: focus.range == FocusRange.none ? .plain : .set,
                               isEnabled: caps.focusRangeRestrictionSupported,
                               reason: TileReason.notOnCamera) { range in
                model.updateSettings { $0.focusOptions.range = range }
            }
            SettingsToggleTile(.smoothFocus, "Smooth autofocus", model: model, setting: \.focusOptions.smooth,
                               isEnabled: caps.smoothFocusSupported, reason: TileReason.notOnCamera)
            SettingsChoiceTile(.faceFocus, "Face-driven focus", options: TriState.allCases, selection: focus.faceDriven,
                               title: \.title, tone: .of(focus.faceDriven),
                               isEnabled: caps.faceDrivenAutoFocusSupported,
                               reason: TileReason.notOnCamera) { state in
                model.updateSettings { $0.focusOptions.faceDriven = state }
            }
            SettingsToggleTile(.tracking, "Subject tracking", model: model, setting: \.focusOptions.continuousTracking,
                               isEnabled: caps.continuousAFTrackingSupported, reason: TileReason.fromIOS27)
        }
    }
}

/// The magnifier, and peaking with its color and level, which dim while peaking is off.
private struct ManualFocusTiles: View {
    let model: CameraModel

    var body: some View {
        let magnifier = model.settings.focusOptions.magnifier
        let display = model.settings.display
        let caps = model.capabilities
        let fresh = CameraSettings.default
        let level = pickerSteps(Self.levels.map { $0.value }, current: display.peakingSensitivity,
                                default: fresh.display.peakingSensitivity, range: 0...1)
        let peaks = display.peaking != .off

        SettingsTileSection(.manualFocus, notes: [Self.depthNote(caps: caps, settings: model.settings)]) {
            // It enlarges the frame while the lens is focused by hand, which some cameras can't do, and All lenses
            // doesn't: it runs on autofocus.
            SettingsChoiceTile(.magnifier, "Focus magnifier", options: FocusMagnifier.allCases, selection: magnifier,
                               title: \.title, tone: .of(magnifier, default: fresh.focusOptions.magnifier, off: .off),
                               detail: "Enlarges the frame while you focus by hand.",
                               isEnabled: caps.supportsManualFocus,
                               reason: model.allLensesActive ? TileReason.offWithAllLenses
                                   : TileReason.notOnCamera) { power in
                model.updateSettings { $0.focusOptions.magnifier = power }
            }
            SettingsChoiceTile(.peaking, "Focus peaking", options: PeakingMode.allCases, selection: display.peaking,
                               title: \.title,
                               tone: .of(display.peaking, default: fresh.display.peaking, off: .off),
                               detail: "Outlines the edges in focus.") { mode in
                model.updateSettings { $0.display.peaking = mode }
            }
            // Always in the grid, so turning peaking on lights them where they stand.
            SettingsSwatchTile(.peakingColor, "Peaking color", options: PeakingColor.allCases,
                               selection: display.peakingColor, name: \.title,
                               color: { SettingsPeakingSwatch.paint($0) },
                               tone: display.peakingColor == fresh.display.peakingColor ? .plain : .set,
                               isEnabled: peaks, reason: "Peaking off") { color in
                model.updateSettings { $0.display.peakingColor = color }
            } swatch: { color, isOn in
                SettingsPeakingSwatch(color: SettingsPeakingSwatch.paint(color), isOn: isOn)
            } extra: {
                EmptyView()
            }
            SettingsChoiceTile(.peakingLevel, "Peaking level", options: level.options,
                               selection: level.selection, title: { Self.levelTitle($0) },
                               tone: level.selection == fresh.display.peakingSensitivity ? .plain : .set,
                               isEnabled: peaks, reason: "Peaking off") { picked in
                model.updateSettings { $0.display.peakingSensitivity = picked }
            }
        }
    }

    /// The peaking levels by name. The overlay reads the level as a sensitivity, so High outlines the most edges.
    private static let levels: [(value: Double, title: String)] = [(0.25, "Low"), (0.5, "Mid"), (0.75, "High")]

    /// Low, Mid or High; a level the old slider saved between them reads as a percent.
    private static func levelTitle(_ level: Double) -> String {
        levels.first(where: { $0.value == level })?.title ?? Formatting.percent(level)
    }

    /// Depth delivery rebuilds the capture pipeline at every zoom change, so the model doesn't offer the magnifier
    /// then (magnifierOffered). It goes by what the photo output is set up for: PNG and TIFF ask for no depth, and
    /// VIDEO takes the photo output out, so the magnifier works there.
    private static func depthNote(caps: CameraCapabilities, settings: CameraSettings) -> String? {
        // Not while All lenses runs: its photos take no depth, whatever the setting says.
        let holds = settings.mode != .video && !caps.runsAllLenses && DeviceOptions(settings: settings).depth
            && caps.depthSupported
        return holds ? "The magnifier is off while Depth is on." : nil
    }
}

/// One peaking color: a bead of it with a rim that shows on any background, ringed in the accent when chosen.
private struct SettingsPeakingSwatch: View {
    let color: Color
    let isOn: Bool

    var body: some View {
        Circle()
            .fill(color)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
            .frame(width: 26, height: 26)
            .padding(4)
            .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 2).opacity(isOn ? 1 : 0))
            .animation(Theme.Motion.fade, value: isOn)
    }

    /// The color the overlay draws edges in.
    static func paint(_ color: PeakingColor) -> Color {
        let rgba = color.rgba
        return Color(red: Double(rgba.r) / 255, green: Double(rgba.g) / 255, blue: Double(rgba.b) / 255)
    }
}

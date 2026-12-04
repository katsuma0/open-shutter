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

        SettingsTileSection(.autofocus, notes: Self.notes(caps: caps)) {
            SettingsChoiceTile(.focusRange, "Focus range", options: FocusRange.allCases, selection: focus.range,
                               title: \.title, tone: focus.range == FocusRange.none ? .plain : .set,
                               isEnabled: caps.focusRangeRestrictionSupported) { range in
                model.updateSettings { $0.focusOptions.range = range }
            }
            SettingsToggleTile(.smoothFocus, "Smooth autofocus", model: model, setting: \.focusOptions.smooth,
                               isEnabled: caps.smoothFocusSupported)
            SettingsChoiceTile(.faceFocus, "Face-driven focus", options: TriState.allCases, selection: focus.faceDriven,
                               title: \.title, tone: .of(focus.faceDriven),
                               isEnabled: caps.faceDrivenAutoFocusSupported) { state in
                model.updateSettings { $0.focusOptions.faceDriven = state }
            }
            SettingsToggleTile(.tracking, "Subject tracking", model: model, setting: \.focusOptions.continuousTracking,
                               isEnabled: caps.continuousAFTrackingSupported)
        }
    }

    private static func notes(caps: CameraCapabilities) -> [String?] {
        var unavailable = UnavailableFeatures()
        unavailable.note("focus range", supported: caps.focusRangeRestrictionSupported)
        unavailable.note("smooth autofocus", supported: caps.smoothFocusSupported)
        unavailable.note("face-driven focus", supported: caps.faceDrivenAutoFocusSupported)
        unavailable.noteFromIOS27("subject tracking", supported: caps.continuousAFTrackingSupported)
        return [unavailable.text]
    }
}

/// The magnifier, and peaking with its color and level, which show only while peaking is on.
private struct ManualFocusTiles: View {
    let model: CameraModel

    var body: some View {
        let magnifier = model.settings.focusOptions.magnifier
        let display = model.settings.display
        let caps = model.capabilities
        let fresh = CameraSettings.default

        SettingsTileSection(.manualFocus, notes: Self.notes(caps: caps, depth: model.settings.capture.depth)) {
            // It enlarges the frame while the lens is focused by hand, which some cameras can't do.
            SettingsChoiceTile(.magnifier, "Focus magnifier", options: FocusMagnifier.allCases, selection: magnifier,
                               title: \.title, tone: .of(magnifier, default: fresh.focusOptions.magnifier, off: .off),
                               isEnabled: caps.supportsManualFocus) { power in
                model.updateSettings { $0.focusOptions.magnifier = power }
            }
            SettingsChoiceTile(.peaking, "Focus peaking", options: PeakingMode.allCases, selection: display.peaking,
                               title: \.title,
                               tone: .of(display.peaking, default: fresh.display.peaking, off: .off)) { mode in
                model.updateSettings { $0.display.peaking = mode }
            }
            if display.peaking != .off {
                SettingsSwatchTile(.peakingColor, "Peaking color", options: PeakingColor.allCases,
                                   selection: display.peakingColor, name: \.title,
                                   color: { SettingsPeakingSwatch.paint($0) },
                                   tone: display.peakingColor == fresh.display.peakingColor ? .plain : .set) { color in
                    model.updateSettings { $0.display.peakingColor = color }
                } swatch: { color, isOn in
                    SettingsPeakingSwatch(color: SettingsPeakingSwatch.paint(color), isOn: isOn)
                } extra: {
                    EmptyView()
                }
                SettingsSliderTile(.peakingLevel, "Peaking level", value: display.peakingSensitivity, range: 0...1,
                                   step: 0.05, standard: fresh.display.peakingSensitivity,
                                   format: Formatting.percent) { level in
                    model.updateSettings { $0.display.peakingSensitivity = level }
                }
            }
        }
    }

    private static func notes(caps: CameraCapabilities, depth: Bool) -> [String?] {
        var unavailable = UnavailableFeatures()
        unavailable.note("focus magnifier", supported: caps.supportsManualFocus)
        return [
            "The magnifier enlarges the frame while you focus by hand. Peaking outlines the edges in focus.",
            // Depth delivery rebuilds the capture pipeline at every zoom change, so the model doesn't offer it then.
            depth && caps.depthSupported ? "The magnifier is off while Depth is on." : nil,
            unavailable.text,
        ]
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
            .animation(Theme.fade, value: isOn)
    }

    /// The color the overlay draws edges in.
    static func paint(_ color: PeakingColor) -> Color {
        let rgba = color.rgba
        return Color(red: Double(rgba.r) / 255, green: Double(rgba.g) / 255, blue: Double(rgba.b) / 255)
    }
}

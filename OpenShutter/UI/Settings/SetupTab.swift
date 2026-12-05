import SwiftUI
import CameraCore

/// SETUP: how the camera handles. The buttons and Camera Control, how the controls feel, accessibility, what the
/// camera keeps between launches, the tools that read rather than set, and About with the reset.
struct SetupTab: View {
    let model: CameraModel

    var body: some View {
        SettingsTabPage(.setup) {
            ButtonTiles(model: model)
            HapticTiles(model: model)
            AccessibilityTiles(model: model)
            PreserveTiles(model: model)
            ToolTiles(model: model)
            AboutTiles(model: model)
        }
    }
}

// MARK: - Buttons

/// What the volume buttons do in the camera, Camera Control's list, and lens switching while zooming.
private struct ButtonTiles: View {
    let model: CameraModel

    /// Which press raises which of iOS's two button events is for a phone to confirm. If a Camera Control click
    /// turns out to follow Volume up, this line moves to that tile.
    static let cameraControlNote = "A Camera Control click does what Volume down does."

    var body: some View {
        let controls = model.settings.controls
        let caps = model.capabilities
        let fresh = CameraSettings.default.controls

        SettingsTileSection(.buttons) {
            // One system interaction carries the volume buttons and the Camera Control click, with one switch for
            // all of them, so a single switch here covers both. The tiles after it say what each press does.
            SettingsToggleTile(.hardwareButtons, "Use hardware buttons", model: model,
                               setting: \.controls.volumeShutter)
            SettingsChoiceTile(.volumeUp, "Volume up", options: HardwareButtonAction.allCases,
                               selection: controls.volumeUpAction, title: \.title,
                               tone: controls.volumeUpAction == fresh.volumeUpAction ? .plain : .set,
                               isEnabled: controls.volumeShutter, reason: "Buttons off") { action in
                model.updateSettings { $0.controls.volumeUpAction = action }
            }
            // On a phone with Camera Control, the line under the strip says its click does the same.
            SettingsChoiceTile(.volumeDown, "Volume down", options: HardwareButtonAction.allCases,
                               selection: controls.volumeDownAction, title: \.title,
                               tone: controls.volumeDownAction == fresh.volumeDownAction ? .plain : .set,
                               detail: caps.supportsCameraControls ? Self.cameraControlNote : nil,
                               isEnabled: controls.volumeShutter, reason: "Buttons off") { action in
                model.updateSettings { $0.controls.volumeDownAction = action }
            }
            // An iPhone without Camera Control has nothing to set here. The saved list stays for one that has it.
            if caps.supportsCameraControls {
                SettingsLinkTile(.cameraControl, "Camera Control", value: CameraControlItemsView.summary(model),
                                 tone: .plain, page: .cameraControl)
            }
            SettingsToggleTile(.lensSwitching, "Switch lenses while zooming", model: model,
                               setting: \.controls.autoLensSwitching)
        }
    }
}

// MARK: - Haptics

private struct HapticTiles: View {
    let model: CameraModel

    var body: some View {
        let controls = model.settings.controls
        let choice = controls.haptics ? HapticsChoice(controls.hapticStrength) : .off

        SettingsTileSection(.haptics) {
            // The new strength plays itself once it is set, so the pick has no selection tick of its own.
            SettingsChoiceTile(.haptics, "Haptics", options: HapticsChoice.allCases, selection: choice,
                               title: \.title, tone: .of(choice, default: .normal, off: .off), ticks: false) { picked in
                setHaptics(picked)
            }
            SettingsToggleTile(.selectionTicks, "Selection ticks", model: model, setting: \.controls.dialTicks,
                               isEnabled: controls.haptics, reason: "Haptics off")
            // Two ways to tick on every iPhone, so a tap switches between them.
            SettingsChoiceTile(.zoomTicks, "Zoom ticks", options: ZoomTickStyle.allCases,
                               selection: controls.zoomTicks, title: \.title,
                               tone: controls.zoomTicks == CameraSettings.default.controls.zoomTicks ? .plain : .set,
                               isEnabled: controls.haptics, reason: "Haptics off", flips: true) { style in
                model.updateSettings { $0.controls.zoomTicks = style }
            }
        }
    }

    /// Off is the old haptics switch and the strength is kept beside it, so a save from before means the same, and
    /// turning haptics back on brings the strength back.
    private func setHaptics(_ choice: HapticsChoice) {
        model.updateSettings { settings in
            if let strength = choice.strength {
                settings.controls.haptics = true
                settings.controls.hapticStrength = strength
            } else {
                settings.controls.haptics = false
            }
        }
        // The new strength, felt at once.
        Haptics.tap()
    }
}

/// The Haptics choices: off, or on at a strength.
private enum HapticsChoice: Hashable, CaseIterable {
    case off, light, normal, strong

    init(_ strength: HapticStrength) {
        switch strength {
        case .light: self = .light
        case .normal: self = .normal
        case .strong: self = .strong
        }
    }

    var strength: HapticStrength? {
        switch self {
        case .off: return nil
        case .light: return .light
        case .normal: return .normal
        case .strong: return .strong
        }
    }

    var title: String {
        strength?.title ?? "Off"
    }
}

// MARK: - Accessibility

/// Small options that make the camera easier to see, reach and follow. iOS's own Bold Text, Reduce Transparency,
/// Increase Contrast and VoiceOver apply without them.
private struct AccessibilityTiles: View {
    let model: CameraModel

    var body: some View {
        let systemReducesMotion = AppearanceStore.shared.systemReducesMotion

        SettingsTileSection(.accessibility) {
            SettingsToggleTile(.largerText, "Larger camera text", model: model,
                               setting: \.accessibility.largerLabels)
            SettingsToggleTile(.solidButtons, "Solid buttons", model: model, setting: \.accessibility.solidControls,
                               hint: "Puts a dark backing behind the camera's buttons.")
            // The in-app switch adds nothing while iOS already keeps the camera still.
            SettingsToggleTile(.reduceMotion, "Reduce motion", model: model, setting: \.accessibility.reduceMotion,
                               isEnabled: !systemReducesMotion, reason: "On in iOS")
            SettingsToggleTile(.leftHanded, "Left-handed", model: model, setting: \.accessibility.leftHanded)
            SettingsToggleTile(.speakStatus, "Speak status", model: model, setting: \.accessibility.speakStatus,
                               hint: "Reads out the countdown and long shots.")
        }
    }
}

// MARK: - Preserve settings

/// What the camera keeps from last time when Open Shutter starts, as in iOS's Camera settings. Each one off starts
/// its part where a fresh install does, which its hint names. The names say Keep, so On reads as keeping, not as a
/// state of the camera.
private struct PreserveTiles: View {
    let model: CameraModel

    var body: some View {
        SettingsTileSection(.preserve) {
            SettingsToggleTile(.keepMode, "Keep mode", model: model, setting: \.startup.keepMode,
                               spoken: "Keep camera mode", hint: "Off opens in Photo.")
            SettingsToggleTile(.keepLens, "Keep lens and zoom", model: model, setting: \.startup.keepLensAndZoom,
                               hint: "Off opens at 1\u{00D7}.")
            SettingsToggleTile(.keepExposure, "Keep exposure", model: model, setting: \.startup.keepBrightness,
                               hint: "Off opens with exposure at 0.")
        }
    }
}

// MARK: - Tools

/// Pages that read rather than set: a photo's own data, and everything the current camera reports to apps.
private struct ToolTiles: View {
    let model: CameraModel

    var body: some View {
        SettingsTileSection(.tools) {
            SettingsLinkTile(.photoInfo, "Photo info", value: "Metadata", tone: .plain, page: .photoInfo)
            SettingsLinkTile(.thisCamera, "This camera", value: Self.summary(model.capabilities), tone: .plain,
                             page: .thisCamera)
        }
    }

    /// The lens by focal length and aperture, "24 mm · f/1.78". Its name and the active format are on the page.
    private static func summary(_ capabilities: CameraCapabilities) -> String {
        let lens = capabilities.lens
        let range = capabilities.exposure.aperture
        let aperture = capabilities.supportsVariableAperture
            ? ApertureScale.label(range.lowerBound) + "\u{2013}" + ApertureScale.compactLabel(range.upperBound)
            : ApertureScale.label(lens.aperture)
        return [LensMath.focalLengthLabel(lens.equivalentFocalLength), aperture].joined(separator: " \u{00B7} ")
    }
}

// MARK: - About

private struct AboutTiles: View {
    let model: CameraModel

    var body: some View {
        let note = model.allowsManualShutter ? nil : "Manual shutter needs an iPhone 18 Pro."

        SettingsTileSection(.about, notes: [note]) {
            SettingsInfoTile(.version, "Version", value: Self.version)
            // Every iPhone that runs the app takes the night shot and the long exposures; manual shutter speeds need
            // the iPhone 18 Pro (CameraModel.allowsManualShutter), which the note names only where it matters.
            SettingsInfoTile(.thisIPhone, "This iPhone",
                             value: model.allowsManualShutter ? "Every feature" : "No manual shutter")
            if model.isSimulated {
                SettingsInfoTile(.simulated, "Camera", value: "Simulated")
            }
            ResetTile(model: model)
        }
    }

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return short }
        return "\(short) (\(build))"
    }()
}

/// Reset all settings, after a question. Photos, the custom setups and the accessibility options stay. The values
/// ease back together, and the tile answers with Done for a moment.
private struct ResetTile: View {
    let model: CameraModel

    @Environment(SettingsMenuState.self) private var menu
    @State private var isConfirming = false
    /// Done in place of All settings, for a moment after a reset.
    @State private var didReset = false
    @State private var doneBeat: Task<Void, Never>?

    var body: some View {
        Button {
            isConfirming = true
        } label: {
            SettingsTileFace(item: .reset, label: "Reset", value: didReset ? "Done" : "All settings", tone: .plain,
                             valueColor: didReset ? Theme.primaryText : Theme.recording)
        }
        .buttonStyle(TilePressStyle())
        .id(SettingsItem.reset)
        .accessibilityLabel("Reset all settings")
        .accessibilityValue(didReset ? "Done" : "")
        .accessibilityHint("Asks before it resets.")
        .settingsRevealFocus(.reset)
        .confirmationDialog("Reset all settings?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Reset", role: .destructive, action: resetAll)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Photos, custom setups and accessibility options are kept.")
        }
        .onDisappear {
            doneBeat?.cancel()
            doneBeat = nil
            didReset = false
        }
    }

    private func resetAll() {
        let formats = model.capabilities.formats
        menu.close()
        // One change, so every value on the tabs and the accent ease back together.
        withAnimation(Theme.Motion.rows) {
            model.updateSettings { settings in
                // The look and the button mapping start over with the rest. The interface options stay where they
                // are, because updateSettings keeps them.
                var fresh = CameraSettings.default
                // Accessibility options are what someone needs to use the app at all, so a reset never takes them
                // away.
                fresh.accessibility = settings.accessibility
                // The setups are the person's own work, kept to come back to: a reset of the camera leaves them.
                fresh.setups = settings.setups
                // Mode, lens and zoom say where the camera is, not how it is set up; resetting them would make the
                // preview jump to another lens behind the sheet.
                fresh.mode = settings.mode
                fresh.lensID = settings.lensID
                fresh.zoom = settings.zoom
                // The default 4K 30 isn't on every lens, and the saved values should say what VIDEO really records.
                fresh.video = VideoFormatChoices.fitted(fresh.video, formats: formats)
                settings = fresh
            }
        }
        // An open dial would keep editing a value that just went back to auto, or a tint that no longer applies.
        model.activeDial = nil
        Haptics.success()
        // Done rolls in on the tile, then All settings rolls back.
        doneBeat?.cancel()
        didReset = true
        doneBeat = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            didReset = false
        }
    }
}

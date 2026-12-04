import SwiftUI
import CameraCore

/// The tabs across the top of Settings, as a camera's menu has them: what a shot is, how it focuses, how it is
/// exposed, what the screen shows, video, and the camera's own setup.
enum SettingsTab: Int, CaseIterable, Identifiable, Hashable {
    case shoot, focus, exposure, display, video, setup

    var id: Int { rawValue }

    /// Sentence case, as VoiceOver and the search say it; the tab draws it in small capitals.
    var title: String {
        switch self {
        case .shoot: return "Shoot"
        case .focus: return "Focus"
        case .exposure: return "Exposure"
        case .display: return "Display"
        case .video: return "Video"
        case .setup: return "Setup"
        }
    }

    /// A thin symbol over the name.
    var symbol: String {
        switch self {
        case .shoot: return "camera"
        case .focus: return "scope"
        case .exposure: return "plusminus.circle"
        case .display: return "viewfinder"
        case .video: return "video"
        case .setup: return "wrench.and.screwdriver"
        }
    }
}

/// A group of tiles under its small caps header, in the tab it belongs to.
enum SettingsSection: Hashable {
    case setups, photo, capture, details
    case autofocus, manualFocus
    case autoExposure, tone, nightShot, longExposure
    case framing, viewfinder, look
    case videoFormat, videoImage, sound
    case buttons, haptics, accessibility, preserve, tools, about

    var title: String {
        switch self {
        case .setups: return "Custom setups"
        case .photo: return "Photo"
        case .capture: return "Capture"
        case .details: return "Photo details"
        case .autofocus: return "Autofocus"
        case .manualFocus: return "Manual focus"
        case .autoExposure: return "Auto exposure"
        case .tone: return "Tone"
        case .nightShot: return "Night shot"
        case .longExposure: return "Long exposure"
        case .framing: return "Framing"
        case .viewfinder: return "Viewfinder"
        case .look: return "Look"
        case .videoFormat: return "Format"
        case .videoImage: return "Image"
        case .sound: return "Sound"
        case .buttons: return "Buttons"
        case .haptics: return "Haptics"
        case .accessibility: return "Accessibility"
        case .preserve: return "Preserve settings"
        case .tools: return "Tools"
        case .about: return "About"
        }
    }

    var tab: SettingsTab {
        switch self {
        case .setups, .photo, .capture, .details: return .shoot
        case .autofocus, .manualFocus: return .focus
        case .autoExposure, .tone, .nightShot, .longExposure: return .exposure
        case .framing, .viewfinder, .look: return .display
        case .videoFormat, .videoImage, .sound: return .video
        case .buttons, .haptics, .accessibility, .preserve, .tools, .about: return .setup
        }
    }

    /// Where a search result says the setting is: "Exposure · Night shot".
    var place: String { "\(tab.title) \u{00B7} \(title)" }
}

/// Every tile by name: where a search leads, which tile a pulse lights and whose picker is open.
enum SettingsItem: Hashable {
    case setup(Int)
    case aspect, format, quality, raw, resolution, processing
    case livePhoto, depth, constantColor, lensCorrection, mirrorFront, silentShutter, fasterShooting
    case location, photoDetails
    case focusRange, smoothFocus, faceFocus, tracking, magnifier, peaking, peakingColor, peakingLevel
    case slowestShutter, metering, faceExposure, apertureSpeed, lowLightBoost, toneMapping
    case nightStability, nightAlign, nightMaxISO, batterySaver, blend, longAlign, bulbLimit
    case grid, level, histogram, readout, steadySign, zebras, zebraLevel, falseColor, appearance, accent
    case videoResolution, frameRate, codec, colorMode, stabilization, videoHDR, lowLightNoise, shutterAngle
    case sound, audioPlayback, windNoise
    case hardwareButtons, volumeUp, volumeDown, cameraControl, lensSwitching
    case haptics, selectionTicks, zoomTicks
    case largerText, solidButtons, reduceMotion, leftHanded, speakStatus
    case keepMode, keepLens, keepExposure
    case photoInfo, thisCamera
    case version, thisIPhone, simulated, reset

    var section: SettingsSection {
        switch self {
        case .setup: return .setups
        case .aspect, .format, .quality, .raw, .resolution, .processing: return .photo
        case .livePhoto, .depth, .constantColor, .lensCorrection, .mirrorFront, .silentShutter, .fasterShooting:
            return .capture
        case .location, .photoDetails: return .details
        case .focusRange, .smoothFocus, .faceFocus, .tracking: return .autofocus
        case .magnifier, .peaking, .peakingColor, .peakingLevel: return .manualFocus
        case .slowestShutter, .metering, .faceExposure, .apertureSpeed: return .autoExposure
        case .lowLightBoost, .toneMapping: return .tone
        case .nightStability, .nightAlign, .nightMaxISO, .batterySaver: return .nightShot
        case .blend, .longAlign, .bulbLimit: return .longExposure
        case .grid, .level: return .framing
        case .histogram, .readout, .steadySign, .zebras, .zebraLevel, .falseColor: return .viewfinder
        case .appearance, .accent: return .look
        case .videoResolution, .frameRate, .codec, .colorMode: return .videoFormat
        case .stabilization, .videoHDR, .lowLightNoise, .shutterAngle: return .videoImage
        case .sound, .audioPlayback, .windNoise: return .sound
        case .hardwareButtons, .volumeUp, .volumeDown, .cameraControl, .lensSwitching: return .buttons
        case .haptics, .selectionTicks, .zoomTicks: return .haptics
        case .largerText, .solidButtons, .reduceMotion, .leftHanded, .speakStatus: return .accessibility
        case .keepMode, .keepLens, .keepExposure: return .preserve
        case .photoInfo, .thisCamera: return .tools
        case .version, .thisIPhone, .simulated, .reset: return .about
        }
    }

    var tab: SettingsTab { section.tab }

    /// A tile with a picker under it, so a search for it opens there with the value in use lit. Switches, links,
    /// facts and Reset have none, and neither do Resolution and Zoom ticks, whose two values switch on a tap. Every
    /// case is listed, so a new tile has to say which it is.
    var hasPicker: Bool {
        switch self {
        case .setup, .aspect, .format, .quality, .raw, .processing,
             .focusRange, .faceFocus, .magnifier, .peaking, .peakingColor, .peakingLevel,
             .slowestShutter, .metering, .faceExposure, .apertureSpeed,
             .nightStability, .nightMaxISO, .blend, .bulbLimit,
             .grid, .histogram, .zebraLevel, .appearance, .accent,
             .videoResolution, .frameRate, .codec, .colorMode, .stabilization, .videoHDR,
             .volumeUp, .volumeDown, .haptics:
            return true
        case .resolution, .zoomTicks,
             .livePhoto, .depth, .constantColor, .lensCorrection, .mirrorFront, .silentShutter, .fasterShooting,
             .location, .photoDetails,
             .smoothFocus, .tracking,
             .lowLightBoost, .toneMapping, .nightAlign, .batterySaver, .longAlign,
             .level, .readout, .steadySign, .zebras, .falseColor,
             .lowLightNoise, .shutterAngle, .sound, .audioPlayback, .windNoise,
             .hardwareButtons, .cameraControl, .lensSwitching, .selectionTicks,
             .largerText, .solidButtons, .reduceMotion, .leftHanded, .speakStatus,
             .keepMode, .keepLens, .keepExposure,
             .photoInfo, .thisCamera,
             .version, .thisIPhone, .simulated, .reset:
            return false
        }
    }
}

/// The pages Settings pushes, for what is too long for a tile's picker: a list to order, text to type, a tool.
enum SettingsPage: Hashable {
    case cameraControl, photoDetails, photoInfo, thisCamera

    var title: String {
        switch self {
        case .cameraControl: return "Camera Control"
        case .photoDetails: return "Name and copyright"
        case .photoInfo: return "Photo info"
        case .thisCamera: return "This camera"
        }
    }

    /// The section whose tile leads to the page.
    var section: SettingsSection {
        switch self {
        case .cameraControl: return .buttons
        case .photoDetails: return .details
        case .photoInfo, .thisCamera: return .tools
        }
    }
}

/// The page for a value pushed onto the Settings stack.
struct SettingsDestination: View {
    let page: SettingsPage
    let model: CameraModel

    var body: some View {
        switch page {
        case .cameraControl: CameraControlItemsView(model: model)
        case .photoDetails: PhotoDetailsView(model: model)
        case .photoInfo: PhotoInfoToolView()
        case .thisCamera: CapabilitiesView(capabilities: model.capabilities)
        }
    }
}

/// A search result's tile, lit for a moment. Its own value each time, so the same tile found twice lights twice.
struct SettingsPulse: Equatable {
    let item: SettingsItem
    let id = UUID()
}

/// What the menu is showing: the tab, the one picker open under its tile, and the tile a search led to. One per
/// sheet, in the environment, so a tile reads only the part it needs.
@MainActor
@Observable
final class SettingsMenuState {
    /// The tab on screen. A picker open on another tab closes, so coming back finds the tiles as they were left.
    var tab: SettingsTab {
        didSet {
            guard tab != oldValue else { return }
            Self.lastTab = tab
            if let open = expanded, open.tab != tab { expanded = nil }
            Haptics.tick()
        }
    }

    /// The tile whose picker is open under it; one at a time, like a camera's menu.
    private(set) var expanded: SettingsItem? = nil
    /// The tile a search led to, lit for a moment.
    private(set) var pulse: SettingsPulse? = nil

    /// Settings opens on the tab it was closed on, while the app runs, as a camera's menu does.
    private static var lastTab: SettingsTab = .shoot
    /// A tile the next Settings opens on, with its picker open and lit, once. The camera's aspect strip sends its
    /// Custom… here, as the side fields are in the Aspect ratio tile's picker.
    static var nextReveal: SettingsItem?

    init() {
        if let item = Self.nextReveal {
            // Set in init, so the tab shows no slide and plays no tick.
            Self.nextReveal = nil
            Self.lastTab = item.tab
            tab = item.tab
            expanded = item
            pulse = SettingsPulse(item: item)
        } else {
            tab = Self.lastTab
        }
    }

    func isOpen(_ item: SettingsItem) -> Bool { expanded == item }

    /// A tap on a tile with choices: its picker grows out of it, or folds back into it. Another open one folds away.
    func toggle(_ item: SettingsItem) {
        withAnimation(Theme.Motion.grow) {
            expanded = expanded == item ? nil : item
        }
    }

    func close() {
        guard expanded != nil else { return }
        withAnimation(Theme.Motion.grow) { expanded = nil }
    }

    /// A search result: the tile's tab, its picker open where it has one, and a brief light on the tile. The tab
    /// changes without a slide, behind the search that is closing.
    func reveal(_ item: SettingsItem, opening: Bool) {
        var instant = Transaction(animation: nil)
        instant.disablesAnimations = true
        withTransaction(instant) {
            tab = item.tab
            expanded = opening ? item : nil
        }
        pulse = SettingsPulse(item: item)
    }

    /// The light has gone out. A newer search's pulse stays.
    func pulseEnded(_ ended: SettingsPulse) {
        if pulse == ended { pulse = nil }
    }
}

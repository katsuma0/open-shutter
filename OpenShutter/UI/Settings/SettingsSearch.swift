import SwiftUI
import CameraCore

/// One searchable setting: its name as its tile shows it, other words people might type for it, and where it lives.
/// A static list rather than a walk of the views, so it costs nothing until someone types.
struct SettingsSearchEntry: Identifiable {
    enum Target: Hashable {
        /// The tile's tab comes up, the page scrolls to the tile and lights it for a moment.
        case tile(SettingsItem)
        /// A page of its own, pushed over the search.
        case page(SettingsPage)
    }

    /// Tiles that only exist on some iPhones or behind another setting, so the search never leads to a tab
    /// without them.
    enum Requirement {
        case silentShutter, cameraControl, quality, zebraLevel, peakingOptions, nightAlign
    }

    let title: String
    let keywords: [String]
    let target: Target
    /// The setting is inside the tile's picker, which opens with it.
    var opensPicker = false
    var requirement: Requirement? = nil

    var id: String { "\(title)|\(place)" }

    /// Where the result says it is: "Exposure · Night shot".
    var place: String {
        switch target {
        case .tile(let item): return item.section.place
        case .page(let page): return page.section.place
        }
    }

    func matches(_ query: String) -> Bool {
        title.localizedStandardContains(query) || keywords.contains { $0.localizedStandardContains(query) }
    }

    @MainActor
    func isAvailable(on model: CameraModel) -> Bool {
        switch requirement {
        case nil: return true
        // Each mirrors the condition its tab shows the tile under.
        case .silentShutter:
            // The tile is left out in VIDEO, where no photo capabilities are reported.
            return model.settings.mode != .video && model.capabilities.shutterSoundSuppressionSupported
        case .cameraControl: return model.capabilities.supportsCameraControls
        case .quality: return PhotoFormatChoice(model.settings.capture).takesQualitySlider
        case .zebraLevel: return model.settings.display.zebras
        case .peakingOptions: return model.settings.display.peaking != .off
        case .nightAlign: return model.settings.night.stability != .tripod
        }
    }
}

extension SettingsSearchEntry {
    private static func tile(_ item: SettingsItem, _ title: String, _ keywords: [String] = [],
                             opensPicker: Bool = false, requirement: Requirement? = nil) -> SettingsSearchEntry {
        SettingsSearchEntry(title: title, keywords: keywords, target: .tile(item), opensPicker: opensPicker,
                            requirement: requirement)
    }

    private static func page(_ page: SettingsPage, _ title: String, _ keywords: [String] = [],
                             requirement: Requirement? = nil) -> SettingsSearchEntry {
        SettingsSearchEntry(title: title, keywords: keywords, target: .page(page), requirement: requirement)
    }

    /// In the order the tabs and their tiles come, so a word that hits several settings lists them as Settings
    /// does. Every setting is here, under the name its tile shows.
    static let all: [SettingsSearchEntry] = [
        // Shoot
        tile(.setup(0), "Custom setups", ["C1", "C2", "C3", "memory", "preset", "save", "recall"]),
        tile(.aspect, "Aspect ratio", ["crop", "shape", "4:3", "16:9", "square", "1:1"]),
        tile(.aspect, "Custom ratio", ["aspect", "cinema"], opensPicker: true),
        tile(.format, "Format", ["HEIF", "HEIC", "JPEG", "PNG", "TIFF", "file"]),
        tile(.quality, "Quality", ["compression"], requirement: .quality),
        tile(.raw, "RAW", ["ProRAW", "DNG"]),
        tile(.resolution, "Resolution", ["megapixels", "MP", "48", "12", "size", "photo"]),
        tile(.processing, "Processing", ["noise", "sharpening", "Deep Fusion"]),
        tile(.livePhoto, "Live Photo", ["motion"]),
        tile(.depth, "Depth", ["portrait"]),
        tile(.constantColor, "Constant color", ["flash"]),
        tile(.lensCorrection, "Lens correction", ["distortion"]),
        tile(.mirrorFront, "Mirror front camera", ["selfie", "flip"]),
        tile(.silentShutter, "Silent shutter", ["sound", "mute", "quiet"], requirement: .silentShutter),
        tile(.fasterShooting, "Prioritize faster shooting", ["speed", "burst"]),
        tile(.location, "Location tags", ["GPS", "place", "where"]),
        page(.photoDetails, "Your name", ["artist", "author", "metadata", "credit"]),
        page(.photoDetails, "Copyright", ["metadata", "credit"]),

        // Focus
        tile(.focusRange, "Focus range", ["near", "far", "macro"]),
        tile(.smoothFocus, "Smooth autofocus", ["AF"]),
        tile(.faceFocus, "Face-driven focus", ["faces", "AF"]),
        tile(.tracking, "Subject tracking", ["AF", "follow"]),
        tile(.magnifier, "Focus magnifier", ["punch in", "zoom", "manual focus"]),
        tile(.peaking, "Focus peaking", ["edges", "manual focus"]),
        tile(.peakingColor, "Peaking color", ["edges"], requirement: .peakingOptions),
        tile(.peakingLevel, "Peaking level", ["sensitivity", "edges"], requirement: .peakingOptions),

        // Exposure
        tile(.slowestShutter, "Slowest auto shutter", ["shutter limit", "blur"]),
        tile(.metering, "Metering area", ["meter", "spot"]),
        tile(.faceExposure, "Face-driven exposure", ["faces"]),
        tile(.apertureSpeed, "Aperture speed", ["iris"]),
        tile(.lowLightBoost, "Low light boost", ["dark"]),
        tile(.toneMapping, "Global tone mapping", ["tone"]),
        tile(.nightStability, "Tripod or handheld", ["stability", "night shot"]),
        tile(.nightAlign, "Align frames", ["stack", "handheld", "night shot"], requirement: .nightAlign),
        tile(.nightMaxISO, "Maximum ISO", ["noise", "night shot"]),
        tile(.batterySaver, "Battery saver", ["dim", "screen"]),
        tile(.blend, "Blend", ["long exposure", "trails", "real"]),
        tile(.longAlign, "Align frames", ["stack", "long exposure"]),
        tile(.bulbLimit, "Bulb limit", ["long exposure", "bulb"]),

        // Display
        tile(.grid, "Grid", ["thirds", "lines"]),
        tile(.level, "Level", ["horizon", "tilt"]),
        tile(.histogram, "Histogram", ["luma", "RGB"]),
        tile(.readout, "Exposure readout", ["readout", "ISO"]),
        tile(.steadySign, TopBarItem.steadySign.title, ["tripod", "shake", "still"]),
        tile(.zebras, "Zebras", ["clipping", "highlights"]),
        tile(.zebraLevel, "Zebra level", ["clipping"], requirement: .zebraLevel),
        tile(.falseColor, "False color", ["exposure", "brightness"]),
        tile(.appearance, "Appearance", ["dark", "light", "theme"]),
        tile(.accent, "Accent color", ["color", "tint", "yellow"]),

        // Video
        tile(.videoResolution, "Resolution", ["video", "4K", "1080p", "HD"]),
        tile(.frameRate, "Frame rate", ["fps", "slow motion", "24", "30", "60"]),
        tile(.codec, "Codec", ["HEVC", "H.264", "ProRes"]),
        tile(.colorMode, "Color", ["HDR", "Log", "Dolby Vision"]),
        tile(.stabilization, "Stabilization", ["steady", "shake"]),
        tile(.videoHDR, "Video HDR", ["dynamic range"]),
        tile(.lowLightNoise, "Low light noise reduction", ["noise"]),
        tile(.shutterAngle, "Show shutter angle", ["180", "degrees"]),
        tile(.sound, "Record sound", ["audio", "microphone", "mic"]),
        tile(.audioPlayback, "Allow audio playback", ["music"]),
        tile(.windNoise, "Wind noise reduction", ["audio", "wind"]),

        // Setup
        tile(.hardwareButtons, "Use hardware buttons", ["volume", "shutter"]),
        tile(.volumeUp, "Volume up", ["button"]),
        tile(.volumeDown, "Volume down", ["button"]),
        page(.cameraControl, "Camera Control", ["button", "slide"], requirement: .cameraControl),
        tile(.lensSwitching, "Switch lenses while zooming", ["zoom", "lens"]),
        tile(.haptics, "Haptics", ["vibration", "feedback"]),
        tile(.selectionTicks, "Selection ticks", ["haptics"]),
        tile(.zoomTicks, "Zoom ticks", ["haptics"]),
        tile(.largerText, "Larger camera text", ["font", "size", "bigger"]),
        tile(.solidButtons, "Solid buttons", ["contrast", "background"]),
        tile(.reduceMotion, "Reduce motion", ["animation"]),
        tile(.leftHanded, "Left-handed", ["hand", "layout"]),
        tile(.speakStatus, "Speak status", ["voice", "spoken", "countdown"]),
        tile(.keepMode, "Preserve settings", ["keep", "startup", "launch"]),
        tile(.keepMode, "Camera mode", ["keep", "startup"]),
        tile(.keepLens, "Lens and zoom", ["keep", "startup"]),
        tile(.keepExposure, "Exposure", ["keep", "startup", "brightness"]),
        page(.photoInfo, "Photo info", ["metadata", "EXIF", "remove location"]),
        page(.thisCamera, "This camera", ["capabilities", "formats", "lens"]),
        tile(.version, "Version", ["about", "build"]),
        tile(.thisIPhone, "This iPhone", ["about", "model", "manual shutter"]),
        tile(.reset, "Reset all settings", ["defaults", "restore"]),
    ]
}

/// What a search shows in place of the tabs: every matching setting, each beside the tab and group it is in. A tap
/// on a tile's setting ends the search on that tile, lit for a moment; one on a page opens the page.
struct SettingsSearchResults: View {
    let query: String
    let model: CameraModel
    let reveal: (SettingsSearchEntry) -> Void

    var body: some View {
        let hits = SettingsSearchEntry.all.filter { $0.matches(query) && $0.isAvailable(on: model) }
        List {
            ForEach(hits) { entry in
                switch entry.target {
                case .page(let page):
                    NavigationLink(value: page) {
                        LabeledContent(entry.title, value: entry.place)
                    }
                case .tile:
                    Button {
                        reveal(entry)
                    } label: {
                        LabeledContent(entry.title, value: entry.place)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(.primary)
                }
            }
        }
        .overlay {
            if hits.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }
}

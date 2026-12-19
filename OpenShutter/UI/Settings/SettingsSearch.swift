import SwiftUI
import CameraCore

/// One searchable setting: its name as its tile shows it, other words people might type for it, and where it lives.
/// A static list rather than a walk of the views, so it costs nothing until someone types.
struct SettingsSearchEntry: Identifiable {
    enum Target: Hashable {
        /// The tile's tab comes up, the page scrolls to the tile and lights it for a moment, with its picker open
        /// where it has one.
        case tile(SettingsItem)
        /// A page of its own, pushed over the search.
        case page(SettingsPage)
    }

    /// Tiles that only exist on some iPhones, so the search never leads to a tab without them. A tile that waits on
    /// another setting stays in its grid, dimmed, and needs none.
    enum Requirement {
        case silentShutter, cameraControl, apertureSpeed
    }

    let title: String
    let keywords: [String]
    let target: Target
    var requirement: Requirement? = nil
    /// The tile's picker opens with its text field ready to type, as Custom ratio's long side does.
    var focusesField = false

    var id: String { "\(title)|\(place)" }

    /// Where the result says it is: "Exposure · Night shot".
    var place: String {
        switch target {
        case .tile(let item): return item.section.place
        case .page(let page): return page.section.place
        }
    }

    /// How well the entry answers the typed words, 0 being best, or nil when it doesn't. Every word has to be in the
    /// title, a keyword or the place, in any order, so "night ISO" finds Maximum ISO under Night shot. The title
    /// then sets the order: the whole name, a name that starts with the query, one that holds it, one that holds
    /// every word, and last a match on the other words alone.
    func rank(_ words: [String]) -> Int? {
        guard !words.isEmpty else { return nil }
        let found = words.allSatisfy { word in
            title.localizedStandardContains(word) || place.localizedStandardContains(word)
                || keywords.contains { $0.localizedStandardContains(word) }
        }
        guard found else { return nil }
        let query = words.joined(separator: " ")
        if title.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame { return 0 }
        if title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil { return 1 }
        if title.localizedStandardContains(query) { return 2 }
        if words.allSatisfy({ title.localizedStandardContains($0) }) { return 3 }
        return 4
    }

    @MainActor
    func isAvailable(on model: CameraModel) -> Bool {
        switch requirement {
        case nil: return true
        // Each mirrors the condition its tab shows the tile under.
        case .silentShutter: return model.capabilities.shutterSoundSuppressionSupported
        case .cameraControl: return model.capabilities.supportsCameraControls
        case .apertureSpeed: return model.showsApertureSpeed
        }
    }
}

extension SettingsSearchEntry {
    /// The typed words. Spaces only separate them, so their order doesn't matter.
    static func queryWords(_ query: String) -> [String] {
        query.split(whereSeparator: { $0.isWhitespace }).map { String($0) }
    }

    /// What the query finds on this iPhone, best first, and in the order Settings shows them among equals.
    @MainActor
    static func hits(for query: String, on model: CameraModel) -> [SettingsSearchEntry] {
        let words = queryWords(query)
        var ranked: [(rank: Int, index: Int, entry: SettingsSearchEntry)] = []
        for (index, entry) in all.enumerated() {
            guard let rank = entry.rank(words), entry.isAvailable(on: model) else { continue }
            ranked.append((rank: rank, index: index, entry: entry))
        }
        ranked.sort { ($0.rank, $0.index) < ($1.rank, $1.index) }
        return ranked.map { $0.entry }
    }

    /// Settings the camera's own controls hold, which have no tile here. A search for one says where it is.
    private static let cameraHeld: [(words: [String], line: String)] = [
        (["white", "balance", "wb", "kelvin", "temperature", "tint"], "White balance is set on the camera."),
        (["timer", "interval", "bracket"], "The timer is set on the camera."),
        (["flash", "torch"], "Flash is set on the camera."),
    ]

    /// The line for each setting the camera holds that the query names, one under another; nil when it names none.
    /// A word counts once it is typed whole, or from its third letter while it is still being typed.
    static func cameraHeldLine(for query: String) -> String? {
        let typed = queryWords(query).map { $0.lowercased() }
        let lines = cameraHeld.filter { held in
            held.words.contains { word in
                typed.contains { $0.hasPrefix(word) || ($0.count >= 3 && word.hasPrefix($0)) }
            }
        }
        .map { $0.line }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func tile(_ item: SettingsItem, _ title: String, _ keywords: [String] = [],
                             requirement: Requirement? = nil, focusesField: Bool = false) -> SettingsSearchEntry {
        SettingsSearchEntry(title: title, keywords: keywords, target: .tile(item), requirement: requirement,
                            focusesField: focusesField)
    }

    private static func page(_ page: SettingsPage, _ title: String, _ keywords: [String] = [],
                             requirement: Requirement? = nil) -> SettingsSearchEntry {
        SettingsSearchEntry(title: title, keywords: keywords, target: .page(page), requirement: requirement)
    }

    /// The words for every custom setup slot. Each slot is listed under its own code, so "C3" goes straight to C3.
    private static let setupWords = ["custom setup", "memory", "preset", "save", "recall"]

    /// In the order the tabs and their tiles come, so a word that hits several settings lists them as Settings
    /// does. Every setting is here, under the name its tile shows.
    static let all: [SettingsSearchEntry] = [
        // Shoot
        tile(.setup(0), "C1", setupWords),
        tile(.setup(1), "C2", setupWords),
        tile(.setup(2), "C3", setupWords),
        tile(.aspect, "Aspect ratio", ["crop", "shape", "4:3", "16:9", "square", "1:1"]),
        tile(.aspect, "Custom ratio", ["aspect", "cinema"], focusesField: true),
        tile(.format, "Format", ["HEIF", "HEIC", "JPEG", "PNG", "TIFF", "file", "RAW only", "lossless"]),
        tile(.quality, "Quality", ["compression"]),
        tile(.raw, "RAW", ["ProRAW", "DNG"]),
        tile(.resolution, "Resolution", ["megapixels", "MP", "48", "12", "size", "photo"]),
        tile(.processing, "Processing", ["noise", "sharpening", "Deep Fusion"]),
        tile(.livePhoto, "Live Photo", ["motion"]),
        tile(.depth, "Depth", ["portrait"]),
        tile(.constantColor, "Constant color", ["flash", "white balance", "WB", "kelvin", "tint", "temperature"]),
        tile(.lensCorrection, "Lens correction", ["distortion"]),
        tile(.mirrorFront, "Mirror front camera", ["selfie", "flip"]),
        tile(.silentShutter, "Silent shutter", ["sound", "mute", "quiet"], requirement: .silentShutter),
        tile(.fasterShooting, "Prioritize faster shooting", ["speed", "burst"]),
        tile(.allLenses, "All lenses", ["every lens", "three lenses", "multi", "pick later"]),
        tile(.location, "Location tags", ["GPS", "place", "where"]),
        page(.photoDetails, "Name and copyright", ["your name", "artist", "author", "metadata", "credit"]),

        // Focus
        tile(.focusRange, "Focus range", ["near", "far", "macro"]),
        tile(.smoothFocus, "Smooth autofocus", ["AF"]),
        tile(.faceFocus, "Face-driven focus", ["faces", "AF"]),
        tile(.tracking, "Subject tracking", ["AF", "follow"]),
        tile(.magnifier, "Focus magnifier", ["punch in", "zoom", "manual focus"]),
        tile(.peaking, "Focus peaking", ["edges", "manual focus"]),
        tile(.peakingColor, "Peaking color", ["edges"]),
        tile(.peakingLevel, "Peaking level", ["sensitivity", "edges"]),

        // Exposure
        tile(.slowestShutter, "Slowest auto shutter", ["shutter limit", "blur"]),
        tile(.metering, "Metering area", ["meter", "spot"]),
        tile(.faceExposure, "Face-driven exposure", ["faces"]),
        tile(.apertureSpeed, "Aperture speed", ["iris"], requirement: .apertureSpeed),
        tile(.lowLightBoost, "Low light boost", ["dark"]),
        tile(.toneMapping, "Global tone mapping", ["tone"]),
        tile(.nightStability, "Tripod or handheld", ["stability", "night shot"]),
        tile(.nightAlign, "Align frames", ["stack", "handheld", "night shot"]),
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
        tile(.zebraLevel, "Zebra level", ["clipping"]),
        tile(.falseColor, "False color", ["exposure", "brightness"]),
        tile(.appearance, "Gallery look", ["appearance", "dark", "light", "theme"]),
        tile(.accent, "Accent color", ["color", "yellow"]),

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
        page(.cameraControl, "Camera Control",
             ["button", "slide", "white balance", "WB", "kelvin", "tint", "temperature"], requirement: .cameraControl),
        tile(.lensSwitching, "Switch lenses while zooming", ["zoom", "lens"]),
        tile(.haptics, "Haptics", ["vibration", "feedback"]),
        tile(.selectionTicks, "Selection ticks", ["haptics"]),
        tile(.zoomTicks, "Zoom ticks", ["haptics"]),
        tile(.largerText, "Larger camera text", ["font", "size", "bigger"]),
        tile(.solidButtons, "Solid buttons", ["contrast", "background"]),
        tile(.reduceMotion, "Reduce motion", ["animation"]),
        tile(.leftHanded, "Left-handed", ["hand", "layout"]),
        tile(.speakStatus, "Speak status", ["voice", "spoken", "countdown"]),
        tile(.keepMode, "Keep mode", ["preserve", "camera mode", "startup", "launch"]),
        tile(.keepLens, "Keep lens and zoom", ["preserve", "startup", "launch"]),
        tile(.keepExposure, "Keep exposure", ["preserve", "startup", "launch", "brightness"]),
        page(.photoInfo, "Photo info", ["metadata", "EXIF", "remove location"]),
        page(.thisCamera, "This camera", ["capabilities", "formats", "lens"]),
        tile(.version, "Version", ["about", "build"]),
        tile(.thisIPhone, "This iPhone", ["about", "model", "manual shutter"]),
        tile(.reset, "Reset all settings", ["defaults", "restore"]),
    ]
}

/// What a search shows over the tabs: the matching settings, best first, as tiles on the camera's black, each name
/// over where it lives. A tap on a tile's setting ends the search on that tile, with its picker open where it has
/// one; one on a page opens the page. A gray line above them says where the camera holds what was typed, or that
/// nothing matches.
struct SettingsSearchResults: View {
    let query: String
    let model: CameraModel
    let reveal: (SettingsSearchEntry) -> Void

    var body: some View {
        let hits = SettingsSearchEntry.hits(for: query, on: model)
        let message = Self.message(for: query, found: !hits.isEmpty)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Tile.spacing) {
                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                }
                ForEach(hits) { entry in
                    SettingsSearchRow(entry: entry, reveal: reveal)
                }
            }
            .padding(.horizontal, Theme.Tile.gutter)
            .padding(.top, 10)
            .padding(.bottom, 36)
        }
        .scrollDismissesKeyboard(.immediately)
        // Opaque, so the tabs waiting underneath never show through.
        .background(Theme.background.ignoresSafeArea())
    }

    /// Where the camera holds what was typed, or, with nothing found, that no setting matches. Spaces alone say
    /// nothing.
    private static func message(for query: String, found: Bool) -> String? {
        if let held = SettingsSearchEntry.cameraHeldLine(for: query) { return held }
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !found, !typed.isEmpty else { return nil }
        return "No setting matches \u{201C}\(typed)\u{201D}."
    }
}

/// One result, built like a tile: the setting's name in white over where it lives, in the tiles' small gray
/// capitals. A result that opens a page has the thin chevron its tile has.
private struct SettingsSearchRow: View {
    let entry: SettingsSearchEntry
    let reveal: (SettingsSearchEntry) -> Void

    var body: some View {
        switch entry.target {
        case .page(let page):
            NavigationLink(value: page) {
                face(leadsToPage: true)
            }
            .buttonStyle(TilePressStyle())
            .accessibilityHint("Opens \(page.title).")
        case .tile:
            Button {
                reveal(entry)
            } label: {
                face(leadsToPage: false)
            }
            .buttonStyle(TilePressStyle())
        }
    }

    private func face(leadsToPage: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(Theme.Tile.choiceFont)
                    .foregroundStyle(Theme.primaryText)
                    .multilineTextAlignment(.leading)
                Text(entry.place)
                    .tileLabel()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if leadsToPage {
                Image(systemName: "chevron.forward")
                    .font(.caption2.weight(.light))
                    .foregroundStyle(Theme.tertiaryText)
                    .accessibilityHidden(true)
            }
        }
        .padding(Theme.Tile.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface()
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    }
}

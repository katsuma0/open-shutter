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
    case livePhoto, depth, constantColor, lensCorrection, mirrorFront, silentShutter, fasterShooting, allLenses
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
        case .livePhoto, .depth, .constantColor, .lensCorrection, .mirrorFront, .silentShutter, .fasterShooting,
             .allLenses:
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
             .allLenses, .location, .photoDetails,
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

/// A tap on the tab already lit, which its page answers by going back to its top. Its own value each time, so a
/// second tap scrolls again.
struct SettingsTopRequest: Equatable {
    let tab: SettingsTab
    let id = UUID()
}

/// What the menu is showing: the tab, where the pages are between tabs, the one picker open under its tile, and the
/// tile a search led to. One per sheet, in the environment, so a tile reads only the part it needs.
@MainActor
@Observable
final class SettingsMenuState {
    /// The tab on screen. A picker open on another tab closes, so coming back finds the tiles as they were left. The
    /// tick belongs to the light over the tabs: a page passing halfway plays it, or the tap that asked for the tab,
    /// so the tab plays none as it lands.
    var tab: SettingsTab {
        didSet {
            guard tab != oldValue else { return }
            Self.lastTab = tab
            if let open = expanded, open.tab != tab { expanded = nil }
        }
    }

    /// The tile whose picker is open under it; one at a time, like a camera's menu.
    private(set) var expanded: SettingsItem? = nil
    /// The tile a search led to, lit for a moment.
    private(set) var pulse: SettingsPulse? = nil
    /// A tile whose picker holds a text field that takes the keyboard once it is there: the Aspect ratio tile's long
    /// side, for the camera's Custom… and the Custom ratio search. The field takes it once (takeFieldFocus(_:)).
    private(set) var fieldFocus: SettingsItem? = nil

    /// Where the pager is, in pages: 0 with Shoot in place, 5 with Setup, and between while a page slides. The light
    /// over the tabs follows it, so it moves with a finger rather than after the page lands. Only the tab bar reads
    /// it, so nothing else is drawn again as it moves.
    private(set) var pageProgress: Double = 0
    /// A tap on the lit tab, for its page to answer.
    private(set) var topRequest: SettingsTopRequest? = nil

    /// Where the pager sits on screen, which a page's place is measured against. Both are global, so the sheet's own
    /// motion moves them alike and leaves the measure as it was.
    @ObservationIgnored private var pagerFrame = CGRect.zero
    /// The page that reported last, measured again when the pager moves on its own.
    @ObservationIgnored private var lastPage: (tab: SettingsTab, frame: CGRect)? = nil
    /// Where the pages last said they were, and the tab that lit. Ticks are judged against these rather than against
    /// pageProgress, which the safety net also moves.
    @ObservationIgnored private var lastReport: Double = 0
    @ObservationIgnored private var reportedTab = 0
    /// When a report last moved, so the safety net leaves alone pages that are still under a finger or settling.
    @ObservationIgnored private var lastMove: ContinuousClock.Instant? = nil
    /// Until when the pages' reports leave the light and the ticks alone. A tap ticks as it is made, and the slide it
    /// starts is the safety net's to animate, on the tab curve as before, with no second tick as it passes halfway.
    @ObservationIgnored private var quietUntil = ContinuousClock.now

    /// Settings opens on the tab it was closed on, while the app runs, as a camera's menu does.
    private static var lastTab: SettingsTab = .shoot
    /// A tile the next Settings opens on, with its picker open and lit, once. The camera's aspect strip sends its
    /// Custom… here, as the side fields are in the Aspect ratio tile's picker. The sheet takes it as it appears
    /// (takeNextReveal()) rather than a menu as it is made: a copy of the sheet made and thrown away would use it up.
    static var nextReveal: SettingsItem?

    init() {
        tab = Self.lastTab
        // The light starts on the tab, with nothing to slide from.
        placeLight(on: tab)
    }

    /// The tile the camera asked the next Settings to open on, handed over once.
    static func takeNextReveal() -> SettingsItem? {
        defer { nextReveal = nil }
        return nextReveal
    }

    func isOpen(_ item: SettingsItem) -> Bool { expanded == item }

    /// A tap on a tile with choices: its picker grows out of it, or folds back into it. Another open one folds away.
    func toggle(_ item: SettingsItem) {
        dropFieldFocus()
        withAnimation(Theme.Motion.grow) {
            expanded = expanded == item ? nil : item
        }
    }

    func close() {
        dropFieldFocus()
        guard expanded != nil else { return }
        withAnimation(Theme.Motion.grow) { expanded = nil }
    }

    /// A search result: the tile's tab, its picker open where it has one, and a brief light on the tile. The tab
    /// changes without a slide, behind the search that is closing, and ticks if it is another tab, as a tap there
    /// would. With `focusesField`, a text field in the picker takes the keyboard once it is there. Without `ticks`,
    /// as the sheet comes up on a tile, there is no change of tab to feel.
    func reveal(_ item: SettingsItem, opening: Bool, focusesField: Bool = false, ticks: Bool = true) {
        if ticks, item.tab != tab { Haptics.tick() }
        var instant = Transaction(animation: nil)
        instant.disablesAnimations = true
        withTransaction(instant) {
            tab = item.tab
            expanded = opening ? item : nil
            // The tab's light is already in place when the search has faded.
            placeLight(on: item.tab)
        }
        let field: SettingsItem? = opening && focusesField ? item : nil
        if fieldFocus != field { fieldFocus = field }
        pulse = SettingsPulse(item: item)
    }

    /// Whether the picker of `item` was asked to put its field in focus. Answering yes spends the request, so the
    /// field takes the keyboard once.
    func takeFieldFocus(_ item: SettingsItem) -> Bool {
        guard fieldFocus == item else { return false }
        fieldFocus = nil
        return true
    }

    /// A tap moves on from a field a reveal asked for, so a picker opened by hand never raises the keyboard. Written
    /// only when set, as every write redraws whoever reads it.
    private func dropFieldFocus() {
        if fieldFocus != nil { fieldFocus = nil }
    }

    /// The light has gone out. A newer search's pulse stays.
    func pulseEnded(_ ended: SettingsPulse) {
        if pulse == ended { pulse = nil }
    }

    // MARK: Tabs and the light over them

    /// A page within the tabs, so one bouncing at either end carries the light no further than the end tab.
    static func clamped(_ progress: Double) -> Double {
        min(max(progress, 0), Double(SettingsTab.allCases.count - 1))
    }

    /// A tap on a tab ticks once, as it is made. The pages' reports stay quiet while the slide it starts runs, for a
    /// little longer than Theme.Motion.tab takes.
    func tickForTap() {
        Haptics.tick()
        quietUntil = .now.advanced(by: .milliseconds(400))
    }

    /// A tap on the lit tab.
    func requestTop() {
        topRequest = SettingsTopRequest(tab: tab)
    }

    /// Where the pager sits on screen. The page that reported last is measured again against it, in case it reported
    /// against the old place. The light only moves, with no slide and no tick, since the page's own next report is
    /// the one to trust; during a tap's slide it stays with the slide.
    func pagerMoved(to frame: CGRect) {
        pagerFrame = frame
        guard ContinuousClock.now >= quietUntil, let lastPage,
              let progress = place(of: lastPage.tab, frame: lastPage.frame),
              abs(progress - pageProgress) > 0.001 else { return }
        pageProgress = progress
    }

    /// Where a page sits on screen, reported as it moves. Every page on the pager gives the same answer, so any of
    /// them can report. The light moves with each report, and ticks as a page passes halfway, like a dial's detent.
    /// A report a page or more from the last is a jump (a search, or a tap further along), which slides the light
    /// there with no tick, since the search or the tap played one. One more than a quarter page from the last slides
    /// there too: it comes from a pager that reports only where a slide ends. While a tap's slide runs, a report only
    /// notes where the pages are.
    func pageMoved(_ page: SettingsTab, to frame: CGRect) {
        lastPage = (page, frame)
        guard let progress = place(of: page, frame: frame) else { return }
        let now = ContinuousClock.now
        let quiet = now < quietUntil
        let step = progress - lastReport
        lastReport = progress
        if abs(step) > 0.001 { lastMove = now }
        let lit = Int(Self.clamped(progress).rounded())
        if lit != reportedTab {
            reportedTab = lit
            if abs(step) < 1, !quiet { Haptics.tick() }
        }
        guard !quiet, abs(progress - pageProgress) > 0.001 else { return }
        if abs(step) > 0.25 {
            withAnimation(Theme.Motion.tab) { pageProgress = progress }
        } else {
            pageProgress = progress
        }
    }

    /// The tab has changed: a page has landed, or a tap asked for it. A light the pages haven't brought there goes
    /// there now: a tap's slide, or a pager that reports nothing or stops short, which gets a tick here if no report
    /// took it past halfway, so the bar works as it did before the pages reported. Pages that moved a moment ago are
    /// still under a finger or settling and bring the light themselves, so a pager that commits its tab before the
    /// page lands is left to them. The caller animates it.
    func lightLanded(on tab: SettingsTab) {
        let target = Double(tab.rawValue)
        guard abs(pageProgress - target) > 0.01 else { return }
        let now = ContinuousClock.now
        let tapped = now < quietUntil
        if !tapped, let lastMove, lastMove.duration(to: now) < .milliseconds(100) { return }
        if !tapped, reportedTab != tab.rawValue { Haptics.tick() }
        reportedTab = tab.rawValue
        pageProgress = target
    }

    /// Where the pages are, in pages, by one page's frame: its index, less how many page widths it sits right of the
    /// pager. Nil for a frame off the pager (a page laid out before it is placed, or the pager not yet measured),
    /// which says nothing about where the pages are.
    private func place(of page: SettingsTab, frame: CGRect) -> Double? {
        let pager = pagerFrame
        guard pager.width > 1, abs(frame.width - pager.width) < 1, abs(frame.minY - pager.minY) < 4 else { return nil }
        return Double(page.rawValue) - Double((frame.minX - pager.minX) / pager.width)
    }

    /// The light straight on a tab, with nothing to slide from.
    private func placeLight(on tab: SettingsTab) {
        pageProgress = Double(tab.rawValue)
        lastReport = Double(tab.rawValue)
        reportedTab = tab.rawValue
    }
}

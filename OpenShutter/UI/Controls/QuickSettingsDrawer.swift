import SwiftUI
import CameraCore

/// The quick settings, laid out like a camera's Q menu: a grid of tiles under the top bar, each a setting's name in
/// small capitals over its value, large. A value set by hand or a switch that is on is in the accent with its glow,
/// one the camera picks reads Auto in white, and one that is off is gray. A tap on a switch flips it. A tap on a tile
/// with more values opens them in a strip under the grid, grown out of the tile, so the value changes with one more
/// tap and the picture stays in view; the tile again folds it away. The dots button beside the shutter opens the
/// panel, and the same button, a tap outside it or a swipe on it puts it away.
///
/// It holds what a camera's Q menu holds and the camera has no one-tap place for: the timer, the file, All lenses,
/// white balance where PHOTO has no chip for it, metering, the night shot's tripod or hand, a scene's blend,
/// processing, the setups, the silent shutter, the battery saver and the viewfinder's aids. Exposure, focus and
/// white balance where a chip sets them stay on their chips. The shape is the top bar's, one tap away.
///
/// Each mode lists only what can work in it: a panel half full of dimmed tiles is mostly noise. What can't work for a
/// moment (a stacked MANUAL shutter, a zoom without RAW, a phone without a silent shutter) still dims in place and says
/// why on the tile. MANUAL, the other mode of single photos, lists All lenses dimmed, to say that it runs in PHOTO.
struct QuickSettingsDrawer: View {
    @Bindable var model: CameraModel
    /// Set to show the timer sheet, which the camera screen presents.
    @Binding var timerSheetRequested: Bool
    /// From the panel's top to the controls' top. Larger labels' taller tiles give way where it runs short.
    var room: CGFloat = .infinity
    /// The tile whose values are open under the grid.
    @State private var openItem: QuickItem? = nil
    /// The width of one of four columns, so a shorter row keeps the same columns and sits centred under the full ones.
    @State private var columnWidth: CGFloat = 0
    @State private var gridWidth: CGFloat = 0
    /// Each tile's middle across the grid, for its values to grow out of.
    @State private var tileCenters: [QuickItem: CGFloat] = [:]

    private static let columns = 4
    private static let spacing: CGFloat = 6
    /// Everything but the rows at its tallest: the padding, the setups' two strips and the grabber.
    private static let stripRoom: CGFloat = 140

    var body: some View {
        let items = Self.items(model)
        let rows = Self.rows(items)
        let tileHeight = Self.tileHeight(rows: rows.count, room: room)
        // A tile that leaves with a change of mode or scene takes its values with it.
        let open = openItem.flatMap { items.contains($0) ? $0 : nil }
        // On a screen too short for the whole grid and a strip, as on an iPhone SE with Display Zoom, the rows fold
        // to the open tile's own while its values show, so the strip stays above the controls instead of under them.
        let shownRows = open.map { item in
            Self.fitsWithStrip(rows: rows.count, tileHeight: tileHeight, room: room)
                ? rows : rows.filter { $0.contains(item) }
        } ?? rows
        VStack(spacing: 8) {
            VStack(spacing: Self.spacing) {
                ForEach(shownRows, id: \.self) { row in
                    HStack(spacing: Self.spacing) {
                        ForEach(row, id: \.self) { item in
                            QuickTile(face: Self.face(item, model: model), isOpen: open == item,
                                      height: tileHeight, opensValues: item.opensValues,
                                      isSwitch: item.isSwitch) {
                                tapped(item)
                            }
                            .frame(width: columnWidth > 0 ? columnWidth : nil)
                            .frame(maxWidth: columnWidth > 0 ? nil : .infinity)
                            .onGeometryChange(for: CGFloat.self) { geometry in
                                geometry.frame(in: .named(quickGridSpace)).midX
                            } action: { center in
                                tileCenters[item] = center
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .coordinateSpace(.named(quickGridSpace))
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.width
            } action: { width in
                gridWidth = width
                let column = max(0, (width - Self.spacing * CGFloat(Self.columns - 1)) / CGFloat(Self.columns))
                if abs(column - columnWidth) > 0.5 { columnWidth = column }
            }
            if let open {
                QuickTileValues(model: model, item: open, timerSheetRequested: $timerSheetRequested)
                    .background(Theme.trackFill, in: RoundedRectangle(cornerRadius: Theme.Radius.tile,
                                                                     style: .continuous))
                    // A new strip for each tile, so one folds back into its tile as the next grows out of its own.
                    .id(open)
                    .transition(CameraPanels.growth(from: anchor(of: open)))
            }
            Capsule()
                .fill(Theme.tertiaryText)
                .frame(width: 36, height: 4)
                .accessibilityHidden(true)
        }
        .animation(CameraPanels.motion, value: open)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        // Offered the viewfinder's height by its container; the panel is only as tall as its rows.
        .fixedSize(horizontal: false, vertical: true)
        // Round the tiles' corners at the panel's margin, so the two curves run parallel.
        .cameraGlass(in: RoundedRectangle(cornerRadius: Theme.Radius.tile + 8, style: .continuous))
        .padding(.horizontal, 8)
        // Up the way it came, or down as a dial goes.
        .closesPanel(named: "Quick settings") {
            close()
        }
    }

    private func close() {
        withAnimation(Theme.spring) { model.isDrawerOpen = false }
    }

    /// 52 points, a fifth more with Larger labels, unless the taller tiles would run the panel under the controls.
    /// On an iPhone SE, PHOTO's readout line and MANUAL's chips stay above the lens row while the panel is open, so
    /// four rows of full Larger labels tiles and the setups' two strips need about 406 points of the 375 there are.
    private static func tileHeight(rows: Int, room: CGFloat) -> CGFloat {
        let full = (52 * Theme.labelScale).rounded()
        guard rows > 0, full > 52 else { return full }
        let rest = CGFloat(rows - 1) * spacing + stripRoom
        return max(52, min(full, ((room - rest) / CGFloat(rows)).rounded(.down)))
    }

    /// Whether every row and the tallest strip fit above the controls.
    private static func fitsWithStrip(rows: Int, tileHeight: CGFloat, room: CGFloat) -> Bool {
        CGFloat(rows) * tileHeight + CGFloat(max(rows - 1, 0)) * spacing + stripRoom <= room
    }

    /// A switch flips and the size takes the other of its two; the rest open their values, and the same tile again
    /// folds them away. Any tap moves the panel on from the strip that was open.
    private func tapped(_ item: QuickItem) {
        let toggle: WritableKeyPath<CameraSettings, Bool>?
        switch item {
        case .silent: toggle = \.capture.silentShutter
        case .allLenses: toggle = \.capture.allLenses
        case .batterySaver: toggle = \.display.dimDuringLongShots
        case .zebras: toggle = \.display.zebras
        case .falseColor: toggle = \.display.falseColor
        case .tracking: toggle = \.focusOptions.continuousTracking
        default: toggle = nil
        }
        if let toggle {
            openItem = nil
            QuickActions.toggle(toggle, model)
        } else if item == .resolution {
            openItem = nil
            QuickActions.stepResolution(model)
        } else {
            Haptics.tick()
            openItem = openItem == item ? nil : item
        }
    }

    /// The top of the strip, under the middle of its tile.
    private func anchor(of item: QuickItem) -> UnitPoint {
        guard gridWidth > 0, let center = tileCenters[item] else { return .top }
        return UnitPoint(x: min(max(center / gridWidth, 0), 1), y: 0)
    }

    // MARK: - Tiles

    /// In the panel's order: the shot, then the picture, then the camera, then the viewfinder.
    private static func items(_ model: CameraModel) -> [QuickItem] {
        let mode = model.settings.mode
        let caps = model.capabilities
        // RAW, the size, All lenses, processing and the silent shutter belong to single photos.
        let photo = mode == .photo || mode == .manual
        var items: [QuickItem] = []
        // Video starts on the press and has a format of its own, in the top bar.
        if mode != .video { items += [.timer, .format] }
        if photo { items += [.raw, .resolution, .allLenses] }
        // MANUAL, VIDEO and Manual night set white balance on their chip, and the night shot and the scenes keep it
        // on auto or the scene's: PHOTO is where nothing else on the camera reaches it. All lenses runs it on auto,
        // and its tile stays, dimmed, rather than move the ones after it.
        if mode == .photo, caps.supportsCustomWhiteBalance || model.allLensesActive { items.append(.whiteBalance) }
        if caps.supportsMeteringArea { items.append(.metering) }
        if photo { items.append(.processing) }
        // The night shot plans its frames for a tripod or a hand; the scenes plan their own.
        if mode == .night { items.append(.stability) }
        // Manual night takes its blend from here; a scene that is given one becomes Manual night.
        if mode == .long { items.append(.blend) }
        // Tracking follows a subject with autofocus. NIGHT plans its focus for a still scene.
        if !mode.usesStacking, caps.continuousAFTrackingSupported { items.append(.tracking) }
        items.append(.setups)
        if photo { items.append(.silent) }
        // The battery saver works on stacks: NIGHT's, and a MANUAL shutter past the hardware limit.
        if mode == .manual || mode.usesStacking { items.append(.batterySaver) }
        if mode.hasHistogram { items.append(.histogram) }
        items += [.zebras, .peaking, .falseColor]
        return items
    }

    /// Up to four a row, shared out evenly, so a short list is two even rows rather than a full one and a straggler.
    private static func rows(_ items: [QuickItem]) -> [[QuickItem]] {
        guard !items.isEmpty else { return [] }
        let count = (items.count + columns - 1) / columns
        let base = items.count / count
        let extra = items.count % count
        var rows: [[QuickItem]] = []
        var start = 0
        for index in 0..<count {
            let length = base + (index < extra ? 1 : 0)
            rows.append(Array(items[start..<(start + length)]))
            start += length
        }
        return rows
    }

    /// What a tile shows and says. Worked out with the panel's body, which only redraws for a settings change: no
    /// dial turns while the panel is open.
    private static func face(_ item: QuickItem, model: CameraModel) -> QuickTileContent {
        let settings = model.settings
        let mode = settings.mode
        switch item {
        case .timer:
            let schedule = settings.capture.schedule
            let bracket = QuickActions.bracketInForce(model)
            var face = QuickTileContent(label: "TIMER", spokenLabel: "Timer",
                                        value: QuickActions.scheduleValue(schedule))
            // The bracket the next press takes as well, as the top bar's Timer button shows it.
            face.mark = bracket == nil ? nil : "BKT"
            face.tone = schedule.isOff && bracket == nil ? .off : .set
            face.spokenValue = ([schedule.summary] + (bracket.map { [$0.summary] } ?? [])).joined(separator: ", ")
            if !QuickActions.timerApplies(model) {
                face.isEnabled = false
                face.note = "Not in bulb"
                face.hint = "Bulb starts on the press itself."
            }
            return face

        case .format:
            // The format set, or HEIF in place of RAW only in a stack, which saves a HEIF there.
            let shown = QuickActions.shownFormat(model)
            return QuickTileContent(label: "FORMAT", spokenLabel: "Format", value: QuickActions.formatCode(shown),
                                    spokenValue: shown.title, mark: shown.isHigh ? "HIGH" : nil,
                                    tone: shown == .heif ? .plain : .set)

        case .raw:
            let raw = settings.capture.rawFormat
            let isOn = raw != RawFormat.none
            // A MANUAL shutter past the hardware limit is shot as a stack, which saves no RAW.
            let stacked = mode == .manual && model.shutterIsStacked
            // All lenses saves each lens's photo without RAW, and only in PHOTO, so never with a stack.
            let allLenses = model.allLensesActive
            // The photo output leaves Bayer RAW out of zoomed shots, macro's among them. The strip still opens, so
            // RAW can be turned off.
            let zoomed = !stacked && !allLenses && isOn && model.rawBlockedByZoom
            // Lit only while RAW is saved, as the bar's Format face drops +RAW in a stack, a zoom or All lenses.
            var face = QuickTileContent(label: "RAW", spokenLabel: "RAW", value: raw.title,
                                        tone: isOn && !stacked && !allLenses && !zoomed ? .set : .off)
            if stacked {
                face.isEnabled = false
                face.note = "Not in stacks"
                face.hint = "Stacked exposures are saved without RAW."
            } else if allLenses {
                face.isEnabled = false
                face.note = TileReason.offWithAllLenses
                face.hint = "All lenses saves its photos without RAW."
            } else if zoomed {
                // Macro keeps the 1x button lit, so "this zoom" would point at a lens that isn't the one running.
                face.note = model.isMacro ? "Not in macro" : "Not at this zoom"
                face.hint = model.isMacro
                    ? "Macro photos are saved without RAW."
                    : "RAW needs a lens at its own zoom, such as 1\u{00D7}. Zoomed photos are saved without it."
            }
            if QuickActions.rawChoices(model.capabilities).count < 2 { face.isEnabled = false }
            face.spokenValue = [raw.title, face.note].compactMap { $0 }.joined(separator: ", ")
            return face

        case .resolution:
            let resolution = settings.capture.resolution
            // 12 MP or 48 MP: a saved 24 MP is taken as 12 MP, and Largest as 48 MP.
            let shown = resolution.shownAs
            let sizes = model.capabilities.photoDimensions
            // Lit away from a fresh install's size, as the shape is on the bar.
            let isDefault = shown == CameraSettings.default.capture.resolution.shownAs
            var face = QuickTileContent(label: "SIZE", spokenLabel: "Resolution", value: shown.title,
                                        tone: isDefault ? .plain : .set)
            // VoiceOver can't see that the tap takes the other size, so it hears which, as on Settings' Resolution
            // tile. A stack dims the tile, so its note takes this one's place; on a lens without the size the tap
            // still switches it, so the lens's own size follows.
            face.hint = PhotoResolution.offered.first(where: { $0 != shown }).map { "Switches to \($0.title)." }
            if !QuickActions.resolutionApplies(model), QuickActions.isStacked(model) {
                face.isEnabled = false
                face.note = "12 MP in stacks"
                face.hint = QuickActions.stackedPhotos(mode) + " are 12 MP."
            } else if let instead = QuickActions.sizeInstead(resolution, sizes: sizes) {
                // A lens without that size, such as the selfie camera, takes another, and the tile says which.
                face.value = instead + " here"
                face.spokenValue = shown.title
                face.hint = [face.hint, QuickActions.sizeDetail(resolution, sizes: sizes).map { $0 + "." }]
                    .compactMap { $0 }.joined(separator: " ")
            }
            return face

        case .whiteBalance:
            var face = QuickTileContent(label: "WB", spokenLabel: "White balance", value: "Auto", tone: .auto)
            // The camera runs it on auto meanwhile (effectiveWhiteBalance), so the value already says Auto.
            if model.allLensesActive {
                face.isEnabled = false
                face.hint = "All lenses runs on auto."
            } else if ControlHolder.of(.whiteBalance, model: model) == .person {
                let setting = model.effectiveWhiteBalance
                face.tone = .set
                if let preset = QuickChoices.whiteBalancePresets.first(where: { QuickChoices.matches($0, setting) }) {
                    face.value = preset.title
                } else if let kelvin = setting.kelvinValue {
                    face.value = Formatting.kelvin(kelvin)
                    face.spokenValue = String(face.value.dropLast()) + " kelvin"
                }
            }
            return face

        case .metering:
            let area = settings.exposure.meteringArea
            return QuickTileContent(label: "METERING", spokenLabel: "Metering area",
                                    value: QuickChoices.meteringValue(area), spokenValue: area.title,
                                    tone: area == .automatic ? .auto : .set)

        case .processing:
            let setting = settings.capture.processing
            let choices = QuickActions.processingChoices(maximum: model.capabilities.maxProcessing)
            // Manual exposure always captures with Minimal so the camera keeps the chosen shutter and ISO.
            let forcedMinimal = model.isManualExposure
            let shown = forcedMinimal ? ProcessingLevel.minimal : setting
            var face = QuickTileContent(label: "PROCESSING", spokenLabel: "Processing", value: shown.title,
                                        tone: shown == .balanced ? .plain : .set)
            if forcedMinimal {
                face.isEnabled = false
                face.hint = "Manual exposure always uses Minimal."
            } else if choices.count < 2 {
                face.isEnabled = false
            }
            return face

        case .stability:
            let stability = settings.night.stability
            // Tripod is where a night shot starts; Handheld is the person's, and Auto follows the motion sensor.
            let tone: QuickTone
            switch stability {
            case .tripod: tone = .plain
            case .handheld: tone = .set
            case .automatic: tone = .auto
            }
            return QuickTileContent(label: "STABILITY", spokenLabel: "Tripod or handheld", value: stability.title,
                                    tone: tone)

        case .blend:
            let long = settings.longExposure
            let isOwn = long.scene == .custom
            return QuickTileContent(label: "BLEND", spokenLabel: "Blend", value: long.blend.title,
                                    tone: isOwn ? .set : .plain,
                                    hint: isOwn ? long.blend.detail : NightText.blendLeavesScene(long.scene))

        case .tracking:
            let isOn = settings.focusOptions.continuousTracking
            // Tracking moves autofocus; a lens held where it was set has nothing to follow with.
            let held = model.effectiveFocus.lensPosition != nil
            var face = QuickTileContent(label: "TRACKING", spokenLabel: "Subject tracking",
                                        value: isOn ? "On" : "Off", tone: isOn && !held ? .set : .off)
            if held {
                face.isEnabled = false
                face.note = "Manual focus"
                face.hint = "Tracking follows a subject with autofocus."
            }
            return face

        case .setups:
            let saved = settings.setups.slots.filter { $0 != nil }.count
            return QuickTileContent(label: "SETUPS", spokenLabel: "Custom setups",
                                    value: saved == 0 ? "None" : "\(saved) saved", tone: saved == 0 ? .off : .plain)

        case .silent:
            let isOn = settings.capture.silentShutter
            // The system keeps the sound where the law asks for it, so the tile only works where the camera allows it.
            let supported = model.capabilities.shutterSoundSuppressionSupported
            var face = QuickTileContent(label: "SILENT", spokenLabel: "Silent shutter", value: isOn ? "On" : "Off",
                                        tone: isOn && supported ? .set : .off)
            if !supported {
                face.isEnabled = false
                face.note = "Not on this camera"
                face.hint = "This camera always plays the shutter sound."
            }
            return face

        case .allLenses:
            let isOn = settings.capture.allLenses
            // The same reasons as its tile in Settings: Apple's combined camera, a back lens and PHOTO.
            let reason = TileReason.allLenses(model)
            var face = QuickTileContent(label: "ALL LENSES", spokenLabel: "All lenses", value: isOn ? "On" : "Off",
                                        tone: isOn && reason == nil ? .set : .off)
            face.hint = "Each press takes a photo with every back lens. Keep the one you want in the gallery."
            if let reason {
                face.isEnabled = false
                face.note = reason
                face.spokenValue = "\(face.value), \(reason)"
            }
            return face

        case .batterySaver:
            let isOn = settings.display.dimDuringLongShots
            return QuickTileContent(label: "BATTERY SAVER", spokenLabel: "Battery saver", value: isOn ? "On" : "Off",
                                    tone: isOn ? .set : .off, hint: "Darkens the screen during long shots.")

        case .histogram:
            // Not listed in NIGHT, which shows no histogram (items).
            let style = settings.display.histogram
            let tone: QuickTone = style == .off
                ? .off : (style == CameraSettings.default.display.histogram ? .plain : .set)
            return QuickTileContent(label: "HISTOGRAM", spokenLabel: "Histogram", value: style.title, tone: tone)

        case .zebras:
            let isOn = settings.display.zebras
            return QuickTileContent(label: "ZEBRAS", spokenLabel: "Zebras", value: isOn ? "On" : "Off",
                                    tone: isOn ? .set : .off)

        case .peaking:
            let peaking = settings.display.peaking
            let tone: QuickTone = peaking == .off
                ? .off : (peaking == CameraSettings.default.display.peaking ? .plain : .set)
            return QuickTileContent(label: "PEAKING", spokenLabel: "Focus peaking",
                                    value: QuickActions.peakingValue(peaking), spokenValue: peaking.title, tone: tone)

        case .falseColor:
            let isOn = settings.display.falseColor
            return QuickTileContent(label: "FALSE COLOR", spokenLabel: "False color", value: isOn ? "On" : "Off",
                                    tone: isOn ? .set : .off)
        }
    }
}

/// Named once, for the tiles to measure their middles in.
private let quickGridSpace = "quickSettingsGrid"

private enum QuickItem: Hashable {
    case timer, format, raw, resolution, allLenses, whiteBalance, metering, processing, stability, blend, tracking
    case setups, silent, batterySaver, histogram, zebras, peaking, falseColor

    /// VoiceOver can't see what tapped(_:) does with a tile: a switch flips and the size steps on the tap, and the
    /// rest open their values.
    var isSwitch: Bool {
        switch self {
        case .silent, .allLenses, .batterySaver, .zebras, .falseColor, .tracking: return true
        default: return false
        }
    }

    var opensValues: Bool { !isSwitch && self != .resolution }
}

// MARK: - Tile

/// How a tile's value reads, in the camera's colours.
private enum QuickTone: Equatable {
    /// White: at its default.
    case plain
    /// The accent and its glow: on, or set away from the default by hand.
    case set
    /// White: the camera picks it, and the value says Auto, so no small A beside it.
    case auto
    /// Gray: off.
    case off

    @MainActor
    var color: Color {
        switch self {
        case .set: return Theme.accent
        case .off: return Theme.secondaryText
        case .plain, .auto: return Theme.primaryText
        }
    }
}

/// What a tile shows and what VoiceOver says for it.
private struct QuickTileContent: Equatable {
    /// In small capitals over the value.
    var label: String
    var spokenLabel: String
    var value: String
    /// What VoiceOver says for the value, where the tile writes it short.
    var spokenValue: String? = nil
    /// A short word in small capitals after the value: HIGH for HEIF High, BKT for a bracket beside the timer.
    var mark: String? = nil
    var tone: QuickTone = .plain
    /// In place of the value, smaller: why the tile does nothing here, or what the setting can't do here.
    var note: String? = nil
    var isEnabled = true
    var hint: String? = nil
}

private struct QuickTile: View {
    let face: QuickTileContent
    let isOpen: Bool
    let height: CGFloat
    let opensValues: Bool
    let isSwitch: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            QuickTileFace(face: face, isOpen: isOpen, height: height)
        }
        .buttonStyle(TilePressStyle())
        .disabled(!face.isEnabled)
        .accessibilityLabel(face.spokenLabel)
        .accessibilityValue(face.spokenValue ?? face.value)
        // The top bar's buttons and Settings' choice tiles say the same. A dimmed tile opens nothing.
        .accessibilityHint(face.hint ?? (opensValues && face.isEnabled
            ? (isOpen ? "Hides the choices." : HoldMenuText.choicesHint) : ""))
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityAddTraits(isSwitch ? .isToggle : [])
    }
}

/// The name in small capitals at the top, the value large at the bottom, on the tile's well, which takes the accent's
/// wash while the tile is on or open. The value rolls to each new one; with Reduce Motion it cross-fades.
private struct QuickTileFace: View {
    let face: QuickTileContent
    let isOpen: Bool
    let height: CGFloat

    var body: some View {
        // Larger labels makes both lines a fifth bigger; the columns still hold them, the value shrinking to fit.
        let scale = Theme.labelScale
        let still = AppearanceStore.shared.reduceMotion
        VStack(alignment: .leading, spacing: 0) {
            Text(face.label)
                .font(Theme.microFont)
                .tracking(0.6)
                .foregroundStyle(isOpen ? Theme.accent : Theme.secondaryText)
            Spacer(minLength: 2)
            if let note = face.note {
                Text(note)
                    .font(.system(size: 11 * scale, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .transition(.opacity)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(face.value)
                        .font(.system(size: 17 * scale, weight: .semibold).monospacedDigit())
                        .contentTransition(still ? .opacity : .numericText())
                    if let mark = face.mark {
                        Text(mark)
                            .font(.system(size: 8 * scale, weight: .bold))
                            .tracking(0.4)
                            .transition(.opacity)
                    }
                }
                .foregroundStyle(face.tone.color)
                // The glow is drawn on a flattened copy of the few glyphs rather than traced round each one.
                .compositingGroup()
                .accentGlow(face.tone == .set)
                .transition(.opacity)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.55)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        // A tile cut short to fit a small screen gives up some of its margin, so both lines still fit.
        .padding(.vertical, height < (52 * scale).rounded() ? 6 : 8)
        .frame(height: height)
        .tileSurface(isActive: isOpen || face.tone == .set)
        .opacity(face.isEnabled ? 1 : Theme.Dim.off)
        .animation(Theme.snappy, value: face)
        .animation(Theme.snappy, value: isOpen)
    }
}

// MARK: - Values

/// The strip a tile opens under the grid. The tiles it shares with the top bar take the bar's values, so the two
/// always offer the same ones.
private struct QuickTileValues: View {
    let model: CameraModel
    let item: QuickItem
    @Binding var timerSheetRequested: Bool
    /// The full slot whose SAVE asks before it replaces, for three seconds, as Settings' Save here does.
    @State private var armedSave: Int?
    @State private var disarmSave: Task<Void, Never>?

    var body: some View {
        switch item {
        case .timer:
            CameraValueStrip(row: CameraStripChoices.timer(model, showSheet: showTimerSheet), label: "Timer")
        case .format:
            CameraValueStrip(row: CameraStripChoices.format(model), label: "Format")
        case .raw:
            CameraValueStrip(row: CameraStripChoices.raw(model), label: "RAW")
        case .histogram:
            CameraValueStrip(row: CameraStripChoices.histogram(model), label: "Histogram")
        case .processing:
            CameraValueStrip(row: QuickChoices.processing(model), label: "Processing")
        case .whiteBalance:
            CameraValueStrip(row: QuickChoices.whiteBalance(model), label: "White balance")
        case .metering:
            CameraValueStrip(row: QuickChoices.metering(model), label: "Metering area")
        case .stability:
            CameraValueStrip(row: QuickChoices.stability(model), label: "Tripod or handheld")
        case .blend:
            CameraValueStrip(row: QuickChoices.blend(model), label: "Blend")
        case .peaking:
            CameraValueStrip(row: QuickChoices.peaking(model), label: "Focus peaking")
        case .setups:
            VStack(spacing: 0) {
                LabeledCameraStrip(title: "USE", row: QuickChoices.setups(model, saving: false),
                                   spokenTitle: "Use a setup", takesFocus: true)
                LabeledCameraStrip(title: "SAVE",
                                   row: QuickChoices.setups(model, saving: true, armed: armedSave, onSave: tapSave),
                                   spokenTitle: "Save the current setup to")
            }
            .onDisappear { disarmSave?.cancel() }
        case .resolution, .silent, .allLenses, .batterySaver, .zebras, .falseColor, .tracking:
            // A switch or the size changes on the tap itself.
            EmptyView()
        }
    }

    /// The camera screen presents the sheet; the panel stays as it is under it.
    private func showTimerSheet() {
        timerSheetRequested = true
    }

    /// A full slot asks first, as Settings' Save here does, since the setup it replaces may have taken a while to
    /// set, and SAVE sits right under USE. An empty slot loses nothing, so it saves at once.
    private func tapSave(_ slot: Int) {
        disarmSave?.cancel()
        disarmSave = nil
        if model.settings.setups[slot] == nil || armedSave == slot {
            armedSave = nil
            // Without a name the slot keeps its own, and the model's toast says where it went.
            model.saveSetup(slot: slot)
            Haptics.tap()
            return
        }
        Haptics.tick()
        withAnimation(CameraPanels.motion) { armedSave = slot }
        disarmSave = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(CameraPanels.motion) { armedSave = nil }
        }
        // VoiceOver stays on the value, which doesn't read its new caption out by itself.
        AccessibilityNotification.Announcement("Replace C\(slot + 1)?").post()
    }
}

/// The values of the tiles the top bar has no button for, set the way Settings and the chips' menus set them.
@MainActor
private enum QuickChoices {
    /// The levels up to the most this camera does. A saved level past it stays listed, dimmed, so the strip shows
    /// what is set; photos take the camera's most instead.
    static func processing(_ model: CameraModel) -> CameraStripRow {
        let setting = model.settings.capture.processing
        let choices = QuickActions.processingChoices(maximum: model.capabilities.maxProcessing)
        let levels = ProcessingLevel.allCases.filter { choices.contains($0) || $0 == setting }
        let options = levels.map { level -> CameraStripOption in
            let offered = choices.contains(level)
            return CameraStripOption(id: level.rawValue, title: level.title,
                                     hint: offered ? level.detail : "Not on this camera",
                                     isSelected: level == setting, isEnabled: offered) {
                Haptics.tick()
                model.updateSettings { $0.capture.processing = level }
            }
        }
        return CameraStripRow(options: options, note: setting.detail)
    }

    /// Off, Manual focus and Always, as Settings lists them.
    static func peaking(_ model: CameraModel) -> CameraStripRow {
        let peaking = model.settings.display.peaking
        return CameraStripRow(options: PeakingMode.allCases.map { choice in
            CameraStripOption(id: choice.rawValue, title: choice.title, isSelected: choice == peaking) {
                QuickActions.set(\.display.peaking, to: choice, model)
            }
        })
    }

    /// The white balance dial's presets. Candle sits below the 2000 K the camera can lock to, so they leave it out.
    static let whiteBalancePresets: [WhiteBalancePreset] = [
        .auto, .daylight, .cloudy, .shade, .tungsten, .fluorescent, .flash,
    ]

    /// Auto and the presets, a temperature set on MANUAL's dial that none of them is, lit so the strip shows what is
    /// set, and the gray card, as the dial's own row has it.
    static func whiteBalance(_ model: CameraModel) -> CameraStripRow {
        let byHand = ControlHolder.of(.whiteBalance, model: model) == .person
        let current: WhiteBalanceSetting = byHand ? model.effectiveWhiteBalance : .auto
        var options = whiteBalancePresets.map { preset in
            CameraStripOption(id: preset.rawValue, title: preset.title,
                              symbol: preset == .auto ? nil : preset.symbolName,
                              isSelected: matches(preset, current)) {
                Haptics.tick()
                model.setWhiteBalance(preset == .auto ? .auto : .preset(preset))
            }
        }
        if !whiteBalancePresets.contains(where: { matches($0, current) }), let kelvin = current.kelvinValue {
            let label = Formatting.kelvin(kelvin)
            options.append(CameraStripOption(id: "kelvin", title: label,
                                             spokenTitle: String(label.dropLast()) + " kelvin",
                                             hint: "Set on the white balance dial.", isSelected: true) {
                Haptics.tick()
            })
        }
        // Gray world gains assume a neutral card filling the middle half of the frame, as on the dial's row.
        let grayCardHint = "Fill the middle of the frame with a gray card or white paper, then tap."
        options.append(CameraStripOption(id: "gray card", title: "Gray card", symbol: "eyedropper", hint: grayCardHint,
                                         isEnabled: model.capabilities.supportsCustomWhiteBalance,
                                         leadsElsewhere: true) {
            // Sets the temperature, ticks and says so in a toast.
            model.setWhiteBalanceFromGrayCard()
        })
        return CameraStripRow(options: options)
    }

    /// A temperature that lands exactly on a preset's counts as that preset, as on the dial's preset row.
    static func matches(_ preset: WhiteBalancePreset, _ setting: WhiteBalanceSetting) -> Bool {
        switch setting {
        case .auto:
            return preset == .auto
        case .preset(let chosen):
            return chosen == preset
        case .kelvin(let kelvin, let tint):
            guard let presetKelvin = preset.kelvin else { return false }
            return abs(kelvin - presetKelvin) < 1 && abs(tint) < 0.5
        }
    }

    /// Auto, Spot and Whole frame, with the metering marks a camera's menu uses.
    static func metering(_ model: CameraModel) -> CameraStripRow {
        let area = model.settings.exposure.meteringArea
        return CameraStripRow(options: MeteringArea.allCases.map { choice in
            CameraStripOption(id: choice.rawValue, title: choice.title, symbol: meteringSymbol(choice),
                              isSelected: choice == area) {
                QuickActions.set(\.exposure.meteringArea, to: choice, model)
            }
        }, note: meteringNote(area))
    }

    /// The tile's short word: "Whole frame" leaves the value no room.
    static func meteringValue(_ area: MeteringArea) -> String {
        switch area {
        case .automatic: return "Auto"
        case .spot: return "Spot"
        case .wholeFrame: return "Frame"
        }
    }

    private static func meteringSymbol(_ area: MeteringArea) -> String {
        switch area {
        case .automatic: return "camera.metering.center.weighted"
        case .spot: return "camera.metering.spot"
        case .wholeFrame: return "camera.metering.matrix"
        }
    }

    private static func meteringNote(_ area: MeteringArea) -> String {
        switch area {
        case .automatic: return "The camera's own area round the point you tap."
        case .spot: return "A small spot at the point you tap."
        case .wholeFrame: return "The whole frame, wherever you tap."
        }
    }

    /// Tripod, Handheld or Auto, as Settings' Tripod or handheld tile lists them.
    static func stability(_ model: CameraModel) -> CameraStripRow {
        let stability = model.settings.night.stability
        return CameraStripRow(options: NightStabilityChoice.allCases.map { choice in
            CameraStripOption(id: choice.rawValue, title: choice.title, isSelected: choice == stability) {
                QuickActions.set(\.night.stability, to: choice, model)
            }
        }, note: NightText.stabilityNote(stability))
    }

    /// Real, Blur and Trails. A scene comes with its own, so another one makes it Manual night, as in Settings.
    static func blend(_ model: CameraModel) -> CameraStripRow {
        let long = model.settings.longExposure
        let note = long.scene == .custom ? long.blend.detail : NightText.blendLeavesScene(long.scene)
        return CameraStripRow(options: StackBlend.allCases.map { blend in
            CameraStripOption(id: blend.rawValue, title: blend.title, hint: blend.detail,
                              isSelected: blend == long.blend) {
                Haptics.tick()
                model.setLongExposureBlend(blend)
            }
        }, note: note)
    }

    /// C1 to C3, to use one or to save the current setup in one. A slot with a name keeps it when the current setup
    /// goes into it, as in Settings, which also renames and clears them. A tap on SAVE goes to `onSave`, which asks
    /// first on a full slot; `armed` is the slot asking, lit in the accent with a question for a caption.
    static func setups(_ model: CameraModel, saving: Bool, armed: Int? = nil,
                       onSave: @escaping (Int) -> Void = { _ in }) -> CameraStripRow {
        let setups = model.settings.setups
        return CameraStripRow(options: (0..<CameraSetups.count).map { slot -> CameraStripOption in
            let setup = setups[slot]
            let code = "C\(slot + 1)"
            let name = setup?.name ?? ""
            if saving {
                let isArmed = setup != nil && armed == slot
                return CameraStripOption(id: "save \(slot)", title: code,
                                         // The use row above already names it; here the word says what a tap does.
                                         caption: setup == nil ? "Empty" : (isArmed ? "Replace?" : "Replace"),
                                         // A full slot is as wide as its question, so the row stays put as it asks.
                                         reservedCaption: setup == nil ? nil : "Replace?",
                                         spokenTitle: "Save to " + code,
                                         hint: setup == nil || isArmed ? nil
                                             : "Asks before it replaces " + (name.isEmpty ? "this setup." : "\(name)."),
                                         isMarked: isArmed) {
                    onSave(slot)
                }
            }
            return CameraStripOption(id: "use \(slot)", title: code,
                                     caption: setup == nil ? "Empty" : (name.isEmpty ? "Saved" : name),
                                     hint: setup?.summary, isEnabled: setup != nil) {
                // The model closes the panel and names the setup in a toast, or says why it has to wait.
                model.recallSetup(slot: slot)
            }
        })
    }
}

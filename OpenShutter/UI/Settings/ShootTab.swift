import SwiftUI
import CameraCore

/// SHOOT: what a shot is. The custom setups lead, then the photo itself (its shape, file, size and processing), what
/// a shot captures, and what is written into it. A tile the current camera or format can't use stays where it is,
/// dimmed, and says why in place of its value.
struct ShootTab: View {
    let model: CameraModel
    let locationAccess: LocationPermissionWatcher?

    var body: some View {
        SettingsTabPage(.shoot) {
            CustomSetupTiles(model: model)
            PhotoTiles(model: model)
            CaptureTiles(model: model)
            PhotoDetailTiles(model: model, locationAccess: locationAccess)
        }
    }
}

// MARK: - Photo

/// What a shot saves: the same choices as the Format button's menu on the camera, and the shape it is cropped to.
private struct PhotoTiles: View {
    let model: CameraModel

    var body: some View {
        let capture = model.settings.capture
        let photo = PhotoSupport(model.capabilities, isVideoMode: model.settings.mode == .video)
        let choice = PhotoFormatChoice(capture)
        let raw = capture.rawFormat
        let shootsRAW = photo.bayerRAW || photo.proRAW
        // A stored Largest or 24 MP reads as the size it takes (shownAs), so neither has a choice of its own.
        let resolution = capture.resolution.shownAs
        let freshResolution = CameraSettings.default.capture.resolution.shownAs
        let quality = pickerSteps(Self.qualitySteps, current: capture.quality, default: Self.standardQuality,
                                  range: 0.5...1)
        // All lenses saves each lens's photo without RAW, so the RAW tile says so in place of its value.
        let allLenses = model.allLensesActive
        let notes = Self.formatNotes(capture: capture, photo: photo, presets: model.lensPresets, allLenses: allLenses)
            + [Self.processingLimitNote(capture.processing, photo: photo)]

        SettingsTileSection(.photo, notes: notes) {
            AspectRatioTile(model: model)
            SettingsChoiceTile(.format, "Format", options: photo.formatChoices(for: capture), selection: choice,
                               title: \.title, tone: choice == .heif ? .plain : .set) { picked in
                model.setPhotoFormat(picked)
            }
            // Always in the grid, so a pick of High or a lossless format dims it in place rather than moving every
            // tile after it. RAW only keeps it, because its night and long exposure photos save HEIF.
            SettingsChoiceTile(.quality, "Quality", options: quality.options, selection: quality.selection,
                               title: Formatting.percent,
                               tone: quality.selection == Self.standardQuality ? .plain : .set,
                               isEnabled: choice.takesQualitySlider, reason: Self.qualityReason(choice)) { picked in
                model.updateSettings { $0.capture.quality = picked }
            }
            // The line under the strip says what the chosen kind of RAW is. Usable while RAW is set, so it can still
            // be switched off on a camera without RAW.
            SettingsChoiceTile(.raw, "RAW", options: pickerOptions(Self.rawFormats(photo), current: raw),
                               selection: raw, title: \.title, tone: raw == RawFormat.none ? .off : .set,
                               detail: raw.detail, isEnabled: !allLenses && (shootsRAW || raw != RawFormat.none),
                               reason: allLenses ? TileReason.offWithAllLenses : TileReason.notOnCamera) { picked in
                model.setRawFormat(picked)
            }
            // 12 MP and 48 MP on every iPhone, so a tap switches between them, as the Q menu's size tile does.
            SettingsChoiceTile(.resolution, "Resolution", options: PhotoResolution.offered, selection: resolution,
                               title: \.title, tone: resolution == freshResolution ? .plain : .set,
                               flips: true) { picked in
                model.setPhotoResolution(picked)
            }
            SettingsChoiceTile(.processing, "Processing",
                               options: pickerOptions(Self.processingLevels(photo), current: capture.processing),
                               selection: capture.processing, title: \.title,
                               tone: capture.processing == .balanced ? .plain : .set,
                               detail: capture.processing.detail) { level in
                model.updateSettings { $0.capture.processing = level }
            }
        }
    }

    /// 50 to 100% in fives, the step the Quality slider had, so a value it saved lands on one.
    private static let qualitySteps = percentSteps(50, through: 100, by: 5)
    /// A fresh install's quality, which reads plain.
    private static let standardQuality = CaptureOptions().quality

    /// Why Quality does nothing: High saves at its own quality, and PNG and TIFF lose nothing to compression.
    private static func qualityReason(_ choice: PhotoFormatChoice) -> String? {
        if choice.isHigh { return "Set by High" }
        return choice.format.isLossless ? "Lossless" : nil
    }

    private static func rawFormats(_ photo: PhotoSupport) -> [RawFormat] {
        var supported: [RawFormat] = [RawFormat.none]
        if photo.bayerRAW { supported.append(.bayer) }
        if photo.proRAW { supported.append(.proRAW) }
        return supported
    }

    private static func processingLevels(_ photo: PhotoSupport) -> [ProcessingLevel] {
        let levels = ProcessingLevel.allCases
        let limit = levels.firstIndex(of: photo.maxProcessing) ?? levels.count - 1
        return Array(levels.prefix(limit + 1))
    }

    private static func processingLimitNote(_ level: ProcessingLevel, photo: PhotoSupport) -> String? {
        let levels = ProcessingLevel.allCases
        guard let wanted = levels.firstIndex(of: level), let limit = levels.firstIndex(of: photo.maxProcessing),
              wanted > limit else { return nil }
        return "This camera goes up to \(photo.maxProcessing.title) processing."
    }

    /// Only what a shot saves differently from what the tiles say. A dimmed tile says why on itself, as RAW's does
    /// while All lenses runs.
    private static func formatNotes(capture: CaptureOptions, photo: PhotoSupport, presets: [LensPreset],
                                    allLenses: Bool) -> [String?] {
        var notes: [String?] = [photo.heifNote(for: capture), photo.losslessNote(for: capture)]
        if capture.processedFormat == .none {
            // All lenses saves a HEIF where RAW only is chosen, as the camera without RAW does.
            notes.append(allLenses
                ? "All lenses takes no RAW, so photos are \(photo.heif ? "HEIF" : "JPEG")."
                : "Quality applies to Night and stacked photos.")
        }
        if !allLenses { notes += photo.rawNotes(for: capture, presets: presets) }
        // Each size follows the person from lens to lens, so a lens without that size says what it gives instead.
        let shown = capture.resolution.shownAs
        if let delivered = photo.deliveredSize(capture.resolution), delivered.megapixelLabel != shown.title {
            notes.append("This camera has no \(shown.title), so photos are \(delivered.megapixelLabel).")
        }
        notes.append(stacksNote(capture: capture, photo: photo))
        return notes
    }

    /// Stacks are made from video frames, so they are 12 MP on every sensor and never RAW.
    private static func stacksNote(capture: CaptureOptions, photo: PhotoSupport) -> String? {
        let raw = capture.rawFormat != RawFormat.none
        let large = capture.resolution.shownAs == .mp48
            && (photo.deliveredSize(capture.resolution).map { $0.pixelCount > 20_000_000 } ?? true)
        switch (raw, large) {
        case (true, true): return "Night and stacked photos are 12 MP and never RAW."
        case (true, false): return "Night and stacked photos are never RAW."
        case (false, true): return "Night and stacked photos are 12 MP."
        case (false, false): return nil
        }
    }
}

// MARK: - Capture

/// What goes with a shot, and how it is taken.
private struct CaptureTiles: View {
    let model: CameraModel

    var body: some View {
        let capture = model.settings.capture
        let photo = PhotoSupport(model.capabilities, isVideoMode: model.settings.mode == .video)
        let rawOff = capture.rawFormat == RawFormat.none
        // All lenses gives a plain photo from each lens: no Live Photo, depth or constant color while it runs.
        let allLenses = model.allLensesActive
        let notes = allLenses ? [] : Self.featureNotes(capture: capture, photo: photo,
                                                       autoWhiteBalance: model.settings.whiteBalance.isAuto)
        let allLensesReason = TileReason.allLenses(model)

        SettingsTileSection(.capture, notes: notes) {
            SettingsToggleTile(.livePhoto, "Live Photo", model: model, setting: \.capture.livePhoto,
                               isEnabled: !allLenses && photo.livePhoto && capture.allowsLivePhoto,
                               reason: allLenses ? TileReason.offWithAllLenses : photo.livePhotoReason(for: capture))
            // ImageIO writes a depth map into HEIF and JPEG only, and the photo pipeline embeds none beside RAW. Usable
            // while on under RAW, as RAW is while set: a zoomed shot that leaves RAW out still takes depth, which
            // holds the magnifier off, so it has to be switchable off here.
            SettingsToggleTile(.depth, "Depth", model: model, setting: \.capture.depth,
                               isEnabled: !allLenses && photo.depth && !capture.processedFormat.isLossless
                                   && (rawOff || capture.depth),
                               reason: allLenses ? TileReason.offWithAllLenses : photo.depthReason(for: capture))
            SettingsToggleTile(.constantColor, "Constant color", model: model, setting: \.capture.constantColor,
                               isEnabled: !allLenses && photo.constantColor,
                               reason: allLenses ? TileReason.offWithAllLenses : TileReason.notOnCamera)
            SettingsToggleTile(.lensCorrection, "Lens correction", model: model, setting: \.capture.lensCorrection,
                               isEnabled: photo.lensCorrection, reason: TileReason.notOnCamera)
            SettingsToggleTile(.mirrorFront, "Mirror front camera", model: model, setting: \.capture.mirrorFront)
            // The system refuses to mute the shutter where the law requires the sound, so the tile only shows where
            // it works, in every mode.
            if photo.silentShutter {
                SettingsToggleTile(.silentShutter, "Silent shutter", model: model, setting: \.capture.silentShutter)
            }
            SettingsToggleTile(.fasterShooting, "Prioritize faster shooting", model: model,
                               setting: \.capture.prioritizeSpeed,
                               hint: "Lets the camera keep up with quick shots at a little less quality.")
            SettingsToggleTile(.allLenses, "All lenses", model: model, setting: \.capture.allLenses,
                               isEnabled: allLensesReason == nil, reason: allLensesReason,
                               hint: "Each press takes a photo with every back lens. Keep the one you want in the gallery.")
        }
    }

    /// Only why a setting that is on won't apply to a shot. A dimmed tile says why on itself.
    private static func featureNotes(capture: CaptureOptions, photo: PhotoSupport,
                                     autoWhiteBalance: Bool) -> [String?] {
        var notes: [String?] = []
        let rawOff = capture.rawFormat == RawFormat.none
        // Not tied to RAW: the Depth tile stays lit while on under RAW, so what RAW does to depth is said here.
        let depthOn = capture.depth && photo.depth && !capture.processedFormat.isLossless
        // Depth maps come at the sensor's own 4:3, and the photo pipeline embeds them only there. A zoomed shot that
        // leaves Bayer RAW out still takes depth, so this holds under RAW too.
        if depthOn, !capture.aspect.matches(.fourThree) {
            notes.append("Depth is saved only with 4:3 photos.")
        }
        // The photo pipeline embeds no depth in a shot that takes a RAW file, nor in the HEIF or JPEG beside it.
        if depthOn, !rawOff {
            notes.append("Depth isn't saved with RAW.")
        }
        guard capture.constantColor, photo.constantColor else { return notes }
        // The photo pipeline skips it without a flash, with RAW, and with locked white balance (Apple's advice).
        if capture.flash == .off || !rawOff || !autoWhiteBalance {
            notes.append("Constant color needs the flash, auto white balance and RAW off.")
        } else if capture.bracket.kind == .exposure || capture.bracket.kind == .whiteBalance {
            // An exposure bracket is one burst, which takes no flash, and a white balance bracket locks the white
            // balance before each frame, so neither takes it.
            notes.append("\(capture.bracket.kind.title) brackets skip constant color.")
        } else {
            // Single shots and focus bracket frames take it, and the photo pipeline then leaves out the Live Photo
            // movie and the depth map while the tiles for both still read On.
            let skipped = [capture.livePhoto && photo.livePhoto && capture.allowsLivePhoto ? "Live Photo" : nil,
                           depthOn && capture.aspect.matches(.fourThree) ? "Depth" : nil].compactMap { $0 }
            if !skipped.isEmpty {
                notes.append("Constant color skips \(skipped.joined(separator: " and ")).")
            }
        }
        return notes
    }
}

// MARK: - Photo details

/// What is written into every photo: where it was taken, and whose it is. The name and copyright are typed on a page
/// of their own.
private struct PhotoDetailTiles: View {
    let model: CameraModel
    let locationAccess: LocationPermissionWatcher?

    var body: some View {
        let capture = model.settings.capture
        let credit = Self.credit(capture)

        SettingsTileSection(.details, notes: [locationNote(enabled: capture.saveLocation, access: locationAccess)]) {
            SettingsToggleTile(.location, "Location tags", model: model, setting: \.capture.saveLocation)
            SettingsLinkTile(.photoDetails, "Name and copyright", value: credit ?? "None",
                             tone: credit == nil ? .off : .set,
                             page: .photoDetails)
            // A switch that can't work says so where it is, with the way to fix it.
            if capture.saveLocation, locationAccess?.isDenied == true {
                SettingsWideButton(title: "Allow location access", symbol: "arrow.up.forward.app") {
                    model.openAppSettings()
                }
                .transition(.asymmetric(insertion: .opacity, removal: .settingsExit))
            }
        }
    }

    /// The name, or Copyright when only that is typed; nil when neither is.
    private static func credit(_ capture: CaptureOptions) -> String? {
        if !capture.artist.isEmpty { return capture.artist }
        return capture.copyright.isEmpty ? nil : "Copyright"
    }
}

/// The name and copyright line every photo and video carries. Each is saved when typing ends, never per keystroke.
struct PhotoDetailsView: View {
    let model: CameraModel

    var body: some View {
        let capture = model.settings.capture

        Form {
            Section {
                SettingsTextRow(title: "Your name", value: capture.artist, prompt: "None") { name in
                    model.updateSettings { $0.capture.artist = name }
                }
                SettingsTextRow(title: "Copyright", value: capture.copyright, prompt: "None") { line in
                    model.updateSettings { $0.capture.copyright = line }
                }
            } footer: {
                Text("Written into every photo and video.")
            }
            .listRowBackground(Theme.Tile.fill)
        }
        // The menu's black and tile gray, rather than the sheet's own grays, so the page reads as part of Settings.
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(SettingsPage.photoDetails.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Shared

/// Why photos carry only a rough place while location tags are on. A denied access needs no sentence: the Allow
/// location access button under the tile says it.
@MainActor
private func locationNote(enabled: Bool, access: LocationPermissionWatcher?) -> String? {
    guard enabled, let access, access.isAuthorized, !access.isPrecise else { return nil }
    return "Precise Location is off, so photos get an approximate place."
}

/// What the photo side of the current camera can do, as the photo tiles need it. VIDEO takes the photo output
/// out of the session, so the capabilities there read as "no HEIF, no RAW, no Live Photo" and list the video
/// format's sizes. Rather than dim every photo tile, VIDEO leaves every choice open; the photo pipeline
/// checks each one against the output again when a photo is taken.
private struct PhotoSupport {
    /// iOS delivers 24 MP only through deferred photo delivery, which the photo pipeline keeps off, so asking
    /// for it would quietly save a 12 MP photo.
    private static let deferredOnlySize = PixelSize(width: 5712, height: 4284)

    /// False in VIDEO, where nothing below comes from the camera.
    let isReported: Bool
    let heif: Bool
    let bayerRAW: Bool
    let proRAW: Bool
    let livePhoto: Bool
    let depth: Bool
    let constantColor: Bool
    let lensCorrection: Bool
    /// The tile only shows where the system allows a silent shutter. VIDEO keeps the photo side's answer
    /// (CapabilitiesBuilder.keepingPhotoFeatures), so the tile stays there too.
    let silentShutter: Bool
    let maxProcessing: ProcessingLevel
    /// Sizes a photo can come out at, ascending. nil in VIDEO, where no size is reported.
    let sizes: [PixelSize]?

    init(_ caps: CameraCapabilities, isVideoMode: Bool) {
        isReported = !isVideoMode
        silentShutter = caps.shutterSoundSuppressionSupported
        if isVideoMode {
            heif = true
            bayerRAW = true
            proRAW = true
            livePhoto = true
            depth = true
            constantColor = true
            lensCorrection = true
            maxProcessing = .maximum
            sizes = nil
        } else {
            heif = caps.heifSupported
            bayerRAW = caps.rawSupported
            proRAW = caps.proRAWSupported
            livePhoto = caps.livePhotoSupported
            depth = caps.depthSupported
            constantColor = caps.constantColorSupported
            lensCorrection = caps.geometricCorrectionSupported || caps.contentAwareCorrectionSupported
            maxProcessing = caps.maxProcessing
            sizes = caps.photoDimensions.filter { $0 != Self.deferredOnlySize }
        }
    }
}

// The choices and sentences of the photo tiles and their notes.
extension PhotoSupport {
    /// HEIF choices only where the camera saves HEIF, and "RAW only" only while RAW is on, because every shot needs at
    /// least one file. The saved choice stays listed even where the camera lacks it.
    func formatChoices(for capture: CaptureOptions) -> [PhotoFormatChoice] {
        pickerOptions(PhotoFormatChoice.choices(heif: heif, rawOn: capture.rawFormat != .none),
                      current: PhotoFormatChoice(capture))
    }

    /// The size a photo comes out at with `resolution` on the current camera, by the rule the photo output picks
    /// with; nil in VIDEO, where no size is reported, and for a camera that lists none.
    func deliveredSize(_ resolution: PhotoResolution) -> PixelSize? {
        guard let sizes else { return nil }
        return resolution.pick(amongPixelCounts: sizes.map(\.pixelCount)).map { sizes[$0] }
    }

    func heifNote(for capture: CaptureOptions) -> String? {
        guard capture.processedFormat == .heif, !heif else { return nil }
        // The photo pipeline falls back to JPEG at the same quality, High included.
        return capture.highQuality
            ? "This camera saves JPEG High in place of HEIF High."
            : "This camera saves JPEG in place of HEIF."
    }

    /// PNG and TIFF keep every pixel, at many times the size of a HEIF or JPEG.
    func losslessNote(for capture: CaptureOptions) -> String? {
        guard capture.processedFormat.isLossless else { return nil }
        return "\(capture.processedFormat.title) photos are many times larger than HEIF or JPEG."
    }

    /// What a shot really saves where it differs from the tiles. The photo pipeline swaps ProRAW for Bayer RAW where
    /// ProRAW is missing, drops Bayer RAW at any zoom but a lens's own 1x, and saves a HEIF when RAW alone isn't
    /// possible.
    func rawNotes(for capture: CaptureOptions, presets: [LensPreset]) -> [String?] {
        let saved: RawFormat
        switch capture.rawFormat {
        case .none: return []
        case .proRAW: saved = proRAW ? .proRAW : (bayerRAW ? .bayer : .none)
        case .bayer: saved = bayerRAW ? .bayer : .none
        }
        let fallback = heif ? "HEIF" : "JPEG"
        // The file beside the RAW one: the chosen container, with JPEG where the camera can't save HEIF.
        let container = capture.processedFormat.saved
        let processed = container == .heif && !heif ? "JPEG" : container.title
        guard saved != .none else {
            return [capture.processedFormat == .none
                ? "This camera can't shoot RAW, so photos are \(fallback)."
                : "This camera can't shoot RAW, so only the \(processed) is saved."]
        }
        var notes: [String?] = []
        if saved != capture.rawFormat {
            notes.append("This camera saves \(saved.title) in place of \(capture.rawFormat.title).")
        }
        if saved == .bayer {
            // Older Pro phones have a real 2x lens, so the zoomed buttons are named from the presets, not assumed.
            let cropped = presets.filter { abs($0.zoomFactor - 1) > 0.01 }.map(\.selectedLabel)
            notes.append(cropped.first.map { "RAW is saved only at each lens's own zoom, not at \($0)." }
                ?? "RAW is saved only at each lens's own zoom.")
        }
        return notes
    }

    /// Why the Live Photo switch is dimmed: the camera first, since no format brings it back; nil while it can be
    /// used.
    func livePhotoReason(for capture: CaptureOptions) -> String? {
        livePhoto ? Self.fileReason(capture) : TileReason.notOnCamera
    }

    /// Why the Depth switch is dimmed, in the same order as Live Photo's; nil while it can be used.
    func depthReason(for capture: CaptureOptions) -> String? {
        depth ? Self.fileReason(capture) : TileReason.notOnCamera
    }

    /// A RAW shot takes neither a Live Photo's movie nor a depth map, and PNG and TIFF are made from the camera's
    /// photo after the shot, so neither goes with them.
    private static func fileReason(_ capture: CaptureOptions) -> String? {
        if capture.rawFormat != .none { return "Off with RAW" }
        return capture.processedFormat.isLossless ? "Needs HEIF or JPEG" : nil
    }
}

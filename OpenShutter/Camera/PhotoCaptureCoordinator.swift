import Foundation
import AVFoundation
import ImageIO
import UIKit
import os
import CameraCore

/// Owns one capturePhoto(with:delegate:) call: builds the settings, collects every photo the output
/// delivers (processed, RAW, bracket frames, Live Photo movie), crops, saves to Photos, and reports.
/// CameraService keeps it alive until the output has delivered everything (PhotoProgress.captured).
final class PhotoCaptureCoordinator: NSObject, AVCapturePhotoCaptureDelegate {
    let request: PhotoRequest

    /// What the file says about the shot; each photo of a bracket fills in its own place in it.
    private let shot: RecordedShot
    /// All lenses: the lenses the press takes a photo with, so each photo the output delivers says which lens took it.
    private let lensSet: LensSetPlan?
    private let willCapture: @MainActor () -> Void
    private let progress: @MainActor (PhotoProgress) -> Void
    private let completion: @MainActor (Result<[CaptureResult], Error>) -> Void
    /// iOS suspends a backgrounded app within seconds, while processing, cropping and saving a shot taken just
    /// before leaving the app can take longer. Held from the request until the result is delivered, so it also
    /// covers the wait behind earlier photos' deliveries.
    private let backgroundTime = BackgroundTime()

    // AVFoundation calls the delegate on its own queue; the lock keeps the collected state consistent
    // even if callbacks for one request ever overlap.
    private let lock = NSLock()
    private var photos: [CapturedPhoto] = []
    private var livePhotoMovie: URL?
    private var firstError: Error?
    private var shutterDate: Date?
    private var announcedCapture = false
    private var sentPreview = false
    private var finished = false

    /// - Parameters:
    ///   - shot: the shot's context, the phone and the lens at its zoom, for every file's metadata.
    ///   - lensSet: All lenses: the lenses whose photos this press delivers, one each.
    ///   - willCapture: called on the main actor at the moment of exposure (flash + haptic).
    ///   - progress: called on the main actor with the first picture, and once the output has delivered everything.
    ///   - completion: called once, on the main actor, after everything is saved or failed.
    init(request: PhotoRequest, shot: RecordedShot, lensSet: LensSetPlan? = nil,
         willCapture: @escaping @MainActor () -> Void,
         progress: @escaping @MainActor (PhotoProgress) -> Void,
         completion: @escaping @MainActor (Result<[CaptureResult], Error>) -> Void) {
        self.request = request
        self.shot = shot
        self.lensSet = lensSet
        self.willCapture = willCapture
        self.progress = progress
        self.completion = completion
        super.init()
        let backgroundTime = self.backgroundTime
        Task { @MainActor in backgroundTime.begin() }
    }

    /// Output-level setup that needs a session reconfiguration (ProRAW, Live Photo, depth, max dimensions,
    /// max quality prioritization). Session queue, inside begin/commitConfiguration. Only enables what
    /// the output supports.
    static func configureOutput(_ output: AVCapturePhotoOutput, options: DeviceOptions, capabilities: CameraCapabilities) {
        // Each switch is only written when it changes, because every write can rebuild the render pipeline.
        // The order matters: ProRAW and depth change which of the later features the output supports.
        let proRAW = options.rawFormat == .proRAW && output.isAppleProRAWSupported
        if output.isAppleProRAWEnabled != proRAW { output.isAppleProRAWEnabled = proRAW }

        let device = sourceDevice(of: output)
        let depth = options.depth && output.isDepthDataDeliverySupported
            && depthAllowsZoom(device: device, zoomRange: capabilities.zoomRange)
        if output.isDepthDataDeliveryEnabled != depth { output.isDepthDataDeliveryEnabled = depth }

        // All lenses: the combined camera runs for a photo from each lens. That pipeline changes which of the later
        // features the output supports, so it is settled before them. It stays off on every other camera, the
        // TrueDepth one included, which is virtual too.
        let constituents = capabilities.runsAllLenses && device?.isVirtualDevice == true
            && output.isVirtualDeviceConstituentPhotoDeliverySupported
        if output.isVirtualDeviceConstituentPhotoDeliveryEnabled != constituents {
            output.isVirtualDeviceConstituentPhotoDeliveryEnabled = constituents
        }

        // A Live Photo movie can't accompany a RAW shot (ProRAW refuses it outright), so the pipeline
        // isn't prepared for movies while RAW is on. PNG and TIFF have none either; DeviceOptions leaves
        // Live and depth off for them.
        let livePhoto = options.livePhoto && options.rawFormat == .none && output.isLivePhotoCaptureSupported
        if output.isLivePhotoCaptureEnabled != livePhoto { output.isLivePhotoCaptureEnabled = livePhoto }

        // Deferred delivery hands back proxies through a callback this coordinator doesn't take. Settled before
        // the size is picked, because it decides whether the 24 MP size is delivered as asked.
        if output.isAutoDeferredPhotoDeliveryEnabled { output.isAutoDeferredPhotoDeliveryEnabled = false }

        if let device,
           let dimensions = pickDimensions(options.photoResolution,
                                           from: serviceable(device.activeFormat.supportedMaxPhotoDimensions, output: output)),
           !sameDimensions(output.maxPhotoDimensions, dimensions) {
            output.maxPhotoDimensions = dimensions
        }

        if output.maxPhotoQualityPrioritization != .quality { output.maxPhotoQualityPrioritization = .quality }

        let contentAware = options.geometricCorrection && output.isContentAwareDistortionCorrectionSupported
        if output.isContentAwareDistortionCorrectionEnabled != contentAware {
            output.isContentAwareDistortionCorrectionEnabled = contentAware
        }

        // Preparing the constant color pipeline costs a rebuild, so it follows the setting instead of the hardware.
        let constantColor = output.isConstantColorSupported && options.constantColor
        if output.isConstantColorEnabled != constantColor { output.isConstantColorEnabled = constantColor }

        let zeroShutterLag = output.isZeroShutterLagSupported
        if output.isZeroShutterLagEnabled != zeroShutterLag { output.isZeroShutterLagEnabled = zeroShutterLag }
        // Responsive capture builds on zero shutter lag, so its support is read after that is settled.
        let responsive = output.isResponsiveCaptureSupported
        if output.isResponsiveCaptureEnabled != responsive { output.isResponsiveCaptureEnabled = responsive }
        // Fast capture lowers the processing of photos taken in quick succession, so it is on only when asked for.
        // It builds on responsive capture, whose state is settled above.
        let fast = options.prioritizeSpeed && output.isFastCapturePrioritizationSupported
        if output.isFastCapturePrioritizationEnabled != fast { output.isFastCapturePrioritizationEnabled = fast }
    }

    /// Zero shutter lag and responsive capture turn themselves off, and stay off, when a configuration change makes
    /// them unsupported even for a moment; fast capture goes with responsive capture. True when one of them is off
    /// where it could be on, so configureOutput needs to run again. Without them a press waits for fresh frames, and
    /// for the photo before it to finish processing.
    static func speedFeaturesLapsed(_ output: AVCapturePhotoOutput, options: DeviceOptions) -> Bool {
        (output.isZeroShutterLagSupported && !output.isZeroShutterLagEnabled)
            || (output.isResponsiveCaptureSupported && !output.isResponsiveCaptureEnabled)
            || (options.prioritizeSpeed && output.isFastCapturePrioritizationSupported
                && !output.isFastCapturePrioritizationEnabled)
    }

    /// Settings to prepare the output with for photos like `request` (setPreparedPhotoSettingsArray): the shot's own,
    /// without the Live Photo movie, which has no file to go to and is set up by the output's own Live Photo switch.
    /// Session queue.
    static func preparationSettings(for request: PhotoRequest, output: AVCapturePhotoOutput,
                                    capabilities: CameraCapabilities) throws -> AVCapturePhotoSettings {
        var request = request
        request.livePhoto = false
        return try makeSettings(for: request, shot: nil, output: output, capabilities: capabilities)
    }

    /// Settings for `request` checked against what `output` supports right now. Unsupported extras
    /// (flash on a lens without one, RAW where none is available) are dropped, never passed through,
    /// because AVFoundation raises an exception for them. `shot` names the Live Photo movie's metadata; without it
    /// the settings ask for no movie. Session queue.
    static func makeSettings(for request: PhotoRequest, shot: RecordedShot?, output: AVCapturePhotoOutput,
                             capabilities: CameraCapabilities) throws -> AVCapturePhotoSettings {
        // capturePhoto raises when there is no live video connection to take the picture from.
        guard let connection = output.connection(with: .video), connection.isEnabled, connection.isActive else {
            throw CameraError.captureFailed("The camera isn't ready yet.")
        }
        let device = sourceDevice(of: output)
        // The output raises for any photo request while the device runs in a Log color space.
        if let device, isLogColorSpace(device) {
            throw CameraError.captureFailed("Photos can't be taken while the camera is set to Apple Log.")
        }

        let rawType = rawPixelFormat(for: request.rawFormat, output: output, device: device, connection: connection)
        var processed = processedFormat(for: request.processedFormat, quality: request.quality, output: output)
        if processed == nil && rawType == nil {
            // RAW alone was asked for but isn't possible right now (Bayer RAW while zoomed, a lens without RAW).
            // A HEIF beats a shutter press that saves nothing.
            processed = processedFormat(for: .heif, quality: request.quality, output: output)
        }
        guard processed != nil || rawType != nil else {
            throw CameraError.captureFailed("The camera offers no photo format right now.")
        }
        let isBayerRAW = rawType.map { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) } ?? false

        let bracketFrames = exposureBracket(for: request, output: output, device: device, capabilities: capabilities)
        let settings: AVCapturePhotoSettings
        if let bracketFrames {
            let bracket = AVCapturePhotoBracketSettings(rawPixelFormatType: rawType ?? 0, processedFormat: processed,
                                                        bracketedSettings: bracketFrames)
            if output.isLensStabilizationDuringBracketedCaptureSupported { bracket.isLensStabilizationEnabled = true }
            settings = bracket
        } else if let rawType, let processed {
            settings = AVCapturePhotoSettings(rawPixelFormatType: rawType, processedFormat: processed)
        } else if let rawType {
            settings = AVCapturePhotoSettings(rawPixelFormatType: rawType)
        } else {
            settings = AVCapturePhotoSettings(format: processed)
        }
        let isBracket = bracketFrames != nil

        if let dimensions = photoDimensions(for: request.resolution, output: output, device: device) {
            settings.maxPhotoDimensions = dimensions
        }
        // Bayer RAW is the sensor readout itself; the output insists on the fastest prioritization for it.
        // Bracket frames must each keep their own exposure, which multi-frame fusion would blend away
        // (the stabilization switch this setting replaced is unsupported for brackets too).
        settings.photoQualityPrioritization = isBayerRAW || isBracket
            ? .speed
            : prioritization(for: request.processing, limit: output.maxPhotoQualityPrioritization)

        // Brackets don't take a flash mode at all; the default (off) is left alone for them.
        var flashCanFire = false
        if !isBracket, let mode = flashMode(for: request.flash), output.supportedFlashModes.contains(mode) {
            settings.flashMode = mode
            flashCanFire = mode != .off
        }
        if request.silentShutter && output.isShutterSoundSuppressionSupported {
            settings.isShutterSoundSuppressionEnabled = true
        }

        // Constant color fires the flash by design and raises without it, and RAW can't carry it. Apple warns
        // against it with locked white balance, where it would override the color the user set.
        let constantColor = request.constantColor && flashCanFire && rawType == nil && !isBracket
            && output.isConstantColorSupported && output.isConstantColorEnabled
            && device?.whiteBalanceMode != .locked
        if constantColor { settings.isConstantColorEnabled = true }

        // ProRAW switches content aware correction off by itself; Bayer RAW and brackets skip it to stay
        // on documented ground.
        let rawAllowsCorrection = rawType.map { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) } ?? true
        if request.contentAwareCorrection, rawAllowsCorrection, !isBracket, output.isContentAwareDistortionCorrectionEnabled {
            settings.isAutoContentAwareDistortionCorrectionEnabled = true
        }

        // PNG and TIFF are made from the camera's photo after the shot and have no movie to pair with.
        let lossless = request.processedFormat.isLossless
        if request.livePhoto, let shot, rawType == nil, !isBracket, !constantColor, !lossless,
           output.isLivePhotoCaptureEnabled, !output.isLivePhotoCaptureSuspended {
            settings.livePhotoMovieFileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("OpenShutter-live-\(UUID().uuidString).mov")
            // The location and the app's mode go into the movie too, so a shared Live Photo keeps them. The photo
            // output adds the rest itself, including the content identifier that pairs the movie with the still.
            settings.livePhotoMovieMetadata = MovieMetadata.items(shot.movie(livePhoto: true))
        }

        // Depth is embedded in HEIF and JPEG only, so it rides on processed single shots, never on PNG or TIFF. A
        // cropped photo can't keep it (its calibration describes the full frame), so the extra processing is skipped
        // for those.
        if request.depth, rawType == nil, !isBracket, !constantColor, !lossless, request.aspect.matches(.fourThree),
           output.isDepthDataDeliveryEnabled {
            settings.isDepthDataDeliveryEnabled = true
            settings.embedsDepthDataInPhoto = true
        }

        // Embedded previews give the result thumbnail without decoding a full 48 MP frame, and let Photos
        // show a RAW-only shot without a RAW develop. Width and height are given together, as required.
        if processed != nil, let codec = preferredThumbnailCodec(settings.availableEmbeddedThumbnailPhotoCodecTypes) {
            settings.embeddedThumbnailPhotoFormat = [
                AVVideoCodecKey: codec,
                AVVideoWidthKey: thumbnailPixelSize,
                AVVideoHeightKey: thumbnailPixelSize,
            ]
        }
        if rawType != nil, let codec = preferredThumbnailCodec(settings.availableRawEmbeddedThumbnailPhotoCodecTypes) {
            settings.rawEmbeddedThumbnailPhotoFormat = [AVVideoCodecKey: codec]
        }

        // GPS goes into every file through the customizer at delivery, DNGs included, from the fix taken at the press.
        return settings
    }

    // MARK: - AVCapturePhotoCaptureDelegate

    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        let isFirst = lock.withLock { () -> Bool in
            guard !announcedCapture else { return false }
            announcedCapture = true
            shutterDate = Date()
            return true
        }
        guard isFirst else { return }
        let willCapture = self.willCapture
        Task { @MainActor in willCapture() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            record(error)
            return
        }
        // The camera's own TIFF model is the phone's name as Apple writes it, which stacks and movies borrow.
        DeviceIdentityResolver.shared.learn(photoMetadata: photo.metadata)
        // All lenses: the output delivers one photo per lens, each naming the lens it came from.
        let member = lensSet?.member(deviceType: photo.sourceDeviceType?.rawValue)
        let metadata = additions(for: photo, member: member)
        // Flattening now, rather than holding the AVCapturePhoto, lets the output recycle its buffers
        // before the next shot.
        var flattened = photo.fileDataRepresentation(with: ShotMetadataCustomizer(additions: metadata))
        if flattened?.isEmpty ?? true {
            // A container that refuses the additions still holds the photo the camera took, with its own metadata.
            Self.log.error("The photo was flattened without the app's additions")
            flattened = photo.fileDataRepresentation()
        }
        guard let data = flattened, !data.isEmpty else {
            record(CameraError.captureFailed("The camera returned no image data."))
            return
        }
        let captured = CapturedPhoto(data: data, isRaw: photo.isRawPhoto, sequence: photo.sequenceCount,
                                     lens: member?.deviceType, facts: ExposureFacts(photo), metadata: metadata)
        // The processed photo shows the shot as it is saved. A DNG's own preview stands in only for RAW alone. A
        // bracket's thumbnail ends on its last frame, the newest result, so that frame stands in for it, and All lenses
        // on the main camera's photo, its newest result.
        let lastFrame = photo.sequenceCount == 0 || photo.sequenceCount == shot.record.context.bracket?.count
        let mainLens = lensSet.map { member?.deviceType == $0.mainDeviceType } ?? true
        let standsForShot = lastFrame && mainLens
            && (!photo.isRawPhoto || photo.resolvedSettings.photoDimensions.width <= 0)
        let previewDate = lock.withLock { () -> Date? in
            photos.append(captured)
            guard standsForShot, !sentPreview else { return nil }
            sentPreview = true
            return shutterDate ?? Date()
        }
        if let previewDate {
            sendPreview(of: captured, date: previewDate, lens: member?.lens ?? shot.record.lens)
        }
    }

    /// Hands the thumbnail its picture now, from the preview embedded in the file, rather than after the crop and the
    /// save, which take a second or more at 48 MP. Read on another queue: this one also delivers the next shot's
    /// callbacks, its shutter among them.
    private func sendPreview(of photo: CapturedPhoto, date: Date, lens: LensRecord) {
        // A DNG is saved whole (prepareAssets), so its preview isn't cut either.
        let aspect = photo.isRaw ? AspectRatio.fourThree : request.aspect
        let progress = self.progress
        DispatchQueue.global(qos: .userInitiated).async {
            guard let image = MediaWriter.preview(of: photo.data, aspect: aspect) else { return }
            let line = Self.summary(photo.facts, fallbackFocalLength: lens.equivalentFocalLength * lens.zoomFactor)
            let preview = PhotoPreview(image: image, summary: line, date: date)
            Task { @MainActor in progress(.preview(preview)) }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL,
                     duration: CMTime, photoDisplayTime: CMTime, resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        guard error == nil else {
            // Photos rejects an asset whose paired movie is damaged; the still is saved on its own instead.
            try? FileManager.default.removeItem(at: outputFileURL)
            return
        }
        lock.withLock { livePhotoMovie = outputFileURL }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        let batch = lock.withLock { () -> Batch? in
            guard !finished else { return nil }
            finished = true
            let batch = Batch(photos: photos, movie: livePhotoMovie, error: firstError ?? error, date: shutterDate ?? Date())
            photos = []
            livePhotoMovie = nil
            return batch
        }
        guard let batch else { return }
        let request = self.request
        let shot = self.shot
        let lensSet = self.lensSet
        let completion = self.completion
        let backgroundTime = self.backgroundTime
        // The session is free from here on: what is left works on the data alone.
        let progress = self.progress
        Task { @MainActor in progress(.captured) }
        // Cropping a 48 MP frame and waiting on Photos must not hold up the output's delegate queue.
        Self.deliveryLock.withLock {
            let previousCrop = Self.lastCrop
            let previousSave = Self.lastSave
            // Neither task throws or returns early, even if cancelled, so a queued photo can't lose its completion.
            let crop = Task.detached(priority: .userInitiated) { () -> [PreparedAsset] in
                await previousCrop?.value
                return Self.prepareAssets(batch, request: request, lensSet: lensSet)
            }
            Self.lastCrop = Task.detached(priority: .userInitiated) { _ = await crop.value }
            Self.lastSave = Task.detached(priority: .userInitiated) {
                let assets = await crop.value
                await previousSave?.value
                let result = await Self.saveAssets(assets, of: batch, shot: shot, lensSet: lensSet)
                await MainActor.run {
                    completion(result)
                    backgroundTime.end()
                }
            }
        }
    }

    // MARK: - Delivery

    /// Crops run one at a time, in the order captures finish. A crop decodes the whole 48 MP frame (about 195 MB)
    /// before encoding it, so overlapping ones would multiply that and compete for the CPU. Saves run one at a time
    /// in the same order, so results come back oldest first, and each one overlaps the next photo's crop instead of
    /// holding it up.
    private static let deliveryLock = NSLock()
    /// The newest crop, which the next one waits for. Guarded by `deliveryLock`.
    nonisolated(unsafe) private static var lastCrop: Task<Void, Never>?
    /// The newest save, which the next one waits for. Guarded by `deliveryLock`.
    nonisolated(unsafe) private static var lastSave: Task<Void, Never>?

    private func record(_ error: Error) {
        lock.withLock {
            if firstError == nil { firstError = error }
        }
    }

    /// The shot's additions for this photo: when it was taken and, in an exposure bracket, which frame it is and
    /// how far it sits from the metered exposure (frames come center first, as the offsets do). All lenses: which lens
    /// took it, at that lens's own framing, and the press it shares with the other lenses' photos.
    private func additions(for photo: AVCapturePhoto, member: LensSetPlan.Member?) -> ImageMetadata {
        var shot = self.shot
        if let date = lock.withLock({ shutterDate }) {
            shot.record.date = date
            shot.record.writtenDate = date
        }
        if let lensSet {
            if let member {
                shot.record.lens = member.lens
                shot.record.context.displayZoom = member.zoom
            }
            shot.record.context.lensSet = LensSetPosition(group: lensSet.group, zoom: member?.zoom ?? 0)
        }
        if photo.sequenceCount > 0, var bracket = shot.record.context.bracket, bracket.kind == .exposure {
            let offsets = request.bracket.exposureOffsets()
            bracket.index = photo.sequenceCount
            if photo.sequenceCount <= offsets.count {
                bracket.value = offsets[photo.sequenceCount - 1]
            }
            shot.record.context.bracket = bracket
        }
        // Fast capture can lower the processing of a photo taken in quick succession, and the output doesn't say how
        // far, so the level is left out rather than guessed. Minimal is as low as it goes, so it stays.
        if photo.resolvedSettings.isFastCapturePrioritizationEnabled, shot.record.context.processing != .minimal {
            shot.record.context.processing = nil
        }
        return shot.additions
    }

    /// One asset of a batch, cropped and ready to save.
    private struct PreparedAsset: Sendable {
        var primary: EncodedImage
        /// The processed photo's, merged in at the save.
        var additions: ImageMetadata?
        /// The DNG saved beside a processed photo.
        var raw: Data?
        var movie: URL?
        var facts: ExposureFacts
        /// A DNG came with the frame, beside the processed photo or alone.
        var hasRaw: Bool
        /// All lenses: the device type of the lens that took it.
        var lens: String?
    }

    /// Crops every asset of the batch. One asset per bracket frame, and per lens for All lenses; a RAW and a processed
    /// photo of the same frame become one asset with the DNG as its alternate resource.
    private static func prepareAssets(_ batch: Batch, request: PhotoRequest, lensSet: LensSetPlan?) -> [PreparedAsset] {
        let isBracket = batch.isBracket
        var assets: [PreparedAsset] = []
        for (processed, raw) in lensGroups(batch.photos, lensSet: lensSet).flatMap(pairedAssets) {
            let primary: EncodedImage
            if let processed {
                primary = prepare(processed.data, request: request)
            } else if let raw {
                // A DNG is never cropped: it is the sensor record, and editors apply their own crop.
                primary = unchanged(raw.data, fallbackType: rawTypeIdentifier)
            } else {
                continue
            }
            assets.append(PreparedAsset(primary: primary, additions: processed?.metadata,
                                        raw: processed == nil ? nil : raw?.data,
                                        movie: !isBracket && processed != nil ? batch.movie : nil,
                                        facts: (processed?.facts ?? ExposureFacts()).filled(from: raw?.facts),
                                        hasRaw: raw != nil, lens: processed?.lens ?? raw?.lens))
        }
        return assets
    }

    /// The photos in groups that pair only among themselves: all of them for a press on one lens, or each lens's own
    /// for All lenses. The lenses keep their order, with the main camera's photo last, so it is the newest result.
    private static func lensGroups(_ photos: [CapturedPhoto], lensSet: LensSetPlan?) -> [[CapturedPhoto]] {
        guard let lensSet else { return [photos] }
        let byLens = Dictionary(grouping: photos, by: \.lens)
        let others = lensSet.members.map(\.deviceType).filter { $0 != lensSet.mainDeviceType }
        // A photo that named no lens of the set goes first, so it never takes the main camera's place.
        var groups: [[CapturedPhoto]] = byLens[String?.none].map { [$0] } ?? []
        for lens in others + [lensSet.mainDeviceType] {
            if let group = byLens[lens] { groups.append(group) }
        }
        return groups
    }

    /// Saves and summarizes the batch's prepared assets.
    private static func saveAssets(_ assets: [PreparedAsset], of batch: Batch, shot: RecordedShot,
                                   lensSet: LensSetPlan?) async -> Result<[CaptureResult], Error> {
        defer {
            // Photos moves the movie on success; anything still there belongs to a failed save.
            if let movie = batch.movie { try? FileManager.default.removeItem(at: movie) }
        }
        let isBracket = batch.isBracket
        var results: [CaptureResult] = []

        for asset in assets {
            let primary = asset.primary
            let outcome = await save(primary, additions: asset.additions, raw: asset.raw, movie: asset.movie,
                                     location: shot.assetLocation, date: batch.date)
            // The EXIF focal length wins when present because it includes zoom; the lens at its zoom covers the rest.
            let member = lensSet?.member(deviceType: asset.lens)
            let lens = member?.lens ?? shot.record.lens
            let line = summary(asset.facts, fallbackFocalLength: lens.equivalentFocalLength * lens.zoomFactor)
            // All lenses: the press, and the lens as its button names it, so the gallery can offer Keep.
            let setID = lensSet?.group.uuidString
            let lensLabel = lensSet.flatMap { set in member.map { LensSetPosition(group: set.group, zoom: $0.zoom).label } }
            if let separate = outcome.separateRaw {
                // Listed before the photo, so the photo stays the newest result: the one the review opens on.
                results.append(CaptureResult(kind: isBracket ? .bracket : .raw, assetIdentifier: separate.identifier,
                                             thumbnail: separate.thumbnail ?? primary.thumbnail, summary: line,
                                             date: batch.date, savedToLibrary: separate.saved,
                                             lensSet: setID, lens: lensLabel))
            }
            let keptRaw = asset.hasRaw && outcome.separateRaw == nil
            let kind: CaptureResult.Kind = isBracket ? .bracket : (keptRaw ? .raw : .photo)
            results.append(CaptureResult(kind: kind, assetIdentifier: outcome.identifier, thumbnail: primary.thumbnail,
                                         summary: line, date: batch.date, savedToLibrary: outcome.saved,
                                         lensSet: setID, lens: lensLabel))
        }

        guard !results.isEmpty else {
            if let error = batch.error as? CameraError { return .failure(error) }
            // AVFoundation's text names error domains and codes; the log keeps it, people get a plain line.
            if let error = batch.error { Self.log.error("Capture failed: \(error, privacy: .public)") }
            let reason = batch.error == nil ? "The camera returned no photo." : "Try again."
            return .failure(CameraError.captureFailed(reason))
        }
        // A save that failed still returns its result, marked unsaved, so the model can tell the user.
        return .success(results)
    }

    /// What a save put in the library.
    private struct SaveOutcome {
        var saved: Bool
        var identifier: String?
        /// The DNG as an asset of its own, when Photos refused it beside the processed photo.
        var separateRaw: (saved: Bool, identifier: String?, thumbnail: CGImage?)?
    }

    /// - Parameter additions: a processed photo's, whose XMP is merged in here because only the save knows whether
    ///   the still keeps its movie. ImageIO may not take XMP into a PNG or TIFF; the file then goes without it.
    private static func save(_ primary: EncodedImage, additions: ImageMetadata?, raw: Data?, movie: URL?,
                             location: GeoTag?, date: Date) async -> SaveOutcome {
        var data = primary.data
        if var additions {
            // A still saved without its movie (none was recorded, or Photos refused the pair) is no Live Photo.
            if movie == nil {
                additions.xmp.removeAll { $0.field == .livePhoto }
            }
            // After the crop, which encodes from the property dictionary and would drop an XMP packet.
            data = ImageIOMetadata.addingXMP(to: data, additions)
        }
        do {
            let identifier = try await PhotoLibrary.savePhoto(primary: data, primaryType: primary.typeIdentifier,
                                                              raw: raw, livePhotoMovie: movie, location: location,
                                                              creationDate: date, isCapture: true)
            return SaveOutcome(saved: true, identifier: identifier)
        } catch {
            // Without add access a retry would only fail again.
            guard await PhotoLibrary.ensureAddAccess() else { return SaveOutcome(saved: false, identifier: nil) }
            // Photos refuses the whole asset when the still and movie don't pair up; the still alone is
            // still worth keeping.
            if movie != nil {
                return await save(primary, additions: additions, raw: raw, movie: nil, location: location, date: date)
            }
            // Photos documents RAW beside a JPEG or HEIF, and nothing says it takes one beside a PNG or TIFF. A pair
            // it refuses goes in as two assets, the DNG on its own as RAW only saves it, so neither file is lost.
            guard let raw else { return SaveOutcome(saved: false, identifier: nil) }
            var outcome = await save(primary, additions: additions, raw: nil, movie: nil, location: location, date: date)
            let file = unchanged(raw, fallbackType: rawTypeIdentifier)
            let alone = await save(file, additions: nil, raw: nil, movie: nil, location: location, date: date)
            outcome.separateRaw = (alone.saved, alone.identifier, file.thumbnail)
            return outcome
        }
    }

    /// Processed and RAW photos grouped into assets, in capture order. The two halves of one frame share a
    /// bracket sequence number. Should an OS ever number every photo separately instead, the sets don't
    /// overlap and equal counts pair in delivery order. Anything unmatched is saved as its own asset.
    private static func pairedAssets(_ photos: [CapturedPhoto]) -> [(processed: CapturedPhoto?, raw: CapturedPhoto?)] {
        let processed = photos.filter { !$0.isRaw }.sorted { $0.sequence < $1.sequence }
        let raws = photos.filter { $0.isRaw }.sorted { $0.sequence < $1.sequence }
        if raws.isEmpty { return processed.map { (processed: $0, raw: nil) } }
        if processed.isEmpty { return raws.map { (processed: nil, raw: $0) } }
        if processed.count == raws.count,
           Set(processed.map(\.sequence)).isDisjoint(with: raws.map(\.sequence)) {
            return zip(processed, raws).map { (processed: $0, raw: $1) }
        }
        var rawsBySequence = Dictionary(grouping: raws, by: \.sequence)
        var assets: [(processed: CapturedPhoto?, raw: CapturedPhoto?)] = processed.map { photo in
            let partner = rawsBySequence[photo.sequence]?.first
            if partner != nil { rawsBySequence[photo.sequence]?.removeFirst() }
            return (processed: photo, raw: partner)
        }
        for leftover in rawsBySequence.values.joined().sorted(by: { $0.sequence < $1.sequence }) {
            assets.append((processed: nil, raw: leftover))
        }
        return assets
    }

    /// The photo cropped to the request's aspect, or as delivered when cropping fails: losing the shot
    /// over a crop would be worse than a 4:3 frame. PNG and TIFF are written here from the camera's lossless HEIF.
    private static func prepare(_ data: Data, request: PhotoRequest) -> EncodedImage {
        var quality = request.quality
        if request.processedFormat.isLossless {
            do {
                return try MediaWriter.convert(data, to: request.processedFormat, aspect: request.aspect)
            } catch {
                log.error("The photo was kept as the camera wrote it: \(error.localizedDescription, privacy: .public)")
            }
            // The camera's file is lossless; a crop of it should stay that way.
            quality = 1
        }
        if let cropped = try? MediaWriter.crop(data, to: request.aspect, quality: quality) {
            return cropped
        }
        return unchanged(data, fallbackType: sniffedType(data))
    }

    /// The data as delivered, with its type, displayed size and thumbnail. MediaWriter documents a 4:3 crop as
    /// returning the data untouched, so it describes the file without re-encoding it. Data ImageIO can't parse
    /// keeps the fallback type and an unknown (zero) size; Photos is the final judge of whether it is usable.
    private static func unchanged(_ data: Data, fallbackType: String) -> EncodedImage {
        if let described = try? MediaWriter.crop(data, to: .fourThree, quality: 1) {
            return described
        }
        return EncodedImage(data: data, typeIdentifier: fallbackType, pixelSize: PixelSize(width: 0, height: 0), thumbnail: nil)
    }

    /// JPEG starts with FF D8 FF; everything else the output delivers here is HEIF.
    private static func sniffedType(_ data: Data) -> String {
        let jpegMagic: [UInt8] = [0xFF, 0xD8, 0xFF]
        return data.prefix(3).elementsEqual(jpegMagic) ? "public.jpeg" : "public.heic"
    }

    private static func summary(_ facts: ExposureFacts, fallbackFocalLength: Double) -> String {
        let exposure = MediaWriter.summary(exposureSeconds: facts.seconds ?? 0, iso: facts.iso ?? 0,
                                           aperture: facts.aperture ?? 0)
        let focal = facts.focalLength35mm ?? fallbackFocalLength
        guard focal.isFinite, focal > 0 else { return exposure }
        let lens = LensMath.focalLengthLabel(focal)
        return exposure.isEmpty ? lens : exposure + " \u{00B7} " + lens
    }

    // MARK: - Settings helpers

    private static let log = Logger(subsystem: "ca.katsuma.openshutter", category: "Metadata")

    /// Long side of result thumbnails, matching MediaWriter's.
    private static let thumbnailPixelSize = 400

    /// DNG; Photos wants this rather than the generic camera RAW type.
    private static let rawTypeIdentifier = "com.adobe.raw-image"

    private static func sourceDevice(of output: AVCapturePhotoOutput) -> AVCaptureDevice? {
        for connection in output.connections {
            for port in connection.inputPorts where port.mediaType == .video {
                if let input = port.input as? AVCaptureDeviceInput { return input.device }
            }
        }
        return nil
    }

    private static func processedFormat(for format: ProcessedFormat, quality: Double, output: AVCapturePhotoOutput) -> [String: Any]? {
        let preferred: [AVVideoCodecType]
        var compression = quality.isFinite ? min(max(quality, 0), 1) : 0.9
        switch format {
        case .none: return nil
        case .heif: preferred = [.hevc, .jpeg]
        case .jpeg: preferred = [.jpeg, .hevc]
        case .png, .tiff:
            // The photo output writes no PNG, and TIFF only from an uncompressed capture that gives up responsive
            // capture's overlap. So these are shot as a HEIF at quality 1, which AVFoundation documents as lossless,
            // and converted at delivery (MediaWriter.convert). A JPEG at full quality stands in without HEVC.
            preferred = [.hevc, .jpeg]
            compression = 1
        }
        let available = output.availablePhotoCodecTypes
        guard let codec = preferred.first(where: { available.contains($0) }) else { return nil }
        return [AVVideoCodecKey: codec, AVVideoCompressionPropertiesKey: [AVVideoQualityKey: compression]]
    }

    private static func rawPixelFormat(for format: RawFormat, output: AVCapturePhotoOutput, device: AVCaptureDevice?,
                                       connection: AVCaptureConnection) -> OSType? {
        guard format != .none else { return nil }
        let available = output.availableRawPhotoPixelFormatTypes
        if format == .proRAW, output.isAppleProRAWEnabled,
           let proRAW = available.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) {
            return proRAW
        }
        // Without ProRAW (not enabled, or not on this lens) a Bayer DNG is still RAW. The output raises for
        // Bayer RAW at any zoom other than exactly 1, so a zoomed shot, or one taken mid zoom ramp, drops RAW.
        guard let device, device.videoZoomFactor == 1, !device.isRampingVideoZoom,
              connection.videoScaleAndCropFactor == 1 else { return nil }
        return available.first { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
    }

    /// JPEG previews open everywhere; otherwise the output's first (most compatible) choice.
    private static func preferredThumbnailCodec(_ codecs: [AVVideoCodecType]) -> AVVideoCodecType? {
        codecs.contains(.jpeg) ? .jpeg : codecs.first
    }

    /// The exposure bracket for the output, or nil for a single photo. Center frame first, symmetric,
    /// never longer than the output allows, every value inside the active format's limits.
    private static func exposureBracket(for request: PhotoRequest, output: AVCapturePhotoOutput, device: AVCaptureDevice?,
                                        capabilities: CameraCapabilities) -> [AVCaptureBracketedStillImageSettings]? {
        guard request.bracket.kind == .exposure, let device else { return nil }
        let offsets = request.bracket.exposureOffsets()
        var count = min(offsets.count, output.maxBracketedCapturePhotoCount)
        // Offsets come center first and then in pairs, so an odd prefix stays balanced around the metered shot.
        if count < offsets.count && count % 2 == 0 { count -= 1 }
        guard count >= 2 else { return nil }

        let format = device.activeFormat
        // Exposure target bias only steers auto exposure; locked or custom exposure ignores it, so those
        // brackets are built from explicit durations and ISOs around what the sensor is doing now.
        var base = request.bracketBase
        if base == nil && device.exposureMode != .continuousAutoExposure && device.exposureMode != .autoExpose {
            base = ExposureValues(seconds: device.exposureDuration.seconds, iso: Double(device.iso),
                                  aperture: Double(device.lensAperture))
        }
        if let base {
            return request.bracket.exposures(around: base, ranges: capabilities.exposure).prefix(count).map { values in
                AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(
                    exposureDuration: clampedDuration(values.seconds, for: format),
                    iso: clampedISO(values.iso, for: format)
                )
            }
        }
        let current = device.exposureTargetBias
        let lower = device.minExposureTargetBias
        let upper = device.maxExposureTargetBias
        return offsets.prefix(count).map { offset in
            let wanted = current + Float(offset)
            let bias = wanted.isFinite && lower <= upper
                ? min(max(wanted, lower), upper)
                : AVCaptureDevice.currentExposureTargetBias
            return AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: bias)
        }
    }

    /// Stays in CMTime for the final clamp so rounding can't land a hair outside the format's range.
    private static func clampedDuration(_ seconds: Double, for format: AVCaptureDevice.Format) -> CMTime {
        let lower = format.minExposureDuration
        let upper = format.maxExposureDuration
        // Without usable bounds nothing can be checked, so the frame keeps the current duration, which bracket
        // settings accept by documentation.
        guard lower.isNumeric, upper.isNumeric, CMTimeCompare(lower, upper) <= 0 else {
            return AVCaptureDevice.currentExposureDuration
        }
        guard seconds.isFinite, seconds > 0 else { return lower }
        let bounded = min(max(seconds, lower.seconds), upper.seconds)
        let time = CMTime(seconds: bounded, preferredTimescale: 1_000_000_000)
        return CMTimeMinimum(CMTimeMaximum(time, lower), upper)
    }

    private static func clampedISO(_ iso: Double, for format: AVCaptureDevice.Format) -> Float {
        let lower = format.minISO
        let upper = format.maxISO
        guard lower.isFinite, upper.isFinite, lower <= upper else { return AVCaptureDevice.currentISO }
        guard iso.isFinite else { return lower }
        return min(max(Float(iso), lower), upper)
    }

    /// The supported size for `resolution` that the output can deliver right now, or nil to keep the default.
    private static func photoDimensions(for resolution: PhotoResolution, output: AVCapturePhotoOutput,
                                        device: AVCaptureDevice?) -> CMVideoDimensions? {
        guard let device else { return nil }
        let limit = output.maxPhotoDimensions
        let allowed = serviceable(device.activeFormat.supportedMaxPhotoDimensions, output: output).filter {
            $0.width <= limit.width && $0.height <= limit.height
        }
        return pickDimensions(resolution, from: allowed)
    }

    /// Sizes the output delivers as asked. Apple documents 5712 x 4284 (24 MP) as serviced at that size only
    /// through deferred delivery, which stays off here so every photo can be cropped and saved by this
    /// coordinator; requesting it would quietly return a smaller photo instead.
    private static func serviceable(_ dimensions: [CMVideoDimensions], output: AVCapturePhotoOutput) -> [CMVideoDimensions] {
        guard !output.isAutoDeferredPhotoDeliveryEnabled else { return dimensions }
        return dimensions.filter { !($0.width == 5712 && $0.height == 4284) }
    }

    private static func isLogColorSpace(_ device: AVCaptureDevice) -> Bool {
        if device.activeColorSpace == .appleLog { return true }
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return device.activeColorSpace == .appleLog2
        }
        #endif
        return false
    }

    /// Automatic takes the largest size. A megapixel choice takes the largest size not clearly above it
    /// (a "48 MP" sensor delivers 48.8), or the smallest when even that is bigger. The rule is CameraCore's, so the
    /// menus that name a lens's size say what a photo gets.
    private static func pickDimensions(_ resolution: PhotoResolution, from candidates: [CMVideoDimensions]) -> CMVideoDimensions? {
        // A size without a width or height counts as nothing, which the rule never takes.
        let counts = candidates.map { $0.width > 0 && $0.height > 0 ? Int($0.width) * Int($0.height) : 0 }
        return resolution.pick(amongPixelCounts: counts).map { candidates[$0] }
    }

    private static func sameDimensions(_ a: CMVideoDimensions, _ b: CMVideoDimensions) -> Bool {
        a.width == b.width && a.height == b.height
    }

    private static func prioritization(for level: ProcessingLevel,
                                       limit: AVCapturePhotoOutput.QualityPrioritization) -> AVCapturePhotoOutput.QualityPrioritization {
        let wanted: AVCapturePhotoOutput.QualityPrioritization
        switch level {
        case .minimal: wanted = .speed
        case .balanced: wanted = .balanced
        case .maximum: wanted = .quality
        }
        return wanted.rawValue <= limit.rawValue ? wanted : limit
    }

    /// The level a photo's settings run at, for its file: Bayer RAW and brackets run at speed whatever was asked,
    /// and the output's limit can lower the rest.
    static func processingLevel(of prioritization: AVCapturePhotoOutput.QualityPrioritization) -> ProcessingLevel {
        switch prioritization {
        case .speed: return .minimal
        case .balanced: return .balanced
        case .quality: return .maximum
        @unknown default: return .balanced
        }
    }

    private static func flashMode(for setting: FlashSetting) -> AVCaptureDevice.FlashMode? {
        switch setting {
        case .off: return nil
        case .auto: return .auto
        case .on: return .on
        }
    }

    /// The flash a photo's settings run with, for its file: off on a lens without one.
    static func flashSetting(of mode: AVCaptureDevice.FlashMode) -> FlashSetting {
        switch mode {
        case .on: return .on
        case .auto: return .auto
        case .off: return .off
        @unknown default: return .off
        }
    }

    /// Depth delivery limits zoom on some formats: only listed factors are legal and any other raises.
    /// Depth stays off unless every zoom the app can set remains legal with it.
    private static func depthAllowsZoom(device: AVCaptureDevice?, zoomRange: ClosedRange<Double>) -> Bool {
        guard let device else { return false }
        let format = device.activeFormat
        if format.zoomFactorsOutsideOfVideoZoomRangesForDepthDeliverySupported { return true }
        let ranges = format.supportedVideoZoomRangesForDepthDataDelivery
        if ranges.isEmpty { return true }
        let lower = min(Double(device.minAvailableVideoZoomFactor), zoomRange.lowerBound)
        let upper = max(min(Double(device.maxAvailableVideoZoomFactor), Double(format.videoMaxZoomFactor), 15), zoomRange.upperBound)
        return ranges.contains { Double($0.lowerBound) <= lower + 0.001 && Double($0.upperBound) >= upper - 0.001 }
    }
}

// MARK: - Private types

/// A UIKit background task that ends exactly once. `end` may run before `begin` when both are queued on the main
/// actor; the late `begin` then does nothing instead of holding the app awake until iOS cuts it off.
private final class BackgroundTime: @unchecked Sendable {
    /// Main actor only.
    private var identifier = UIBackgroundTaskIdentifier.invalid
    private var isFinished = false

    @MainActor func begin() {
        guard identifier == .invalid, !isFinished else { return }
        // Captured strongly: if the coordinator is gone when time runs out, the task must still end, or iOS
        // terminates the app.
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Save photo") {
            // Out of time: the save resumes when the app comes back.
            self.end()
        }
    }

    @MainActor func end() {
        isFinished = true
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

/// All lenses: the lenses one press takes a photo with, and the press they share.
struct LensSetPlan: Sendable {
    struct Member: Sendable {
        /// AVCaptureDevice.DeviceType's raw value, which the lens's photo names as its source.
        var deviceType: String
        /// The lens at its own zoom 1, for the photo's metadata.
        var lens: LensRecord
        /// Zoom relative to the back wide camera, as the lens's button names it.
        var zoom: Double
    }

    /// One per press, the same in every lens's photo of it.
    var group: UUID
    var members: [Member]
    /// The main camera's lens, whose photo stands for the press on the thumbnail.
    var mainDeviceType: String

    func member(deviceType: String?) -> Member? {
        guard let deviceType else { return nil }
        return members.first { $0.deviceType == deviceType }
    }
}

/// One flattened photo from the output, with the exposure it was taken at.
private struct CapturedPhoto: Sendable {
    var data: Data
    var isRaw: Bool
    /// 1-based bracket position, 0 for a single shot.
    var sequence: Int
    /// All lenses: the device type of the lens that took it. Photos pair by lens as well as by sequence.
    var lens: String?
    var facts: ExposureFacts
    /// What the file adds to the camera's metadata, its XMP among it.
    var metadata: ImageMetadata
}

/// Everything a finished capture produced, handed to the background save.
private struct Batch: Sendable {
    var photos: [CapturedPhoto]
    var movie: URL?
    var error: Error?
    var date: Date

    /// Bracket frames carry their place in the bracket; a single shot has none.
    var isBracket: Bool { photos.contains { $0.sequence > 0 } }
}

/// Exposure values for the summary line, from the photo's EXIF.
private struct ExposureFacts: Sendable {
    var seconds: Double?
    var iso: Double?
    var aperture: Double?
    var focalLength35mm: Double?

    init() {}

    init(_ photo: AVCapturePhoto) {
        let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]
        seconds = Self.positive(exif?[kCGImagePropertyExifExposureTime as String])
        iso = Self.positive((exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first)
        aperture = Self.positive(exif?[kCGImagePropertyExifFNumber as String])
        focalLength35mm = Self.positive(exif?[kCGImagePropertyExifFocalLenIn35mmFilm as String])
        // A bracket frame's EXIF is the authority, but its own settings say the same when EXIF is thin.
        if let frame = photo.bracketSettings as? AVCaptureManualExposureBracketedStillImageSettings {
            if seconds == nil, frame.exposureDuration.isNumeric { seconds = Self.positive(frame.exposureDuration.seconds) }
            if iso == nil { iso = Self.positive(Double(frame.iso)) }
        }
    }

    /// Fields this photo lacks, taken from its RAW or processed partner.
    func filled(from other: ExposureFacts?) -> ExposureFacts {
        guard let other else { return self }
        var result = self
        result.seconds = seconds ?? other.seconds
        result.iso = iso ?? other.iso
        result.aperture = aperture ?? other.aperture
        result.focalLength35mm = focalLength35mm ?? other.focalLength35mm
        return result
    }

    private static func positive(_ value: Any?) -> Double? {
        let number: Double?
        switch value {
        case let value as Double: number = value
        case let value as NSNumber: number = value.doubleValue
        default: number = nil
        }
        guard let number, number.isFinite, number > 0 else { return nil }
        return number
    }
}

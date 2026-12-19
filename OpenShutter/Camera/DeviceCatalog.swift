import Foundation
import AVFoundation
import CoreMedia
import CameraCore

/// The physical cameras the app drives one at a time. Virtual multi-lens devices are left out of them on purpose:
/// Apple documents that they reject custom exposure, custom lens positions and custom white balance gains,
/// which are the whole point of this app. Switching lenses swaps the session input instead. The one exception is
/// All lenses, which runs on auto anyway and needs Apple's combined camera to take a photo with every lens at once.
struct DeviceCatalog {
    struct Camera {
        let device: AVCaptureDevice
        let lens: LensInfo
    }

    /// All lenses: Apple's combined back camera, and its lenses as the catalog knows them.
    struct Combined {
        struct Member {
            /// The physical lens, from `cameras`.
            let lens: LensInfo
            /// AVCaptureDevice.DeviceType's raw value, which each of this lens's photos names as its source.
            let deviceType: String
            /// The combined camera's zoom at which the preview shows what this lens takes.
            let framingZoom: Double
        }

        let camera: Camera
        /// Widest first, in the combined camera's own order.
        let members: [Member]

        /// The main camera, 1x: the framing All lenses opens on, and the photo the thumbnail shows.
        var main: Member {
            members.first { $0.lens.kind == .wide } ?? members[0]
        }

        /// The lenses as capabilities list them.
        var choices: [AllLensesLens] {
            members.map { member in
                AllLensesLens(preset: LensPreset(lensID: member.lens.id, zoomFactor: 1, displayZoom: member.lens.relativeZoom),
                              framingZoom: member.framingZoom)
            }
        }

        func member(lensID: String) -> Member? {
            members.first { $0.lens.id == lensID }
        }
    }

    /// Back cameras ordered by focal length, then the front camera.
    let cameras: [Camera]
    /// Lens picker buttons, ascending display zoom.
    let presets: [LensPreset]
    /// nil on phones with a single back lens, which never offer All lenses.
    var combined: Combined? = nil

    var lenses: [LensInfo] { cameras.map(\.lens) }

    var isEmpty: Bool { cameras.isEmpty }

    func camera(id: String?) -> Camera? {
        guard let id else { return nil }
        return cameras.first { $0.device.uniqueID == id }
    }

    /// The main back camera, the one the Camera app opens with.
    var defaultCamera: Camera? {
        cameras.first { $0.lens.kind == .wide } ?? cameras.first { !$0.lens.isFront } ?? cameras.first
    }

    /// Session queue: discovery can block while the camera system wakes up.
    static func discover() -> DeviceCatalog {
        let back = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
            mediaType: .video,
            position: .back
        ).devices
        let frontCandidates = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTrueDepthCamera],
            mediaType: .video,
            position: .front
        ).devices
        // A plain front camera takes custom exposure, so the wide comes first, then the ultra wide that iPads with
        // Center Stage have in its place; without it, App Review's iPad would find no front camera. TrueDepth is only
        // the fallback. Picked by type, because the order of a discovery session's devices isn't documented.
        let front = frontCandidates.first { $0.deviceType == .builtInWideAngleCamera }
            ?? frontCandidates.first { $0.deviceType == .builtInUltraWideCamera }
            ?? frontCandidates.first

        let measuredBack = back.map { device in
            (device: device, kind: kind(of: device), focal: equivalentFocalLength(of: device))
        }
        .sorted { $0.focal < $1.focal }

        // Zoom numbers are relative to the main camera, like the "1×" button in the Camera app.
        let reference = measuredBack.first(where: { $0.kind == .wide })?.focal
            ?? measuredBack.first?.focal
            ?? 0

        var cameras: [Camera] = measuredBack.map { entry in
            let relative = reference > 0 ? roundedZoom(LensMath.relativeZoom(focalLength: entry.focal, reference: reference)) : 1
            return Camera(device: entry.device, lens: lensInfo(entry.device, kind: entry.kind, focal: entry.focal, relativeZoom: relative))
        }
        if let front {
            let lens = lensInfo(front, kind: .front, focal: equivalentFocalLength(of: front), relativeZoom: 1)
            cameras.append(Camera(device: front, lens: lens))
        }
        return DeviceCatalog(cameras: cameras, presets: makePresets(for: cameras), combined: combinedCamera(among: cameras))
    }

    /// All lenses: the back combined camera with the most lenses, each matched to the physical lens the catalog
    /// drives on its own, so its photos can be named like that lens's button. nil where any lens doesn't match.
    private static func combinedCamera(among cameras: [Camera]) -> Combined? {
        let candidates = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera],
            mediaType: .video,
            position: .back
        ).devices.filter { $0.isVirtualDevice && $0.constituentDevices.count >= 2 }
        guard let device = candidates.max(by: { $0.constituentDevices.count < $1.constituentDevices.count }) else {
            return nil
        }
        let back = cameras.filter { !$0.lens.isFront }
        var lenses: [LensInfo] = []
        for constituent in device.constituentDevices {
            // By identifier, or by kind should a system ever give the lens inside another identifier.
            guard let match = back.first(where: { $0.device.uniqueID == constituent.uniqueID })
                    ?? back.first(where: { $0.lens.kind == kind(of: constituent) }),
                  !lenses.contains(where: { $0.id == match.lens.id }) else { return nil }
            lenses.append(match.lens)
        }
        let framing = LensMath.combinedFramingZooms(
            switchOver: device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue),
            relativeZooms: lenses.map(\.relativeZoom)
        )
        let members = zip(device.constituentDevices, zip(lenses, framing)).map { constituent, pair in
            Combined.Member(lens: pair.0, deviceType: constituent.deviceType.rawValue, framingZoom: pair.1)
        }
        // At zoom 1 the combined camera frames like its first lens, which is what the readings' zoom is relative to.
        let first = lenses[0]
        let lens = LensInfo(id: device.uniqueID, kind: first.kind, name: device.localizedName,
                            equivalentFocalLength: first.equivalentFocalLength, relativeZoom: first.relativeZoom,
                            aperture: first.aperture)
        return Combined(camera: Camera(device: device, lens: lens), members: members)
    }

    // MARK: - Lens facts

    static func kind(of device: AVCaptureDevice) -> LensInfo.Kind {
        if device.position == .front { return .front }
        switch device.deviceType {
        case .builtInUltraWideCamera: return .ultraWide
        case .builtInWideAngleCamera: return .wide
        case .builtInTelephotoCamera: return .telephoto
        default: return .external
        }
    }

    /// 35 mm equivalent focal length. iOS 26 reports Apple's nominal value; earlier systems only give the
    /// field of view of a format, so it is derived from the full-sensor photo format.
    static func equivalentFocalLength(of device: AVCaptureDevice) -> Double {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let nominal = Double(device.nominalFocalLengthIn35mmFilm)
            if nominal.isFinite, nominal > 0 { return nominal }
        }
        #endif
        let format = photoFormat(of: device)
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        // The field of view runs along the long side, so the sensor's shape matters for the diagonal.
        let aspect = dimensions.width > 0 && dimensions.height > 0 ? Double(dimensions.width) / Double(dimensions.height) : 4.0 / 3.0
        let focal = LensMath.equivalentFocalLength(horizontalFOV: Double(format.videoFieldOfView), aspect: aspect)
        if focal.isFinite, focal > 0 { return focal }
        // Only reached when the format reports no field of view; typical iPhone values keep the zoom maths sane.
        switch kind(of: device) {
        case .ultraWide: return 13
        case .telephoto: return 77
        case .front: return 23
        case .wide, .external: return 24
        }
    }

    /// The format the `.photo` session preset selects: full sensor, highest photo quality. Field of view and
    /// the secondary native zoom factors are read from it so they match what the session will run.
    static func photoFormat(of device: AVCaptureDevice) -> AVCaptureDevice.Format {
        device.formats.first { $0.isHighestPhotoQualitySupported } ?? device.activeFormat
    }

    /// f-number at the lens's default opening. Variable apertures (iOS 27) report their resting value.
    static func defaultAperture(of device: AVCaptureDevice) -> Double {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            let resting = Double(photoFormat(of: device).defaultLensAperture)
            if resting.isFinite, resting > 0 { return resting }
        }
        #endif
        let fixed = Double(device.lensAperture)
        return fixed.isFinite && fixed > 0 ? fixed : 1.8
    }

    /// Apple labels lenses with round numbers (13 mm on a 24 mm main camera is ".5", 77 mm is "3"), so values
    /// within 10% of one snap to it. Anything else keeps one decimal, like the 2.5x of older telephotos.
    static func roundedZoom(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return 1 }
        let marks: [Double] = [0.5, 1, 2, 3, 4, 5, 8, 10]
        if let mark = marks.first(where: { abs(value - $0) / $0 < 0.1 }) { return mark }
        return (value * 10).rounded() / 10
    }

    private static func lensInfo(_ device: AVCaptureDevice, kind: LensInfo.Kind, focal: Double, relativeZoom: Double) -> LensInfo {
        LensInfo(
            id: device.uniqueID,
            kind: kind,
            name: device.localizedName,
            equivalentFocalLength: focal,
            relativeZoom: relativeZoom,
            aperture: defaultAperture(of: device)
        )
    }

    // MARK: - Presets

    private static func makePresets(for cameras: [Camera]) -> [LensPreset] {
        var back: [LensPreset] = cameras.filter { !$0.lens.isFront }.map {
            LensPreset(lensID: $0.lens.id, zoomFactor: 1, displayZoom: $0.lens.relativeZoom)
        }
        // A 48 MP camera reads out its central 12 MP at 2x without upscaling, which the Camera app offers as its
        // own button: "2" on the main camera, "8" on a 48 MP 4x telephoto. Skip it where another button already
        // sits, like a real 2x telephoto, or the main camera's 1x for the ultra wide's crop.
        for camera in cameras where !camera.lens.isFront && offersNativeTwoTimes(camera.device) {
            let display = 2 * camera.lens.relativeZoom
            if !back.contains(where: { abs($0.displayZoom - display) < 0.15 }) {
                back.append(LensPreset(lensID: camera.lens.id, zoomFactor: 2, displayZoom: display))
            }
        }
        back.sort { $0.displayZoom < $1.displayZoom }
        let front = cameras.filter { $0.lens.isFront }.map {
            LensPreset(lensID: $0.lens.id, zoomFactor: 1, displayZoom: 1)
        }
        // Stable merge: at equal display zoom the back camera comes first.
        return (back + front).enumerated().sorted { a, b in
            a.element.displayZoom != b.element.displayZoom ? a.element.displayZoom < b.element.displayZoom : a.offset < b.offset
        }.map(\.element)
    }

    private static func offersNativeTwoTimes(_ device: AVCaptureDevice) -> Bool {
        let format = photoFormat(of: device)
        guard format.videoMaxZoomFactor >= 2 else { return false }
        return format.secondaryNativeResolutionZoomFactors.contains { abs($0 - 2) < 0.01 }
    }
}

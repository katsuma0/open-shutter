import SwiftUI
import CameraCore

/// VIDEO: what a recording is made of, from its size and frame rate to its sound.
struct VideoTab: View {
    let model: CameraModel

    var body: some View {
        SettingsTabPage(.video) {
            VideoFormatTiles(model: model)
            VideoImageTiles(model: model)
            SoundTiles(model: model)
        }
    }
}

// MARK: - Format

private struct VideoFormatTiles: View {
    let model: CameraModel

    var body: some View {
        let video = model.settings.video
        let fresh = CameraSettings.default.video
        let caps = model.capabilities
        let formats = caps.formats
        let sizes = pickerOptions(VideoFormatChoices.resolutions(colorMode: video.colorMode, formats: formats),
                                  current: video.resolution)
        let rates = pickerNumbers(VideoFormatChoices.frameRates(resolution: video.resolution,
                                                                colorMode: video.colorMode, formats: formats),
                                  current: video.frameRate)

        SettingsTileSection(.videoFormat,
                            notes: Self.notes(video: video, caps: caps, isVideoMode: model.settings.mode == .video)) {
            SettingsChoiceTile(.videoResolution, "Resolution", options: sizes, selection: video.resolution,
                               title: \.title,
                               tone: video.resolution == fresh.resolution ? .plain : .set) { size in
                fit(\.resolution, to: size, formats: formats)
            }
            SettingsChoiceTile(.frameRate, "Frame rate", options: rates, selection: video.frameRate,
                               title: { VideoTileText.frameRate($0) },
                               tone: video.frameRate == fresh.frameRate ? .plain : .set) { rate in
                fit(\.frameRate, to: rate, formats: formats)
            }
            SettingsChoiceTile(.codec, "Codec", options: pickerOptions(caps.videoCodecs, current: video.codec),
                               selection: video.codec, title: \.title,
                               tone: video.codec == fresh.codec ? .plain : .set) { codec in
                model.updateSettings { $0.video.codec = codec }
            }
            SettingsChoiceTile(.colorMode, "Color", options: pickerOptions(caps.colorModes, current: video.colorMode),
                               selection: video.colorMode, title: \.title,
                               tone: video.colorMode == fresh.colorMode ? .plain : .set) { mode in
                fit(\.colorMode, to: mode, formats: formats)
            }
        }
    }

    /// Writes one field, then moves resolution and frame rate to the nearest combination a format can record, so a
    /// pick in one picker never leaves the others asking for something the camera doesn't have.
    private func fit<Value>(_ keyPath: WritableKeyPath<VideoSettings, Value>, to value: Value,
                            formats: [FormatDescriptor]) {
        model.updateSettings { settings in
            settings.video[keyPath: keyPath] = value
            settings.video = VideoFormatChoices.fitted(settings.video, formats: formats)
        }
    }

    /// Codecs, stabilization and noise reduction describe the active format and movie output, which only exist in
    /// VIDEO; resolution, frame rate and color come from every format of the lens and hold in any mode.
    private static func notes(video: VideoSettings, caps: CameraCapabilities, isVideoMode: Bool) -> [String?] {
        var notes: [String?] = []
        var recordable = VideoFormatChoices.isRecordable(video, formats: caps.formats)
            && caps.colorModes.contains(video.colorMode)
        if isVideoMode {
            recordable = recordable && caps.videoCodecs.contains(video.codec)
                && caps.stabilizationModes.contains(video.stabilization)
        } else {
            notes.append("Codec and stabilization list more in Video.")
        }
        if !recordable {
            notes.append("This camera can't record this exactly, so video uses the closest it has.")
        }
        return notes
    }
}

// MARK: - Image

private struct VideoImageTiles: View {
    let model: CameraModel

    var body: some View {
        let video = model.settings.video
        let hdr = model.settings.exposure.videoHDR
        let fresh = CameraSettings.default.video
        let caps = model.capabilities
        let hdrAvailable = Self.videoHDRAvailable(caps)

        SettingsTileSection(.videoImage) {
            SettingsChoiceTile(.stabilization, "Stabilization",
                               options: pickerOptions(caps.stabilizationModes, current: video.stabilization),
                               selection: video.stabilization, title: \.title,
                               tone: .of(video.stabilization, default: fresh.stabilization, auto: .automatic,
                                 off: .off)) { mode in
                model.updateSettings { $0.video.stabilization = mode }
            }
            SettingsChoiceTile(.videoHDR, "Video HDR", options: TriState.allCases, selection: hdr, title: \.title,
                               tone: .of(hdr), isEnabled: hdrAvailable, reason: TileReason.notOnCamera) { state in
                model.updateSettings { $0.exposure.videoHDR = state }
            }
            SettingsToggleTile(.lowLightNoise, "Low light noise reduction", model: model,
                               setting: \.video.lowLightNoiseReduction,
                               isEnabled: caps.lowLightVideoNoiseReductionSupported,
                               reason: Self.lowLightNoiseReason(isVideoMode: model.settings.mode == .video))
            SettingsToggleTile(.shutterAngle, "Show shutter angle", model: model, setting: \.video.showShutterAngle,
                               hint: "Shows the shutter as an angle, such as 180 degrees, while filming.")
        }
    }

    /// The active format's flag alone would dim this in photo modes, where a photo format is active even though the
    /// lens records HDR video. Any HDR-capable format of the lens makes the setting worth having.
    private static func videoHDRAvailable(_ caps: CameraCapabilities) -> Bool {
        caps.videoHDRSupported || caps.formats.contains(where: \.supportsVideoHDR)
    }

    /// The system and the build come first. Past them the flag comes from the active format, which outside Video is
    /// a photo format, so there the camera can't yet say whether it has it.
    private static func lowLightNoiseReason(isVideoMode: Bool) -> String {
        let reason = TileReason.fromIOS27
        guard reason == TileReason.notOnCamera, !isVideoMode else { return reason }
        return "Set in Video"
    }
}

// MARK: - Sound

private struct SoundTiles: View {
    let model: CameraModel

    var body: some View {
        let audio = model.settings.video.audio
        let playback = audio && model.settings.video.allowAudioPlayback

        SettingsTileSection(.sound, notes: [playback ? VideoTileText.audioPlaybackNote : nil]) {
            SettingsToggleTile(.sound, "Record sound", model: model, setting: \.video.audio)
            // Without sound the camera leaves the audio session alone, so other apps keep playing anyway.
            SettingsToggleTile(.audioPlayback, "Allow audio playback", model: model,
                               setting: \.video.allowAudioPlayback,
                               isEnabled: audio, reason: "Sound off")
            SettingsToggleTile(.windNoise, "Wind noise reduction", model: model, setting: \.video.windNoiseReduction,
                               isEnabled: audio, reason: "Sound off")
        }
    }
}

/// Words the video tiles share.
enum VideoTileText {
    /// What allowing audio playback means for the recording, while it is on.
    static let audioPlaybackNote = "The mic may pick up the music."

    /// "30 fps". The saved rate is shown even when the camera lacks it, and Formatting.frameRate converts to Int,
    /// which traps on a value out of range.
    static func frameRate(_ fps: Double) -> String {
        guard fps.isFinite, fps > 0, fps < 10_000 else { return "Custom" }
        return Formatting.frameRate(fps)
    }
}

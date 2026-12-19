import Foundation

/// How long a recording can run before the storage fills. It plans with the codec's nominal data rate, the sizes
/// Apple gives for the iPhone's own camera, and moves to what the file really holds once a recording has run a few
/// seconds: a still scene writes far less than a busy one, so the nominal rate alone would be minutes off.
public enum RecordingBudget {
    /// Bytes every recording leaves free. The movie output stops by itself at this much (minFreeDiskSpaceLimit),
    /// which leaves room to write the end of the file and move it into Photos; with less free, a recording doesn't
    /// start.
    public static let reserveBytes: Int64 = 250_000_000

    /// Under this much free space the camera says storage is almost full as it opens.
    public static let lowSpaceBytes: Int64 = 500_000_000

    /// Under this much time left the readout turns orange.
    public static let warningSeconds = 300.0

    /// The one storage toast a recording shows comes at this much time left.
    public static let lastMinuteSeconds = 60.0

    /// The measured rate starts to count after this long. The first seconds hold the file's header and a full
    /// keyframe, and say little about the rest.
    public static let measureStartSeconds = 5.0

    /// From this long on the measured rate is all that counts.
    public static let fullMeasureSeconds = 30.0

    /// Sound adds about this much, whatever the picture.
    public static let audioBitsPerSecond = 256_000.0

    /// HDR and Log keep 10 bits a sample and more detail in the highlights, which takes about this much more data.
    static let tenBitFactor = 1.1

    /// H.264 needs about twice HEVC's data for the same picture.
    static let h264Factor = 2.0

    /// The size ProRes rates are given for.
    static let proResBasePixels = 1920.0 * 1080.0
    static let proResBaseFrameRate = 30.0

    struct NominalRate: Sendable {
        let width: Double
        let height: Double
        let frameRate: Double
        let megabytesPerMinute: Double

        var pixels: Double { width * height }
        var pixelRate: Double { pixels * frameRate }
    }

    /// HEVC in megabytes a minute (1 MB = 1,000,000 bytes), the sizes the iPhone's camera settings give.
    static let hevcRates: [NominalRate] = [
        NominalRate(width: 1280, height: 720, frameRate: 30, megabytesPerMinute: 40),
        NominalRate(width: 1920, height: 1080, frameRate: 30, megabytesPerMinute: 60),
        NominalRate(width: 1920, height: 1080, frameRate: 60, megabytesPerMinute: 90),
        NominalRate(width: 1920, height: 1080, frameRate: 120, megabytesPerMinute: 170),
        NominalRate(width: 1920, height: 1080, frameRate: 240, megabytesPerMinute: 480),
        NominalRate(width: 3840, height: 2160, frameRate: 24, megabytesPerMinute: 135),
        NominalRate(width: 3840, height: 2160, frameRate: 30, megabytesPerMinute: 170),
        NominalRate(width: 3840, height: 2160, frameRate: 60, megabytesPerMinute: 400),
        NominalRate(width: 3840, height: 2160, frameRate: 120, megabytesPerMinute: 900),
    ]

    /// ProRes in megabits a second at 1080p30. ProRes spends about the same on every pixel of every frame, so other
    /// sizes and rates scale from these: 422 HQ comes to about 880 at 4K30.
    static func proResMegabitsPerSecond(_ codec: VideoCodecChoice) -> Double? {
        switch codec {
        case .proRes422HQ: return 220
        case .proRes422: return 147
        case .proRes422LT: return 102
        case .proRes422Proxy: return 45
        case .proRes4444: return 330
        case .hevc, .h264: return nil
        }
    }

    /// Bits a second a recording writes, sound included, before anything has been measured. A size or rate that
    /// isn't a positive number counts as 1080p30.
    public static func nominalBitsPerSecond(codec: VideoCodecChoice, width: Int, height: Int, frameRate: Double,
                                            colorMode: VideoColorMode, audio: Bool) -> Double {
        let pixels = width > 0 && height > 0 ? Double(width) * Double(height) : proResBasePixels
        let fps = frameRate.isFinite && frameRate > 0 ? frameRate : proResBaseFrameRate
        var bits: Double
        if let proRes = proResMegabitsPerSecond(codec) {
            bits = proRes * 1_000_000 * (pixels / proResBasePixels) * (fps / proResBaseFrameRate)
        } else {
            bits = hevcMegabytesPerMinute(pixels: pixels, frameRate: fps) * 8_000_000 / 60
            if codec == .h264 { bits *= h264Factor }
        }
        if colorMode != .sdr { bits *= tenBitFactor }
        if audio { bits += audioBitsPerSecond }
        return bits
    }

    /// The same for a recording made with these settings.
    public static func nominalBitsPerSecond(for video: VideoSettings) -> Double {
        let size = video.resolution.dimensions
        return nominalBitsPerSecond(codec: video.codec, width: size.width, height: size.height,
                                    frameRate: video.frameRate, colorMode: video.colorMode, audio: video.audio)
    }

    /// Straight from the table where it has the size and rate. Elsewhere it goes by pixels a second, between the two
    /// entries on either side, which keeps every size's rates in order as its frame rate climbs; past either end it
    /// scales in proportion. Where two entries share a pixel rate (4K60 and 1080p240), the one nearer this size in
    /// pixels speaks for it.
    static func hevcMegabytesPerMinute(pixels: Double, frameRate: Double) -> Double {
        let rate = pixels * frameRate
        func distance(_ entry: NominalRate) -> Double { abs(log(entry.pixels / pixels)) }
        func nearest(_ entries: [NominalRate], highest: Bool) -> NominalRate? {
            entries.min { a, b in
                if a.pixelRate != b.pixelRate { return highest ? a.pixelRate > b.pixelRate : a.pixelRate < b.pixelRate }
                return distance(a) < distance(b)
            }
        }
        let below = nearest(hevcRates.filter { $0.pixelRate <= rate }, highest: true)
        let above = nearest(hevcRates.filter { $0.pixelRate >= rate }, highest: false)
        switch (below, above) {
        case let (below?, above?):
            guard above.pixelRate > below.pixelRate else { return below.megabytesPerMinute }
            let t = (rate - below.pixelRate) / (above.pixelRate - below.pixelRate)
            return below.megabytesPerMinute + t * (above.megabytesPerMinute - below.megabytesPerMinute)
        case let (below?, nil):
            return below.megabytesPerMinute * rate / below.pixelRate
        case let (nil, above?):
            return above.megabytesPerMinute * rate / above.pixelRate
        case (nil, nil):
            return 0
        }
    }

    /// Seconds of recording that fit in `freeBytes` with `reserveBytes` kept back: 0 when nothing fits, nil for a
    /// rate that isn't a positive number.
    public static func secondsLeft(freeBytes: Int64, reserveBytes: Int64, bitsPerSecond: Double) -> Double? {
        guard bitsPerSecond.isFinite, bitsPerSecond > 0 else { return nil }
        let usable = max(0, Double(freeBytes) - Double(reserveBytes))
        return usable * 8 / bitsPerSecond
    }

    /// The rate to plan with while recording: the nominal one for the first `measureStartSeconds`, then more and
    /// more what the file holds (bytes written over seconds recorded), until from `fullMeasureSeconds` on it is the
    /// measured rate alone. The ramp keeps the time left from jumping the moment the measurement starts.
    public static func blendedBitsPerSecond(nominal: Double, bytesWritten: Int64, secondsRecorded: Double) -> Double {
        guard secondsRecorded.isFinite, secondsRecorded >= measureStartSeconds, bytesWritten > 0 else { return nominal }
        let measured = Double(bytesWritten) * 8 / secondsRecorded
        guard nominal.isFinite, nominal > 0 else { return measured }
        let weight = min(1, (secondsRecorded - measureStartSeconds) / (fullMeasureSeconds - measureStartSeconds))
        return nominal + (measured - nominal) * weight
    }

    /// "3 h 12 min", "52 min", "4 min", "50 s", and "Full" when not a second is left. Rounded down, so it never
    /// promises time the storage doesn't have.
    public static func text(secondsLeft: Double) -> String {
        // NaN fails the comparison and reads as full; infinity is held to a number Int can take.
        let seconds = min(secondsLeft, 9e15)
        guard seconds >= 1 else { return "Full" }
        let total = Formatting.clampedInt(seconds.rounded(.down))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// text(secondsLeft:) in words, with the same rounding, for VoiceOver: "Full" alone doesn't say what is full.
    public static func spokenText(secondsLeft: Double) -> String {
        let seconds = min(secondsLeft, 9e15)
        guard seconds >= 1 else { return "Storage full" }
        let total = Formatting.clampedInt(seconds.rounded(.down))
        if total < 60 { return counted(total, "second") }
        let minutes = total / 60
        if minutes < 60 { return counted(minutes, "minute") }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? counted(hours, "hour") : "\(counted(hours, "hour")) \(counted(rest, "minute"))"
    }

    private static func counted(_ count: Int, _ unit: String) -> String {
        count == 1 ? "1 \(unit)" : "\(count) \(unit)s"
    }
}

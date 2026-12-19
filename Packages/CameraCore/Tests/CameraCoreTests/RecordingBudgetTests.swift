import XCTest
@testable import CameraCore

final class RecordingBudgetTests: XCTestCase {
    /// Megabytes a minute for a rate in bits a second, the unit the iPhone's camera settings use.
    private func megabytesPerMinute(_ bitsPerSecond: Double) -> Double {
        bitsPerSecond * 60 / 8_000_000
    }

    private func rate(_ width: Int, _ height: Int, _ fps: Double, codec: VideoCodecChoice = .hevc,
                      color: VideoColorMode = .sdr, audio: Bool = false) -> Double {
        RecordingBudget.nominalBitsPerSecond(codec: codec, width: width, height: height, frameRate: fps,
                                             colorMode: color, audio: audio)
    }

    private func hevc(_ width: Int, _ height: Int, _ fps: Double) -> Double {
        megabytesPerMinute(rate(width, height, fps))
    }

    func testTableSizesKeepTheirNominalRates() {
        XCTAssertEqual(hevc(1280, 720, 30), 40, accuracy: 1e-9)
        XCTAssertEqual(hevc(1920, 1080, 30), 60, accuracy: 1e-9)
        XCTAssertEqual(hevc(1920, 1080, 60), 90, accuracy: 1e-9)
        XCTAssertEqual(hevc(3840, 2160, 24), 135, accuracy: 1e-9)
        XCTAssertEqual(hevc(3840, 2160, 30), 170, accuracy: 1e-9)
        XCTAssertEqual(hevc(3840, 2160, 60), 400, accuracy: 1e-9)
        XCTAssertEqual(hevc(1920, 1080, 120), 170, accuracy: 1e-9)
        XCTAssertEqual(hevc(1920, 1080, 240), 480, accuracy: 1e-9)
        XCTAssertEqual(hevc(3840, 2160, 120), 900, accuracy: 1e-9)
        // Portrait sizes are the same pixels.
        XCTAssertEqual(hevc(2160, 3840, 30), 170, accuracy: 1e-9)
    }

    func testSizesBetweenTheTableGoByPixelsASecond() {
        XCTAssertEqual(hevc(3840, 2160, 25), 135 + 35.0 / 6, accuracy: 1e-9)
        XCTAssertEqual(hevc(3840, 2160, 48), 308, accuracy: 1e-9)
        XCTAssertEqual(hevc(3840, 2160, 50), 170 + 230.0 * 2 / 3, accuracy: 1e-9)
        XCTAssertEqual(hevc(3840, 2160, 100), 400 + 500.0 * 2 / 3, accuracy: 1e-9)
        XCTAssertEqual(hevc(1920, 1080, 24), 52.8, accuracy: 1e-9)
        XCTAssertEqual(hevc(1920, 1080, 25), 54, accuracy: 1e-9)
        XCTAssertEqual(hevc(1920, 1080, 50), 80, accuracy: 1e-9)
        XCTAssertEqual(hevc(1280, 720, 60), 56, accuracy: 1e-9)
    }

    func testSizesPastTheTableScaleInProportion() {
        XCTAssertEqual(hevc(1280, 720, 24), 32, accuracy: 1e-9)
        XCTAssertEqual(hevc(3840, 2160, 240), 1800, accuracy: 1e-9)
    }

    func testEntriesSharingAPixelRateSpeakForTheirOwnSize() {
        // 4K60 and 1080p240 both run about 498 million pixels a second, at different rates.
        XCTAssertEqual(hevc(3840, 2160, 60), 400, accuracy: 1e-9)
        XCTAssertEqual(hevc(1920, 1080, 240), 480, accuracy: 1e-9)
        // Just past it, each size starts from its own.
        XCTAssertEqual(hevc(3840, 2160, 61), 400 + 500.0 / 60, accuracy: 1e-6)
    }

    func testRatesClimbWithFrameRateAndSize() {
        let sizes = VideoResolution.allCases.map(\.dimensions)
        for size in sizes {
            let rates = FormatSelector.standardFrameRates.map { hevc(size.width, size.height, $0) }
            for (slower, faster) in zip(rates, rates.dropFirst()) {
                XCTAssertLessThan(slower, faster, "\(size)")
            }
        }
        for fps in FormatSelector.standardFrameRates {
            let rates = sizes.map { hevc($0.width, $0.height, fps) }
            for (smaller, larger) in zip(rates, rates.dropFirst()) {
                XCTAssertLessThan(smaller, larger, "\(fps) fps")
            }
        }
    }

    func testH264TakesTwiceHEVC() {
        XCTAssertEqual(megabytesPerMinute(rate(3840, 2160, 30, codec: .h264)), 340, accuracy: 1e-9)
        XCTAssertEqual(megabytesPerMinute(rate(1920, 1080, 25, codec: .h264)), 108, accuracy: 1e-9)
    }

    func testProResScalesWithPixelsAndFrameRate() {
        XCTAssertEqual(rate(1920, 1080, 30, codec: .proRes422HQ), 220_000_000, accuracy: 1e-3)
        XCTAssertEqual(rate(1920, 1080, 30, codec: .proRes422), 147_000_000, accuracy: 1e-3)
        XCTAssertEqual(rate(1920, 1080, 30, codec: .proRes422LT), 102_000_000, accuracy: 1e-3)
        XCTAssertEqual(rate(1920, 1080, 30, codec: .proRes422Proxy), 45_000_000, accuracy: 1e-3)
        XCTAssertEqual(rate(1920, 1080, 30, codec: .proRes4444), 330_000_000, accuracy: 1e-3)
        // About 884 Mb/s at 4K30, twice that at 60.
        XCTAssertEqual(rate(3840, 2160, 30, codec: .proRes422HQ), 880_000_000, accuracy: 1e-3)
        XCTAssertEqual(rate(3840, 2160, 60, codec: .proRes422HQ), 1_760_000_000, accuracy: 1e-3)
        XCTAssertEqual(rate(3840, 2160, 24, codec: .proRes422HQ), 704_000_000, accuracy: 1e-3)
        XCTAssertEqual(rate(1280, 720, 30, codec: .proRes422Proxy), 20_000_000, accuracy: 1e-3)
    }

    func testTenBitColorAndSoundAddTheirShare() {
        let sdr = rate(3840, 2160, 30)
        for color in [VideoColorMode.hdr, .appleLog, .appleLog2] {
            XCTAssertEqual(rate(3840, 2160, 30, color: color), sdr * 1.1, accuracy: 1e-3, "\(color)")
        }
        XCTAssertEqual(rate(3840, 2160, 30, codec: .proRes422HQ, color: .appleLog), 968_000_000, accuracy: 1e-3)
        XCTAssertEqual(rate(3840, 2160, 30, audio: true) - sdr, 256_000, accuracy: 1e-6)
        // Sound is added after the color, not scaled with it.
        XCTAssertEqual(rate(3840, 2160, 30, color: .hdr, audio: true), sdr * 1.1 + 256_000, accuracy: 1e-3)
    }

    func testSettingsGiveTheSameRate() {
        var video = VideoSettings()
        video.resolution = .hd1080
        video.frameRate = 60
        video.codec = .h264
        video.colorMode = .hdr
        video.audio = false
        XCTAssertEqual(megabytesPerMinute(RecordingBudget.nominalBitsPerSecond(for: video)), 198, accuracy: 1e-9)
        video.audio = true
        XCTAssertEqual(RecordingBudget.nominalBitsPerSecond(for: video),
                       rate(1920, 1080, 60, codec: .h264, color: .hdr, audio: true), accuracy: 1e-9)
    }

    func testBadSizesAndRatesCountAs1080p30() {
        XCTAssertEqual(hevc(0, 0, 30), 60, accuracy: 1e-9)
        XCTAssertEqual(hevc(-1920, 1080, 30), 60, accuracy: 1e-9)
        for fps in [0, -30, .nan, .infinity] as [Double] {
            XCTAssertEqual(hevc(3840, 2160, fps), 170, accuracy: 1e-9, "\(fps)")
        }
    }

    func testSecondsLeftKeepTheReserveBack() throws {
        // 1 GB over the reserve at 8 Mb/s is 1000 s.
        XCTAssertEqual(try XCTUnwrap(RecordingBudget.secondsLeft(freeBytes: 1_250_000_000, reserveBytes: 250_000_000,
                                                                 bitsPerSecond: 8_000_000)), 1000, accuracy: 1e-9)
        XCTAssertEqual(RecordingBudget.secondsLeft(freeBytes: 250_000_000, reserveBytes: 250_000_000,
                                                   bitsPerSecond: 8_000_000), 0)
        XCTAssertEqual(RecordingBudget.secondsLeft(freeBytes: 100_000_000, reserveBytes: 250_000_000,
                                                   bitsPerSecond: 8_000_000), 0)
        XCTAssertEqual(RecordingBudget.secondsLeft(freeBytes: 0, reserveBytes: 0, bitsPerSecond: 8_000_000), 0)
        // 64 GB free at 4K30 HEVC with sound comes to a little over six hours.
        let fourK = rate(3840, 2160, 30, audio: true)
        let seconds = try XCTUnwrap(RecordingBudget.secondsLeft(freeBytes: 64_000_000_000,
                                                                reserveBytes: RecordingBudget.reserveBytes,
                                                                bitsPerSecond: fourK))
        XCTAssertEqual(RecordingBudget.text(secondsLeft: seconds), "6 h 10 min")
    }

    func testNoRateNoSecondsLeft() {
        for bits in [0, -1, .nan, .infinity] as [Double] {
            XCTAssertNil(RecordingBudget.secondsLeft(freeBytes: 1_000_000_000, reserveBytes: 0, bitsPerSecond: bits),
                         "\(bits)")
        }
    }

    func testTheMeasuredRateTakesOverAfterFiveSeconds() {
        let nominal = 20_000_000.0
        // 10 Mb/s measured: 1.25 MB a second.
        func blended(_ seconds: Double) -> Double {
            RecordingBudget.blendedBitsPerSecond(nominal: nominal, bytesWritten: Int64(seconds * 1_250_000),
                                                 secondsRecorded: seconds)
        }
        XCTAssertEqual(blended(1), nominal)
        XCTAssertEqual(blended(4.9), nominal)
        XCTAssertEqual(blended(5), nominal, accuracy: 1e-6)
        XCTAssertEqual(blended(17.5), 15_000_000, accuracy: 1)
        XCTAssertEqual(blended(30), 10_000_000, accuracy: 1)
        XCTAssertEqual(blended(600), 10_000_000, accuracy: 1)
        // Later is always closer to the measured rate.
        XCTAssertGreaterThan(blended(10), blended(20))
    }

    func testNothingMeasuredKeepsTheNominalRate() {
        XCTAssertEqual(RecordingBudget.blendedBitsPerSecond(nominal: 8_000_000, bytesWritten: 0, secondsRecorded: 60),
                       8_000_000)
        XCTAssertEqual(RecordingBudget.blendedBitsPerSecond(nominal: 8_000_000, bytesWritten: -5, secondsRecorded: 60),
                       8_000_000)
        XCTAssertEqual(RecordingBudget.blendedBitsPerSecond(nominal: 8_000_000, bytesWritten: 1_000_000,
                                                            secondsRecorded: .nan), 8_000_000)
        XCTAssertEqual(RecordingBudget.blendedBitsPerSecond(nominal: 8_000_000, bytesWritten: 1_000_000,
                                                            secondsRecorded: .infinity), 8_000_000)
        // Without a nominal rate the measured one is all there is.
        XCTAssertEqual(RecordingBudget.blendedBitsPerSecond(nominal: 0, bytesWritten: 10_000_000, secondsRecorded: 10),
                       8_000_000, accuracy: 1e-6)
    }

    func testSpokenText() {
        XCTAssertEqual(RecordingBudget.spokenText(secondsLeft: 3 * 3600 + 12 * 60 + 59), "3 hours 12 minutes")
        XCTAssertEqual(RecordingBudget.spokenText(secondsLeft: 3600 + 60), "1 hour 1 minute")
        XCTAssertEqual(RecordingBudget.spokenText(secondsLeft: 2 * 3600 + 30), "2 hours")
        XCTAssertEqual(RecordingBudget.spokenText(secondsLeft: 3599), "59 minutes")
        XCTAssertEqual(RecordingBudget.spokenText(secondsLeft: 60), "1 minute")
        XCTAssertEqual(RecordingBudget.spokenText(secondsLeft: 59.9), "59 seconds")
        XCTAssertEqual(RecordingBudget.spokenText(secondsLeft: 1), "1 second")
        XCTAssertEqual(RecordingBudget.spokenText(secondsLeft: 0.9), "Storage full")
        XCTAssertEqual(RecordingBudget.spokenText(secondsLeft: .nan), "Storage full")
        XCTAssertNotEqual(RecordingBudget.spokenText(secondsLeft: .infinity), "Storage full")
        // Changes exactly when the shown text does, so it redraws the readout no more often.
        for seconds in stride(from: 0.0, through: 3 * 3600, by: 7.5) {
            let next = seconds + 7.5
            XCTAssertEqual(RecordingBudget.text(secondsLeft: seconds) == RecordingBudget.text(secondsLeft: next),
                           RecordingBudget.spokenText(secondsLeft: seconds) == RecordingBudget.spokenText(secondsLeft: next),
                           "\(seconds)")
        }
    }

    func testText() {
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 3 * 3600 + 12 * 60), "3 h 12 min")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 3 * 3600 + 12 * 60 + 59), "3 h 12 min")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 2 * 3600 + 30), "2 h")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 3600), "1 h")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 3599), "59 min")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 52 * 60 + 40), "52 min")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 4 * 60 + 59), "4 min")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 60), "1 min")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 59.9), "59 s")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 50), "50 s")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 1), "1 s")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 0.9), "Full")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: 0), "Full")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: -30), "Full")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: .nan), "Full")
        XCTAssertEqual(RecordingBudget.text(secondsLeft: -.infinity), "Full")
        // No trap on a value past Int's range, and plenty is never full.
        for huge in [Double.infinity, 1e300] {
            let text = RecordingBudget.text(secondsLeft: huge)
            XCTAssertNotEqual(text, "Full")
            XCTAssertTrue(text.contains(" h"), text)
        }
    }

    func testThresholdsSitInOrder() {
        XCTAssertLessThan(RecordingBudget.reserveBytes, RecordingBudget.lowSpaceBytes)
        XCTAssertLessThan(RecordingBudget.lastMinuteSeconds, RecordingBudget.warningSeconds)
        XCTAssertLessThan(RecordingBudget.measureStartSeconds, RecordingBudget.fullMeasureSeconds)
        // The reserve's own text is full: nothing left to record into.
        XCTAssertEqual(RecordingBudget.text(secondsLeft: RecordingBudget.secondsLeft(
            freeBytes: RecordingBudget.reserveBytes, reserveBytes: RecordingBudget.reserveBytes,
            bitsPerSecond: 8_000_000) ?? -1), "Full")
    }
}

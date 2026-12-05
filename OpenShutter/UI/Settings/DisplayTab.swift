import SwiftUI
import CameraCore

/// DISPLAY: what the screen draws over the picture, to frame it and to judge exposure and a steady hold, and how
/// the app looks. Zebras and false color show where highlights clip, so the camera has no separate clipping warning.
struct DisplayTab: View {
    let model: CameraModel

    var body: some View {
        SettingsTabPage(.display) {
            FramingTiles(model: model)
            ViewfinderTiles(model: model)
            LookTiles(model: model)
        }
    }
}

// MARK: - Framing

private struct FramingTiles: View {
    let model: CameraModel

    var body: some View {
        let grid = model.settings.display.grid

        SettingsTileSection(.framing) {
            SettingsChoiceTile(.grid, "Grid", options: GridStyle.allCases, selection: grid, title: \.title,
                               tone: grid == .off ? .off : .set) { style in
                model.updateSettings { $0.display.grid = style }
            }
            SettingsToggleTile(.level, "Level", model: model, setting: \.display.showLevel)
        }
    }
}

// MARK: - Viewfinder

/// The tools drawn over the picture. The zebra level dims while zebras are off, and the false color scale shows
/// while false color is on.
private struct ViewfinderTiles: View {
    let model: CameraModel

    /// 70 to 100% in fives. A level the old slider saved between them keeps a choice of its own.
    private static let zebraSteps = percentSteps(70, through: 100, by: 5)

    var body: some View {
        let display = model.settings.display
        let fresh = CameraSettings.default.display
        let zebra = pickerSteps(Self.zebraSteps, current: display.zebraThreshold, default: fresh.zebraThreshold,
                                range: 0.7...1)

        SettingsTileSection(.viewfinder) {
            SettingsChoiceTile(.histogram, "Histogram", options: HistogramStyle.allCases,
                               selection: display.histogram, title: \.title,
                               tone: .of(display.histogram, default: fresh.histogram, off: .off)) { style in
                model.updateSettings { $0.display.histogram = style }
            }
            SettingsToggleTile(.readout, "Exposure readout", model: model, setting: \.display.showReadout)
            // The same switch as NIGHT's top bar, under the bar's name for it, so the sign can come back from any
            // mode.
            SettingsToggleTile(.steadySign, TopBarItem.steadySign.title, model: model,
                               setting: \.display.showSteadySign,
                               hint: "The sign that says whether the phone is still enough, in Night and long shots.")
            SettingsToggleTile(.zebras, "Zebras", model: model, setting: \.display.zebras,
                               hint: "Stripes highlights about to clip.")
            // Always in the grid, so turning zebras on lights it where it stands.
            SettingsChoiceTile(.zebraLevel, "Zebra level", options: zebra.options, selection: zebra.selection,
                               title: Formatting.percent,
                               tone: zebra.selection == fresh.zebraThreshold ? .plain : .set,
                               isEnabled: display.zebras, reason: "Zebras off") { level in
                model.updateSettings { $0.display.zebraThreshold = level }
            }
            SettingsToggleTile(.falseColor, "False color", model: model, setting: \.display.falseColor,
                               hint: "Paints brightness as color.")
            if display.falseColor {
                FalseColorLegend()
                    .padding(Theme.Tile.padding)
                    .tileSurface()
                    .gridSpan(.wide)
                    .transition(.asymmetric(insertion: .opacity, removal: .settingsExit))
            }
        }
    }
}

// MARK: - Look

/// Light or dark for the gallery and the timer, and the accent color everywhere. Settings stays dark, like the
/// camera, so the first tile's name says where its look goes.
private struct LookTiles: View {
    let model: CameraModel

    var body: some View {
        let appearance = model.settings.appearance
        let fresh = CameraSettings.default.appearance

        SettingsTileSection(.look) {
            SettingsChoiceTile(.appearance, "Gallery look", options: AppearanceScheme.allCases,
                               selection: appearance.scheme, title: \.title,
                               tone: appearance.scheme == fresh.scheme ? .plain : .set,
                               hint: "The gallery and the timer.") { scheme in
                model.updateSettings { $0.appearance.scheme = scheme }
            }
            // The name is drawn in the accent it names, with the camera's modes in it under the swatches.
            SettingsSwatchTile(.accent, "Accent color", options: AccentChoice.allCases, selection: appearance.accent,
                               name: \.title, color: { AppearanceStore.color(for: $0) }, tone: .set,
                               valueColor: AppearanceStore.color(for: appearance.accent)) { choice in
                model.updateSettings { $0.appearance.accent = choice }
            } swatch: { choice, isOn in
                SettingsAccentSwatch(color: AppearanceStore.color(for: choice), isOn: isOn)
            } extra: {
                AccentPreviewStrip(accent: AppearanceStore.color(for: appearance.accent), mode: model.settings.mode)
            }
        }
    }
}

/// One accent: a glass bead of it, ringed in its own color when chosen, so the choice reads as that color lit up
/// rather than as a frame laid over it.
private struct SettingsAccentSwatch: View {
    let color: Color
    let isOn: Bool

    var body: some View {
        GlassSwatch(color: color)
            .frame(width: 26, height: 26)
            .padding(4)
            .overlay(Circle().strokeBorder(color, lineWidth: 2).opacity(isOn ? 1 : 0))
            .animation(Theme.Motion.fade, value: isOn)
    }
}

/// The false color bands from black to white, taken from the same mapping the overlay uses so they can't disagree.
private struct FalseColorLegend: View {
    private struct Band {
        var start: Double
        var end: Double
        var color: RGBA8?
    }

    /// Runs of one color across the luma range; a thousand samples resolve the 1% red band at the top.
    private static let bands: [Band] = {
        let samples = 1000
        var bands: [Band] = []
        for index in 0..<samples {
            let start = Double(index) / Double(samples)
            let end = Double(index + 1) / Double(samples)
            let color = OverlayRenderer.falseColor(luma: (start + end) / 2)
            if let last = bands.last, last.color == color {
                bands[bands.count - 1].end = end
            } else {
                bands.append(Band(start: start, end: end, color: color))
            }
        }
        return bands
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Canvas { context, size in
                for band in Self.bands {
                    let rect = CGRect(x: band.start * size.width, y: 0,
                                      width: (band.end - band.start) * size.width, height: size.height)
                    if let color = band.color {
                        context.fill(Path(rect), with: .color(Self.color(color)))
                    } else {
                        // Outside the bands the overlay leaves the picture alone, so show plain brightness.
                        let gradient = Gradient(colors: [Color(white: band.start), Color(white: band.end)])
                        context.fill(Path(rect), with: .linearGradient(gradient,
                                                                       startPoint: CGPoint(x: rect.minX, y: 0),
                                                                       endPoint: CGPoint(x: rect.maxX, y: 0)))
                    }
                }
            }
            .frame(height: 16)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cell, style: .continuous))
            HStack {
                Text("Black")
                Spacer()
                Text("White")
            }
            .font(.caption2)
            .foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("False color scale")
        .accessibilityValue("Purple and blue for deep shadows, green for middle gray, pink for skin, yellow and red for clipping highlights")
    }

    private static func color(_ rgba: RGBA8) -> Color {
        Color(red: Double(rgba.r) / 255, green: Double(rgba.g) / 255, blue: Double(rgba.b) / 255)
    }
}

/// A bead of the color with light caught on its top edge, so the swatches read as the same glass the camera's
/// controls are made of. Drawn, not a system glass effect, so the color itself stays true on every iOS.
private struct GlassSwatch: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .overlay {
                Circle()
                    .fill(LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0)],
                                         startPoint: .top, endPoint: .center))
                    .padding(2)
                    .blendMode(.plusLighter)
            }
            .overlay {
                Circle()
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.5), Color.black.opacity(0.18)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
            }
            .shadow(color: color.opacity(0.35), radius: 3, y: 1)
    }
}

/// The camera's mode names with the current one in the accent, and a chip with the small A, on the camera's black:
/// what the choice will look like there, without leaving Settings.
private struct AccentPreviewStrip: View {
    let accent: Color
    let mode: CaptureMode

    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip(withChip: true)
            strip(withChip: false)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 36)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
        // The camera's shade of each accent, as it is drawn on black.
        .environment(\.colorScheme, .dark)
        .animation(Theme.Motion.fade, value: mode)
        .accessibilityHidden(true)
    }

    private func strip(withChip: Bool) -> some View {
        HStack(spacing: 14) {
            ForEach(CaptureMode.carouselOrder) { entry in
                Text(entry.title)
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(Theme.smallCapsTracking)
                    .foregroundStyle(entry == mode.carouselMode ? accent : Theme.secondaryText)
                    .fixedSize()
            }
            if withChip {
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text("ISO")
                        .foregroundStyle(Theme.secondaryText)
                    HStack(alignment: .firstTextBaseline, spacing: SmallAutoMark.spacing(for: 7)) {
                        Text("400")
                            .foregroundStyle(Theme.primaryText)
                        SmallAutoMark(size: 7)
                    }
                }
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Theme.raisedFill, in: Capsule())
                .fixedSize()
            }
        }
    }
}

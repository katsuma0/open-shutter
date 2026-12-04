import SwiftUI

extension Theme {
    /// Corner radii shared by the sheets, cards and cells, so a card in the gallery and one in Settings round the
    /// same way and a new screen has no number to invent.
    enum Radius {
        /// Small wells and previews: the editor's thumbnails, a histogram well, a tag's backing.
        static let small: CGFloat = 8
        /// Cards that sit on a sheet: the info panel's wells, the share progress card, a banner.
        static let card: CGFloat = 14
        /// A sheet's own top corners and panels that float over a photo.
        static let sheet: CGFloat = 22
        /// A grid cell: just enough to soften the edge without eating the picture.
        static let cell: CGFloat = 3
        /// A tile of the camera menu, and anything built like one: a value under its small caps label.
        static let tile: CGFloat = 12
    }
}

extension Theme {
    /// The camera menu's tiles, as Settings draws every option: a small caps label over the value, on a dark well.
    /// Anything else built the same way (a panel of values, a quick menu) takes these, so it reads as one instrument.
    /// The fonts follow Dynamic Type; the camera's own fixed sizes are Theme's chip and value fonts.
    enum Tile {
        /// The well on black. Increase Contrast lifts it.
        @MainActor static var fill: Color {
            Color.white.opacity(AppearanceStore.shared.increaseContrast ? 0.14 : 0.09)
        }
        /// A tile that is on, set by hand or open: a faint wash of the accent over the well.
        @MainActor static var activeFill: Color {
            Theme.accent.opacity(AppearanceStore.shared.increaseContrast ? 0.26 : 0.15)
        }
        /// The rim, drawn only with Increase Contrast, where a crisp edge reads better than a fill alone: the accent
        /// round an active tile, a hairline round the rest. The tiles carry no outline as ornament.
        @MainActor static func edge(isActive: Bool) -> Color {
            guard AppearanceStore.shared.increaseContrast else { return .clear }
            return isActive ? Theme.accent : Theme.hairline
        }
        /// Between tiles, and between a tile's row and the picker that opens under it.
        static let spacing: CGFloat = 8
        /// Inside a tile, round its label and value.
        static let padding: CGFloat = 12
        /// The margin of a page of tiles from the screen's edges.
        static let gutter: CGFloat = 16
        /// How far a tile presses in under a finger.
        static let pressScale: CGFloat = 0.96
        /// The least a tile is tall, so a row of short values still makes a comfortable target.
        static let minHeight: CGFloat = 64
        /// The label over a value, set in spaced small capitals below the accessibility text sizes (tileLabel()).
        static let labelFont = Font.caption2.weight(.semibold)
        /// The value: digits monospaced, so a number rolls in place.
        static let valueFont = Font.title3.weight(.semibold).monospacedDigit()
        /// A choice in a picker strip, and a button in a tile's panel.
        static let choiceFont = Font.subheadline.weight(.semibold).monospacedDigit()
        /// The choice strips' track and an unlit choice's well.
        static let trackFill = Color.white.opacity(0.08)
    }
}

/// How a tile's value reads, in the camera's colour code. Every value under a small caps label takes one.
enum TileTone: Hashable {
    /// White: a value at its default.
    case plain
    /// The accent: on, or set away from the default by hand.
    case set
    /// White with the small A: the camera picks it.
    case auto
    /// Gray: off.
    case off

    /// On is set, off is off.
    static func of(_ isOn: Bool) -> TileTone { isOn ? .set : .off }

    /// A choice: the camera's own (auto), off, or set when it differs from the default.
    static func of<Value: Equatable>(_ value: Value, default fallback: Value, auto: Value? = nil,
                                     off: Value? = nil) -> TileTone {
        if let auto, value == auto { return .auto }
        if let off, value == off { return .off }
        return value == fallback ? .plain : .set
    }
}

/// A tile's value: large, digits monospaced, in the accent when set, gray when off, with the small A when the camera
/// picks it. It rolls to each new value, or with `rolls` off (an on and off switch) changes crisply in place, as it
/// does with Reduce Motion. Given its `order` among the choices, it rolls up to a later choice and down to an earlier
/// one, as a dial turns. The glow is left to the active thing (an open picker's choice, the current tab), so a grid
/// of lit values stays calm.
struct TileValue: View {
    let text: String
    let tone: TileTone
    let rolls: Bool
    /// The value's place among its choices; nil rolls every change the same way.
    let order: Double?
    /// The A beside a value keeps the camera chips' proportion to their digits, 7 to 12, as Dynamic Type scales it.
    @ScaledMetric(relativeTo: .title3) private var mark: CGFloat = 20 * 7 / 12

    init(_ text: String, tone: TileTone, rolls: Bool = true, order: Double? = nil) {
        self.text = text
        self.tone = tone
        self.rolls = rolls
        self.order = order
    }

    var body: some View {
        // With Reduce Motion, the app's or the system's, a value changes in place.
        let rolls = rolls && !AppearanceStore.shared.reduceMotion
        HStack(alignment: .firstTextBaseline, spacing: SmallAutoMark.spacing(for: mark)) {
            Text(text)
                .font(Theme.Tile.valueFont)
                .foregroundStyle(Self.color(tone))
                .contentTransition(Self.transition(rolls: rolls, order: order))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if tone == .auto {
                SmallAutoMark(size: mark)
                    .transition(.opacity)
            }
        }
        .animation(rolls ? Theme.Motion.roll : nil, value: text)
        .animation(rolls ? Theme.Motion.roll : nil, value: tone)
    }

    static func color(_ tone: TileTone) -> Color {
        switch tone {
        case .set: return Theme.accent
        case .off: return Theme.secondaryText
        case .plain, .auto: return Theme.primaryText
        }
    }

    /// How a value changes: in place, or rolling, up or down by its order where one is given. A value drawn in a
    /// color of its own, as the accent's name is, rolls the same way.
    static func transition(rolls: Bool, order: Double?) -> ContentTransition {
        guard rolls else { return .identity }
        guard let order else { return .numericText() }
        return .numericText(value: order)
    }
}

extension View {
    /// A tile's label: small, in spaced capitals, gray, or in the accent while `isLit`, as an open tile's name is
    /// with its well. Up to two lines, so a long name wraps rather than clips. At the accessibility text sizes it is
    /// written as it is spelled, unspaced, on as many lines as it takes, so a long name is read in full.
    @MainActor
    func tileLabel(isLit: Bool = false) -> some View {
        modifier(TileLabelModifier(isLit: isLit))
    }

    /// A tile's well: the fill, the accent's wash while `isActive`, and the rim Increase Contrast asks for. The wash
    /// fades rather than coming and going, so a change animates and the tile keeps its identity. A `dimmed` tile
    /// can't act here: its well steps back to Theme.Dim.off, and what is drawn on it decides for itself whether to
    /// follow, so a reason written on it stays readable.
    @MainActor
    func tileSurface(isActive: Bool = false, dimmed: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
        let strength = dimmed ? Theme.Dim.off : 1
        return background {
            ZStack {
                shape.fill(Theme.Tile.fill)
                shape.fill(Theme.Tile.activeFill).opacity(isActive ? 1 : 0)
            }
            .opacity(strength)
        }
        .overlay {
            shape.strokeBorder(Theme.Tile.edge(isActive: isActive), lineWidth: 1)
                .opacity(strength)
        }
    }
}

/// tileLabel(): spaced capitals give way to the name as it is spelled at the accessibility text sizes, where capitals
/// spread across a narrow column would cut a long name short.
private struct TileLabelModifier: ViewModifier {
    let isLit: Bool

    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let large = typeSize.isAccessibilitySize
        content
            .font(Theme.Tile.labelFont)
            .tracking(large ? 0 : Theme.smallCapsTracking)
            .textCase(large ? nil : .uppercase)
            .foregroundStyle(isLit ? Theme.accent : Theme.secondaryText)
            .lineLimit(large ? nil : 2)
            .minimumScaleFactor(large ? 1 : 0.85)
    }
}

/// A tile under a finger presses in a little; with Reduce Motion it dims instead, so the press shows without
/// movement. For tiles, the choices in a picker strip and the tabs over them.
struct TilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let still = Theme.Motion.still
        return configuration.label
            .scaleEffect(pressed && !still ? Theme.Tile.pressScale : 1)
            .opacity(pressed && still ? 0.6 : 1)
            .animation(Theme.Motion.press, value: pressed)
    }
}

/// The small A beside a value the camera picks, drawn as the camera's chips draw it (AutoMarkGlyph in
/// ManualControlStrip). It lives here so screens outside the camera can share it; the camera's own copy can point
/// at this one later, and then there is a single A.
struct SmallAutoMark: View {
    /// The A's point size. Its top sits level with the top of digits about 12/7 its size.
    let size: CGFloat

    /// The gap the camera keeps between a value and its A.
    static func spacing(for size: CGFloat) -> CGFloat { size / 7 }

    var body: some View {
        Text("A")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Theme.secondaryText)
            .baselineOffset(size * 4 / 7)
            // Keeps its size while the value beside it shrinks to fit.
            .minimumScaleFactor(1)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

extension Theme {
    /// Motion for the screens around the camera: Settings, the gallery, the editor. Every curve here settles without
    /// overshoot, and each one is nil under Reduce Motion, in the app or in iOS, so a caller that hands it to
    /// withAnimation or Binding.animation gets an instant change with no branch of its own.
    @MainActor
    enum Motion {
        /// Rows that come and go under a switch or a menu, and sections that swap.
        static var rows: Animation? { still ? nil : .easeInOut(duration: 0.22) }
        /// A number or a symbol rolling to its next value.
        static var roll: Animation? { still ? nil : .snappy(duration: 0.24, extraBounce: 0) }
        /// The viewer's bars, a cell leaving the grid, a page fading in.
        static var fade: Animation? { still ? nil : .easeInOut(duration: 0.25) }
        /// The grid's first screen, a beat apart per row, so it settles in from the newest photo up.
        static func reveal(delay: Double) -> Animation? {
            still ? nil : .easeOut(duration: 0.28).delay(delay)
        }
        /// A tile or a button pressing in under a finger, and letting go.
        static var press: Animation? { still ? nil : .snappy(duration: 0.18, extraBounce: 0) }
        /// One page of tabs sliding to the next, and the tab's indicator with it.
        static var tab: Animation? { still ? nil : .snappy(duration: 0.32, extraBounce: 0) }
        /// A picker growing out of the tile it sets, and folding back into it.
        static var grow: Animation? { still ? nil : .snappy(duration: 0.3, extraBounce: 0) }
        /// The brief light on a tile a search leads to. Opacity alone, so it stays with Reduce Motion.
        static let pulseIn = Animation.easeOut(duration: 0.18)
        static let pulseOut = Animation.easeIn(duration: 0.6)

        static var still: Bool { AppearanceStore.shared.reduceMotion }
    }
}

/// A row that leads somewhere or switches something in Settings: a thin symbol in the accent, the title, and the
/// current value trailing in gray, so every row of a menu reads the same way.
struct SettingsRowLabel: View {
    let title: String
    let symbol: String
    var value: String? = nil

    init(_ title: String, symbol: String, value: String? = nil) {
        self.title = title
        self.symbol = symbol
        self.value = value
    }

    var body: some View {
        LabeledContent {
            if let value {
                Text(value)
                    .contentTransition(.numericText())
            }
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol)
                    .fontWeight(.light)
                    .foregroundStyle(Theme.accent)
            }
        }
    }
}

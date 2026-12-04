import SwiftUI
import CameraCore

/// The shape photos are cropped to: the presets in the tile's picker, and under them any other shape by its two
/// sides. A saved ratio within half a percent of a preset reads as that preset.
struct AspectRatioTile: View {
    let model: CameraModel

    var body: some View {
        let aspect = model.settings.capture.aspect
        let shown = AspectRatio.presets.first(where: { $0.matches(aspect) }) ?? aspect
        // Lit away from the shape a fresh install frames, as the top bar's shape button is.
        let isFresh = aspect.matches(CameraSettings.default.capture.aspect)

        SettingsChoiceTile(.aspect, "Aspect ratio", options: Self.aspectOptions(current: aspect), selection: shown,
                           title: \.label, tone: isFresh ? .plain : .set) { ratio in
            model.updateSettings { $0.capture.aspect = ratio }
        } extra: {
            CustomAspectRow(aspect: aspect) { ratio in
                model.updateSettings { $0.capture.aspect = ratio }
            }
        }
    }

    /// A custom ratio gets its own choice, or the strip would show none chosen.
    private static func aspectOptions(current: AspectRatio) -> [AspectRatio] {
        let presets = AspectRatio.presets
        return presets.contains(where: { $0.matches(current) }) ? presets : presets + [current]
    }
}

/// Any shape the presets miss, from its two sides: 1.85 and 1 for cinema, 7 and 6 for a squarer frame. Typed
/// sides are saved when editing ends, so a half-typed number never reaches the crop. A lone side that crosses the
/// saved other side waits for that side too: 1.85 typed as the long side of 4:3 is half of 1.85:1, not 3:1.85.
private struct CustomAspectRow: View {
    let aspect: AspectRatio
    let onCommit: (AspectRatio) -> Void

    private enum Side: Hashable {
        case long, short
    }

    /// Text typed but not saved yet; nil shows the saved side.
    @State private var longText: String?
    @State private var shortText: String?
    @FocusState private var editing: Side?
    /// Room for "1.85" at the default text size, growing with it.
    @ScaledMetric(relativeTo: .subheadline) private var fieldWidth: CGFloat = 72

    private static let range = 1.0...100.0

    var body: some View {
        // The label over the sides, so both stay whole at the largest text sizes.
        VStack(alignment: .leading, spacing: 6) {
            Text("Custom ratio")
                .tileLabel()
            HStack(spacing: 8) {
                field("Long side", draft: $longText, saved: aspect.long, side: .long)
                Text(":")
                    .font(Theme.Tile.choiceFont)
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
                field("Short side", draft: $shortText, saved: aspect.short, side: .short)
            }
        }
        // Moving from one field to the other keeps the draft; leaving both saves it.
        .onChange(of: editing) { _, side in
            if side == nil { commit() }
        }
        // A preset picked while a side is half typed wins, instead of being overwritten by the draft on Done.
        .onChange(of: aspect) {
            longText = nil
            shortText = nil
        }
        // Leaving saves what Done would: both sides, or one that doesn't cross the other. A side still waiting is
        // dropped, since saved alone it swaps the sides (1.85 over 16:9 would crop to 4.86:1), and the tile still
        // shows the saved shape.
        .onDisappear { commit() }
        .toolbar {
            // The decimal pad has no return key.
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editing = nil }
            }
        }
    }

    // Plain text rather than a formatted value field, which may hand over its value only after the focus change
    // that saves it.
    private func field(_ title: String, draft: Binding<String?>, saved: Double, side: Side) -> some View {
        TextField(title, text: Binding(get: { draft.wrappedValue ?? Self.text(saved) }, set: { draft.wrappedValue = $0 }))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.center)
            .font(Theme.Tile.choiceFont)
            .focused($editing, equals: side)
            .frame(width: fieldWidth)
            .frame(minHeight: 40)
            .background(Theme.Tile.trackFill, in: Capsule())
    }

    private func commit() {
        guard longText != nil || shortText != nil else { return }
        let long = Self.side(longText)
        let short = Self.side(shortText)
        // Saved now, the sides would swap and the side typed next would pair with the wrong one: 1.85 and then 1
        // over 4:3 would save 3:1.
        if (long == nil) != (short == nil),
           (long.map { $0 < aspect.short } ?? false) || (short.map { $0 > aspect.long } ?? false) {
            return
        }
        let typed = AspectRatio(long ?? aspect.long, short ?? aspect.short)
        longText = nil
        shortText = nil
        // 16 and 9, or 1.78 and 1, is a preset, so it takes the preset's name and checkmark.
        let ratio = AspectRatio.presets.first(where: { $0.matches(typed) }) ?? typed
        if ratio != aspect {
            onCommit(ratio)
        }
    }

    private static func text(_ side: Double) -> String {
        side.formatted(.number.precision(.fractionLength(0...2)))
    }

    /// The typed number in the user's locale (a decimal comma too), to two decimals within 1 to 100. nil when
    /// nothing usable was typed, which keeps the saved side.
    private static func side(_ text: String?) -> Double? {
        guard let text, let value = try? Double(text, format: .number), value.isFinite else { return nil }
        return min(max((value * 100).rounded() / 100, range.lowerBound), range.upperBound)
    }
}

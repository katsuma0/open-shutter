import SwiftUI
import UIKit
import CameraCore

// The camera's own way to pick a value: a strip of the values with the one in force lit in the accent. The quick
// settings open one under a tile and the top bar under a button, so a value is picked the same way anywhere on the
// camera, in one more tap, with nothing laid over the picture but the strip.

// MARK: - What is open

/// A top bar button whose values open in a strip under the bar.
enum BarStripKind: Hashable {
    case flash, aspect, timer, format, histogram, videoResolution, videoFrameRate

    /// What VoiceOver calls the strip.
    var title: String {
        switch self {
        case .flash: return "Flash"
        case .aspect: return "Aspect ratio"
        case .timer: return "Timer"
        case .format: return "Format"
        case .histogram: return "Histogram"
        case .videoResolution: return "Video resolution"
        case .videoFrameRate: return "Frame rate"
        }
    }

    /// A pick puts the strip away once the light has moved to it: one change is what a visit to the bar is for.
    /// Format sets the file, RAW and the size together, so it stays until it is put away.
    var closesOnPick: Bool { self != .format }
}

/// The top bar's open strip, beside the quick settings (the model's isDrawerOpen) and the dials (its activeDial).
/// Each one that opens closes the others, so two panels never stack over the frame and a tap outside always has a
/// single thing to put away. One for the camera screen, like CameraCalm: the bar, the layer the strip hangs in and
/// the furniture that steps aside for it all read it, and none of them sit under one another.
@MainActor
@Observable
final class CameraPanels {
    static let shared = CameraPanels()

    private(set) var strip: BarStripKind?

    private init() {}

    /// Something hangs under the top bar: the quick settings or a strip. What the picture shows there steps aside,
    /// and a touch beside it only puts it away.
    static func coverTop(_ model: CameraModel) -> Bool {
        model.isDrawerOpen || shared.strip != nil
    }

    /// A strip's button: opens its strip, or puts it away when it is the one open.
    func toggle(_ kind: BarStripKind, model: CameraModel) {
        Haptics.tick()
        guard strip != kind else {
            close()
            return
        }
        withAnimation(Self.motion) { strip = kind }
        // The panel and the dial leave the way they always do.
        if model.isDrawerOpen {
            withAnimation(Theme.spring) { model.isDrawerOpen = false }
        }
        if model.activeDial != nil {
            withAnimation(Theme.spring) { model.activeDial = nil }
        }
    }

    func close() {
        guard strip != nil else { return }
        withAnimation(Self.motion) { strip = nil }
    }

    /// Closes `kind` only while it is still the one open, so a pick's late close never takes a strip opened since.
    func close(_ kind: BarStripKind) {
        guard strip == kind else { return }
        close()
    }

    /// A tap or a swipe outside: whatever hangs under the bar goes.
    static func closeAll(_ model: CameraModel) {
        shared.close()
        if model.isDrawerOpen {
            withAnimation(Theme.spring) { model.isDrawerOpen = false }
        }
    }

    /// The quick settings button beside the shutter: a strip goes as the panel comes.
    static func toggleQuickSettings(_ model: CameraModel) {
        withAnimation(Theme.spring) { model.isDrawerOpen.toggle() }
        if model.isDrawerOpen { shared.close() }
    }

    /// Strips grow out of their buttons on the snappy spring. With Reduce Motion they only fade.
    static var motion: Animation {
        AppearanceStore.shared.reduceMotion ? Theme.fade : Theme.snappy
    }

    /// Grows out of `anchor` and folds back into it; with Reduce Motion it fades in place.
    static func growth(from anchor: UnitPoint) -> AnyTransition {
        AppearanceStore.shared.reduceMotion
            ? .opacity
            : .scale(scale: 0.4, anchor: anchor).combined(with: .opacity)
    }
}

// MARK: - Values

/// One value in a strip, or a way on to more (Custom…).
struct CameraStripOption: Identifiable {
    let id: String
    let title: String
    var symbol: String? = nil
    /// A smaller second line: a setup's name.
    var caption: String? = nil
    /// The widest caption the value shows in turn, such as the question a tap asks. The value keeps that width, so
    /// the values beside it stay put as the caption changes.
    var reservedCaption: String? = nil
    /// What VoiceOver says where the title is a short form: "3 seconds" for "3s".
    var spokenTitle: String? = nil
    /// Why it is dimmed, or what it does that the title leaves out. VoiceOver's hint.
    var hint: String? = nil
    var isSelected = false
    /// Lit in the accent without the highlight: something on beside the value in force, as a bracket is beside the
    /// timer's delay.
    var isMarked = false
    var isEnabled = true
    /// Leads on to more choices rather than being a value, so a strip that closes on a pick leaves that to it.
    var leadsElsewhere = false
    let action: () -> Void
}

/// A strip's values, and a line under them for what the values can't say: why some are dimmed, or what the one in
/// force does.
struct CameraStripRow {
    var options: [CameraStripOption]
    var note: String? = nil
}

// MARK: - Strip

/// A row of values: the one in force is in the accent on a wash that slides to each new pick. Values that fit sit
/// in the middle; more than fit scroll, and the strip opens on the one in force.
struct CameraValueStrip: View {
    let row: CameraStripRow
    /// What VoiceOver calls the strip.
    let label: String
    /// VoiceOver moves to the value in force as the strip opens. Off for all but the first of rows that open together.
    var takesFocus = true
    /// After a pick of a value: a strip that closes on a pick goes.
    var onPick: (() -> Void)? = nil

    @Namespace private var highlight
    @AccessibilityFocusState private var focus: String?
    /// The values follow Dynamic Type up to what the strip's fixed height holds. Past that, touch and hold shows a
    /// value large, as a tab bar does.
    @ScaledMetric(relativeTo: .subheadline) private var scaledSize: CGFloat = 13

    /// A row of values with a second line under them, as the setups' names, is a little taller.
    static func height(of row: CameraStripRow) -> CGFloat {
        row.options.contains(where: { $0.caption != nil }) ? 52 : 44
    }

    var body: some View {
        let size = min(scaledSize, 18) * Theme.labelScale
        let selected = row.options.first(where: { $0.isSelected })?.id
        VStack(spacing: 0) {
            GeometryReader { proxy in
                ScrollViewReader { scroller in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(row.options) { option in
                                StripChoice(option: option, highlight: highlight, size: size, onPick: onPick)
                                    .id(option.id)
                                    .accessibilityFocused($focus, equals: option.id)
                            }
                        }
                        .padding(.horizontal, 4)
                        .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .onAppear {
                        guard let selected else { return }
                        scroller.scrollTo(selected, anchor: .center)
                    }
                }
            }
            .frame(height: Self.height(of: row))
            if let note = row.note {
                Text(note)
                    .font(.system(size: size * 0.85, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity)
                    .contentTransition(.opacity)
            }
        }
        // The highlight slides to each pick. With Reduce Motion it moves at once.
        .animation(AppearanceStore.shared.reduceMotion ? nil : Theme.snappy, value: selected)
        .animation(Theme.fade, value: row.note)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .onAppear {
            guard takesFocus, UIAccessibility.isVoiceOverRunning,
                  let target = selected ?? row.options.first(where: { $0.isEnabled })?.id else { return }
            Task { @MainActor in
                // Once the strip has grown in: VoiceOver can't move to a value that isn't on screen yet.
                try? await Task.sleep(for: .milliseconds(350))
                focus = target
            }
        }
    }
}

/// One value of a strip: its title, a symbol where the value has one, and the accent's wash behind it while it is
/// the one in force.
private struct StripChoice: View {
    let option: CameraStripOption
    let highlight: Namespace.ID
    let size: CGFloat
    let onPick: (() -> Void)?

    var body: some View {
        let lit = option.isSelected || option.isMarked
        Button {
            option.action()
            if !option.leadsElsewhere { onPick?() }
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    if let symbol = option.symbol {
                        Image(systemName: symbol)
                            .font(.system(size: size, weight: .regular))
                    }
                    Text(option.title)
                        .font(.system(size: size, weight: .semibold).monospacedDigit())
                }
                if let caption = option.caption {
                    ZStack {
                        if let reserved = option.reservedCaption {
                            Text(reserved)
                                .hidden()
                                .accessibilityHidden(true)
                        }
                        Text(caption)
                    }
                    .font(.system(size: size * 0.75, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                }
            }
            .foregroundStyle(lit ? Theme.accent : Theme.primaryText)
            .lineLimit(1)
            .accentGlow(option.isSelected)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, maxHeight: .infinity)
            .background {
                if option.isSelected {
                    Capsule()
                        .fill(Theme.accent.opacity(AppearanceStore.shared.increaseContrast ? 0.3 : 0.18))
                        // One wash for the strip, so the eye follows it from the old value to the new one.
                        .matchedGeometryEffect(id: "selection", in: highlight)
                }
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(TilePressStyle())
        .disabled(!option.isEnabled)
        .opacity(option.isEnabled ? 1 : Theme.Dim.off)
        .accessibilityLabel(option.spokenTitle ?? option.title)
        .accessibilityValue(option.caption ?? (option.isMarked ? "On" : ""))
        .accessibilityHint(option.hint ?? "")
        .accessibilityAddTraits(option.isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer()
    }
}

/// A strip with its name before it in small capitals, for a panel that sets more than one thing: the Format
/// button's file, RAW and size, and the setups' use and save.
struct LabeledCameraStrip: View {
    let title: String
    let row: CameraStripRow
    /// What VoiceOver calls the strip, where the small capitals are a short form.
    var spokenTitle: String? = nil
    var takesFocus = false
    var onPick: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            Text(title)
                .font(Theme.microFont)
                .tracking(Theme.smallCapsTracking)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 52 * Theme.labelScale, height: CameraValueStrip.height(of: row), alignment: .leading)
                .padding(.leading, 8)
                .accessibilityHidden(true)
            CameraValueStrip(row: row, label: spokenTitle ?? title, takesFocus: takesFocus, onPick: onPick)
        }
    }
}

// MARK: - Putting a panel away

extension View {
    /// The ways out of a panel under the top bar besides a tap outside it and its own button: a swipe up or down
    /// on it, and VoiceOver's escape gesture. `name` is what VoiceOver calls the panel.
    func closesPanel(named name: String, perform close: @escaping () -> Void) -> some View {
        modifier(PanelDismissal(name: name, close: close))
    }
}

private struct PanelDismissal: ViewModifier {
    let name: String
    let close: () -> Void

    @GestureState private var isTouching = false
    /// Whether this touch set off up or down rather than across, which a strip scrolls. nil until it has moved far
    /// enough to tell.
    @State private var isVertical: Bool?

    /// How far a swipe travels before the panel goes.
    private static let closeDistance: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            // Beside the tiles' taps and the strips' scrolling, not instead of them.
            .simultaneousGesture(swipe)
            .onChange(of: isTouching) { _, touching in
                // A drag the system cancels never reaches onEnded.
                if !touching { isVertical = nil }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(name))
            .accessibilityAction(.escape, close)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($isTouching) { _, touching, _ in
                touching = true
            }
            .onChanged { value in
                let along = abs(value.translation.height)
                let across = abs(value.translation.width)
                // Decided once per touch, by the way it set off: a scroll that wanders up or down stays a scroll.
                if isVertical == nil { isVertical = along > across }
                guard isVertical == true, along >= Self.closeDistance else { return }
                // Once per touch: the panel stays under the finger while it animates away.
                isVertical = false
                close()
            }
            .onEnded { _ in
                isVertical = nil
            }
    }
}

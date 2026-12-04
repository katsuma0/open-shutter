import SwiftUI
import CameraCore

// The camera menu's parts: tiles in a grid under small caps headers, each a label over its value, and the picker
// that grows out of a tile when it has choices. The tokens they draw with are Theme.Tile's (ThemeMetrics.swift).

// MARK: - Grid

/// How a view takes its place in a SettingsGrid.
enum SettingsGridSpan: Hashable {
    /// One column.
    case tile
    /// Every column, in a row of its own where it stands.
    case wide
    /// Every column, in a row of its own right under the row of the tile before it: that tile's picker.
    case panel
}

private struct SettingsGridSpanKey: LayoutValueKey {
    static let defaultValue = SettingsGridSpan.tile
}

extension View {
    /// Where the view goes in a SettingsGrid: a column, a row of its own, or under its tile's row.
    func gridSpan(_ span: SettingsGridSpan) -> some View {
        layoutValue(key: SettingsGridSpanKey.self, value: span)
    }
}

/// Tiles in equal columns, each row as tall as its tallest tile, so a value that wraps never leaves its neighbour
/// short. A wide view takes a row of its own; a panel takes one under the row of the tile it belongs to, so opening
/// a picker never moves a tile out of its row.
struct SettingsGrid: Layout {
    var columns: Int
    var spacing: CGFloat
    /// Between a row and the picker under it: a little closer, so the picker reads as its tile's.
    var panelSpacing: CGFloat

    init(columns: Int, spacing: CGFloat, panelSpacing: CGFloat? = nil) {
        self.columns = max(columns, 1)
        self.spacing = spacing
        self.panelSpacing = panelSpacing ?? spacing / 2
    }

    private struct Cell {
        let index: Int
        let x: CGFloat
        let width: CGFloat
    }

    private struct Row {
        let cells: [Cell]
        let height: CGFloat
        let gapAbove: CGFloat
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = usableWidth(proposal, subviews: subviews)
        let height = rows(subviews, width: width).reduce(0) { $0 + $1.gapAbove + $1.height }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            y += row.gapAbove
            for cell in row.cells {
                subviews[cell.index].place(at: CGPoint(x: bounds.minX + cell.x, y: y), anchor: .topLeading,
                                           proposal: ProposedViewSize(width: cell.width, height: row.height))
            }
            y += row.height
        }
    }

    /// The width offered, or where none is (an ideal size asked for), the widest tile in every column.
    private func usableWidth(_ proposal: ProposedViewSize, subviews: Subviews) -> CGFloat {
        if let width = proposal.width, width.isFinite { return max(width, 0) }
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return widest * CGFloat(columns) + spacing * CGFloat(columns - 1)
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [Row] {
        let column = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        var rows: [Row] = []
        // The tiles of the row being filled, and the pickers waiting for it to end.
        var pending: [Int] = []
        var panels: [Int] = []

        func fullRow(_ index: Int, gap: CGFloat) {
            let height = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            rows.append(Row(cells: [Cell(index: index, x: 0, width: width)], height: height,
                            gapAbove: rows.isEmpty ? 0 : gap))
        }

        func endRow() {
            if !pending.isEmpty {
                var cells: [Cell] = []
                var height: CGFloat = 0
                for (slot, index) in pending.enumerated() {
                    cells.append(Cell(index: index, x: CGFloat(slot) * (column + spacing), width: column))
                    let size = subviews[index].sizeThatFits(ProposedViewSize(width: column, height: nil))
                    height = max(height, size.height)
                }
                rows.append(Row(cells: cells, height: height, gapAbove: rows.isEmpty ? 0 : spacing))
                pending.removeAll()
            }
            for index in panels {
                fullRow(index, gap: panelSpacing)
            }
            panels.removeAll()
        }

        for index in subviews.indices {
            switch subviews[index][SettingsGridSpanKey.self] {
            case .tile:
                pending.append(index)
                if pending.count == columns { endRow() }
            case .panel:
                panels.append(index)
                // Its tile ended the row before it, so it goes straight under that row.
                if pending.isEmpty { endRow() }
            case .wide:
                endRow()
                fullRow(index, gap: spacing)
            }
        }
        endRow()
        return rows
    }
}

// MARK: - Sections and pages

/// One group of tiles under its small caps header, with a short note under them where something needs saying. Two
/// columns, or one at the largest text sizes, where a value needs the room.
struct SettingsTileSection<Content: View>: View {
    let section: SettingsSection
    var columns = 2
    var notes: [String?] = []
    let content: Content

    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ section: SettingsSection, columns: Int = 2, notes: [String?] = [], @ViewBuilder content: () -> Content) {
        self.section = section
        self.columns = columns
        self.notes = notes
        self.content = content()
    }

    var body: some View {
        let note = notes.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        VStack(alignment: .leading, spacing: 10) {
            Text(section.title)
                .settingsHeader()
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            SettingsGrid(columns: typeSize >= .xxxLarge ? 1 : columns, spacing: Theme.Tile.spacing) {
                content
            }
            if !note.isEmpty {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.rows, value: note)
    }
}

/// One tab's page: its sections in a scroll of their own. It scrolls to the tile a search led to, and brings a
/// picker that opened low on the screen into view.
struct SettingsTabPage<Content: View>: View {
    let tab: SettingsTab
    let content: Content

    @Environment(SettingsMenuState.self) private var menu
    /// The picker this page last scrolled to. A pushed page makes the tab go away and come back, which runs the
    /// scroll again, and a picker still open from before isn't new then: the place the person left stays.
    @State private var shownPanel: SettingsItem? = nil

    init(_ tab: SettingsTab, @ViewBuilder content: () -> Content) {
        self.tab = tab
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    content
                }
                .padding(.horizontal, Theme.Tile.gutter)
                .padding(.top, 10)
                .padding(.bottom, 36)
            }
            .scrollDismissesKeyboard(.interactively)
            .task(id: menu.pulse) {
                guard let pulse = menu.pulse, pulse.item.tab == tab else { return }
                // A beat for the tab to settle in behind the closing search.
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                withAnimation(Theme.Motion.rows) { proxy.scrollTo(pulse.item, anchor: .center) }
            }
            .task(id: menu.expanded) {
                guard let item = menu.expanded, item.tab == tab else {
                    shownPanel = nil
                    return
                }
                guard item != shownPanel else { return }
                shownPanel = item
                // Once the picker has grown, the least scroll that shows all of it.
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled else { return }
                withAnimation(Theme.Motion.rows) { proxy.scrollTo(SettingsPanelID(item: item), anchor: nil) }
            }
        }
    }
}

// MARK: - Tab bar

/// The tabs across the top: a thin symbol over each name, the current one in the accent with its glow on a wash
/// that slides from tab to tab. Fixed sizes, as a tab bar's are; at the largest text sizes a touch and hold shows the
/// tab enlarged.
struct SettingsTabBar: View {
    let selection: SettingsTab
    let onSelect: (SettingsTab) -> Void

    @Namespace private var indicator

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                tabButton(tab)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .animation(Theme.Motion.tab, value: selection)
    }

    private func tabButton(_ tab: SettingsTab) -> some View {
        let isOn = tab == selection
        return Button {
            onSelect(tab)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 17, weight: .light))
                    .frame(height: 22)
                Text(tab.title)
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.6)
                    .textCase(.uppercase)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(isOn ? Theme.accent : Theme.secondaryText)
            .compositingGroup()
            .accentGlow(isOn)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background {
                if isOn {
                    RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                        .fill(Theme.Tile.activeFill)
                        .matchedGeometryEffect(id: "indicator", in: indicator)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TilePressStyle())
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityShowsLargeContentViewer()
    }
}

// MARK: - Tile faces

/// What every tile shows: its label over its value, on the tile's well. A tile that leads to a page has a chevron;
/// a swatch tile shows its color beside the value.
struct SettingsTileFace: View {
    let item: SettingsItem?
    let label: String
    let value: String
    let tone: TileTone
    var isActive = false
    var leadsToPage = false
    var swatch: Color? = nil
    var valueColor: Color? = nil
    /// Off for a switch, whose On and Off change crisply rather than roll.
    var rolls = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label)
                    .tileLabel()
                    .frame(maxWidth: .infinity, alignment: .leading)
                if leadsToPage {
                    Image(systemName: "chevron.forward")
                        .font(.caption2.weight(.light))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            Spacer(minLength: 6)
            HStack(alignment: .center, spacing: 8) {
                if let swatch {
                    Circle()
                        .fill(swatch)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 0.5))
                        .frame(width: 14, height: 14)
                }
                if let valueColor {
                    Text(value)
                        .font(Theme.Tile.valueFont)
                        .foregroundStyle(valueColor)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .contentTransition(AppearanceStore.shared.reduceMotion ? .identity : .numericText())
                        .animation(AppearanceStore.shared.reduceMotion ? nil : Theme.Motion.roll, value: value)
                } else {
                    TileValue(value, tone: tone, rolls: rolls)
                }
            }
        }
        .padding(Theme.Tile.padding)
        .frame(maxWidth: .infinity, minHeight: Theme.Tile.minHeight, maxHeight: .infinity, alignment: .topLeading)
        .tileSurface(isActive: isActive)
        .animation(Theme.Motion.grow, value: isActive)
        .modifier(SettingsTilePulse(item: item))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    }
}

/// Lights a tile for a moment when a search leads to it: an accent wash and rim that fade in and out. Opacity
/// alone, so it shows the same with Reduce Motion.
private struct SettingsTilePulse: ViewModifier {
    let item: SettingsItem?

    /// Optional, so a tile face drawn outside Settings simply never lights.
    @Environment(SettingsMenuState.self) private var menu: SettingsMenuState?
    @State private var lit = false

    func body(content: Content) -> some View {
        let pulse = item != nil && menu?.pulse?.item == item ? menu?.pulse : nil
        content
            .overlay {
                let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                shape.fill(Theme.accent.opacity(0.22))
                    .overlay(shape.strokeBorder(Theme.accent, lineWidth: 1.5))
                    .opacity(lit ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .task(id: pulse) {
                guard let pulse else { return }
                // After the page has scrolled the tile into view.
                try? await Task.sleep(for: .milliseconds(380))
                withAnimation(Theme.Motion.pulseIn) { lit = true }
                try? await Task.sleep(for: .milliseconds(700))
                withAnimation(Theme.Motion.pulseOut) { lit = false }
                try? await Task.sleep(for: .milliseconds(650))
                menu?.pulseEnded(pulse)
            }
    }
}

/// Moves VoiceOver to the tile a search led to. Its light is hidden from VoiceOver, and without this the focus
/// stays at the top of the sheet. On the tile's own element, which its face is merged into.
private struct SettingsTileRevealFocus: ViewModifier {
    let item: SettingsItem

    /// Optional, as SettingsTilePulse has it.
    @Environment(SettingsMenuState.self) private var menu: SettingsMenuState?
    @AccessibilityFocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        let pulse = menu?.pulse?.item == item ? menu?.pulse : nil
        content
            .accessibilityFocused($isFocused)
            .task(id: pulse) {
                guard pulse != nil else { return }
                // Once the page has scrolled to it, as the light comes on: VoiceOver can't move to a tile still off
                // screen.
                try? await Task.sleep(for: .milliseconds(380))
                guard !Task.isCancelled else { return }
                isFocused = true
            }
    }
}

extension View {
    /// VoiceOver goes to this tile when a search leads to it. After the tile's accessibility modifiers.
    func settingsRevealFocus(_ item: SettingsItem) -> some View {
        modifier(SettingsTileRevealFocus(item: item))
    }
}

// MARK: - Switches

/// A setting that is on or off: a tap switches it, the value saying On in the accent or Off in gray, with no
/// switch drawn beside it.
struct SettingsToggleTile: View {
    let item: SettingsItem
    let label: String
    let isOn: Bool
    var spoken: String? = nil
    var isEnabled = true
    /// Why it is dimmed, or what it does where the name says too little; VoiceOver's hint.
    var hint: String? = nil
    let action: () -> Void

    init(_ item: SettingsItem, _ label: String, isOn: Bool, spoken: String? = nil, isEnabled: Bool = true,
         hint: String? = nil, action: @escaping () -> Void) {
        self.item = item
        self.label = label
        self.isOn = isOn
        self.spoken = spoken
        self.isEnabled = isEnabled
        self.hint = hint
        self.action = action
    }

    /// A switch of the settings, written through the model, so it is saved and applied like every other.
    init(_ item: SettingsItem, _ label: String, model: CameraModel, setting: WritableKeyPath<CameraSettings, Bool>,
         spoken: String? = nil, isEnabled: Bool = true, hint: String? = nil) {
        self.init(item, label, isOn: model.settings[keyPath: setting], spoken: spoken, isEnabled: isEnabled,
                  hint: hint) {
            model.flipSetting(setting)
        }
    }

    var body: some View {
        Button {
            Haptics.tap()
            // Tiles that come and go with the switch slide in and out with it.
            withAnimation(Theme.Motion.rows) { action() }
        } label: {
            SettingsTileFace(item: item, label: label, value: isOn ? "On" : "Off", tone: .of(isOn), rolls: false)
        }
        .buttonStyle(TilePressStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : Theme.Dim.off)
        .id(item)
        .accessibilityLabel(spoken ?? label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .accessibilityHint(hint ?? "")
        .settingsRevealFocus(item)
    }
}

// MARK: - Choices

/// A setting with choices: the tile shows the one in use, and a tap grows a picker out of it, a strip of every
/// choice, so one more tap sets it with nothing pushed. `extra` goes in the picker under the strip.
struct SettingsChoiceTile<Value: Hashable, Extra: View>: View {
    let item: SettingsItem
    let label: String
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    let tone: TileTone
    var spoken: String?
    /// A line under the strip saying what the chosen value does, for a name that says too little.
    var detail: String?
    var isEnabled: Bool
    var hint: String?
    /// A selection tick on each pick. Off for a choice that plays its own feedback, such as the haptics strength.
    var ticks: Bool
    let onSelect: (Value) -> Void
    let extra: Extra

    @Environment(SettingsMenuState.self) private var menu

    init(_ item: SettingsItem, _ label: String, options: [Value], selection: Value,
         title: @escaping (Value) -> String, tone: TileTone, spoken: String? = nil,
         detail: String? = nil, isEnabled: Bool = true, hint: String? = nil, ticks: Bool = true,
         onSelect: @escaping (Value) -> Void, @ViewBuilder extra: () -> Extra) {
        self.item = item
        self.label = label
        self.options = options
        self.selection = selection
        self.title = title
        self.tone = tone
        self.spoken = spoken
        self.detail = detail
        self.isEnabled = isEnabled
        self.hint = hint
        self.ticks = ticks
        self.onSelect = onSelect
        self.extra = extra()
    }

    var body: some View {
        let isOpen = menu.isOpen(item) && isEnabled
        Button {
            menu.toggle(item)
        } label: {
            SettingsTileFace(item: item, label: label, value: title(selection), tone: tone, isActive: isOpen)
        }
        .buttonStyle(TilePressStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : Theme.Dim.off)
        .id(item)
        .accessibilityLabel(spoken ?? label)
        .accessibilityValue(title(selection))
        .accessibilityHint(hint ?? (isOpen ? "Hides the choices." : "Shows the choices."))
        .settingsRevealFocus(item)
        // Swipe up or down steps through the choices without opening the picker.
        .accessibilityAdjustableAction { direction in
            guard let index = options.firstIndex(of: selection) else { return }
            switch direction {
            case .increment:
                if index + 1 < options.count { pick(options[index + 1]) }
            case .decrement:
                if index > 0 { pick(options[index - 1]) }
            @unknown default:
                break
            }
        }

        if isOpen {
            SettingsTilePanel(item: item) {
                SettingsChoiceStrip(options: options, selection: selection, title: title) { pick($0) }
                if let line = detail {
                    Text(line)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
                extra
            }
        }
    }

    private func pick(_ value: Value) {
        guard value != selection else { return }
        if ticks { Haptics.tick() }
        withAnimation(Theme.Motion.rows) { onSelect(value) }
    }
}

extension SettingsChoiceTile where Extra == EmptyView {
    init(_ item: SettingsItem, _ label: String, options: [Value], selection: Value,
         title: @escaping (Value) -> String, tone: TileTone, spoken: String? = nil,
         detail: String? = nil, isEnabled: Bool = true, hint: String? = nil, ticks: Bool = true,
         onSelect: @escaping (Value) -> Void) {
        self.init(item, label, options: options, selection: selection, title: title, tone: tone, spoken: spoken,
                  detail: detail, isEnabled: isEnabled, hint: hint, ticks: ticks, onSelect: onSelect) {
            EmptyView()
        }
    }
}

/// The id a tile's picker scrolls to.
struct SettingsPanelID: Hashable {
    let item: SettingsItem
}

/// The picker under a tile: as wide as the grid, on the open tile's wash, growing down out of the tile's row and
/// folding back into it. With Reduce Motion it appears in place.
struct SettingsTilePanel<Content: View>: View {
    let item: SettingsItem
    let content: Content

    init(item: SettingsItem, @ViewBuilder content: () -> Content) {
        self.item = item
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(Theme.Tile.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface(isActive: true)
        .id(SettingsPanelID(item: item))
        .gridSpan(.panel)
        .transition(Theme.Motion.still
                    ? AnyTransition.opacity
                    : AnyTransition.scale(scale: 0.94, anchor: .top).combined(with: .opacity))
    }
}

/// Every choice in one strip: equal segments when they fit across, else a row of values that scrolls, the chosen
/// one brought to the middle. The chosen value is in the accent with its glow, on a wash that slides to the next.
struct SettingsChoiceStrip<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    let onSelect: (Value) -> Void

    var body: some View {
        if options.count <= 5 {
            ViewThatFits(in: .horizontal) {
                SettingsSegments(options: options, selection: selection, title: title, onSelect: onSelect)
                SettingsValueStrip(options: options, selection: selection, title: title, onSelect: onSelect)
            }
        } else {
            SettingsValueStrip(options: options, selection: selection, title: title, onSelect: onSelect)
        }
    }
}

/// A few short choices side by side in one track, as a segmented control, the chosen one's wash sliding over.
private struct SettingsSegments<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    let onSelect: (Value) -> Void

    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isOn = option == selection
                Button {
                    onSelect(option)
                } label: {
                    Text(title(option))
                        .font(Theme.Tile.choiceFont)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(isOn ? Theme.accent : Theme.primaryText)
                        .accentGlow(isOn)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if isOn {
                                Capsule()
                                    .fill(Theme.Tile.activeFill)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(TilePressStyle())
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(Theme.Tile.trackFill, in: Capsule())
        .animation(Theme.Motion.roll, value: selection)
    }
}

/// Values in a row that scrolls sideways, like a camera's dial: a tap sets one, and the chosen one rolls to the
/// middle. The row runs to the picker's edges and fades out there.
private struct SettingsValueStrip<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    let onSelect: (Value) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(options, id: \.self) { option in
                        let isOn = option == selection
                        Button {
                            onSelect(option)
                        } label: {
                            Text(title(option))
                                .font(Theme.Tile.choiceFont)
                                .lineLimit(1)
                                .foregroundStyle(isOn ? Theme.accent : Theme.primaryText)
                                .accentGlow(isOn)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(isOn ? Theme.Tile.activeFill : Theme.Tile.trackFill, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(TilePressStyle())
                        .id(option)
                        .accessibilityAddTraits(isOn ? [.isSelected] : [])
                    }
                }
                .animation(Theme.Motion.roll, value: selection)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, Theme.Tile.padding, for: .scrollContent)
            .onAppear {
                proxy.scrollTo(selection, anchor: .center)
            }
            .onChange(of: selection) { _, chosen in
                withAnimation(Theme.Motion.roll) { proxy.scrollTo(chosen, anchor: .center) }
            }
        }
        .mask {
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.04),
                .init(color: .black, location: 0.96),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        }
        // Out to the picker's edges, so the values scroll under them rather than stopping short.
        .padding(.horizontal, -Theme.Tile.padding)
    }
}

// MARK: - Values set by dragging

/// A value on a continuous scale: the tile shows it, and its picker is a slider. The value is kept while the
/// finger is down and saved on release, so a drag doesn't save and re-apply the settings on every frame; the tile
/// follows the drag. VoiceOver adjusts without a drag, so those steps save at once.
struct SettingsSliderTile: View {
    let item: SettingsItem
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// The value a fresh install has, which reads plain; any other reads set.
    let standard: Double
    let format: (Double) -> String
    var spoken: String? = nil
    let onCommit: (Double) -> Void

    @Environment(SettingsMenuState.self) private var menu
    @State private var draft: Double? = nil
    @State private var isDragging = false

    init(_ item: SettingsItem, _ label: String, value: Double, range: ClosedRange<Double>, step: Double,
         standard: Double, format: @escaping (Double) -> String, spoken: String? = nil,
         onCommit: @escaping (Double) -> Void) {
        self.item = item
        self.label = label
        self.value = value
        self.range = range
        self.step = step
        self.standard = standard
        self.format = format
        self.spoken = spoken
        self.onCommit = onCommit
    }

    var body: some View {
        let shown = Self.clamped(draft ?? value, to: range)
        let isOpen = menu.isOpen(item)
        let tone: TileTone = abs(shown - standard) < step / 2 ? .plain : .set
        Button {
            menu.toggle(item)
        } label: {
            SettingsTileFace(item: item, label: label, value: format(shown), tone: tone, isActive: isOpen)
        }
        .buttonStyle(TilePressStyle())
        .id(item)
        .accessibilityLabel(spoken ?? label)
        .accessibilityValue(format(shown))
        .accessibilityHint(isOpen ? "Hides the slider." : "Shows a slider.")
        .settingsRevealFocus(item)
        .accessibilityAdjustableAction { direction in
            let next: Double
            switch direction {
            case .increment: next = shown + step
            case .decrement: next = shown - step
            @unknown default: return
            }
            let target = Self.clamped(next, to: range)
            guard abs(target - value) > 1e-9 else { return }
            Haptics.tick()
            onCommit(target)
        }

        if isOpen {
            SettingsTilePanel(item: item) {
                HStack(spacing: 12) {
                    Text(format(range.lowerBound))
                    Slider(value: sliderValue, in: range, step: step) { editing in
                        isDragging = editing
                        if !editing { commitDraft() }
                    }
                    .accessibilityLabel(spoken ?? label)
                    .accessibilityValue(format(shown))
                    Text(format(range.upperBound))
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private var sliderValue: Binding<Double> {
        Binding(
            get: { draft ?? value },
            set: { newValue in
                draft = newValue
                if !isDragging { commitDraft() }
            }
        )
    }

    private func commitDraft() {
        guard let pending = draft else { return }
        draft = nil
        if abs(pending - value) > 1e-9 {
            onCommit(pending)
        }
    }

    /// The tile reads what the thumb shows. A saved value outside the range would disagree with it, and the
    /// percent formatter converts to Int, which traps on a value out of range.
    private static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

// MARK: - Colors

/// A color to choose: the tile shows it beside its name, and its picker is a row of swatches. `extra` goes under
/// the swatches, as the accent's preview does.
struct SettingsSwatchTile<Choice: Hashable, Swatch: View, Extra: View>: View {
    let item: SettingsItem
    let label: String
    let options: [Choice]
    let selection: Choice
    let name: (Choice) -> String
    let color: (Choice) -> Color
    let tone: TileTone
    /// The value drawn in a color of its own, as the accent's name is drawn in the accent.
    var valueColor: Color?
    let onSelect: (Choice) -> Void
    let swatch: (Choice, Bool) -> Swatch
    let extra: Extra

    @Environment(SettingsMenuState.self) private var menu

    init(_ item: SettingsItem, _ label: String, options: [Choice], selection: Choice,
         name: @escaping (Choice) -> String, color: @escaping (Choice) -> Color, tone: TileTone,
         valueColor: Color? = nil, onSelect: @escaping (Choice) -> Void,
         @ViewBuilder swatch: @escaping (Choice, Bool) -> Swatch, @ViewBuilder extra: () -> Extra) {
        self.item = item
        self.label = label
        self.options = options
        self.selection = selection
        self.name = name
        self.color = color
        self.tone = tone
        self.valueColor = valueColor
        self.onSelect = onSelect
        self.swatch = swatch
        self.extra = extra()
    }

    var body: some View {
        let isOpen = menu.isOpen(item)
        Button {
            menu.toggle(item)
        } label: {
            SettingsTileFace(item: item, label: label, value: name(selection), tone: tone, isActive: isOpen,
                             swatch: color(selection), valueColor: valueColor)
        }
        .buttonStyle(TilePressStyle())
        .id(item)
        .accessibilityLabel(label)
        .accessibilityValue(name(selection))
        .accessibilityHint(isOpen ? "Hides the colors." : "Shows the colors.")
        .settingsRevealFocus(item)
        .accessibilityAdjustableAction { direction in
            guard let index = options.firstIndex(of: selection) else { return }
            switch direction {
            case .increment:
                if index + 1 < options.count { pick(options[index + 1]) }
            case .decrement:
                if index > 0 { pick(options[index - 1]) }
            @unknown default:
                break
            }
        }

        if isOpen {
            SettingsTilePanel(item: item) {
                HStack(spacing: 0) {
                    ForEach(options, id: \.self) { option in
                        let isOn = option == selection
                        Button {
                            pick(option)
                        } label: {
                            swatch(option, isOn)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(TilePressStyle())
                        .accessibilityLabel(name(option))
                        .accessibilityAddTraits(isOn ? [.isSelected] : [])
                    }
                }
                extra
            }
        }
    }

    private func pick(_ choice: Choice) {
        guard choice != selection else { return }
        Haptics.tick()
        withAnimation(Theme.Motion.rows) { onSelect(choice) }
    }
}

// MARK: - Pages, facts and actions

/// A tile that leads to a page, for what is too long for a picker: the value it sums up, and a chevron.
struct SettingsLinkTile: View {
    let item: SettingsItem
    let label: String
    let value: String
    let tone: TileTone
    let page: SettingsPage

    init(_ item: SettingsItem, _ label: String, value: String, tone: TileTone, page: SettingsPage) {
        self.item = item
        self.label = label
        self.value = value
        self.tone = tone
        self.page = page
    }

    var body: some View {
        NavigationLink(value: page) {
            SettingsTileFace(item: item, label: label, value: value, tone: tone, leadsToPage: true)
        }
        .buttonStyle(TilePressStyle())
        .id(item)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityHint("Opens \(page.title).")
        .settingsRevealFocus(item)
    }
}

/// A fact, not a setting: the version, the iPhone.
struct SettingsInfoTile: View {
    let item: SettingsItem
    let label: String
    let value: String

    init(_ item: SettingsItem, _ label: String, value: String) {
        self.item = item
        self.label = label
        self.value = value
    }

    var body: some View {
        SettingsTileFace(item: item, label: label, value: value, tone: .plain)
            .id(item)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .settingsRevealFocus(item)
    }
}

/// A button as wide as the grid, for a step a setting needs outside the app, such as allowing location access.
struct SettingsWideButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                    .font(Theme.Tile.choiceFont)
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: symbol)
                    .font(.subheadline.weight(.light))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Theme.Tile.padding)
            .frame(maxWidth: .infinity, minHeight: 48)
            .tileSurface()
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .buttonStyle(TilePressStyle())
        .gridSpan(.wide)
    }
}

/// A button in a tile's picker: a capsule, filled with the accent for the step the picker is for.
struct SettingsPanelButton: View {
    enum Role {
        case standard, prominent, destructive
    }

    let title: String
    var role: Role = .standard
    let action: () -> Void

    init(_ title: String, role: Role = .standard, action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Tile.choiceFont)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(foreground)
                .padding(.horizontal, 16)
                // Buttons side by side share their row.
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(role == .prominent ? Theme.accent : Theme.Tile.trackFill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(TilePressStyle())
    }

    private var foreground: Color {
        switch role {
        case .standard: return Theme.primaryText
        case .prominent: return Theme.onAccent
        case .destructive: return Theme.recording
        }
    }
}

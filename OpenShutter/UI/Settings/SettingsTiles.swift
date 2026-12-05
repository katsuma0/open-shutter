import SwiftUI
import UIKit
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
                    .transition(.asymmetric(insertion: .opacity, removal: .settingsExit))
            }
        }
        .animation(Theme.Motion.rows, value: note)
    }
}

extension AnyTransition {
    /// How a picker, a note or a button leaves the grid: a fade over a tenth of a second, done before the tiles
    /// under it have slid far into its place, so it never shows through them on the way out. Opacity alone, and
    /// timed by itself, so it is the same with Reduce Motion.
    static var settingsExit: AnyTransition {
        .opacity.animation(.easeOut(duration: 0.1))
    }
}

/// One tab's page: its sections in a scroll of their own. It scrolls to the tile a search led to, brings a picker
/// that opens low on the screen into view while it grows, and goes back to its top when its lit tab is tapped. It
/// tells the menu where it sits in the pager, so the light over the tabs moves with a swipe.
struct SettingsTabPage<Content: View>: View {
    let tab: SettingsTab
    let content: Content

    @Environment(SettingsMenuState.self) private var menu

    init(_ tab: SettingsTab, @ViewBuilder content: () -> Content) {
        self.tab = tab
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    // The very top, above the page's margin, where a tap on the lit tab scrolls back to.
                    Color.clear
                        .frame(height: 0)
                        .id(SettingsPageTop())
                    VStack(alignment: .leading, spacing: 28) {
                        content
                    }
                    .padding(.horizontal, Theme.Tile.gutter)
                    .padding(.top, 10)
                    .padding(.bottom, 36)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            // Tiles scrolling up fade out under the tabs rather than meeting an edge. The fade is no taller than the
            // page's top margin, so nothing is faded at rest.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 10)
                    Color.black
                }
                .ignoresSafeArea(edges: .bottom)
            }
            // Where this page sits in the pager, which the light over the tabs follows.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                menu.pageMoved(tab, to: frame)
            }
            .task(id: menu.pulse) {
                guard let pulse = menu.pulse, pulse.item.tab == tab else { return }
                // A beat for the tab to settle in behind the closing search.
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                // A tile whose picker the search opened goes a fifth of the way down, leaving the picker room under
                // it, so one scroll shows both where centring and then showing the picker took two.
                let anchor = menu.expanded == pulse.item ? UnitPoint(x: 0.5, y: 0.2) : .center
                withAnimation(Theme.Motion.rows) { proxy.scrollTo(pulse.item, anchor: anchor) }
            }
            // A picker opening low on the screen: the page glides to show it while it grows, on the same curve, with
            // no pause between. A search's picker is the pulse's to show. Coming back from a pushed page changes
            // nothing here, so the place the person left stays.
            .onChange(of: menu.expanded) { _, item in
                guard let item, item.tab == tab, item != menu.pulse?.item else { return }
                Task { @MainActor in
                    // Once the picker is laid out, so the scroll knows where it ends.
                    await Task.yield()
                    withAnimation(Theme.Motion.grow) {
                        proxy.scrollTo(SettingsPanelID(item: item), anchor: nil)
                    }
                }
            }
            // A tap on this page's lit tab: back to the top.
            .onChange(of: menu.topRequest) { _, request in
                guard let request, request.tab == tab else { return }
                withAnimation(Theme.Motion.rows) { proxy.scrollTo(SettingsPageTop(), anchor: .top) }
            }
        }
    }
}

/// The id at the very top of a tab's page.
private struct SettingsPageTop: Hashable {}

// MARK: - Tab bar

/// The tabs across the top: a thin symbol over each name, the lit one in the accent with its glow, over a wash that
/// moves with the pages. A swipe carries it under the finger, and the lit name changes as the page passes halfway; a
/// tap further along slides it on its own. Fixed sizes, as a tab bar's are; at the largest text sizes a touch and
/// hold shows the tab enlarged.
struct SettingsTabBar: View {
    let onSelect: (SettingsTab) -> Void

    @Environment(SettingsMenuState.self) private var menu

    /// Between the tabs, which the wash steps across with them.
    private static let spacing: CGFloat = 2

    var body: some View {
        let progress = SettingsMenuState.clamped(menu.pageProgress)
        let lit = Int(progress.rounded())
        HStack(spacing: Self.spacing) {
            ForEach(SettingsTab.allCases) { tab in
                tabButton(tab, isLit: tab.rawValue == lit)
            }
        }
        // A tab bar to VoiceOver, so each tab reads as "Shoot, tab, 1 of 6".
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        // One wash for the row, a tab wide, as far along as the pages are.
        .background {
            GeometryReader { proxy in
                let count = CGFloat(SettingsTab.allCases.count)
                let width = max((proxy.size.width - Self.spacing * (count - 1)) / count, 0)
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .fill(Theme.Tile.activeFill)
                    .frame(width: width, height: proxy.size.height)
                    .offset(x: CGFloat(progress) * (width + Self.spacing))
            }
        }
        // The tiles' margin, so the wash lines up with their edges.
        .padding(.horizontal, Theme.Tile.gutter)
        .padding(.vertical, 6)
    }

    private func tabButton(_ tab: SettingsTab, isLit: Bool) -> some View {
        Button {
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
            .foregroundStyle(isLit ? Theme.accent : Theme.secondaryText)
            .compositingGroup()
            .accentGlow(isLit)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(TilePressStyle())
        .accessibilityLabel(tab.title)
        // VoiceOver hears the tab that has landed, not one a finger is passing.
        .accessibilityAddTraits(tab == menu.tab ? [.isSelected] : [])
        .accessibilityShowsLargeContentViewer()
    }
}

// MARK: - Tile faces

/// What every tile shows: its label over its value, on the tile's well. An open tile's label lights with its well,
/// so it is clear whose picker is under the row. A tile that leads to a page has a chevron; a swatch tile shows its
/// color beside the value, unless the value is written in it. A tile that can't act here stays where it is, dimmed, with the reason in place of its
/// value, as the Q menu writes it.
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
    /// Two or three words in place of the value: why a dimmed tile does nothing here.
    var note: String? = nil
    /// The label, the well and a value without a note step back to Theme.Dim.off.
    var isDimmed = false
    /// The value's place among its choices, so it rolls up to a later choice and down to an earlier one.
    var order: Double? = nil

    var body: some View {
        let strength = isDimmed ? Theme.Dim.off : 1
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label)
                    .tileLabel(isLit: isActive)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if leadsToPage {
                    Image(systemName: "chevron.forward")
                        .font(.caption2.weight(.light))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            .opacity(strength)
            Spacer(minLength: 6)
            if let note {
                // At full strength: the reason is what a dimmed tile has left to say, so it stays readable.
                Text(note)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                    .transition(.opacity)
            } else {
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
                            .contentTransition(TileValue.transition(rolls: !AppearanceStore.shared.reduceMotion,
                                                                    order: order))
                            .animation(AppearanceStore.shared.reduceMotion ? nil : Theme.Motion.roll, value: value)
                    } else {
                        TileValue(value, tone: tone, rolls: rolls, order: order)
                    }
                }
                .opacity(strength)
                .transition(.opacity)
            }
        }
        .padding(Theme.Tile.padding)
        .frame(maxWidth: .infinity, minHeight: Theme.Tile.minHeight, maxHeight: .infinity, alignment: .topLeading)
        .tileSurface(isActive: isActive, dimmed: isDimmed)
        .animation(Theme.Motion.grow, value: isActive)
        .modifier(SettingsTilePulse(item: item))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    }
}

/// Lights a tile for a moment when a search leads to it: the accent's wash, as an open tile has it, fading in and
/// out. No outline, since the tiles carry none as ornament; Increase Contrast keeps the rim every tile has there.
/// Opacity alone, so it shows the same with Reduce Motion.
private struct SettingsTilePulse: ViewModifier {
    let item: SettingsItem?

    /// Optional, so a tile face drawn outside Settings simply never lights.
    @Environment(SettingsMenuState.self) private var menu: SettingsMenuState?
    @State private var lit = false

    func body(content: Content) -> some View {
        let pulse = item != nil && menu?.pulse?.item == item ? menu?.pulse : nil
        content
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .fill(Theme.Tile.activeFill)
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
/// stays at the top of the sheet. On the tile's own element, which its face is merged into. A tile whose picker the
/// search opened leaves the focus to the picker, which moves it to the value in force.
private struct SettingsTileRevealFocus: ViewModifier {
    let item: SettingsItem
    let isOpen: Bool

    /// Optional, as SettingsTilePulse has it.
    @Environment(SettingsMenuState.self) private var menu: SettingsMenuState?
    @AccessibilityFocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        let pulse = menu?.pulse?.item == item ? menu?.pulse : nil
        content
            .accessibilityFocused($isFocused)
            .task(id: pulse) {
                guard pulse != nil, !isOpen else { return }
                // Once the page has scrolled to it, as the light comes on: VoiceOver can't move to a tile still off
                // screen.
                try? await Task.sleep(for: .milliseconds(380))
                guard !Task.isCancelled else { return }
                isFocused = true
            }
    }
}

extension View {
    /// VoiceOver goes to this tile when a search leads to it, or, while `isOpen`, to the value in force in its
    /// picker, which the picker sees to. After the tile's accessibility modifiers.
    func settingsRevealFocus(_ item: SettingsItem, isOpen: Bool = false) -> some View {
        modifier(SettingsTileRevealFocus(item: item, isOpen: isOpen))
    }
}

// MARK: - Switches

/// A setting that is on or off: a tap switches it, the value saying On in the accent or Off in gray, with no
/// switch drawn beside it. The tap also folds any open picker, as every tap does in the Q menu.
struct SettingsToggleTile: View {
    let item: SettingsItem
    let label: String
    let isOn: Bool
    var spoken: String? = nil
    var isEnabled = true
    /// What the tile shows in place of its value while it is dimmed, in two or three words.
    var reason: String? = nil
    /// What it does where the name says too little; VoiceOver's hint.
    var hint: String? = nil
    let action: () -> Void

    @Environment(SettingsMenuState.self) private var menu

    init(_ item: SettingsItem, _ label: String, isOn: Bool, spoken: String? = nil, isEnabled: Bool = true,
         reason: String? = nil, hint: String? = nil, action: @escaping () -> Void) {
        self.item = item
        self.label = label
        self.isOn = isOn
        self.spoken = spoken
        self.isEnabled = isEnabled
        self.reason = reason
        self.hint = hint
        self.action = action
    }

    /// A switch of the settings, written through the model, so it is saved and applied like every other.
    init(_ item: SettingsItem, _ label: String, model: CameraModel, setting: WritableKeyPath<CameraSettings, Bool>,
         spoken: String? = nil, isEnabled: Bool = true, reason: String? = nil, hint: String? = nil) {
        self.init(item, label, isOn: model.settings[keyPath: setting], spoken: spoken, isEnabled: isEnabled,
                  reason: reason, hint: hint) {
            model.flipSetting(setting)
        }
    }

    var body: some View {
        let value = isOn ? "On" : "Off"
        let note = isEnabled ? nil : reason
        Button {
            Haptics.tap()
            // First, so a picker left open on a dimmed tile (a search can open one) is shut before this switch wakes
            // the tile, rather than springing open under it.
            menu.close()
            // Tiles that depend on the switch dim and light with it.
            withAnimation(Theme.Motion.rows) { action() }
        } label: {
            SettingsTileFace(item: item, label: label, value: value, tone: .of(isOn), rolls: false, note: note,
                             isDimmed: !isEnabled)
        }
        .buttonStyle(TilePressStyle())
        .disabled(!isEnabled)
        .id(item)
        .accessibilityLabel(spoken ?? label)
        .accessibilityValue(note.map { "\(value), \($0)" } ?? value)
        .accessibilityAddTraits(.isToggle)
        .accessibilityHint(hint ?? "")
        .settingsRevealFocus(item)
    }
}

// MARK: - Choices

/// A setting with choices: the tile shows the one in use, and a tap grows a picker out of it, a strip of every
/// choice, so one more tap sets it with nothing pushed. `extra` goes in the picker under the strip. A tile that
/// `flips` has two choices and no picker: a tap takes the other, as the Q menu's size tile does.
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
    /// What the tile shows in place of its value while it is dimmed, in two or three words.
    var reason: String?
    var hint: String?
    /// A selection tick on each pick. Off for a choice that plays its own feedback, such as the haptics strength.
    var ticks: Bool
    /// Only for two choices that are the same on every iPhone, so the tile never flips on one phone and opens a
    /// picker on another.
    var flips: Bool
    let onSelect: (Value) -> Void
    let extra: Extra

    @Environment(SettingsMenuState.self) private var menu

    init(_ item: SettingsItem, _ label: String, options: [Value], selection: Value,
         title: @escaping (Value) -> String, tone: TileTone, spoken: String? = nil,
         detail: String? = nil, isEnabled: Bool = true, reason: String? = nil, hint: String? = nil,
         ticks: Bool = true, flips: Bool = false, onSelect: @escaping (Value) -> Void,
         @ViewBuilder extra: () -> Extra) {
        self.item = item
        self.label = label
        self.options = options
        self.selection = selection
        self.title = title
        self.tone = tone
        self.spoken = spoken
        self.detail = detail
        self.isEnabled = isEnabled
        self.reason = reason
        self.hint = hint
        self.ticks = ticks
        self.flips = flips
        self.onSelect = onSelect
        self.extra = extra()
    }

    var body: some View {
        let isOpen = !flips && menu.isOpen(item) && isEnabled
        let value = title(selection)
        let note = isEnabled ? nil : reason
        Button {
            if flips {
                flip()
            } else {
                menu.toggle(item)
            }
        } label: {
            SettingsTileFace(item: item, label: label, value: value, tone: tone, isActive: isOpen, note: note,
                             isDimmed: !isEnabled, order: options.firstIndex(of: selection).map { Double($0) })
        }
        .buttonStyle(TilePressStyle())
        .disabled(!isEnabled)
        .id(item)
        .accessibilityLabel(spoken ?? label)
        .accessibilityValue(note.map { "\(value), \($0)" } ?? value)
        .accessibilityHint(hint ?? defaultHint(isOpen: isOpen))
        .settingsRevealFocus(item, isOpen: isOpen)
        // Swipe up or down steps through the choices without opening the picker, while the tile can act.
        .accessibilityAdjustableAction { direction in
            guard isEnabled, let index = options.firstIndex(of: selection) else { return }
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
                // VoiceOver goes to the value in force, unless a field in the picker is about to take the keyboard.
                SettingsChoiceStrip(options: options, selection: selection, title: title,
                                    takesFocus: menu.fieldFocus != item,
                                    focusAgain: menu.pulse?.item == item ? menu.pulse : nil) { pick($0) }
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
        // A swipe moves the menu on from another tile's picker, as a tap does, so one a search left open on a tile
        // this choice wakes is shut before that tile lights, rather than springing open and taking VoiceOver's
        // focus. This tile's own picker stays.
        if !menu.isOpen(item) { menu.close() }
        if ticks { Haptics.tick() }
        withAnimation(Theme.Motion.rows) { onSelect(value) }
    }

    /// The choice a flip takes: the other of two, or the next along should there ever be more. nil with nothing to
    /// take.
    private var flipped: Value? {
        guard options.count > 1 else { return nil }
        guard let index = options.firstIndex(of: selection) else { return options.first }
        return options[(index + 1) % options.count]
    }

    /// A tap on a two-way tile moves the menu on from any open picker, as every tap in the Q menu does, and takes
    /// the other choice with its tick; the value rolls to it in place.
    private func flip() {
        menu.close()
        if let next = flipped { pick(next) }
    }

    private func defaultHint(isOpen: Bool) -> String {
        if flips, let next = flipped { return "Switches to \(title(next))." }
        return isOpen ? "Hides the choices." : "Shows the choices."
    }
}

extension SettingsChoiceTile where Extra == EmptyView {
    init(_ item: SettingsItem, _ label: String, options: [Value], selection: Value,
         title: @escaping (Value) -> String, tone: TileTone, spoken: String? = nil,
         detail: String? = nil, isEnabled: Bool = true, reason: String? = nil, hint: String? = nil,
         ticks: Bool = true, flips: Bool = false, onSelect: @escaping (Value) -> Void) {
        self.init(item, label, options: options, selection: selection, title: title, tone: tone, spoken: spoken,
                  detail: detail, isEnabled: isEnabled, reason: reason, hint: hint, ticks: ticks, flips: flips,
                  onSelect: onSelect) {
            EmptyView()
        }
    }
}

/// The id a tile's picker scrolls to.
struct SettingsPanelID: Hashable {
    let item: SettingsItem
}

/// The picker under a tile: as wide as the grid, on the open tile's wash, growing down out of the tile's row. It
/// leaves in a quick fade, before the tiles under it slide up. With Reduce Motion it appears in place.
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
        .transition(.asymmetric(insertion: Theme.Motion.still
                                    ? AnyTransition.opacity
                                    : AnyTransition.scale(scale: 0.94, anchor: .top).combined(with: .opacity),
                                removal: .settingsExit))
    }
}

/// Every choice in one strip: equal segments when they fit across, else a row of values that scrolls, the chosen
/// one brought to the middle. The chosen value is in the accent with its glow, on a wash that slides to the next. At
/// the accessibility text sizes the choices stand one under another instead, each as wide as the picker: a strip
/// there shows one or two values at a time and scrolls inside the page's own swipe.
struct SettingsChoiceStrip<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    /// VoiceOver moves to the value in force as the picker opens. Off where a field in the picker takes the keyboard.
    var takesFocus = true
    /// A search that led to this picker while it was already open. It draws no new picker, so VoiceOver is moved to
    /// the value on this instead.
    var focusAgain: SettingsPulse? = nil
    let onSelect: (Value) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            SettingsChoiceRows(options: options, selection: selection, title: title, takesFocus: takesFocus,
                               focusAgain: focusAgain, onSelect: onSelect)
        } else if options.count <= 5 {
            ViewThatFits(in: .horizontal) {
                SettingsSegments(options: options, selection: selection, title: title, takesFocus: takesFocus,
                                 focusAgain: focusAgain, onSelect: onSelect)
                SettingsValueStrip(options: options, selection: selection, title: title, takesFocus: takesFocus,
                                   focusAgain: focusAgain, onSelect: onSelect)
            }
        } else {
            SettingsValueStrip(options: options, selection: selection, title: title, takesFocus: takesFocus,
                               focusAgain: focusAgain, onSelect: onSelect)
        }
    }
}

/// A few short choices side by side in one track, as a segmented control, the chosen one's wash sliding over.
private struct SettingsSegments<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    let takesFocus: Bool
    let focusAgain: SettingsPulse?
    let onSelect: (Value) -> Void

    @Namespace private var thumb
    @AccessibilityFocusState private var focus: Value?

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
                .accessibilityFocused($focus, equals: option)
            }
        }
        .padding(3)
        .background(Theme.Tile.trackFill, in: Capsule())
        .animation(Theme.Motion.roll, value: selection)
        .onAppear {
            guard takesFocus else { return }
            SettingsPickerFocus.moveSoon { focus = selection }
        }
        .onChange(of: focusAgain) { _, pulse in
            guard pulse != nil, takesFocus else { return }
            SettingsPickerFocus.moveSoon { focus = selection }
        }
    }
}

/// Values in a row that scrolls sideways, like a camera's dial: a tap sets one, and the chosen one rolls to the
/// middle, its wash sliding over from the last as the short segments' does. The row runs to the picker's edges and
/// fades out there.
private struct SettingsValueStrip<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    let takesFocus: Bool
    let focusAgain: SettingsPulse?
    let onSelect: (Value) -> Void

    @Namespace private var lit
    @AccessibilityFocusState private var focus: Value?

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
                                .background {
                                    // Every value keeps its well; the one wash travels between them.
                                    Capsule()
                                        .fill(Theme.Tile.trackFill)
                                    if isOn {
                                        Capsule()
                                            .fill(Theme.Tile.activeFill)
                                            .matchedGeometryEffect(id: "lit", in: lit)
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(TilePressStyle())
                        .id(option)
                        .accessibilityAddTraits(isOn ? [.isSelected] : [])
                        .accessibilityFocused($focus, equals: option)
                    }
                }
                .animation(Theme.Motion.roll, value: selection)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, Theme.Tile.padding, for: .scrollContent)
            .onAppear {
                proxy.scrollTo(selection, anchor: .center)
                // Scrolled there first, so VoiceOver finds the value on screen.
                if takesFocus {
                    SettingsPickerFocus.moveSoon { focus = selection }
                }
            }
            .onChange(of: focusAgain) { _, pulse in
                guard pulse != nil, takesFocus else { return }
                proxy.scrollTo(selection, anchor: .center)
                SettingsPickerFocus.moveSoon { focus = selection }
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

/// The choices one under another, each as wide as the picker with its name leading and wrapping whole, for the
/// accessibility text sizes. The chosen one is lit, its wash sliding to the next as the segments' does, in one track
/// as theirs is.
private struct SettingsChoiceRows<Value: Hashable>: View {
    let options: [Value]
    let selection: Value
    let title: (Value) -> String
    let takesFocus: Bool
    let focusAgain: SettingsPulse?
    let onSelect: (Value) -> Void

    @Namespace private var lit
    @AccessibilityFocusState private var focus: Value?

    var body: some View {
        VStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isOn = option == selection
                Button {
                    onSelect(option)
                } label: {
                    Text(title(option))
                        .font(Theme.Tile.choiceFont)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(isOn ? Theme.accent : Theme.primaryText)
                        .accentGlow(isOn)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: Theme.Radius.tile - 3, style: .continuous)
                                    .fill(Theme.Tile.activeFill)
                                    .matchedGeometryEffect(id: "lit", in: lit)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(TilePressStyle())
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
                .accessibilityFocused($focus, equals: option)
            }
        }
        .padding(3)
        .background(Theme.Tile.trackFill, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .animation(Theme.Motion.roll, value: selection)
        .onAppear {
            guard takesFocus else { return }
            SettingsPickerFocus.moveSoon { focus = selection }
        }
        .onChange(of: focusAgain) { _, pulse in
            guard pulse != nil, takesFocus else { return }
            SettingsPickerFocus.moveSoon { focus = selection }
        }
    }
}

/// VoiceOver goes to the value in force as a picker opens, as the camera's strips take it there (CameraValueStrip).
/// Only while VoiceOver runs, and once the picker has grown in: VoiceOver can't move to a value not yet on screen.
@MainActor
private enum SettingsPickerFocus {
    static func moveSoon(_ move: @escaping @MainActor () -> Void) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            move()
        }
    }
}

// MARK: - Colors

/// A color to choose: the tile shows it beside its name, or writes the name in it, as the accent's is, and then shows
/// no dot as well. Its picker is a row of swatches. `extra` goes under the swatches, as the accent's preview does.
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
    /// Off where another setting leaves the color nothing to color; the tile dims and its picker stays shut.
    var isEnabled: Bool
    /// What the tile shows in place of its value while it is dimmed, in two or three words.
    var reason: String?
    let onSelect: (Choice) -> Void
    let swatch: (Choice, Bool) -> Swatch
    let extra: Extra

    @Environment(SettingsMenuState.self) private var menu
    /// The swatch VoiceOver is on, moved to the color in force as the picker opens.
    @AccessibilityFocusState private var focus: Choice?

    init(_ item: SettingsItem, _ label: String, options: [Choice], selection: Choice,
         name: @escaping (Choice) -> String, color: @escaping (Choice) -> Color, tone: TileTone,
         valueColor: Color? = nil, isEnabled: Bool = true, reason: String? = nil,
         onSelect: @escaping (Choice) -> Void,
         @ViewBuilder swatch: @escaping (Choice, Bool) -> Swatch, @ViewBuilder extra: () -> Extra) {
        self.item = item
        self.label = label
        self.options = options
        self.selection = selection
        self.name = name
        self.color = color
        self.tone = tone
        self.valueColor = valueColor
        self.isEnabled = isEnabled
        self.reason = reason
        self.onSelect = onSelect
        self.swatch = swatch
        self.extra = extra()
    }

    var body: some View {
        let isOpen = menu.isOpen(item) && isEnabled
        let value = name(selection)
        let note = isEnabled ? nil : reason
        Button {
            menu.toggle(item)
        } label: {
            SettingsTileFace(item: item, label: label, value: value, tone: tone, isActive: isOpen,
                             swatch: valueColor == nil ? color(selection) : nil, valueColor: valueColor, note: note,
                             isDimmed: !isEnabled,
                             order: options.firstIndex(of: selection).map { Double($0) })
        }
        .buttonStyle(TilePressStyle())
        .disabled(!isEnabled)
        .id(item)
        .accessibilityLabel(label)
        .accessibilityValue(note.map { "\(value), \($0)" } ?? value)
        .accessibilityHint(isOpen ? "Hides the colors." : "Shows the colors.")
        .settingsRevealFocus(item, isOpen: isOpen)
        .accessibilityAdjustableAction { direction in
            guard isEnabled, let index = options.firstIndex(of: selection) else { return }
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
                        .accessibilityFocused($focus, equals: option)
                    }
                }
                .onAppear {
                    SettingsPickerFocus.moveSoon { focus = selection }
                }
                // A search for this tile while its picker is already open draws no new row, so onAppear doesn't
                // run again.
                .onChange(of: menu.pulse) { _, pulse in
                    guard pulse?.item == item else { return }
                    SettingsPickerFocus.moveSoon { focus = selection }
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

/// A button in a tile's picker: a capsule, filled with the accent for the step the picker is for. A new title rolls
/// in, as a value does: Saved after a save, a question where a step asks first.
struct SettingsPanelButton: View {
    enum Role {
        case standard, prominent, destructive
    }

    let title: String
    var role: Role = .standard
    /// The longest title the button takes in turn. It is measured by that one, so a row of buttons never drops to a
    /// column as a title grows.
    var reserving: String? = nil
    let action: () -> Void

    init(_ title: String, role: Role = .standard, reserving: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.reserving = reserving
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if let reserving {
                    Text(reserving)
                        .hidden()
                        .accessibilityHidden(true)
                }
                Text(title)
                    .foregroundStyle(foreground)
                    .contentTransition(.numericText())
                    .animation(Theme.Motion.roll, value: title)
            }
            .font(Theme.Tile.choiceFont)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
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

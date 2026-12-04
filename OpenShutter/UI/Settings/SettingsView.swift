import SwiftUI
import CameraCore

/// The settings sheet, built like a camera's menu: tabs across the top (Shoot, Focus, Exposure, Display, Video,
/// Setup), swiped or tapped between, each a grid of tiles under small caps headers. A tile shows its setting's value;
/// a tap switches one that is on or off, or grows a picker out of the tile for one with choices, so a value is
/// changed where it is read, with nothing pushed. What is too long for a picker (Camera Control's list, the name and
/// copyright, the tools) opens a page. Every control reads `model.settings` and writes through the model, which saves
/// the change and re-applies it to the camera.
///
/// Settings is always dark, like the camera it sets; Gallery look is for the gallery and the timer. The tabs sort
/// every setting, so nothing is hidden: the stored Advanced settings flag (`interface.advancedSettings`) is kept,
/// but no longer read here.
///
/// The search above the tabs finds any setting by name, or by what it does, with the words in any order. Its results
/// fade in over the tabs, which wait under them as they were; a pick goes to the setting's tile, lit for a moment,
/// with its picker open where it has one. The Search key takes the first result.
struct SettingsView: View {
    @Bindable var model: CameraModel

    @Environment(\.dismiss) private var dismiss
    /// Made on first appearance: a default value would build a new location manager on every parent update.
    @State private var locationAccess: LocationPermissionWatcher? = nil
    @State private var menu = SettingsMenuState()
    @State private var path: [SettingsPage] = []
    @State private var query = ""
    /// The last query with something in it, which the results show. It outlives a pick or a cleared field, so the
    /// results keep their rows while they fade out rather than flashing empty.
    @State private var shownQuery = ""
    @State private var isSearching = false

    var body: some View {
        let searching = !query.isEmpty
        NavigationStack(path: $path) {
            ZStack {
                // Kept under the results rather than built again after them, so a search ends on the same tab, at
                // the same place, with the same picker open. Out of reach of touches and VoiceOver meanwhile.
                SettingsMenu(model: model, menu: menu, locationAccess: locationAccess)
                    .accessibilityHidden(searching)
                    .allowsHitTesting(!searching)
                // The first letter fades the results in over the tabs; a pick or a cleared field fades them away,
                // with the tile's tab already in place under them.
                ZStack {
                    if searching {
                        SettingsSearchResults(query: shownQuery, model: model) { reveal($0) }
                            .transition(.opacity)
                    }
                }
                .animation(Theme.Motion.fade, value: searching)
            }
            .background(Theme.background.ignoresSafeArea())
            .searchable(text: searchText, isPresented: $isSearching,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .onSubmit(of: .search) { revealTopHit() }
            .autocorrectionDisabled()
            .navigationDestination(for: SettingsPage.self) { page in
                SettingsDestination(page: page, model: model)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .environment(menu)
        // On the stack rather than the menu, so the pages pushed from it get them too: every number in mono digits,
        // and controls in the accent, as the camera marks what is on.
        .monospacedDigit()
        .tint(Theme.accent)
        // The camera's own dark, whatever the phone's look: the accent takes its camera shade, and text on an
        // accent fill is black.
        .preferredColorScheme(.dark)
        .onAppear {
            if locationAccess == nil {
                locationAccess = LocationPermissionWatcher()
            }
            // The camera's Custom… lands on the Aspect ratio tile, ready to type the long side. Taken here rather
            // than as the menu is made, since a copy of this view made and thrown away would use it up. In place
            // before the sheet is up, so there is no slide to show and no tick to feel.
            if let item = SettingsMenuState.takeNextReveal() {
                menu.reveal(item, opening: true, focusesField: true, ticks: false)
            }
        }
    }

    /// The search field's text. Whatever it last held with something in it is what the results show.
    private var searchText: Binding<String> {
        Binding(get: { query }, set: { typed in
            query = typed
            if !typed.isEmpty { shownQuery = typed }
        })
    }

    /// A result with a tile: the search closes on the tile's tab, which scrolls to the tile and lights it, with its
    /// picker open where it has one, so the value in use is lit and the next is one tap away. Custom ratio goes on to
    /// the long side's field, ready to type.
    private func reveal(_ entry: SettingsSearchEntry) {
        guard case .tile(let item) = entry.target else { return }
        menu.reveal(item, opening: item.hasPicker, focusesField: entry.focusesField)
        query = ""
        isSearching = false
    }

    /// The Search key takes the first result, as a tap on it would: its tile, or its page pushed over the search.
    private func revealTopHit() {
        guard let top = SettingsSearchEntry.hits(for: query, on: model).first else { return }
        switch top.target {
        case .tile: reveal(top)
        case .page(let page): path.append(page)
        }
    }
}

/// The tabs across the top and their pages under them. A swipe slides to the next page with the tab's light under
/// the finger. A tap on the next tab slides there; one further along comes straight up, and only the light slides. A
/// tap on the lit tab takes its page back to the top. With Reduce Motion the page and the light change in place.
private struct SettingsMenu: View {
    let model: CameraModel
    let menu: SettingsMenuState
    let locationAccess: LocationPermissionWatcher?

    var body: some View {
        VStack(spacing: 0) {
            SettingsTabBar { select($0) }
            TabView(selection: Binding(get: { menu.tab }, set: { menu.tab = $0 })) {
                ShootTab(model: model, locationAccess: locationAccess)
                    .tag(SettingsTab.shoot)
                FocusTab(model: model)
                    .tag(SettingsTab.focus)
                ExposureTab(model: model)
                    .tag(SettingsTab.exposure)
                DisplayTab(model: model)
                    .tag(SettingsTab.display)
                VideoTab(model: model)
                    .tag(SettingsTab.video)
                SetupTab(model: model)
                    .tag(SettingsTab.setup)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            // What the pages measure their place against.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                menu.pagerMoved(to: frame)
            }
        }
        // Once the tab changes, a light the pages haven't brought there slides over, as it did before they reported:
        // a tap's slide, and the safety net for a pager whose pages report nothing or stop short.
        .onChange(of: menu.tab) { _, tab in
            withAnimation(Theme.Motion.tab) { menu.lightLanded(on: tab) }
        }
    }

    /// A tap on a tab. Each ticks once, as it is made, rather than as a page passes halfway.
    private func select(_ tab: SettingsTab) {
        switch abs(tab.rawValue - menu.tab.rawValue) {
        case 0:
            menu.requestTop()
        case 1:
            // The next tab slides over, as a swipe would.
            menu.tickForTap()
            withAnimation(Theme.Motion.tab) { menu.tab = tab }
        default:
            // Further along, the page comes straight up rather than sweeping past every page between, and only the
            // light slides, from the onChange above.
            menu.tickForTap()
            var instant = Transaction(animation: nil)
            instant.disablesAnimations = true
            withTransaction(instant) { menu.tab = tab }
        }
    }
}

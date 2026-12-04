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
/// The search above the tabs finds any setting by name, or by what it does, with the words in any order, and goes to
/// its tile, lit for a moment, with its picker open where it has one. The Search key takes the first result.
struct SettingsView: View {
    @Bindable var model: CameraModel

    @Environment(\.dismiss) private var dismiss
    /// Made on first appearance: a default value would build a new location manager on every parent update.
    @State private var locationAccess: LocationPermissionWatcher? = nil
    @State private var menu = SettingsMenuState()
    @State private var path: [SettingsPage] = []
    @State private var query = ""
    @State private var isSearching = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if query.isEmpty {
                    SettingsMenu(model: model, menu: menu, locationAccess: locationAccess)
                } else {
                    SettingsSearchResults(query: query, model: model) { reveal($0) }
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .searchable(text: $query, isPresented: $isSearching,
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
        }
    }

    /// A result with a tile: the search closes on the tile's tab, which scrolls to the tile and lights it, with its
    /// picker open where it has one, so the value in use is lit and the next is one tap away.
    private func reveal(_ entry: SettingsSearchEntry) {
        guard case .tile(let item) = entry.target else { return }
        menu.reveal(item, opening: item.hasPicker)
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

/// The tabs across the top and their pages under them. A swipe slides to the next page and the tab's light follows;
/// a tap on a tab slides there. With Reduce Motion the page changes in place.
private struct SettingsMenu: View {
    let model: CameraModel
    let menu: SettingsMenuState
    let locationAccess: LocationPermissionWatcher?

    var body: some View {
        VStack(spacing: 0) {
            SettingsTabBar(selection: menu.tab) { tab in
                guard tab != menu.tab else { return }
                withAnimation(Theme.Motion.tab) { menu.tab = tab }
            }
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
        }
    }
}

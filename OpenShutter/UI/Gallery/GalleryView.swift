import SwiftUI
import UIKit
import Photos
import CameraCore

/// The gallery, presented over the camera from its thumbnail. It opens on the grid, scrolled to the newest photo at
/// the bottom; a cell opens the viewer. Without read access it explains why and lists this session's captures.
/// The grid follows the appearance setting; the viewer stays black.
struct GalleryView: View {
    let model: CameraModel
    @State private var path: [String] = []
    @State private var gridScrollID: String?
    @State private var showsLimitedPicker = false
    @Namespace private var zoomSpace

    var body: some View {
        let library = model.library
        NavigationStack(path: $path) {
            GalleryHome(model: model, library: library, zoomSpace: zoomSpace, scrollID: $gridScrollID,
                        onOpen: open, onChangeShared: { showsLimitedPicker = true })
                .navigationDestination(for: String.self) { id in
                    GalleryViewer(library: library, startID: id, zoomSpace: zoomSpace) { shown in
                        gridScrollID = shown
                    }
                }
        }
        .sheetAppearance()
        .background {
            LimitedLibraryPresenter(isPresented: $showsLimitedPicker)
        }
        .onAppear {
            // Access may have changed in the Settings app since the last look.
            library.refreshAccess()
        }
        .onDisappear {
            GalleryFiles.clearShares()
            library.imageManager.stopCachingImagesForAllAssets()
        }
        .onChange(of: library.access.canRead) { _, canRead in
            // Access lost: back to the page that explains it.
            if !canRead { path = [] }
        }
    }

    private func open(_ id: String) {
        // The viewer reports only the pages it swipes to, so a page it reported on the last visit would read as no
        // change, and the grid would not scroll to it for the zoom back.
        gridScrollID = nil
        path.append(id)
    }
}

/// The gallery's first page: the grid when the library can be read, the explanation when it can't.
private struct GalleryHome: View {
    let model: CameraModel
    let library: CaptureLibrary
    let zoomSpace: Namespace.ID
    @Binding var scrollID: String?
    let onOpen: (String) -> Void
    let onChangeShared: () -> Void
    @State private var photosFailed = false
    @State private var isSelecting = false
    @State private var selection: Set<String> = []
    /// A share of the selected photos being copied out, for its progress card.
    @State private var sharing: ShareJob?
    /// The share has run long enough to show its card. A quick one goes straight to the share sheet with no card
    /// flashing up on the way.
    @State private var showsShareCard = false
    @State private var shareTask: Task<Void, Never>?
    @State private var shareURLs: [URL]?
    @State private var failure: String?
    /// The month at the top of the grid while it scrolls, under the title; nil hides it. Read only by the title, so
    /// a month going by redraws the title and nothing else.
    @State private var month: Date?
    /// Counts taps on the title. Each one takes the grid back to the newest photo.
    @State private var newestTaps = 0

    var body: some View {
        let access = library.access
        let hasPhotos = !(library.assets?.isEmpty ?? true)
        let showsCard = sharing != nil && showsShareCard
        Group {
            if access.canRead {
                GalleryGrid(library: library, zoomSpace: zoomSpace, scrollID: $scrollID, month: $month,
                            newestTaps: newestTaps, isSelecting: isSelecting, selection: $selection, onOpen: onOpen,
                            onChangeShared: onChangeShared, onAction: perform)
            } else {
                GalleryAccessView(model: model, library: library)
            }
        }
        .overlay {
            if let sharing, showsShareCard {
                ShareProgressCard(job: sharing) {
                    shareTask?.cancel()
                }
                .transition(.opacity)
            }
        }
        .animation(Theme.Motion.fade, value: showsCard)
        .task(id: sharing?.id) {
            showsShareCard = false
            guard sharing != nil else { return }
            try? await Task.sleep(for: Self.shareCardDelay)
            guard !Task.isCancelled else { return }
            showsShareCard = true
        }
        // The bar draws GalleryTitle in its place; this one names the way back from a photo.
        .navigationTitle("Gallery")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            titleItem(goesToNewest: access.canRead && hasPhotos)
            // Back is gone while selecting, so a stray tap there doesn't throw the selection away.
            if !isSelecting {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.isReviewPresented = false
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .accessibilityLabel("Camera")
                    .accessibilityHint("Goes back to the camera.")
                }
            }
            if access.canRead, hasPhotos || isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelecting ? "Cancel" : "Select") {
                        setSelecting(!isSelecting)
                    }
                }
            }
            if isSelecting {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        shareSelection()
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .disabled(selection.isEmpty || sharing != nil)
                    Spacer()
                    Button(role: .destructive) {
                        deleteSelection()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(selection.isEmpty || sharing != nil)
                }
            }
            if access.canRead, !isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            openPhotos()
                        } label: {
                            Label("Open Photos", systemImage: "photo.on.rectangle")
                        }
                        if access == .limited {
                            Button {
                                onChangeShared()
                            } label: {
                                Label("Change shared photos", systemImage: "photo.badge.plus")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .toolbar(isSelecting ? .visible : .hidden, for: .bottomBar)
        .alert("Photos couldn't be opened.", isPresented: $photosFailed) {
            Button("OK", role: .cancel) {}
        }
        .alert(failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .background {
            SharePresenter(urls: $shareURLs) {
                GalleryFiles.clearShares()
            }
        }
        .onChange(of: library.assets.map { ObjectIdentifier($0.result) }) {
            // Deleted here or in Photos, or no longer shared: a tick on a photo that's gone would share nothing.
            guard isSelecting else { return }
            let shown = library.assets.map { Set($0.identifiers) } ?? []
            selection.formIntersection(shown)
            if shown.isEmpty { setSelecting(false) }
        }
        .onChange(of: access.canRead) { _, canRead in
            if !canRead { setSelecting(false) }
        }
    }

    /// Long enough for one photo already on the phone to be copied out, so only a slow share shows its card.
    private static let shareCardDelay = Duration.milliseconds(300)

    private var title: String {
        guard isSelecting else { return "Gallery" }
        return selection.isEmpty ? "Select photos" : "\(selection.count) selected"
    }

    /// The title in the middle of the bar. On iOS 26 it stays off the bar's glass, so it reads as a title though a tap
    /// on it does something.
    @ToolbarContentBuilder
    private func titleItem(goesToNewest: Bool) -> some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .principal) {
                titleView(goesToNewest: goesToNewest)
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .principal) {
                titleView(goesToNewest: goesToNewest)
            }
        }
        #else
        ToolbarItem(placement: .principal) {
            titleView(goesToNewest: goesToNewest)
        }
        #endif
    }

    private func titleView(goesToNewest: Bool) -> GalleryTitle {
        let toNewest: (() -> Void)? = goesToNewest ? { newestTaps &+= 1 } : nil
        return GalleryTitle(title: title, count: selection.count, month: $month, toNewest: toNewest)
    }

    private func setSelecting(_ isOn: Bool) {
        if !isOn {
            shareTask?.cancel()
        }
        // A plain fade, which follows Reduce Motion: the ticks scale in and the wash fades while the cells stay put.
        withAnimation(Theme.Motion.fade) {
            isSelecting = isOn
            selection = []
        }
    }

    /// The selected assets in grid order, oldest first.
    private func selectedAssets() -> [PHAsset] {
        guard let assets = library.assets else { return [] }
        return assets.identifiers.filter(selection.contains).compactMap { assets.asset(id: $0) }
    }

    private func deleteSelection() {
        let doomed = selectedAssets().filter { $0.canPerform(.delete) }
        guard !doomed.isEmpty else {
            failure = "These couldn't be deleted."
            return
        }
        Task {
            do {
                // iOS asks once for all of them.
                try await library.delete(doomed)
                setSelecting(false)
            } catch {
                if !CaptureLibrary.isCancellation(error) {
                    failure = "These couldn't be deleted."
                }
            }
        }
    }

    /// A cell's touch-and-hold menu.
    private func perform(_ action: GridAction, on asset: PHAsset) {
        switch action {
        case .share:
            share([asset])
        case .favorite:
            GalleryHaptics.favorite()
            Task {
                do {
                    try await library.setFavorite(asset, !asset.isFavorite)
                } catch {
                    failure = "The favorite couldn't be changed."
                }
            }
        case .delete:
            Task {
                do {
                    try await library.delete(asset)
                } catch {
                    if !CaptureLibrary.isCancellation(error) { failure = "This couldn't be deleted." }
                }
            }
        }
    }

    private func shareSelection() {
        share(selectedAssets())
    }

    private func share(_ chosen: [PHAsset]) {
        guard !chosen.isEmpty, sharing == nil else { return }
        sharing = ShareJob(total: chosen.count)
        let manager = library.imageManager
        shareTask = Task {
            let urls = await GalleryFiles.exportCopies(of: chosen, manager: manager) { done in
                sharing?.done = done
            }
            let cancelled = Task.isCancelled
            sharing = nil
            shareTask = nil
            if cancelled {
                GalleryFiles.clearShares()
            } else if urls.isEmpty {
                failure = chosen.count == 1 ? "This couldn't be shared." : "These couldn't be shared."
            } else {
                // Any that failed are left out; the rest still go.
                shareURLs = urls
            }
        }
    }

    private func openPhotos() {
        PhotosApp.open { opened in
            photosFailed = !opened
        }
    }
}

/// The grid's title: "Gallery", or the picks while selecting, whose count rolls as it changes. While the grid scrolls,
/// the month at the top of the screen shows under it in the dial's spaced capitals. A tap takes the grid back to the
/// newest photo.
private struct GalleryTitle: View {
    let title: String
    /// The picks, for the way the title's digits roll: up as they grow, down as they shrink.
    let count: Int
    /// The first day of the month at the top of the grid.
    @Binding var month: Date?
    /// nil where there is no grid to go back down, and the title is only a title.
    let toNewest: (() -> Void)?

    var body: some View {
        if let toNewest {
            Button(action: toNewest) {
                label
                    // A thumb reaching for the bar lands above or below the word, so the bar's height takes the tap.
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Goes to the newest photo.")
            // Still the screen's heading, as the bar's own title was, so the Headings rotor finds it.
            .accessibilityAddTraits(.isHeader)
        } else {
            label
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var label: some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .contentTransition(.numericText(value: Double(count)))
            if let month {
                Text(month.formatted(.dateTime.month(.abbreviated).year()))
                    .font(.caption2.weight(.semibold))
                    .tracking(Theme.smallCapsTracking)
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    // Rolls down to an older month and up to a newer one, as the viewer's count rolls from photo to
                    // photo.
                    .contentTransition(.numericText(value: month.timeIntervalSinceReferenceDate))
                    .transition(.opacity)
                    // The grid's own place, already said by each cell's date.
                    .accessibilityHidden(true)
            }
        }
        // The innermost animation wins where two values change at once: the month comes and goes with a fade and
        // rolls in between, and a pick rolls the title.
        .animation(Theme.Motion.roll, value: title)
        .animation(Theme.Motion.fade, value: month == nil)
        .animation(Theme.Motion.roll, value: month)
        // Two lines have to fit the bar's height.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

import SwiftUI
import UIKit
import Photos
import CameraCore

/// The full-screen viewer: one asset a page, swiped sideways, always on black, as photos are judged in Photos. A tap
/// shows or hides the bars. After a few still seconds they step aside on their own, and zooming in clears them at once,
/// so the photo gets the whole screen; zooming back out, or lowering the info panel, brings them back. With Reduce
/// Motion there is no swipe down to the grid, so they don't step aside on their own. The back button and a swipe down
/// lead to the grid. Info, or a swipe up on a photo, raises the info panel under it. After Save as copy the viewer
/// moves to the copy, and a short note says it was saved. A photo from an All lenses shot names its lens under the
/// date, and Keep, at the top right, deletes the other lenses' photos of that shot and stays on this one.
struct GalleryViewer: View {
    let library: CaptureLibrary
    let startID: String
    let zoomSpace: Namespace.ID
    /// Tells the gallery which asset is on screen, so the grid can scroll to it for the way back.
    let onShow: (String) -> Void

    @State private var currentID: String?
    /// Where the current page sat, so a deleted page hands over to its neighbour.
    @State private var lastIndex = 0
    @State private var chromeVisible = true
    /// Counts touches on the bars, so each one starts the wait before they hide again.
    @State private var chromeTouches = 0
    /// The bars stepped aside for a zoom, so zooming back out brings them back. A tap clears it: after that they are
    /// shown or hidden by hand.
    @State private var hiddenByZoom = false
    @State private var isZoomed = false
    /// Favorites as tapped, until the library catches up.
    @State private var favorites: [String: Bool] = [:]
    /// Where the info panel is. The body reads only whether it is open; the finger is read by InfoRoom and the
    /// panel's layer alone.
    @State private var motion = InfoPanelMotion()
    @State private var facts = PhotoFactsStore()
    @State private var editing: AssetTarget?
    /// The copy Save as copy just made, until the library lists it and the viewer can move to it. If it never shows
    /// up, the viewer stays where it is.
    @State private var pendingCopyID: String?
    /// The editor saved a copy, so the note says so once the editor has gone.
    @State private var notesCopy = false
    /// The short note near the top, after Save as copy.
    @State private var note: Toast?
    @State private var shareURLs: [URL]?
    @State private var isPreparingShare = false
    /// iOS's own delete confirmation is up, which the bars' wait can't see; hiding under it loses them on Cancel.
    @State private var isDeleting = false
    /// Photos Keep has moved to Recently Deleted that the library still lists until its fetch catches up, so Keep
    /// doesn't ask for them a second time meanwhile.
    @State private var keptAway: Set<String> = []
    @State private var failure: String?
    /// A page's size in points. The pages are full screen, so one is every page's; the neighbours are preheated at it.
    @State private var pageSize: CGSize = .zero
    @State private var preheated = Preheat()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.displayScale) private var displayScale

    init(library: CaptureLibrary, startID: String, zoomSpace: Namespace.ID, onShow: @escaping (String) -> Void) {
        self.library = library
        self.startID = startID
        self.zoomSpace = zoomSpace
        self.onShow = onShow
        _currentID = State(initialValue: startID)
    }

    var body: some View {
        let assets = library.assets
        let current = currentID.flatMap { assets?.asset(id: $0) }
        // A video's own controls take its taps, and VoiceOver needs the buttons, so the bars stay up for both. The
        // info panel hides them while it is up, and they come back when it goes down (panelMoved).
        let showsChrome = voiceOver || current?.mediaType == .video || (chromeVisible && !motion.isOpen)
        // The bars stay while something on them is in use or about to be: a share being prepared, a sheet or an alert
        // over the viewer, the panel, and always for VoiceOver, a video's own controls and Reduce Motion, which drops
        // the zoom transition and with it the swipe down back to the grid.
        let holdsChrome = voiceOver || AppearanceStore.shared.reduceMotion || current?.mediaType == .video
            || motion.isOpen || isPreparingShare || isDeleting || shareURLs != nil || editing != nil || failure != nil
        // The title says LIVE or LIVE OFF where Photos would lay its badge over the picture.
        let live: Bool? = current.flatMap { LivePhotoBadge(for: $0) }.map { !$0.isOff }
        // All lenses: the lens that took this photo, for the title, and the rest of its shot, for Keep.
        let lens = current.flatMap { library.entry(for: $0.localIdentifier)?.lens }
        let otherLenses = keepCandidates(for: current)
        ZStack {
            Color.black
                .ignoresSafeArea()
            if let assets {
                pager(assets)
            }
        }
        // Above the pager, under the bars.
        .overlay(alignment: .bottom) {
            if let current, current.mediaType == .image {
                InfoPanelLayer(motion: motion, asset: current,
                               kind: library.entry(for: current.localIdentifier)?.kind, store: facts,
                               manager: library.imageManager)
            }
        }
        .overlay(alignment: .top) {
            noteLayer
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                ViewerTitle(date: current?.creationDate,
                            position: currentID.flatMap { assets?.index(of: $0) }, total: assets?.count ?? 0,
                            live: live, lens: lens)
            }
            keepItem(others: otherLenses)
            ToolbarItemGroup(placement: .bottomBar) {
                bottomButtons(for: current)
                    // Thin, as the camera's top bar draws its glyphs.
                    .fontWeight(.light)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(showsChrome ? .visible : .hidden, for: .navigationBar, .bottomBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar, .bottomBar)
        // Solid, as the info panel is, so the bars read the same over any photo.
        .toolbarBackground(InfoPanelStyle.fill, for: .navigationBar, .bottomBar)
        .toolbarColorScheme(.dark, for: .navigationBar, .bottomBar)
        // The camera hides it too, and over black its text would follow a light list's dark style.
        .statusBarHidden(true)
        // Keyed on the tap and the page, not on showsChrome: the panel hides the bars inside its own animation, which
        // this would otherwise replace for the photo and the panel too.
        .animation(Theme.Motion.fade, value: chromeVisible)
        .animation(Theme.Motion.fade, value: current?.mediaType == .video)
        .environment(\.colorScheme, .dark)
        .galleryZoomTransition(sourceID: currentID ?? startID, in: zoomSpace)
        .background {
            SharePresenter(urls: $shareURLs) {
                GalleryFiles.clearShares()
            }
            WindowInsetProbe { [motion] top, bottom in
                motion.setSafeArea(top: top, bottom: bottom)
            }
        }
        .task(id: ChromeIdle(visible: chromeVisible, page: currentID, touches: chromeTouches, held: holdsChrome)) {
            guard chromeVisible, !holdsChrome else { return }
            try? await Task.sleep(for: Self.chromeIdle)
            guard !Task.isCancelled else { return }
            chromeVisible = false
        }
        .onAppear {
            keepCurrentPage()
            preheat(around: currentID)
        }
        .onDisappear {
            preheat(around: nil)
        }
        .onChange(of: assets.map { ObjectIdentifier($0.result) }) {
            keepCurrentPage()
            landOnCopy()
            settleKeep()
        }
        .onChange(of: currentID) { _, id in
            isZoomed = false
            guard let id else { return }
            if let index = library.assets?.index(of: id) { lastIndex = index }
            let mediaType = library.assets?.asset(id: id)?.mediaType
            // The panel stays up from photo to photo and shows each; a video has none.
            if mediaType != .image { motion.close() }
            // A video holds the bars up by itself. Marked as shown too, they stay up on the photo after it instead of
            // dropping mid-swipe.
            if mediaType == .video { chromeVisible = true }
            preheat(around: id)
            onShow(id)
        }
        .onChange(of: motion.isOpen) { _, isOpen in
            panelMoved(isOpen: isOpen)
        }
        .onChange(of: isZoomed) { _, zoomed in
            zoomChanged(zoomed)
        }
        .fullScreenCover(item: $editing, onDismiss: { editorClosed() }) { target in
            // The editor stays dark, like the viewer, even when the grid behind it is light.
            PhotoEditorView(asset: target.asset, library: library) { copyID in
                copySaved(copyID)
            }
            .preferredColorScheme(.dark)
        }
        .task(id: note?.id) {
            guard note != nil else { return }
            try? await Task.sleep(for: Self.noteTime)
            guard !Task.isCancelled else { return }
            note = nil
        }
        .alert(failureTitle, isPresented: failureShown) {
            Button("OK", role: .cancel) {}
        }
    }

    /// Long enough to reach for a button after a swipe, short enough that the photo is soon left alone.
    private static let chromeIdle = Duration.seconds(3)
    /// As long as the camera keeps a message up.
    private static let noteTime = Duration.milliseconds(2200)

    // Kept out of the modifier chain: inline, the alert's title and binding take Swift 6.2 about 20 s to type-check.
    private var failureTitle: String { failure ?? "" }

    private var failureShown: Binding<Bool> {
        Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    }

    /// The note after Save as copy, near the top as the camera's messages are, in the same capsule. It fades in and
    /// out and takes no touches.
    private var noteLayer: some View {
        ZStack {
            if let note {
                // Footnote is the camera's 13 pt at the default size, and grows with the system text size.
                ToastCapsule(toast: note, lineLimit: 2, font: .footnote.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Motion.fade, value: note?.id)
        .allowsHitTesting(false)
    }

    private func pager(_ assets: AssetList) -> some View {
        let manager = library.imageManager
        let motion = motion
        let isOpen = motion.isOpen
        let still = AppearanceStore.shared.reduceMotion
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(assets.identifiers, id: \.self) { id in
                        ZStack {
                            Color.black
                            if let asset = assets.asset(id: id) {
                                InfoRoom(motion: motion, aspect: Self.aspect(of: asset)) {
                                    GalleryPage(asset: asset, manager: manager, isCurrent: id == currentID,
                                                isZoomed: $isZoomed, zoomEnabled: !isOpen,
                                                infoSwipe: infoSwipe(for: asset), onInfoDrag: motion.track,
                                                onTap: tapped)
                                }
                            }
                        }
                        .containerRelativeFrame(.horizontal)
                        .onGeometryChange(for: CGSize.self) { geometry in
                            geometry.size
                        } action: { size in
                            pageMeasured(size)
                        }
                        // A page leaving dims and settles back a touch, so a swipe reads as one photo handing over to
                        // the next rather than a strip sliding past. At rest the phase is zero and nothing changes.
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            content
                                .opacity(still ? 1 : 1 - abs(phase.value) * 0.4)
                                .scaleEffect(still ? 1 : 1 - abs(phase.value) * 0.05)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $currentID)
            // A zoomed photo pans instead of turning the page.
            .scrollDisabled(isZoomed)
            .scrollIndicators(.hidden)
            .ignoresSafeArea()
            .onAppear {
                if let currentID { proxy.scrollTo(currentID) }
            }
        }
    }

    /// Five places that never move: Share, Favorite, Info, Edit and Delete. What a page can't do stays in its place,
    /// dimmed, so a swipe from a photo to a video leaves the rest where they were. White, as the camera's top bar
    /// draws its glyphs, over the gallery's accent tint; the accent and its glow mark only what is on, a favourite and
    /// the open panel.
    @ViewBuilder
    private func bottomButtons(for asset: PHAsset?) -> some View {
        let isFavorite = asset.map { favorites[$0.localIdentifier] ?? $0.isFavorite } ?? false
        let isInfoOpen = motion.isOpen
        let canEdit = asset.map { PhotoEditSession.isEditable($0) } ?? false
        let favoriteTint: Color = isFavorite ? Theme.accent : .white
        let infoTint: Color = isInfoOpen ? Theme.accent : .white
        let symbolChange: ContentTransition = AppearanceStore.shared.reduceMotion ? .identity : .symbolEffect(.replace)
        Button {
            chromeTouches &+= 1
            share(asset)
        } label: {
            // Copying out of the library can take a moment, an iCloud download longest. The glyph keeps its room
            // under the spinner, so the buttons after it stay in their places.
            Label("Share", systemImage: "square.and.arrow.up")
                .opacity(isPreparingShare ? 0 : 1)
                .overlay {
                    if isPreparingShare {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
        }
        .tint(.white)
        .disabled(asset == nil || isPreparingShare)
        .accessibilityLabel("Share")
        Spacer()
        Button {
            chromeTouches &+= 1
            toggleFavorite(asset)
        } label: {
            Label(isFavorite ? "Unfavorite" : "Favorite", systemImage: isFavorite ? "heart.fill" : "heart")
                // The heart filling is the change, swapped crisply.
                .contentTransition(symbolChange)
                .accentGlow(isFavorite)
        }
        .tint(favoriteTint)
        .disabled(!(asset?.canPerform(.properties) ?? false))
        .accessibilityLabel(isFavorite ? "Unfavorite" : "Favorite")
        Spacer()
        Button {
            motion.toggle()
        } label: {
            // The bars show over an open panel only for VoiceOver, so only VoiceOver hears the other name.
            Label(isInfoOpen ? "Hide info" : "Info", systemImage: isInfoOpen ? "info.circle.fill" : "info.circle")
                .contentTransition(symbolChange)
                .accentGlow(isInfoOpen)
        }
        .tint(infoTint)
        // A video has no panel.
        .disabled(asset?.mediaType != .image)
        .accessibilityHint("Shows how the photo was taken.")
        Spacer()
        Button {
            guard let asset else { return }
            // The editor's cover stops the note's timer, so a note still up would come back when the editor closes.
            note = nil
            editing = AssetTarget(asset: asset)
        } label: {
            Label("Edit", systemImage: "slider.horizontal.3")
        }
        .tint(.white)
        // The editor's own rule: a loop or bounce passes canPerform(.content) but can't be edited there.
        .disabled(!canEdit)
        Spacer()
        Button(role: .destructive) {
            delete(asset)
        } label: {
            Label("Delete", systemImage: "trash")
        }
        // White like the rest: the accent is kept for what is on.
        .tint(.white)
        .disabled(!(asset?.canPerform(.delete) ?? false))
        .accessibilityHint("Moves it to Recently Deleted in Photos.")
    }

    /// Keep, for a photo from an All lenses shot while another lens's photo of it is still in the library. At the top,
    /// beside the title that names the lens, so the five places along the bottom never move for it. Thin and white,
    /// like them.
    @ToolbarContentBuilder
    private func keepItem(others: [PHAsset]) -> some ToolbarContent {
        if !others.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    keep(others)
                } label: {
                    Label("Keep this lens", systemImage: "checkmark.circle")
                }
                .fontWeight(.light)
                .tint(.white)
                // Dimmed while iOS asks, and where Photos lets the app delete none of the others.
                .disabled(isDeleting || !others.contains { $0.canPerform(.delete) })
                // A phone with two back lenses always leaves one.
                .accessibilityHint(others.count == 1 ? "Moves the other lens's photo to Recently Deleted in Photos."
                                                     : "Moves the other lenses' photos to Recently Deleted in Photos.")
            }
        }
    }

    // MARK: - Actions

    /// A tap on the photo lowers the panel when it is up, else shows or hides the bars. Either way the bars are the
    /// person's now, so zooming out no longer brings them back by itself.
    private func tapped() {
        if motion.isOpen {
            motion.close()
        } else {
            chromeVisible.toggle()
            chromeTouches &+= 1
        }
        hiddenByZoom = false
    }

    /// Lowering the panel brings the bars back, so Delete or Edit is a tap away even when they had stepped aside
    /// before it rose, and starts their wait again.
    private func panelMoved(isOpen: Bool) {
        guard !isOpen else { return }
        chromeVisible = true
        chromeTouches &+= 1
    }

    /// Zooming in clears the bars at once, so the photo has the whole screen, and zooming back out brings them back.
    /// VoiceOver keeps them.
    private func zoomChanged(_ zoomed: Bool) {
        if zoomed {
            guard chromeVisible, !voiceOver else { return }
            chromeVisible = false
            hiddenByZoom = true
        } else if hiddenByZoom {
            hiddenByZoom = false
            chromeVisible = true
        }
    }

    /// Which way a drag on this page moves the panel: up to raise it, down to lower it. None for a video, a zoomed
    /// photo, which pans, or with VoiceOver, which has the Info button and the escape gesture.
    private func infoSwipe(for asset: PHAsset) -> InfoSwipeDirection? {
        guard asset.mediaType == .image, !isZoomed, !voiceOver else { return nil }
        return motion.isOpen ? .down : .up
    }

    /// The pages are all one size, so the first measure is every page's, and only a change needs another preheat.
    private func pageMeasured(_ size: CGSize) {
        guard size != pageSize, size.width > 0, size.height > 0 else { return }
        pageSize = size
        preheat(around: currentID)
    }

    /// Asks the cache for the stills either side of the page on screen, at the size and with the options their own
    /// pages ask with, so a swipe usually lands sharp, and lets go of the pair asked for before. Only what PhotoPage
    /// shows: a Live Photo or a video asks PhotoKit for something else. nil lets go of them all.
    private func preheat(around id: String?) {
        guard pageSize.width > 0, pageSize.height > 0 else { return }
        var next: [PHAsset] = []
        if let id, let assets = library.assets, let index = assets.index(of: id) {
            for position in [index - 1, index + 1] where assets.indices.contains(position) {
                let neighbour = assets[position]
                if neighbour.mediaType == .image, neighbour.playbackStyle != .livePhoto { next.append(neighbour) }
            }
        }
        let manager = library.imageManager
        let options = AssetRequests.imageOptions()
        let pixelSize = AssetRequests.pagePixelSize(points: pageSize, scale: displayScale)
        if !preheated.assets.isEmpty {
            manager.stopCachingImages(for: preheated.assets, targetSize: preheated.pixelSize, contentMode: .aspectFit,
                                      options: options)
        }
        if !next.isEmpty {
            manager.startCachingImages(for: next, targetSize: pixelSize, contentMode: .aspectFit, options: options)
        }
        preheated = Preheat(assets: next, pixelSize: pixelSize)
    }

    /// Width over height, for the photo's place above the panel. nil for a video or a photo of no known size.
    private static func aspect(of asset: PHAsset) -> Double? {
        guard asset.mediaType == .image, asset.pixelWidth > 0, asset.pixelHeight > 0 else { return nil }
        return Double(asset.pixelWidth) / Double(asset.pixelHeight)
    }

    private func share(_ asset: PHAsset?) {
        guard let asset, !isPreparingShare else { return }
        isPreparingShare = true
        let manager = library.imageManager
        Task {
            defer { isPreparingShare = false }
            do {
                shareURLs = [try await AssetRequests.exportCopy(of: asset, into: GalleryFiles.newShareFolder(),
                                                                 manager: manager)]
            } catch {
                failure = asset.mediaType == .video ? "This video couldn't be shared." : "This photo couldn't be shared."
            }
        }
    }

    private func toggleFavorite(_ asset: PHAsset?) {
        guard let asset else { return }
        let id = asset.localIdentifier
        let isOn = !(favorites[id] ?? asset.isFavorite)
        // Inside an animation, so the heart's replace transition plays and its colour fades with it.
        withAnimation(Theme.Motion.roll) {
            favorites[id] = isOn
        }
        GalleryHaptics.favorite()
        Task {
            do {
                try await library.setFavorite(asset, isOn)
            } catch {
                withAnimation(Theme.Motion.roll) {
                    favorites[id] = nil
                }
                failure = "The favorite couldn't be changed."
            }
        }
    }

    private func delete(_ asset: PHAsset?) {
        guard let asset else { return }
        isDeleting = true
        Task {
            defer { isDeleting = false }
            do {
                // iOS asks first. The page leaves once the library has caught up (keepCurrentPage).
                try await library.delete(asset)
            } catch {
                if !CaptureLibrary.isCancellation(error) { failure = "This couldn't be deleted." }
            }
        }
    }

    /// All lenses: the other lenses' photos of this one's shot that Keep would delete. The library's own list, less the
    /// ones Keep has just sent to Recently Deleted.
    private func keepCandidates(for asset: PHAsset?) -> [PHAsset] {
        guard let asset else { return [] }
        return library.otherLensPhotos(of: asset.localIdentifier).filter { !keptAway.contains($0.localIdentifier) }
    }

    /// Keep: the other lenses' photos of this one's shot go to Recently Deleted, under one confirmation from iOS. The
    /// pager stays on this page as theirs leave, as it does for any page that stays (keepCurrentPage).
    private func keep(_ others: [PHAsset]) {
        let doomed = others.filter { $0.canPerform(.delete) }
        guard !doomed.isEmpty, !isDeleting else { return }
        isDeleting = true
        Task {
            defer { isDeleting = false }
            do {
                try await library.delete(doomed)
                // The library may not have fetched again yet, and lists them until it has (settleKeep).
                let listed = doomed.map(\.localIdentifier).filter { library.assets?.index(of: $0) != nil }
                keptAway.formUnion(listed)
            } catch {
                if !CaptureLibrary.isCancellation(error) {
                    failure = doomed.count == 1 ? "The other photo couldn't be deleted."
                                                : "The other photos couldn't be deleted."
                }
            }
        }
    }

    /// Save as copy: the viewer moves to the copy once the library lists it, and the note shows once the editor has
    /// gone. recordCopy has started a fetch already, which may be done by now, so the library is checked at once.
    private func copySaved(_ id: String) {
        pendingCopyID = id
        notesCopy = true
        landOnCopy()
    }

    /// Moves to the copy Save as copy made, as soon as the library lists it: when it is saved, and at each change of
    /// the assets after that.
    private func landOnCopy() {
        guard let id = pendingCopyID, library.assets?.index(of: id) != nil else { return }
        pendingCopyID = nil
        withAnimation(Theme.Motion.fade) {
            currentID = id
        }
    }

    /// The editor has gone. After Save as copy the note says so for a moment. VoiceOver hears it too, as the note
    /// fades before VoiceOver could reach it.
    private func editorClosed() {
        guard notesCopy else { return }
        notesCopy = false
        let message = "Saved as a copy"
        // No symbol, so the accent dot leads it, as it does the camera's own words.
        note = Toast(message: message, symbol: nil)
        AccessibilityNotification.Announcement(message).post()
    }

    /// The page on screen went away (deleted here or in Photos, or no longer shared): its neighbour takes over,
    /// and the grid comes back when nothing is left.
    private func keepCurrentPage() {
        guard let assets = library.assets else { return }
        // A favorite the library now reports needs no stand-in, and a stale one would hide a change made in Photos.
        let unconfirmed = favorites.filter { id, isOn in assets.asset(id: id).map { $0.isFavorite != isOn } ?? false }
        if unconfirmed.count != favorites.count { favorites = unconfirmed }
        if let currentID, let index = assets.index(of: currentID) {
            lastIndex = index
            return
        }
        guard !assets.isEmpty else {
            dismiss()
            return
        }
        currentID = assets.identifiers[min(max(lastIndex, 0), assets.count - 1)]
    }

    /// The library no longer lists what Keep sent away, so there is nothing left to hold back. A photo brought back
    /// from Recently Deleted later counts again.
    private func settleKeep() {
        guard !keptAway.isEmpty, let assets = library.assets else { return }
        let listed = keptAway.filter { assets.index(of: $0) != nil }
        if listed.count != keptAway.count { keptAway = listed }
    }
}

/// The date over the picture, and under it where the picture sits in the gallery, "12 / 214", then the lens of a photo
/// from an All lenses shot, "4×", and LIVE or LIVE OFF for a Live Photo, in the app's own small capitals rather than
/// Apple's badge over the picture. How it was shot is in the info panel.
private struct ViewerTitle: View {
    let date: Date?
    /// Zero-based; nil while the page is unknown.
    let position: Int?
    let total: Int
    /// LivePhotoBadge's rule: true for a Live Photo that plays as one, false with Live off, nil for anything else.
    let live: Bool?
    /// All lenses: the lens that took the photo, as its button names it; nil for any other photo.
    let lens: String?

    var body: some View {
        // A lone photo has no count, but a Live one still says so, and an All lenses one its lens.
        let count = total > 1 ? position : nil
        VStack(spacing: 1) {
            Text(GalleryText.dateLine(date))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if count != nil || live != nil || lens != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let count {
                        Text("\(count + 1) / \(total)")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            // The count rolls from photo to photo, as the camera's dials roll their values.
                            .contentTransition(.numericText(value: Double(count)))
                            .tracking(0.6)
                            .accessibilityLabel("\(count + 1) of \(total)")
                    }
                    if let lens {
                        // In the lens buttons' figures, which roll from lens to lens as the count does.
                        Text(lens)
                            .font(InfoPanelStyle.label.monospacedDigit())
                            .contentTransition(.numericText())
                            .tracking(0.6)
                            .accessibilityLabel(GalleryText.spokenLens(lens))
                    }
                    if let live {
                        Text(live ? "LIVE" : "LIVE OFF")
                            .font(InfoPanelStyle.label)
                            .tracking(InfoPanelStyle.labelTracking)
                            .accessibilityLabel(live ? "Live Photo" : "Live off")
                    }
                }
                .foregroundStyle(InfoPanelStyle.tertiary)
                .lineLimit(1)
                // The word comes and goes with the page, inside the count's roll, so the line settles in one move.
                .animation(Theme.Motion.roll, value: count)
                .animation(Theme.Motion.roll, value: live)
                .animation(Theme.Motion.roll, value: lens)
            }
        }
        // Two lines have to fit the bar's height.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .combine)
    }
}

/// The gallery's own touch: a soft tap for a favorite, softer than the camera's controls, as a heart is not a
/// setting. It keeps to the camera's haptics switch, its strength and its quiet during a stack.
@MainActor
enum GalleryHaptics {
    private static let soft = UIImpactFeedbackGenerator(style: .soft)

    static func favorite() {
        guard Haptics.isEnabled, !Haptics.isSuppressed else { return }
        switch Haptics.strength {
        case .light: soft.impactOccurred(intensity: 0.5)
        case .normal: soft.impactOccurred(intensity: 0.8)
        case .strong: soft.impactOccurred(intensity: 1)
        }
    }
}

/// What the wait before the bars hide starts over on: the bars coming back, another page, a touch on them, or
/// something that holds them up.
private struct ChromeIdle: Hashable {
    let visible: Bool
    let page: String?
    let touches: Int
    let held: Bool
}

private struct AssetTarget: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}

/// The neighbours the viewer asked the cache for, and the size it asked at, which letting go of them repeats.
private struct Preheat {
    var assets: [PHAsset] = []
    var pixelSize: CGSize = .zero
}

extension View {
    /// The zoom from a thumbnail or grid cell into what it opens, and back. Reduce Motion, in the app or in iOS,
    /// keeps the plain slide.
    @MainActor
    @ViewBuilder
    func galleryZoomTransition(sourceID: some Hashable, in namespace: Namespace.ID) -> some View {
        if AppearanceStore.shared.reduceMotion {
            self
        } else {
            navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        }
    }
}

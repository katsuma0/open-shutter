import SwiftUI
import UIKit
import Photos
import PhotosUI
import CameraCore

/// The app's photos and videos, three to a row as in Photos: the oldest at the top and the newest at the bottom,
/// where it opens, under the thumb. While it scrolls, the month of the row at the top goes up to the title. It
/// follows the appearance setting; the viewer it opens stays black.
struct GalleryGrid: View {
    let library: CaptureLibrary
    let zoomSpace: Namespace.ID
    /// The asset to keep in view, so the zoom back from the viewer lands on its cell. Only read here: the grid moves
    /// the least it can to show that cell, and never writes a position back.
    @Binding var scrollID: String?
    /// The first day of the month of the row at the top of the screen, for the title while the grid scrolls; nil
    /// hides it.
    @Binding var month: Date?
    /// Counts taps on the title. Each one takes the grid back to the newest photo, where it opens.
    let newestTaps: Int
    /// While on, a tap ticks a cell instead of opening it.
    let isSelecting: Bool
    @Binding var selection: Set<String>
    let onOpen: (String) -> Void
    let onChangeShared: () -> Void
    /// Share, Favorite or Delete from a cell's touch-and-hold menu.
    let onAction: (GridAction, PHAsset) -> Void

    @State private var width: CGFloat = 0
    @State private var height: CGFloat = 0
    /// True until the first screen has faded in. Cells made after that, by a scroll, arrive as they are.
    @State private var isIntroducing = !AppearanceStore.shared.reduceMotion
    /// Flipped a frame after the photos arrive, once the grid knows its size and so which rows are on screen.
    @State private var hasStartedIntro = false
    /// The grid moves under a finger, glides on after one, or glides back to the newest photo. The month shows
    /// meanwhile, and a moment after.
    @State private var isScrolling = false
    @Environment(\.displayScale) private var displayScale

    private static let spacing: CGFloat = 2
    private static let columnCount = 3
    /// How long the month stays up once the grid has stopped.
    private static let monthLinger = Duration.seconds(1)

    var body: some View {
        let assets = library.assets
        let columns = Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: Self.columnCount)
        let cellPoints = max(0, (width - Self.spacing * CGFloat(Self.columnCount - 1)) / CGFloat(Self.columnCount))
        let pixelSide = (cellPoints * displayScale).rounded(.up)
        // The rows the grid opens on, counted from the bottom, where the newest photos are.
        let introRows = cellPoints > 0 ? Int((height / (cellPoints + Self.spacing)).rounded(.up)) + 1 : 0
        // A row and the gap under it, which turns how far the grid has scrolled into the row at the top.
        let rowPitch = cellPoints > 0 ? cellPoints + Self.spacing : 0
        let count = assets.map { PhotoFacts.libraryCount(photos: $0.photoCount, videos: $0.videoCount) } ?? ""
        let total = assets.map { Double($0.photoCount + $0.videoCount) } ?? 0
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    if let assets {
                        let identifiers = assets.identifiers
                        LazyVGrid(columns: columns, spacing: Self.spacing) {
                            ForEach(identifiers, id: \.self) { id in
                                GridCell(library: library, asset: assets.asset(id: id), id: id, pixelSide: pixelSide,
                                         zoomSpace: zoomSpace, isSelecting: isSelecting,
                                         isSelected: isSelecting && selection.contains(id),
                                         isRevealed: !isIntroducing || hasStartedIntro,
                                         revealDelay: introDelay(for: id, in: assets, rows: introRows)) {
                                    onOpen(id)
                                } onToggle: {
                                    toggle(id)
                                } onAction: { action, asset in
                                    onAction(action, asset)
                                }
                                // A deleted photo shrinks away and its neighbours close the gap, instead of the grid
                                // jumping a cell.
                                .transition(.scale(scale: 0.85).combined(with: .opacity))
                            }
                        }
                        .animation(Theme.Motion.fade, value: identifiers.count)
                    }
                    if !count.isEmpty {
                        Text(count)
                            .font(.caption.weight(.medium).monospacedDigit())
                            .tracking(GridStyle.tracking)
                            .textCase(.uppercase)
                            .foregroundStyle(.secondary)
                            // Rolls down to the new count after a delete and up as photos arrive, as the viewer's
                            // count does.
                            .contentTransition(.numericText(value: total))
                            .animation(Theme.Motion.roll, value: count)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 22)
                    }
                    // Under the newest row, beside the count, where the grid opens, rather than over the oldest
                    // photo. The grid starts the content, so its rows start at zero.
                    if library.access == .limited {
                        LimitedAccessBanner(missingCount: library.missingCount, onChange: onChangeShared)
                            .padding(.horizontal, 16)
                            .padding(.top, count.isEmpty ? 10 : 0)
                            .padding(.bottom, 16)
                    }
                    // The end of the content: where the grid opens, and where a tap on the title takes it back to.
                    Color.clear
                        .frame(height: 0)
                        .id(GridEnd.newest)
                }
            }
            // Opened at the bottom, and kept there as the grid grows or turns. Not the one-argument form: it would
            // also pin a short grid of a few photos to the bottom of the screen.
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            // Runs only when another row reaches the top, not at every point of a scroll.
            .onScrollGeometryChange(for: Int.self) { geometry in
                Self.topRow(of: geometry, pitch: rowPitch)
            } action: { _, row in
                topRowChanged(row)
            }
            .onScrollPhaseChange { _, phase, context in
                phaseChanged(phase, geometry: context.geometry, pitch: rowPitch)
            }
            .task(id: isScrolling) {
                guard !isScrolling else { return }
                try? await Task.sleep(for: Self.monthLinger)
                guard !Task.isCancelled, month != nil else { return }
                month = nil
            }
            .onChange(of: scrollID) { _, id in
                // The least move that shows the cell, and none while it is on screen, so the grid stays where it was
                // left rather than centring each photo the viewer shows.
                guard let id else { return }
                proxy.scrollTo(id, anchor: nil)
            }
            .onChange(of: newestTaps) {
                withAnimation(Theme.Motion.fade) {
                    proxy.scrollTo(GridEnd.newest, anchor: .bottom)
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            width = size.width
            height = size.height
        }
        .task(id: library.assets == nil) {
            // Long enough for the last delayed row to start; after that a cell scrolled in is simply there.
            guard isIntroducing, library.assets != nil else { return }
            try? await Task.sleep(for: .milliseconds(30))
            hasStartedIntro = true
            try? await Task.sleep(for: .milliseconds(600))
            isIntroducing = false
        }
        .onDisappear {
            // A month left up under a photo or the access page would be stale by the time the grid is back.
            isScrolling = false
            month = nil
        }
        .overlay {
            if let assets {
                if assets.isEmpty, library.access == .limited, library.missingCount > 0 {
                    // Under the banner that says some aren't shared, "No photos yet" would say none were taken.
                    GridEmptyState(symbol: "photo.badge.plus", text: "Tap Change to share the photos you took here.")
                } else if assets.isEmpty {
                    GridEmptyState(symbol: "camera.aperture", text: "Photos you take with Open Shutter show up here.")
                }
            } else {
                ProgressView()
            }
        }
        .background(Color(uiColor: .systemBackground))
    }

    /// How long the cell for `id` waits before fading in: nil once the intro is over and for cells above the first
    /// screen, a beat per row up from the bottom for the rest. Its place is looked up only while the intro runs, so
    /// a tap in Select mode costs no walk over the whole list.
    private func introDelay(for id: String, in assets: AssetList, rows: Int) -> Double? {
        guard isIntroducing, rows > 0, let index = assets.index(of: id) else { return nil }
        let rowFromBottom = (assets.count - 1 - index) / Self.columnCount
        guard rowFromBottom < rows else { return nil }
        return Double(rowFromBottom) * 0.035
    }

    private func toggle(_ id: String) {
        // The tick fills and the wash fades in at the speed of a press, which follows Reduce Motion.
        withAnimation(Theme.Motion.press) {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
        }
    }

    // MARK: - The month while it scrolls

    /// The row under the top bar: how far the grid has scrolled past its top, in rows. The grid starts the content,
    /// so its first row is row 0. Rows the grid doesn't have yet are left to monthStart to clamp.
    nonisolated private static func topRow(of geometry: ScrollGeometry, pitch: CGFloat) -> Int {
        let offset = geometry.contentOffset.y + geometry.contentInsets.top
        guard pitch > 0, offset.isFinite, offset > 0 else { return 0 }
        return Int(offset / pitch)
    }

    /// The month comes up as soon as the grid starts to move, if it is long enough to scroll at all, and goes a
    /// moment after it stops (the task keyed on isScrolling).
    private func phaseChanged(_ phase: ScrollPhase, geometry: ScrollGeometry, pitch: CGFloat) {
        // A finger that rests on the grid without moving it (tracking) is no scroll, so a tap on a cell, to open it
        // or tick it, never flashes the month.
        let scrolling = phase.isScrolling && phase != .tracking
        if isScrolling != scrolling { isScrolling = scrolling }
        guard scrolling else { return }
        let insets = geometry.contentInsets
        let scrolls = geometry.contentSize.height + insets.top + insets.bottom > geometry.containerSize.height
        let shown = scrolls ? monthStart(ofRow: Self.topRow(of: geometry, pitch: pitch)) : nil
        if month != shown { month = shown }
    }

    /// While the month is up, it follows the row at the top of the screen.
    private func topRowChanged(_ row: Int) {
        guard month != nil, let shown = monthStart(ofRow: row), month != shown else { return }
        month = shown
    }

    /// The first day of the month of the photo that starts `row`: one value a month, which the title names and rolls
    /// by, down to an older month and up to a newer one.
    private func monthStart(ofRow row: Int) -> Date? {
        guard let assets = library.assets, !assets.isEmpty else { return nil }
        let index = min(max(row, 0) * Self.columnCount, assets.count - 1)
        return assets[index].creationDate.flatMap { Calendar.current.dateInterval(of: .month, for: $0)?.start }
    }
}

/// The end of the grid's content, under the count and the note: where the grid opens, and where a tap on the title
/// takes it back to. A type of its own, so it can never match an asset's identifier.
private enum GridEnd: Hashable {
    case newest
}

/// One square of the grid: the picture, filled and cropped, with what Photos marks on it.
private struct GridCell: View {
    let library: CaptureLibrary
    let asset: PHAsset?
    let id: String
    /// 0 until the grid knows its width; nothing is asked for before then.
    let pixelSide: CGFloat
    let zoomSpace: Namespace.ID
    let isSelecting: Bool
    let isSelected: Bool
    /// False only in the moment before the grid's first screen fades in.
    let isRevealed: Bool
    /// How long this cell waits in that fade; nil for a cell off the first screen, which just appears.
    let revealDelay: Double?
    let onOpen: () -> Void
    let onToggle: () -> Void
    let onAction: (GridAction, PHAsset) -> Void

    @State private var image: UIImage?
    /// The duration over a video, in the system's small text, capped so it never covers the picture.
    @ScaledMetric(relativeTo: .caption2) private var durationSize: CGFloat = 11

    var body: some View {
        let entry = library.entry(for: id)
        // In Select mode a tap only ticks: no viewer, no zoom.
        Button(action: isSelecting ? onToggle : onOpen) {
            let shape = RoundedRectangle(cornerRadius: GridStyle.cornerRadius, style: .continuous)
            Color(uiColor: .secondarySystemFill)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .transition(.opacity)
                    }
                }
                .clipShape(shape)
                .overlay {
                    // The picked ones take a light wash of the accent, which reads at a glance down a long grid
                    // without a frame round each; the rest step back a little.
                    if isSelected {
                        shape.fill(Theme.accent.opacity(0.24))
                    } else if isSelecting {
                        shape.fill(Color.black.opacity(0.22))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    // The tick takes the duration's corner while selecting.
                    if isSelecting {
                        SelectionMark(isSelected: isSelected)
                            .padding(6)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    } else if let asset, asset.mediaType == .video {
                        Text(Formatting.clock(asset.duration))
                            .font(.system(size: min(durationSize, 15), weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.white)
                            .shadow(color: .black.opacity(0.6), radius: 2)
                            .padding(5)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if asset?.isFavorite ?? false {
                        Image(systemName: "heart.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .shadow(color: .black.opacity(0.6), radius: 2)
                            .padding(5)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let tag = CellTag(kind: entry?.kind, asset: asset) {
                        tag.padding(4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(GridCellButtonStyle())
        .opacity(isRevealed ? 1 : 0)
        .animation(revealDelay.flatMap { Theme.Motion.reveal(delay: $0) }, value: isRevealed)
        .modifier(CellMenu(asset: asset, isSelecting: isSelecting, manager: library.imageManager, onAction: onAction))
        .matchedTransitionSource(id: id, in: zoomSpace)
        .accessibilityLabel(asset.map {
            GalleryText.spokenDescription(of: $0, detail: GalleryText.detailTitle(entry?.kind))
        } ?? "Photo")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .task(id: CellRequest(asset: asset, pixelSide: pixelSide)) {
            await load()
        }
    }

    private func load() async {
        guard let asset, pixelSide > 0 else { return }
        for await update in AssetRequests.thumbnail(for: asset, pixelSide: pixelSide, manager: library.imageManager) {
            // The quick soft frame stands in only while the cell is empty: a favourite asks again, and the sharp
            // picture stays until the new one is as sharp.
            if case .value(let picture, let isFinal) = update, isFinal || image == nil {
                image = picture
            }
        }
    }
}

/// The grid's own measures, kept here so the camera's tokens stay the camera's.
private enum GridStyle {
    static let cornerRadius = Theme.Radius.cell
    /// The dial header's spaced capitals.
    static let tracking: CGFloat = 1.2
}

/// The small mark at a cell's top corner: how the app took it, or that the editor made it as a copy, from the row it
/// stored; else Live from the asset PhotoKit already fetched. One mark a cell, the rarest first, so a corner never
/// fills up.
private struct CellTag: View {
    private enum Mark {
        case symbol(String, weight: Font.Weight)
        case text(String)
    }

    private let mark: Mark
    @ScaledMetric(relativeTo: .caption2) private var symbolSize: CGFloat = 9
    @ScaledMetric(relativeTo: .caption2) private var textSize: CGFloat = 8.5

    init?(kind: CapturedAssetKind?, asset: PHAsset?) {
        switch kind {
        case .stack: mark = .symbol("moon", weight: .semibold)
        case .raw: mark = .text("RAW")
        case .bracket: mark = .symbol("square.stack.3d.up", weight: .semibold)
        // Thin, as the viewer draws Edit, so a copy isn't taken for the original beside it. A Live Photo's copy is
        // a still, so it never needs LIVE.
        case .edit: mark = .symbol("slider.horizontal.3", weight: .light)
        case .photo, .video, nil:
            guard asset?.playbackStyle == .livePhoto else { return nil }
            mark = .text("LIVE")
        }
    }

    var body: some View {
        Group {
            switch mark {
            case .symbol(let name, let weight):
                Image(systemName: name)
                    .font(.system(size: min(symbolSize, 13), weight: weight))
            case .text(let text):
                Text(text)
                    .font(.system(size: min(textSize, 12), weight: .bold))
                    .tracking(0.6)
            }
        }
        .foregroundStyle(Color.white)
        .frame(minWidth: 10, minHeight: 10)
        .padding(.horizontal, 4)
        .padding(.vertical, 2.5)
        // A dark backing, so the mark reads over a bright sky.
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: Theme.Radius.cell, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// What the grid shows with nothing in it: a thin glyph and one plain sentence.
private struct GridEmptyState: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The round tick at a cell's corner in Select mode: an empty ring, or filled with a check once picked.
private struct SelectionMark: View {
    let isSelected: Bool

    var body: some View {
        ZStack {
            if isSelected {
                Circle()
                    .fill(Theme.accent)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                Circle()
                    .strokeBorder(Color.white, lineWidth: 1.5)
            } else {
                Circle()
                    .fill(Color.black.opacity(0.18))
                Circle()
                    .strokeBorder(Color.white, lineWidth: 1.5)
            }
        }
        .frame(width: 22, height: 22)
        .shadow(color: .black.opacity(0.35), radius: 2)
        .accessibilityHidden(true)
    }
}

/// What a cell's touch-and-hold menu can do to its asset.
enum GridAction {
    case share, favorite, delete
}

/// Touch and hold on a cell: a larger look at it, playing if it is a Live Photo, with Share, Favorite and Delete.
/// Empty in Select mode, where a hold would fight the ticks. It stays on the cell even then: taking it off would
/// swap every cell for a copy without it, and the grid would flicker each time Select starts or ends.
private struct CellMenu: ViewModifier {
    let asset: PHAsset?
    let isSelecting: Bool
    let manager: PHImageManager
    let onAction: (GridAction, PHAsset) -> Void

    func body(content: Content) -> some View {
        content.contextMenu {
            if let asset, !isSelecting {
                Button {
                    onAction(.share, asset)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                if asset.canPerform(.properties) {
                    Button {
                        onAction(.favorite, asset)
                    } label: {
                        Label(asset.isFavorite ? "Unfavorite" : "Favorite",
                              systemImage: asset.isFavorite ? "heart.slash" : "heart")
                    }
                }
                if asset.canPerform(.delete) {
                    Divider()
                    Button(role: .destructive) {
                        onAction(.delete, asset)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        } preview: {
            if let asset, !isSelecting {
                CellPreview(asset: asset, manager: manager)
            }
        }
    }
}

/// The look a held cell lifts into: the whole picture, uncropped, at a size the menu leaves room for.
private struct CellPreview: View {
    let asset: PHAsset
    let manager: PHImageManager
    @State private var image: UIImage?
    @State private var livePhoto: PHLivePhoto?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let size = Self.size(for: asset)
        ZStack {
            Color(uiColor: .secondarySystemFill)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            if let livePhoto {
                PreviewLivePhoto(livePhoto: livePhoto)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task {
            await load(pixelSize: CGSize(width: size.width * displayScale, height: size.height * displayScale))
        }
    }

    /// Up to 320 by 420 points, in the asset's own shape.
    private static func size(for asset: PHAsset) -> CGSize {
        let maxSize = CGSize(width: 320, height: 420)
        guard asset.pixelWidth > 0, asset.pixelHeight > 0 else { return CGSize(width: 320, height: 320) }
        let aspect = CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight)
        let width = min(maxSize.width, maxSize.height * aspect)
        return CGSize(width: width.rounded(), height: (width / aspect).rounded())
    }

    private func load(pixelSize: CGSize) async {
        for await update in AssetRequests.fullImage(for: asset, pixelSize: pixelSize, manager: manager) {
            if case .value(let picture, _) = update { image = picture }
        }
        // The movie is only fetched once the still is up, and not at all where motion is reduced, so a quick hold
        // costs no more than the still.
        guard asset.playbackStyle == .livePhoto, !AppearanceStore.shared.reduceMotion, !Task.isCancelled else {
            return
        }
        for await update in AssetRequests.livePhoto(for: asset, pixelSize: pixelSize, manager: manager) {
            if case .value(let picture, true) = update {
                withAnimation(Theme.fade) { livePhoto = picture }
            }
        }
    }
}

/// A Live Photo that plays once, silently, as soon as it is shown.
private struct PreviewLivePhoto: UIViewRepresentable {
    let livePhoto: PHLivePhoto

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.isMuted = true
        view.livePhoto = livePhoto
        view.startPlayback(with: .full)
        return view
    }

    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        if view.livePhoto !== livePhoto {
            view.livePhoto = livePhoto
            view.startPlayback(with: .full)
        }
    }
}

/// A cell asks again when its asset changes (an edit in Photos) or the grid's width does.
private struct CellRequest: Hashable {
    let version: AssetVersion?
    let pixelSide: Int

    init(asset: PHAsset?, pixelSide: CGFloat) {
        version = asset.map(AssetVersion.init)
        self.pixelSide = pixelSide.isFinite ? Int(min(max(pixelSide, 0), 4_096)) : 0
    }
}

private struct GridCellButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

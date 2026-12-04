import SwiftUI
import UIKit
import Photos
import PhotosUI
import CameraCore

/// The app's photos and videos, three to a row as in Photos: the oldest at the top and the newest at the bottom,
/// where it opens, under the thumb. It follows the appearance setting; the viewer it opens stays black.
struct GalleryGrid: View {
    let library: CaptureLibrary
    let zoomSpace: Namespace.ID
    /// The asset to keep in view, so the zoom back from the viewer lands on its cell.
    @Binding var scrollID: String?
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
    @Environment(\.displayScale) private var displayScale

    private static let spacing: CGFloat = 2
    private static let columnCount = 3

    var body: some View {
        let assets = library.assets
        let columns = Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: Self.columnCount)
        let cellPoints = max(0, (width - Self.spacing * CGFloat(Self.columnCount - 1)) / CGFloat(Self.columnCount))
        let pixelSide = (cellPoints * displayScale).rounded(.up)
        // The rows the grid opens on, counted from the bottom, where the newest photos are.
        let introRows = cellPoints > 0 ? Int((height / (cellPoints + Self.spacing)).rounded(.up)) + 1 : 0
        ScrollView {
            VStack(spacing: 0) {
                if library.access == .limited {
                    LimitedAccessBanner(missingCount: library.missingCount, onChange: onChangeShared)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
                if let assets {
                    let identifiers = assets.identifiers
                    LazyVGrid(columns: columns, spacing: Self.spacing) {
                        ForEach(Array(identifiers.enumerated()), id: \.element) { index, id in
                            GridCell(library: library, asset: assets.asset(id: id), id: id, pixelSide: pixelSide,
                                     zoomSpace: zoomSpace, isSelecting: isSelecting,
                                     isSelected: isSelecting && selection.contains(id),
                                     isRevealed: !isIntroducing || hasStartedIntro,
                                     revealDelay: introDelay(index: index, count: identifiers.count, rows: introRows)) {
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
                    .scrollTargetLayout()
                    let count = PhotoFacts.libraryCount(photos: assets.photoCount, videos: assets.videoCount)
                    if !count.isEmpty {
                        Text(count)
                            .font(.caption.weight(.medium).monospacedDigit())
                            .tracking(GridStyle.tracking)
                            .textCase(.uppercase)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 22)
                    }
                }
            }
        }
        // Opened at the bottom, and kept there as the grid grows or turns. Not the one-argument form: it would also
        // pin a short grid of a few photos to the bottom of the screen.
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollPosition(id: $scrollID, anchor: .center)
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

    /// How long the cell at `index` waits before fading in: nil once the intro is over and for cells above the
    /// first screen, a beat per row up from the bottom for the rest.
    private func introDelay(index: Int, count: Int, rows: Int) -> Double? {
        guard isIntroducing, rows > 0 else { return nil }
        let rowFromBottom = (count - 1 - index) / Self.columnCount
        guard rowFromBottom < rows else { return nil }
        return Double(rowFromBottom) * 0.035
    }

    private func toggle(_ id: String) {
        withAnimation(Theme.snappy) {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
        }
    }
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
        .modifier(CellMenu(asset: isSelecting ? nil : asset, manager: library.imageManager, onAction: onAction))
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

/// The small mark at a cell's top corner: how the app took it, from the row it stored, or Live from the asset
/// PhotoKit already fetched. One mark a cell, the rarest first, so a corner never fills up.
private struct CellTag: View {
    private enum Mark {
        case symbol(String)
        case text(String)
    }

    private let mark: Mark
    @ScaledMetric(relativeTo: .caption2) private var symbolSize: CGFloat = 9
    @ScaledMetric(relativeTo: .caption2) private var textSize: CGFloat = 8.5

    init?(kind: CapturedAssetKind?, asset: PHAsset?) {
        switch kind {
        case .stack: mark = .symbol("moon")
        case .raw: mark = .text("RAW")
        case .bracket: mark = .symbol("square.stack.3d.up")
        case .photo, .edit, .video, nil:
            guard asset?.playbackStyle == .livePhoto else { return nil }
            mark = .text("LIVE")
        }
    }

    var body: some View {
        Group {
            switch mark {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.system(size: min(symbolSize, 13), weight: .semibold))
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
/// Off in Select mode, where a hold would fight the ticks.
private struct CellMenu: ViewModifier {
    let asset: PHAsset?
    let manager: PHImageManager
    let onAction: (GridAction, PHAsset) -> Void

    func body(content: Content) -> some View {
        if let asset {
            content.contextMenu {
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
            } preview: {
                CellPreview(asset: asset, manager: manager)
            }
        } else {
            content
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

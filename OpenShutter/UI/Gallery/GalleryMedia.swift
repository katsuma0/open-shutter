import SwiftUI
import UIKit
import Photos
import PhotosUI
import AVKit
import CameraCore

/// One page of the viewer: a photo, a Live Photo or a video, fitted on black.
struct GalleryPage: View {
    let asset: PHAsset
    let manager: PHImageManager
    /// The page on screen. The others stop playing and drop their zoom.
    let isCurrent: Bool
    @Binding var isZoomed: Bool
    /// Off while the info panel is up, which has the room the zoom would take.
    var zoomEnabled = true
    /// Which way a vertical drag on the photo moves the info panel; nil when it doesn't.
    var infoSwipe: InfoSwipeDirection? = nil
    var onInfoDrag: (InfoDragPhase) -> Void = { _ in }
    let onTap: () -> Void

    var body: some View {
        Group {
            if asset.mediaType == .video {
                VideoPage(asset: asset, manager: manager, isCurrent: isCurrent)
            } else if asset.playbackStyle == .livePhoto {
                // Not the Live subtype: Loop, Bounce and Live off keep it but no longer play as Live Photos, so
                // they show as stills.
                LivePhotoPage(asset: asset, manager: manager, isCurrent: isCurrent, isZoomed: $isZoomed,
                              zoomEnabled: zoomEnabled, infoSwipe: infoSwipe, onInfoDrag: onInfoDrag, onTap: onTap)
            } else {
                PhotoPage(asset: asset, manager: manager, isCurrent: isCurrent, isZoomed: $isZoomed,
                          zoomEnabled: zoomEnabled, infoSwipe: infoSwipe, onInfoDrag: onInfoDrag, onTap: onTap)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// What a page asks PhotoKit for: the asset as it is now, at the size AssetRequests.pagePixelSize gives, which the
/// viewer also preheats the neighbours at.
private struct PageRequest: Hashable {
    let version: AssetVersion
    let width: Int
    let height: Int

    init(_ asset: PHAsset, size: CGSize, scale: CGFloat) {
        version = AssetVersion(asset)
        // Whole pixels from 1 to 16,384, so the conversion can't trap.
        let pixels = AssetRequests.pagePixelSize(points: size, scale: scale)
        width = Int(pixels.width)
        height = Int(pixels.height)
    }

    var pixelSize: CGSize { CGSize(width: width, height: height) }
}

// MARK: - Photo

private struct PhotoPage: View {
    let asset: PHAsset
    let manager: PHImageManager
    let isCurrent: Bool
    @Binding var isZoomed: Bool
    let zoomEnabled: Bool
    let infoSwipe: InfoSwipeDirection?
    let onInfoDrag: (InfoDragPhase) -> Void
    let onTap: () -> Void
    @State private var image: UIImage?
    /// The version of the asset `image` was drawn from.
    @State private var shownVersion: AssetVersion?
    @State private var progress: Double?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            let request = PageRequest(asset, size: proxy.size, scale: displayScale)
            ZoomableImage(image: image, version: shownVersion, isCurrent: isCurrent, isZoomed: $isZoomed,
                          zoomEnabled: zoomEnabled, infoSwipe: infoSwipe, onInfoDrag: onInfoDrag, onTap: onTap)
                .overlay {
                    DownloadRing(progress: progress)
                }
                .task(id: request) {
                    await load(request)
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GalleryText.kindTitle(of: asset))
        .accessibilityValue(GalleryText.dateLine(asset.creationDate))
        .accessibilityAddTraits(.isImage)
        .accessibilityAction {
            onTap()
        }
    }

    private func load(_ request: PageRequest) async {
        for await update in AssetRequests.fullImage(for: asset, pixelSize: request.pixelSize, manager: manager) {
            switch update {
            case .value(let picture, let isFinal):
                // The quick soft frame stands in only while nothing shows. A favourite or an edit asks again, as
                // PhotoKit dates either one as a change, and the sharp picture stays until the new one is as sharp.
                guard isFinal || image == nil else { continue }
                image = picture
                shownVersion = request.version
                if isFinal { progress = nil }
            case .progress(let fraction):
                progress = fraction
            }
        }
        progress = nil
    }
}

/// A photo that pinches to 4x and double taps to 2.5x, centred while smaller than the page.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage?
    /// The version of the asset `image` was drawn from.
    let version: AssetVersion?
    let isCurrent: Bool
    @Binding var isZoomed: Bool
    let zoomEnabled: Bool
    let infoSwipe: InfoSwipeDirection?
    let onInfoDrag: (InfoDragPhase) -> Void
    let onTap: () -> Void

    func makeUIView(context: Context) -> ZoomingImageView {
        ZoomingImageView(kind: .still)
    }

    func updateUIView(_ view: ZoomingImageView, context: Context) {
        view.connect(isZoomed: $isZoomed, infoSwipe: infoSwipe, onInfoDrag: onInfoDrag, onTap: onTap)
        view.setImage(image, version: version)
        view.isZoomEnabled = zoomEnabled
        if !isCurrent { view.resetZoom() }
    }
}

/// The scroll view behind a page's zoom, laid out like Apple's photo scroller: the picture fits the page at zoom 1
/// and stays centred while it is smaller than the page. It zooms one view, a still's image view or a Live Photo's own
/// view, so a Live Photo pinches, double taps and pans as a still does.
private final class ZoomingImageView: UIScrollView, UIScrollViewDelegate {
    /// What the page holds.
    enum Kind {
        case still, livePhoto
    }

    var onTap: (() -> Void)?
    var onZoomChange: ((Bool) -> Void)?
    /// Raises or lowers the info panel. Its own delegate: this view is already its pan's and pinch's, and
    /// overriding gestureRecognizerShouldBegin here would reach those too.
    let infoSwipe = InfoSwipeRecognizer()
    /// Which way the info panel may move from here, before the zoom has its say.
    var infoDirection: InfoSwipeDirection?
    /// Pinch and double tap. Turning it off drops the zoom once; doing that on every update would fight a pinch.
    var isZoomEnabled = true {
        didSet {
            guard isZoomEnabled != oldValue else { return }
            pinchGestureRecognizer?.isEnabled = isZoomEnabled
            doubleTap.isEnabled = isZoomEnabled
            if !isZoomEnabled { resetZoom() }
        }
    }
    /// A Live Photo's own view, which plays it; nil on a still's page.
    let livePhotoView: PHLivePhotoView?

    /// A still's view; nil on a Live Photo's page.
    private let imageView: UIImageView?
    /// The one of the two that the scroll view zooms.
    private let content: UIView
    private let doubleTap = UITapGestureRecognizer()
    /// The page size the picture was last fitted to.
    private var fittedBounds: CGSize = .zero
    /// Off while the zoom changes from code inside a view update, which mustn't write SwiftUI state.
    private var reportsZoom = true
    /// The version of the asset the picture on show was drawn from.
    private var shownVersion: AssetVersion?

    init(kind: Kind) {
        switch kind {
        case .still:
            let view = UIImageView()
            // An HDR picture shows as HDR when the decoded image carries it.
            view.preferredImageDynamicRange = .high
            imageView = view
            livePhotoView = nil
            content = view
        case .livePhoto:
            let view = PHLivePhotoView()
            imageView = nil
            livePhotoView = view
            content = view
        }
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 4
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        backgroundColor = .clear
        content.contentMode = .scaleAspectFit
        addSubview(content)

        doubleTap.addTarget(self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        // A tap shows or hides the bars once it can't be the start of a double tap. On a Live Photo, touch and hold
        // stays the view's own playback gesture.
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(singleTapped))
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(singleTap)
        // A zoomed photo pans instead.
        infoSwipe.allowed = { [weak self] in
            guard let self, !self.isZoomedIn else { return nil }
            return self.infoDirection
        }
        addGestureRecognizer(infoSwipe)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// What the page hands over on each update: the binding the zoom reports to, the info panel's direction and
    /// drag, and the tap.
    func connect(isZoomed: Binding<Bool>, infoSwipe direction: InfoSwipeDirection?,
                 onInfoDrag: @escaping (InfoDragPhase) -> Void, onTap: @escaping () -> Void) {
        self.onTap = onTap
        onZoomChange = { isZoomedNow in
            if isZoomed.wrappedValue != isZoomedNow { isZoomed.wrappedValue = isZoomedNow }
        }
        infoDirection = direction
        self.infoSwipe.onPhase = onInfoDrag
    }

    /// A still's picture, drawn from `version` of its asset.
    func setImage(_ image: UIImage?, version: AssetVersion?) {
        guard let imageView, imageView.image !== image else { return }
        show(size: image?.size, version: version) {
            imageView.image = image
        }
    }

    /// A Live Photo, drawn from `version` of its asset.
    func setLivePhoto(_ livePhoto: PHLivePhoto?, version: AssetVersion?) {
        guard let livePhotoView, livePhotoView.livePhoto !== livePhoto else { return }
        show(size: livePhoto?.size, version: version) {
            livePhotoView.livePhoto = livePhoto
        }
    }

    /// Puts a new picture in through `apply`. A new version of the asset in the same shape, a saved edit or a
    /// favourite, fades in over the old picture instead of cutting to it; with Reduce Motion it cuts. A sharper copy
    /// of the same version swaps in place. The zoom stays, and only a new shape, as after a crop, fits again.
    private func show(size: CGSize?, version: AssetVersion?, apply: @escaping () -> Void) {
        let oldSize = pictureSize
        let reshaped = !Self.sameShape(oldSize, size)
        let isNewVersion = oldSize != nil && version != shownVersion && version?.id == shownVersion?.id
        shownVersion = version
        if isNewVersion, !reshaped, !AppearanceStore.shared.reduceMotion {
            UIView.transition(with: content, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: apply, completion: nil)
        } else {
            apply()
        }
        if reshaped { fit() }
    }

    func resetZoom() {
        guard zoomScale > minimumZoomScale else { return }
        setZoom(minimumZoomScale)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != fittedBounds { fit() }
        centerContent()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        content
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
        let zoomed = isZoomedIn
        // Touch and hold plays a Live Photo at its own size. Zoomed in it is off, so a slow pan never starts it.
        if let playback = livePhotoView?.playbackGestureRecognizer, playback.isEnabled == zoomed {
            playback.isEnabled = !zoomed
        }
        if reportsZoom { onZoomChange?(zoomed) }
    }

    private var isZoomedIn: Bool {
        zoomScale > minimumZoomScale + 0.01
    }

    /// The picture's own size, for its shape; nil while there is none.
    private var pictureSize: CGSize? {
        if let imageView { return imageView.image?.size }
        return livePhotoView?.livePhoto?.size
    }

    private func fit() {
        fittedBounds = bounds.size
        setZoom(minimumZoomScale)
        let size = fittedSize()
        content.frame = CGRect(origin: .zero, size: size)
        contentSize = size
        centerContent()
    }

    /// Zooms from code without writing SwiftUI state on the spot; the new state follows once the update is over.
    private func setZoom(_ scale: CGFloat) {
        let wasZoomed = isZoomedIn
        reportsZoom = false
        zoomScale = scale
        reportsZoom = true
        let isZoomed = isZoomedIn
        if wasZoomed != isZoomed {
            DispatchQueue.main.async { [weak self] in
                self?.onZoomChange?(isZoomed)
            }
        }
    }

    private func fittedSize() -> CGSize {
        guard let size = pictureSize, size.width > 0, size.height > 0,
              bounds.width > 0, bounds.height > 0 else { return bounds.size }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private func centerContent() {
        var frame = content.frame
        frame.origin.x = frame.width < bounds.width ? (bounds.width - frame.width) / 2 : 0
        frame.origin.y = frame.height < bounds.height ? (bounds.height - frame.height) / 2 : 0
        if frame.origin != content.frame.origin { content.frame = frame }
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        if isZoomedIn {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let point = recognizer.location(in: content)
        let scale: CGFloat = 2.5
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                        width: size.width, height: size.height), animated: true)
    }

    @objc private func singleTapped() {
        onTap?()
    }

    private static func sameShape(_ a: CGSize?, _ b: CGSize?) -> Bool {
        guard let a, let b, a.height > 0, b.height > 0 else { return a == nil && b == nil }
        return abs(a.width / a.height - b.width / b.height) < 0.01
    }
}

// MARK: - Info swipe

/// Which way a drag on a photo moves the info panel: up raises it, down lowers it.
enum InfoSwipeDirection {
    case up, down
}

/// A drag on a photo as the info panel follows it. Translations and velocities are vertical, positive down.
enum InfoDragPhase {
    case changed(CGFloat)
    case ended(translation: CGFloat, velocity: CGFloat)
    case cancelled
}

/// A vertical drag that raises or lowers the info panel. It begins only for a mostly vertical drag in the allowed
/// direction, so a sideways drag still turns the page, a zoomed photo still pans, and a drag down on a photo with the
/// panel closed stays the way back to the grid.
final class InfoSwipeRecognizer: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    /// The direction a drag may take now; nil turns the recognizer off.
    var allowed: () -> InfoSwipeDirection? = { nil }
    var onPhase: (InfoDragPhase) -> Void = { _ in }

    init() {
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(moved))
        delegate = self
        maximumNumberOfTouches = 1
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let direction = allowed() else { return false }
        let speed = velocity(in: view)
        guard abs(speed.y) > abs(speed.x) * 1.2 else { return false }
        return direction == .up ? speed.y < 0 : speed.y > 0
    }

    @objc private func moved() {
        let travel = translation(in: view).y
        switch state {
        case .changed: onPhase(.changed(travel))
        case .ended: onPhase(.ended(translation: travel, velocity: velocity(in: view).y))
        case .cancelled, .failed: onPhase(.cancelled)
        default: break
        }
    }
}

// MARK: - Live Photo

/// A Live Photo zooms as a still does. Touch and hold plays it at its own size, through the view's own gesture, as in
/// Photos.
private struct LivePhotoPage: View {
    let asset: PHAsset
    let manager: PHImageManager
    let isCurrent: Bool
    @Binding var isZoomed: Bool
    let zoomEnabled: Bool
    let infoSwipe: InfoSwipeDirection?
    let onInfoDrag: (InfoDragPhase) -> Void
    let onTap: () -> Void
    @State private var livePhoto: PHLivePhoto?
    /// The version of the asset `livePhoto` was drawn from.
    @State private var shownVersion: AssetVersion?
    @State private var progress: Double?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            let request = PageRequest(asset, size: proxy.size, scale: displayScale)
            ZoomableLivePhoto(livePhoto: livePhoto, version: shownVersion, isCurrent: isCurrent,
                              isZoomed: $isZoomed, zoomEnabled: zoomEnabled, infoSwipe: infoSwipe,
                              onInfoDrag: onInfoDrag, onTap: onTap)
                .overlay {
                    DownloadRing(progress: progress)
                }
                .task(id: request) {
                    await load(request)
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GalleryText.kindTitle(of: asset))
        .accessibilityValue(GalleryText.dateLine(asset.creationDate))
        .accessibilityAddTraits(.isImage)
        .accessibilityAction {
            onTap()
        }
    }

    private func load(_ request: PageRequest) async {
        for await update in AssetRequests.livePhoto(for: asset, pixelSize: request.pixelSize, manager: manager) {
            switch update {
            case .value(let picture, let isFinal):
                // As on a still: the soft frame stands in only while nothing shows.
                guard isFinal || livePhoto == nil else { continue }
                livePhoto = picture
                shownVersion = request.version
                if isFinal { progress = nil }
            case .progress(let fraction):
                progress = fraction
            }
        }
        progress = nil
    }
}

/// A Live Photo in the zoom a still has: pinch to 4x, double tap to 2.5x, a pan while zoomed. The tap and the info
/// panel's drag sit on the scroll view, as on a still; touch and hold stays the Live Photo view's own playback
/// gesture, a long press neither of them starts.
private struct ZoomableLivePhoto: UIViewRepresentable {
    let livePhoto: PHLivePhoto?
    /// The version of the asset `livePhoto` was drawn from.
    let version: AssetVersion?
    let isCurrent: Bool
    @Binding var isZoomed: Bool
    let zoomEnabled: Bool
    let infoSwipe: InfoSwipeDirection?
    let onInfoDrag: (InfoDragPhase) -> Void
    let onTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> ZoomingImageView {
        ZoomingImageView(kind: .livePhoto)
    }

    func updateUIView(_ view: ZoomingImageView, context: Context) {
        view.connect(isZoomed: $isZoomed, infoSwipe: infoSwipe, onInfoDrag: onInfoDrag, onTap: onTap)
        view.setLivePhoto(livePhoto, version: version)
        view.isZoomEnabled = zoomEnabled
        let coordinator = context.coordinator
        if !isCurrent {
            view.resetZoom()
            view.livePhotoView?.stopPlayback()
            coordinator.hasHinted = false
        } else if !coordinator.hasHinted, livePhoto != nil {
            // A short stir once a Live Photo comes to rest on screen, as Photos does, so it reads as live without a
            // badge to explain it. Once per arrival: the sharper copy landing later must not play it again.
            coordinator.hasHinted = true
            if !AppearanceStore.shared.reduceMotion { view.livePhotoView?.startPlayback(with: .hint) }
        }
    }

    @MainActor
    final class Coordinator {
        /// The hint has played since this page became the current one.
        var hasHinted = false
    }
}

/// Photos' rule for its Live badge. The viewer's title follows it in its own words, LIVE or LIVE OFF, instead of
/// laying Apple's badge over the picture.
struct LivePhotoBadge {
    /// Live turned off: a Live Photo that shows as a still.
    let isOff: Bool

    /// nil where Photos shows no badge. A Live Photo that plays as one (the page's own test, GalleryPage) is Live.
    /// One with Live turned off shows as a still, yet stays a Live Photo to PhotoKit and the editor, so it is Live off
    /// rather than nothing. Loop and Bounce show as stills here and get neither, and so does a Long Exposure, which
    /// Photos names as an effect rather than as Live off.
    init?(for asset: PHAsset) {
        switch asset.playbackStyle {
        case .livePhoto:
            isOff = false
        case .image where asset.mediaSubtypes.contains(.photoLive):
            #if compiler(>=6.4)
            // Only the iOS 27 SDK tells a Long Exposure from Live off; builds with the iOS 26 SDK call it Live off.
            if asset.playbackVariation == .longExposure { return nil }
            #endif
            isOff = true
        default:
            return nil
        }
    }
}

// MARK: - Video

/// A video opens on its still frame, where the zoom from the grid lands, and the player fades in over it once it has
/// drawn its own first frame. An iCloud video shows its download on the ring photos use.
private struct VideoPage: View {
    let asset: PHAsset
    let manager: PHImageManager
    let isCurrent: Bool
    @State private var player: AVPlayer?
    /// The video's frame from PhotoKit, over the player until the player can draw its own.
    @State private var poster: UIImage?
    /// The player has drawn its first frame, or the item failed, so the poster has gone.
    @State private var isReady = false
    /// How far an iCloud video has come down, while PhotoKit says.
    @State private var progress: Double?
    @State private var failed = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            let request = PosterRequest(asset, size: proxy.size, scale: displayScale)
            ZStack {
                if let player {
                    PlayerView(player: player) {
                        guard !isReady else { return }
                        withAnimation(Theme.Motion.fade) { isReady = true }
                    }
                } else if failed {
                    Label("This video couldn't be loaded.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                if let poster, !isReady, !failed {
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // A tap goes through to the player's controls.
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
                if player == nil, poster == nil, progress == nil, !failed {
                    ProgressView()
                        .tint(.white)
                }
                DownloadRing(progress: progress)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: request) {
                await loadPoster(request)
            }
        }
        // Only a new video loads again: a favorite also changes the asset, and the video shouldn't restart.
        .task(id: asset.localIdentifier) {
            await load()
        }
        .onChange(of: isCurrent) { _, current in
            if !current { player?.pause() }
        }
        .onDisappear {
            player?.pause()
        }
    }

    /// The player, then the wait until its item can play or has failed. A ready item keeps the poster until the player
    /// has drawn its first frame (PlayerView), since an item can play before anything is on screen. A failed one never
    /// draws, so its poster goes now and the player shows what it has, as it did before there was a poster. A page
    /// that comes back before then waits again for the player it already has.
    private func load() async {
        if player == nil {
            guard let item = await requestItem() else {
                if !Task.isCancelled {
                    withAnimation(Theme.Motion.fade) { failed = true }
                }
                return
            }
            // The app never sets its audio session, so a video would play under whatever the camera left: the
            // default category, which the Ring/Silent switch mutes, or after filming the capture session's
            // PlayAndRecord, whose default output is the earpiece. Playback uses the speaker and plays with the
            // switch on silent, as Photos does; the capture session sets PlayAndRecord again when it needs the
            // microphone.
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            failed = false
            player = AVPlayer(playerItem: item)
        }
        guard !isReady, let item = player?.currentItem else { return }
        await Self.settled(item)
        guard !Task.isCancelled, item.status == .failed else { return }
        withAnimation(Theme.Motion.fade) { isReady = true }
    }

    /// The video's item. A download's share comes on PhotoKit's queue, through a stream read here, so the ring moves
    /// in order and has stopped before the item is used.
    private func requestItem() async -> AVPlayerItem? {
        let (shares, feed) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let ring = Task {
            for await share in shares { progress = share }
        }
        let item = await AssetRequests.playerItem(for: asset, manager: manager) { share in
            feed.yield(share)
        }
        feed.finish()
        await ring.value
        progress = nil
        return item
    }

    /// The video's frame, a soft one first when PhotoKit has it, until the player has taken over.
    private func loadPoster(_ request: PosterRequest) async {
        guard !isReady else { return }
        for await update in AssetRequests.fullImage(for: asset, pixelSize: request.pixelSize, manager: manager) {
            guard !isReady else { return }
            // As on a photo page: the soft frame stands in only while nothing shows.
            if case .value(let picture, let isFinal) = update, isFinal || poster == nil {
                poster = picture
            }
        }
    }

    /// Returns once the item can play or has failed, read from its status as it changes, or when the wait is cut
    /// short.
    private static func settled(_ item: AVPlayerItem) async {
        let (statuses, feed) = AsyncStream.makeStream(of: AVPlayerItem.Status.self)
        let observation = item.observe(\.status, options: [.initial, .new]) { item, _ in
            feed.yield(item.status)
        }
        defer { observation.invalidate() }
        for await status in statuses where status != .unknown {
            return
        }
    }
}

/// AVKit's player, the one VideoPlayer shows, which also says when its first frame is on screen. VideoPlayer doesn't,
/// and a poster lifted when the item can play fades to black before the picture comes.
private struct PlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    let onFirstFrame: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        let coordinator = context.coordinator
        coordinator.onFirstFrame = onFirstFrame
        coordinator.observation = controller.observe(\.isReadyForDisplay, options: [.initial, .new]) {
            [weak coordinator] _, change in
            guard change.newValue == true else { return }
            // Later, outside the view update that made the controller, which mustn't change state.
            DispatchQueue.main.async { coordinator?.onFirstFrame?() }
        }
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.onFirstFrame = onFirstFrame
        if controller.player !== player { controller.player = player }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.observation?.invalidate()
    }

    final class Coordinator {
        var onFirstFrame: (() -> Void)?
        var observation: NSKeyValueObservation?
    }
}

/// What a video page asks PhotoKit for its still frame: the page's own pixels, by AssetRequests.posterPixelSize. Keyed
/// on the video rather than its version, as the player is, so a favourite doesn't ask again.
private struct PosterRequest: Hashable {
    let id: String
    let width: Int
    let height: Int

    init(_ asset: PHAsset, size: CGSize, scale: CGFloat) {
        id = asset.localIdentifier
        let pixels = AssetRequests.posterPixelSize(points: size, scale: scale)
        width = Int(pixels.width)
        height = Int(pixels.height)
    }

    var pixelSize: CGSize { CGSize(width: width, height: height) }
}

// MARK: - Shared pieces

/// How far an iCloud download has come, while the full picture is on its way.
private struct DownloadRing: View {
    let progress: Double?

    var body: some View {
        if let progress, progress < 1 {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.25), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(0.03, progress))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 28, height: 28)
            .accessibilityElement()
            .accessibilityLabel("Downloading from iCloud")
            .accessibilityValue(Formatting.percent(progress))
        }
    }
}

/// The gallery's words for dates, kinds and VoiceOver, in one place so the grid and the viewer say the same.
@MainActor
enum GalleryText {
    /// "Today at 10:41", "Yesterday at 18:02", "3 Nov 2026 at 09:15", in the phone's language.
    static func dateLine(_ date: Date?) -> String {
        guard let date else { return "" }
        return relativeDate.string(from: date)
    }

    /// Photo, Live Photo or Video: what Photos calls them, in both interfaces. A Live Photo with Live off or as a
    /// Long Exposure is still one, as the editor treats it; Loop and Bounce show as stills here (GalleryPage), so
    /// they are Photos.
    static func kindTitle(of asset: PHAsset) -> String {
        if asset.mediaType == .video { return "Video" }
        let live = asset.playbackStyle == .livePhoto
            || (asset.mediaSubtypes.contains(.photoLive) && asset.playbackStyle != .videoLooping)
        return live ? "Live Photo" : "Photo"
    }

    /// What the camera made, where it is more than a photo or a video: a RAW photo, a stack, a bracket frame, a copy.
    static func detailTitle(_ kind: CapturedAssetKind?) -> String? {
        switch kind {
        case .raw: return "RAW photo"
        case .stack: return "Stacked exposure"
        case .bracket: return "Bracket frame"
        case .edit: return "Edited copy"
        case .photo, .video, nil: return nil
        }
    }

    /// "4x lens" for an All lenses photo's "4×", as VoiceOver names the lens buttons: the drawn sign would be read as
    /// "times".
    static func spokenLens(_ label: String) -> String {
        var number = label.replacingOccurrences(of: "\u{00D7}", with: "")
        if number.hasPrefix(".") { number = "0" + number }
        guard let zoom = Double(number) else { return label }
        return ZoomWheelModel.spokenZoom(zoom) + " lens"
    }

    /// "Photo, today at 10:41", "Video, 12 seconds, today at 10:41". `detail` replaces the kind's name.
    static func spokenDescription(of asset: PHAsset, detail: String?) -> String {
        var parts = [detail ?? kindTitle(of: asset)]
        if asset.mediaType == .video, asset.duration.isFinite, asset.duration > 0 {
            let seconds = Int(asset.duration.rounded())
            parts.append(Duration.seconds(max(1, seconds)).formatted(
                .units(allowed: [.hours, .minutes, .seconds], width: .wide)))
        }
        if asset.isFavorite { parts.append("Favorite") }
        let date = dateLine(asset.creationDate)
        if !date.isEmpty { parts.append(date) }
        return parts.joined(separator: ", ")
    }

    private static let relativeDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}

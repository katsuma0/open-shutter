import Foundation
import CoreGraphics
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import os
import CameraCore

struct EncodedImage: @unchecked Sendable {
    var data: Data
    /// UTType identifier: "public.heic", "public.jpeg", "public.png", "public.tiff".
    var typeIdentifier: String
    var pixelSize: PixelSize
    var thumbnail: CGImage?
}

enum MediaWriter {
    /// Encodes an upright CGImage as HEIF, JPEG, PNG or TIFF (`.none` is treated as HEIF) with `metadata`: its EXIF,
    /// TIFF, GPS and IPTC as properties, then its XMP packet merged in without a second encode. A 16-bit image keeps
    /// its 16 bits in PNG and TIFF. A type the writer refuses falls back along `fileTypes(for:)`, so the shot is
    /// saved in some form whatever this phone's encoders can do.
    static func encode(_ image: CGImage, as format: ProcessedFormat, quality: Double, metadata: ImageMetadata) throws -> EncodedImage {
        guard image.width > 0, image.height > 0 else {
            throw CameraError.captureFailed("The image is empty.")
        }
        let properties = ImageIOMetadata.properties(metadata)
        let pixels = opaque(image)
        for type in fileTypes(for: format) {
            var options = properties
            // PNG and TIFF have no compression quality, and ImageIO embeds previews in JPEG and HEIF only.
            if !isLossless(type) {
                options[kCGImageDestinationLossyCompressionQuality] = compressionQuality(quality)
                // Camera originals carry a small preview that file browsers and share sheets show without a full decode.
                options[kCGImageDestinationEmbedThumbnail] = true
            }
            // Some Simulator hosts and older devices have no HEVC encoder; the destination or the
            // finalize step fails there, and JPEG still gets the shot saved.
            guard let data = write(pixels, as: type, properties: options, auxiliary: []) else { continue }
            return EncodedImage(
                data: ImageIOMetadata.addingXMP(to: data, metadata),
                typeIdentifier: type.identifier,
                pixelSize: PixelSize(width: image.width, height: image.height),
                thumbnail: thumbnail(of: image, maxPixelSize: thumbnailPixelSize)
            )
        }
        throw CameraError.captureFailed("The image couldn't be encoded.")
    }

    /// The file types `format` is written as, best first. PNG and TIFF fall back to HEIF and then JPEG, which every
    /// phone writes.
    static func fileTypes(for format: ProcessedFormat) -> [UTType] {
        switch format {
        case .jpeg: return [.jpeg]
        case .png: return [.png, .heic, .jpeg]
        case .tiff: return [.tiff, .heic, .jpeg]
        case .heif, .none: return [.heic, .jpeg]
        }
    }

    /// A camera photo turned into a PNG or TIFF file: the camera shoots these as a lossless HEIF (or a JPEG at full
    /// quality where the output has no HEVC), and this cuts it to `aspect` and writes it again in the container
    /// asked for. The pixels are drawn upright and the file says orientation 1, mirrored front camera photos
    /// included: TIFF readers honour the orientation tag but many PNG readers ignore it, and one way for both keeps
    /// them alike. The camera's EXIF, TIFF, GPS and IPTC come along; HDR gain maps and depth can't, as ImageIO writes
    /// auxiliary images into JPEG, HEIF and DNG only. The app's XMP is merged in by the caller, as for other photos.
    static func convert(_ data: Data, to format: ProcessedFormat, aspect: AspectRatio) throws -> EncodedImage {
        guard format.isLossless, let type = fileTypes(for: format).first else {
            throw CameraError.captureFailed("Only PNG and TIFF photos are converted.")
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw CameraError.captureFailed("The photo data couldn't be read.")
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let orientation = imageOrientation(in: properties)
        var stored = (width: 0, height: 0)
        // A 48 MP decode and its upright copy hold several hundred MB between them. Only the upright picture leaves
        // the pool, so the decode is given back before the encoder takes memory of its own.
        let picture: CGImage? = autoreleasepool {
            let decodeOptions = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            guard let image = CGImageSourceCreateImageAtIndex(source, index, decodeOptions) else { return nil }
            stored = (image.width, image.height)
            var cut = image
            if let rect = cropRect(aspect, width: image.width, height: image.height, orientation: orientation) {
                guard let cropped = image.cropping(to: rect) else { return nil }
                cut = cropped
            }
            return drawUpright(cut, orientation: orientation)
        }
        guard let picture else {
            throw CameraError.captureFailed("The photo couldn't be decoded.")
        }
        let written = uprightProperties(properties, width: picture.width, height: picture.height)
        guard let encoded = write(picture, as: type, properties: written, auxiliary: []) else {
            throw CameraError.captureFailed("The photo couldn't be written as \(format.title).")
        }
        let photo = displayedSize(width: stored.width, height: stored.height, orientation: orientation)
        return EncodedImage(
            data: encoded,
            typeIdentifier: type.identifier,
            pixelSize: PixelSize(width: picture.width, height: picture.height),
            thumbnail: croppedPreview(source, index: index, aspect: aspect, photo: photo)
                ?? drawThumbnail(picture, orientation: .up, maxPixelSize: thumbnailPixelSize)
        )
    }

    /// Whether `image` is drawn in sRGB, which EXIF ColorSpace names; anything else is written as uncalibrated.
    static func isSRGB(_ image: CGImage) -> Bool {
        image.colorSpace?.name == CGColorSpace.sRGB
    }

    /// Crops encoded photo data (HEIF or JPEG from AVCapturePhoto) to `aspect` in the photo's displayed
    /// orientation, keeps its metadata, and re-encodes in the same format. Returns the data untouched
    /// when `aspect` is 4:3.
    static func crop(_ data: Data, to aspect: AspectRatio, quality: Double) throws -> EncodedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw CameraError.captureFailed("The photo data couldn't be read.")
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let sourceType = (CGImageSourceGetType(source) as String?) ?? UTType.jpeg.identifier
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let orientation = imageOrientation(in: properties)
        let storedWidth = intValue(properties[kCGImagePropertyPixelWidth]) ?? 0
        let storedHeight = intValue(properties[kCGImagePropertyPixelHeight]) ?? 0

        func untouched() -> EncodedImage {
            EncodedImage(
                data: data,
                typeIdentifier: sourceType,
                pixelSize: displayedSize(width: storedWidth, height: storedHeight, orientation: orientation),
                thumbnail: thumbnail(from: data, maxPixelSize: thumbnailPixelSize)
            )
        }

        // 4:3 is the whole sensor, and a crop that keeps every pixel is not worth a second encode.
        if aspect.matches(.fourThree) { return untouched() }
        if storedWidth > 0, storedHeight > 0,
           cropRect(aspect, width: storedWidth, height: storedHeight, orientation: orientation) == nil {
            return untouched()
        }

        let decodeOptions = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, index, decodeOptions) else {
            throw CameraError.captureFailed("The photo couldn't be decoded.")
        }
        // The crop is sized in displayed orientation and, being centered, covers the same pixels whether it
        // is cut before or after the EXIF rotation. Cutting the stored pixels and keeping the orientation tag
        // saves decoding a rotated copy of a 48 MP frame and keeps the HDR gain map, stored the same way, aligned.
        guard let rect = cropRect(aspect, width: image.width, height: image.height, orientation: orientation) else {
            return untouched()
        }
        guard let cropped = image.cropping(to: rect) else {
            throw CameraError.captureFailed("The photo couldn't be cropped.")
        }

        var output = properties
        output[kCGImagePropertyPixelWidth] = cropped.width
        output[kCGImagePropertyPixelHeight] = cropped.height
        var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        exif[kCGImagePropertyExifPixelXDimension] = cropped.width
        exif[kCGImagePropertyExifPixelYDimension] = cropped.height
        // The subject is given in the uncropped frame's stored pixels; it moves with the crop, or goes when it falls
        // outside it.
        let cut = CropRect(x: Double(rect.minX), y: Double(rect.minY), width: Double(rect.width), height: Double(rect.height))
        for key in [kCGImagePropertyExifSubjectArea, kCGImagePropertyExifSubjectLocation] {
            if let area = integers(exif[key]), let moved = ExifFormat.subjectArea(area, croppedTo: cut) {
                exif[key] = moved
            } else {
                exif.removeValue(forKey: key)
            }
        }
        output[kCGImagePropertyExifDictionary] = exif
        output[kCGImageDestinationLossyCompressionQuality] = compressionQuality(quality)
        // The camera's embedded preview showed the uncropped frame and is not carried over; this writes a new one.
        output[kCGImageDestinationEmbedThumbnail] = true

        // Gain maps are plain pixel grids and crop cleanly. Depth and portrait mattes are left out: they carry
        // camera calibration tied to the full frame, which a crop would silently invalidate.
        var gainMaps: [(type: CFString, info: [CFString: Any])] = []
        for type in [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap] {
            guard let info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, type) as? [CFString: Any],
                  let croppedInfo = croppedAuxiliaryInfo(info, crop: rect, imageWidth: image.width, imageHeight: image.height)
            else { continue }
            gainMaps.append((type, croppedInfo))
        }

        var types: [UTType] = [UTType(sourceType) ?? .jpeg]
        if !types.contains(.jpeg) { types.append(.jpeg) }
        for type in types {
            // The gain map is a bonus: if the encoder refuses it, the cropped SDR photo is still worth saving.
            let encoded = write(cropped, as: type, properties: output, auxiliary: gainMaps)
                ?? (gainMaps.isEmpty ? nil : write(cropped, as: type, properties: output, auxiliary: []))
            guard let encoded else { continue }
            if properties[kCGImagePropertyMakerAppleDictionary] != nil, !hasMakerNote(encoded) {
                // It holds the Live Photo pairing and the HDR headroom; a phone check tells whether this happens.
                log.error("The cropped photo lost its maker note")
            }
            let photo = displayedSize(width: image.width, height: image.height, orientation: orientation)
            return EncodedImage(
                data: encoded,
                typeIdentifier: type.identifier,
                pixelSize: displayedSize(width: cropped.width, height: cropped.height, orientation: orientation),
                thumbnail: croppedPreview(source, index: index, aspect: aspect, photo: photo)
                    ?? drawThumbnail(cropped, orientation: orientation, maxPixelSize: thumbnailPixelSize)
            )
        }
        throw CameraError.captureFailed("The cropped photo couldn't be encoded.")
    }

    /// The small preview the camera embeds in `data`, upright and cut to `aspect` as crop(_:to:quality:) will cut the
    /// photo, for the thumbnail to show while the photo is still being cropped and saved. Never decodes the photo
    /// itself, which at 48 MP takes a noticeable moment; nil when the file carries no preview big enough.
    static func preview(of data: Data, aspect: AspectRatio) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let photo = displayedSize(width: intValue(properties[kCGImagePropertyPixelWidth]) ?? 0,
                                  height: intValue(properties[kCGImagePropertyPixelHeight]) ?? 0,
                                  orientation: imageOrientation(in: properties))
        return croppedPreview(source, index: index, aspect: aspect, photo: photo)
    }

    /// Small upright preview of encoded data, honouring EXIF orientation.
    static func thumbnail(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard maxPixelSize > 0,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        // An embedded preview costs almost nothing to read, while decoding a 48 MP HEIF takes a noticeable
        // moment. It is used when it is close to the size asked for (or smaller than the photo itself).
        let embedded = makeThumbnail(source, index: index, maxPixelSize: maxPixelSize, decodeFullImage: false)
        if let embedded {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
            let photoLongSide = max(intValue(properties[kCGImagePropertyPixelWidth]) ?? 0,
                                    intValue(properties[kCGImagePropertyPixelHeight]) ?? 0)
            let wanted = photoLongSide > 0 ? min(maxPixelSize, photoLongSide) : maxPixelSize
            if max(embedded.width, embedded.height) * 4 >= wanted * 3 { return embedded }
        }
        // A DNG has no quick full decode (it would be a whole RAW develop), so its preview is kept even if small.
        let isRaw = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }?.conforms(to: .rawImage) ?? false
        if isRaw, let embedded { return embedded }
        return makeThumbnail(source, index: index, maxPixelSize: maxPixelSize, decodeFullImage: true) ?? embedded
    }

    static func thumbnail(of image: CGImage, maxPixelSize: Int) -> CGImage? {
        drawThumbnail(image, orientation: .up, maxPixelSize: maxPixelSize)
    }

    /// "1/250 · ISO 100 · ƒ/1.8".
    static func summary(exposureSeconds: Double, iso: Double, aperture: Double) -> String {
        // A value the source didn't record is left out rather than shown as "ISO 0".
        var parts: [String] = []
        if isPositive(exposureSeconds) { parts.append(ShutterSpeed(seconds: exposureSeconds).label) }
        if isPositive(iso) { parts.append(ISOScale.label(iso)) }
        if isPositive(aperture) { parts.append(ApertureScale.label(aperture)) }
        return parts.joined(separator: " \u{00B7} ")
    }

    // MARK: - Helpers

    /// Long side of the thumbnails attached to results; sharp in the review grid at 3x.
    private static let thumbnailPixelSize = 400

    private static let log = Logger(subsystem: "ca.katsuma.openshutter", category: "Metadata")

    private static func integers(_ value: Any?) -> [Int]? {
        guard let numbers = value as? [NSNumber], !numbers.isEmpty else { return nil }
        return numbers.map(\.intValue)
    }

    private static func hasMakerNote(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return false
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil)
            as? [CFString: Any]
        return properties?[kCGImagePropertyMakerAppleDictionary] != nil
    }

    private static func isPositive(_ value: Double) -> Bool {
        value.isFinite && value > 0
    }

    private static func compressionQuality(_ quality: Double) -> Double {
        quality.isFinite ? min(max(quality, 0), 1) : 0.9
    }

    private static func isLossless(_ type: UTType) -> Bool {
        type.conforms(to: .png) || type.conforms(to: .tiff)
    }

    /// The camera's properties for a picture drawn upright at `width` x `height` in a PNG or TIFF file.
    private static func uprightProperties(_ source: [CFString: Any], width: Int, height: Int) -> [CFString: Any] {
        var output = source
        output[kCGImagePropertyOrientation] = 1
        output[kCGImagePropertyPixelWidth] = width
        output[kCGImagePropertyPixelHeight] = height
        // The camera file's own container: its bit depth, tiles and HEIF or JFIF details describe that file, and a
        // tile size could make the TIFF writer tile this one. The picture's own depth and color space go in as drawn.
        output.removeValue(forKey: kCGImagePropertyDepth)
        output.removeValue(forKey: kCGImagePropertyHEIFDictionary)
        output.removeValue(forKey: kCGImagePropertyJFIFDictionary)
        // Apple's maker note pairs a Live Photo's still with its movie, and these files never have one.
        output.removeValue(forKey: kCGImagePropertyMakerAppleDictionary)
        var tiff = source[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        tiff[kCGImagePropertyTIFFOrientation] = 1
        tiff.removeValue(forKey: kCGImagePropertyTIFFTileWidth)
        tiff.removeValue(forKey: kCGImagePropertyTIFFTileLength)
        output[kCGImagePropertyTIFFDictionary] = tiff
        var exif = source[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        exif[kCGImagePropertyExifPixelXDimension] = width
        exif[kCGImagePropertyExifPixelYDimension] = height
        // Given in the stored frame's pixels; following them through a crop and a turn isn't worth it.
        exif.removeValue(forKey: kCGImagePropertyExifSubjectArea)
        exif.removeValue(forKey: kCGImagePropertyExifSubjectLocation)
        output[kCGImagePropertyExifDictionary] = exif
        return output
    }

    /// `image` turned and mirrored as `orientation` says, every pixel kept: whole quarter turns and no smoothing.
    /// Drawn at the image's own depth, 16 bits for anything deeper than 8, opaque, in a color space a bitmap
    /// context takes.
    private static func drawUpright(_ image: CGImage, orientation: CGImagePropertyOrientation) -> CGImage? {
        guard image.width > 0, image.height > 0 else { return nil }
        let width = Double(image.width)
        let height = Double(image.height)
        let size = swapsAxes(orientation) ? (width: image.height, height: image.width) : (width: image.width, height: image.height)
        let space = drawableColorSpace(for: image)
        var made: CGContext?
        if image.bitsPerComponent > 8 {
            made = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 16, bytesPerRow: 0,
                             space: space,
                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGImageByteOrderInfo.order16Little.rawValue)
        }
        // Eight bits where the picture has no more, or where a deeper context isn't offered.
        if made == nil {
            made = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                             space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        }
        guard let context = made else { return nil }
        context.interpolationQuality = .none
        context.concatenate(orientationTransform(orientation, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func intValue(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }

    private static func imageOrientation(in properties: [CFString: Any]) -> CGImagePropertyOrientation {
        guard let raw = (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value else { return .up }
        return CGImagePropertyOrientation(rawValue: raw) ?? .up
    }

    private static func swapsAxes(_ orientation: CGImagePropertyOrientation) -> Bool {
        switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored: return true
        default: return false
        }
    }

    private static func displayedSize(width: Int, height: Int, orientation: CGImagePropertyOrientation) -> PixelSize {
        swapsAxes(orientation) ? PixelSize(width: height, height: width) : PixelSize(width: width, height: height)
    }

    /// Whole-pixel centered crop of the stored width x height image, sized for how it is displayed, or nil
    /// when it would keep the whole frame. Sizing on the displayed shape matters for a square sensor, which
    /// counts as landscape: rotated, the stored image's landscape is the viewer's portrait.
    private static func cropRect(_ aspect: AspectRatio, width: Int, height: Int, orientation: CGImagePropertyOrientation) -> CGRect? {
        let swapped = swapsAxes(orientation)
        let shown = swapped ? (width: height, height: width) : (width: width, height: height)
        let crop = aspect.centeredCrop(width: Double(shown.width), height: Double(shown.height))
        var cropWidth = min(shown.width, Int(crop.width.rounded()))
        var cropHeight = min(shown.height, Int(crop.height.rounded()))
        if swapped { swap(&cropWidth, &cropHeight) }
        guard cropWidth > 0, cropHeight > 0, cropWidth < width || cropHeight < height else { return nil }
        return CGRect(x: (width - cropWidth) / 2, y: (height - cropHeight) / 2, width: cropWidth, height: cropHeight)
    }

    /// `decodeFullImage` false reads the embedded preview when there is one (and decodes otherwise).
    private static func makeThumbnail(_ source: CGImageSource, index: Int, maxPixelSize: Int, decodeFullImage: Bool) -> CGImage? {
        let creation = decodeFullImage ? kCGImageSourceCreateThumbnailFromImageAlways : kCGImageSourceCreateThumbnailFromImageIfAbsent
        let options: [CFString: Any] = [
            creation: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    /// The camera's embedded preview cut to `aspect`, so a cropped photo's thumbnail isn't drawn from every pixel
    /// of the crop. Nil when there is no preview of the photo's shape, or none big enough to stand in for one drawn.
    private static func croppedPreview(_ source: CGImageSource, index: Int, aspect: AspectRatio, photo: PixelSize) -> CGImage? {
        // Neither creation key: without an embedded preview this returns nil instead of decoding the photo again.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard photo.width > 0, photo.height > 0,
              let preview = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary),
              preview.width > 0, preview.height > 0 else { return nil }
        // A preview of another shape, or one left unrotated, would frame the thumbnail differently from the photo.
        let previewShape = Double(preview.width) / Double(preview.height)
        let photoShape = Double(photo.width) / Double(photo.height)
        guard abs(previewShape / photoShape - 1) < 0.02 else { return nil }
        var cut = preview
        if let rect = cropRect(aspect, width: preview.width, height: preview.height, orientation: .up) {
            guard let cropped = preview.cropping(to: rect) else { return nil }
            cut = cropped
        }
        // The same size test thumbnail(from:) applies to the uncropped preview.
        return max(cut.width, cut.height) * 4 >= thumbnailPixelSize * 3 ? cut : nil
    }

    /// One image, its properties and optional auxiliary images written as `type`; nil when ImageIO refuses.
    private static func write(_ image: CGImage, as type: UTType, properties: [CFString: Any],
                              auxiliary: [(type: CFString, info: [CFString: Any])]) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        for item in auxiliary {
            CGImageDestinationAddAuxiliaryDataInfo(destination, item.type, item.info as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination), data.length > 0 else { return nil }
        return data as Data
    }

    /// Core Image renders RGBA, but an alpha plane in a HEIF photo only adds size and confuses some viewers, and a
    /// PNG or TIFF would carry it as a fourth channel. The renders are opaque, so the same bytes are reinterpreted
    /// with the alpha skipped (no copy), at 8 or 16 bits a channel.
    private static func opaque(_ image: CGImage) -> CGImage {
        let skip: CGImageAlphaInfo
        switch image.alphaInfo {
        case .premultipliedLast, .last: skip = .noneSkipLast
        case .premultipliedFirst, .first: skip = .noneSkipFirst
        default: return image
        }
        guard !image.isMask, image.bitsPerPixel == 4 * image.bitsPerComponent,
              let space = image.colorSpace, space.model == .rgb,
              let provider = image.dataProvider else { return image }
        // Byte order and float components stay as rendered; only the alpha changes.
        let others = image.bitmapInfo.rawValue & ~CGBitmapInfo.alphaInfoMask.rawValue
        let info = CGBitmapInfo(rawValue: others | skip.rawValue)
        return CGImage(width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent,
                       bitsPerPixel: image.bitsPerPixel, bytesPerRow: image.bytesPerRow, space: space, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: image.shouldInterpolate,
                       intent: image.renderingIntent) ?? image
    }

    /// Downscales `image` into a bitmap of at most `maxPixelSize` on the long side, applying the EXIF
    /// `orientation` on the way so the result is upright.
    private static func drawThumbnail(_ image: CGImage, orientation: CGImagePropertyOrientation, maxPixelSize: Int) -> CGImage? {
        guard maxPixelSize > 0, image.width > 0, image.height > 0 else { return nil }
        let width = Double(image.width)
        let height = Double(image.height)
        let displayed = swapsAxes(orientation) ? (width: height, height: width) : (width: width, height: height)
        let scale = min(1, Double(maxPixelSize) / max(displayed.width, displayed.height))
        if scale == 1, orientation == .up { return image }
        let targetWidth = max(1, Int((displayed.width * scale).rounded()))
        let targetHeight = max(1, Int((displayed.height * scale).rounded()))
        guard let context = CGContext(data: nil, width: targetWidth, height: targetHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: drawableColorSpace(for: image),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.scaleBy(x: Double(targetWidth) / displayed.width, y: Double(targetHeight) / displayed.height)
        context.concatenate(orientationTransform(orientation, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Maps the stored image drawn at (0, 0, width, height) onto its displayed orientation in Core Graphics'
    /// bottom-left-origin space.
    private static func orientationTransform(_ orientation: CGImagePropertyOrientation, width: Double, height: Double) -> CGAffineTransform {
        switch orientation {
        case .up: return .identity
        case .upMirrored: return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)
        case .down: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case .downMirrored: return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
        case .leftMirrored: return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: height, ty: width)
        case .right: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        case .rightMirrored: return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .left: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        }
    }

    /// 8-bit bitmap contexts only take standard-range RGB spaces; anything else draws through Display P3,
    /// which holds every color an iPhone camera produces.
    private static func drawableColorSpace(for image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb, space.supportsOutput, !CGColorSpaceUsesExtendedRange(space) {
            return space
        }
        return CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    }

    /// The same region of a gain map, which is usually stored at a fraction of the photo's resolution.
    private static func croppedAuxiliaryInfo(_ info: [CFString: Any], crop: CGRect, imageWidth: Int, imageHeight: Int) -> [CFString: Any]? {
        guard let data = info[kCGImageAuxiliaryDataInfoData] as? Data,
              let description = info[kCGImageAuxiliaryDataInfoDataDescription] as? [CFString: Any],
              let mapWidth = intValue(description[kCGImagePropertyWidth]), mapWidth > 0,
              let mapHeight = intValue(description[kCGImagePropertyHeight]), mapHeight > 0,
              let bytesPerRow = intValue(description[kCGImagePropertyBytesPerRow]),
              let format = (description[kCGImagePropertyPixelFormat] as? NSNumber)?.uint32Value,
              let bytesPerPixel = bytesPerPixel(format),
              imageWidth > 0, imageHeight > 0, bytesPerRow >= mapWidth * bytesPerPixel,
              data.count >= bytesPerRow * (mapHeight - 1) + mapWidth * bytesPerPixel
        else { return nil }
        // The crop maps onto the gain map only if both are stored the same way round. A map with the other shape
        // would brighten the wrong areas once cut, so the photo goes without it.
        let photoShape = Double(imageWidth) / Double(imageHeight)
        let mapShape = Double(mapWidth) / Double(mapHeight)
        guard abs(mapShape / photoShape - 1) < 0.05 else { return nil }

        let scaleX = Double(mapWidth) / Double(imageWidth)
        let scaleY = Double(mapHeight) / Double(imageHeight)
        let x0 = min(mapWidth - 1, max(0, Int((crop.minX * scaleX).rounded(.down))))
        let y0 = min(mapHeight - 1, max(0, Int((crop.minY * scaleY).rounded(.down))))
        let x1 = min(mapWidth, max(x0 + 1, Int((crop.maxX * scaleX).rounded(.up))))
        let y1 = min(mapHeight, max(y0 + 1, Int((crop.maxY * scaleY).rounded(.up))))
        let width = x1 - x0
        let height = y1 - y0
        let rowBytes = width * bytesPerPixel

        var pixels = Data(count: rowBytes * height)
        let copied = pixels.withUnsafeMutableBytes { destination -> Bool in
            data.withUnsafeBytes { source -> Bool in
                guard let to = destination.baseAddress, let from = source.baseAddress else { return false }
                for row in 0..<height {
                    let start = (y0 + row) * bytesPerRow + x0 * bytesPerPixel
                    guard start + rowBytes <= source.count else { return false }
                    (to + row * rowBytes).copyMemory(from: from + start, byteCount: rowBytes)
                }
                return true
            }
        }
        guard copied else { return nil }

        var newDescription = description
        newDescription[kCGImagePropertyWidth] = width
        newDescription[kCGImagePropertyHeight] = height
        newDescription[kCGImagePropertyBytesPerRow] = rowBytes
        var newInfo = info
        newInfo[kCGImageAuxiliaryDataInfoData] = pixels
        newInfo[kCGImageAuxiliaryDataInfoDataDescription] = newDescription
        return newInfo
    }

    /// Bytes per pixel of the packed formats ImageIO uses for gain maps; anything else is dropped.
    private static func bytesPerPixel(_ format: OSType) -> Int? {
        switch format {
        case kCVPixelFormatType_OneComponent8: return 1
        case kCVPixelFormatType_OneComponent16, kCVPixelFormatType_OneComponent16Half, kCVPixelFormatType_TwoComponent8: return 2
        case kCVPixelFormatType_24RGB, kCVPixelFormatType_24BGR: return 3
        case kCVPixelFormatType_OneComponent32Float, kCVPixelFormatType_32BGRA, kCVPixelFormatType_32RGBA,
             kCVPixelFormatType_32ARGB, kCVPixelFormatType_32ABGR: return 4
        case kCVPixelFormatType_64RGBAHalf: return 8
        case kCVPixelFormatType_128RGBAFloat: return 16
        default: return nil
        }
    }
}

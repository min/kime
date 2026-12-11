import AVFoundation
import CoreLocation
import MapKit
import UIKit

// Shared data and deterministic local media assets for the extended side-by-side benchmarks
// (complex layouts, async/network images, video cells, and map cells).

struct ComplexItem {
    let name: NSAttributedString
    let handle: NSAttributedString
    let time: NSAttributedString
    let subtitle: NSAttributedString
    let body: NSAttributedString
    let photoTag: NSAttributedString
    let quoteAuthor: NSAttributedString
    let quoteTime: NSAttributedString
    let quoteBody: NSAttributedString
    let likeTitle: NSAttributedString
    let commentTitle: NSAttributedString
    let repostTitle: NSAttributedString
    let shareTitle: NSAttributedString
    let avatar: UIImage
    let photo: UIImage
    let quoteAvatar: UIImage
    let hasPhoto: Bool
    let hasQuote: Bool
}

struct NetworkFeedItem {
    let name: NSAttributedString
    let time: NSAttributedString
    let body: NSAttributedString
    let avatarURL: URL
    let photoURL: URL
}

struct VideoFeedItem {
    let name: NSAttributedString
    let time: NSAttributedString
    let caption: NSAttributedString
    let posterURL: URL
    let videoURL: URL
}

struct MapFeedItem {
    let title: NSAttributedString
    let subtitle: NSAttributedString
    let caption: NSAttributedString
    let region: MKCoordinateRegion
}

enum BenchExtendedData {
    static let complexCellCount = 1000
    static let complexDisplayCount = 200
    static let networkScrollCellCount = 1000
    static let videoScrollCellCount = 120
    static let mapScrollCellCount = 120
    static let mediaScrollDistance: CGFloat = 8000

    private static let handleAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.secondaryLabel,
    ]
    private static let subtitleAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.tertiaryLabel,
    ]
    private static let tagAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: UIColor.white,
    ]
    private static let quoteAuthorAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: UIColor.label,
    ]
    private static let quoteBodyAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.secondaryLabel,
    ]
    private static let actionAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: UIColor.secondaryLabel,
    ]

    private static let firstNames = [
        "Avery",
        "Jordan",
        "Riley",
        "Morgan",
        "Casey",
        "Quinn",
        "Hayden",
        "Rowan",
        "Emerson",
        "Finley",
        "Sawyer",
        "Dakota",
        "Reese",
        "Skyler",
        "Parker",
        "Kendall",
    ]
    private static let places = [
        "San Francisco, CA",
        "Tokyo, JP",
        "London, UK",
        "Seoul, KR",
        "New York, NY",
        "Zurich, CH",
        "Paris, FR",
        "Sydney, AU",
    ]
    private static let tags = ["RAW · 4K", "HDR", "ALT", "LIVE", "PRO", "35mm"]

    // MARK: Icons

    private static func icon(size: CGFloat, color: UIColor, symbol: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { _ in
            let rect = CGRect(x: 2, y: 2, width: size - 4, height: size - 4)
            color.setStroke()
            let path: UIBezierPath
            switch symbol {
            case 0: path = UIBezierPath(ovalIn: rect)
            case 1: path = UIBezierPath(roundedRect: rect, cornerRadius: 3)
            case 2:
                path = UIBezierPath()
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.close()
            default:
                path = UIBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 2), cornerRadius: 2)
            }
            path.lineWidth = 1.5
            path.stroke()
        }
    }

    static let iconLike = icon(size: 16, color: .systemPink, symbol: 0)
    static let iconComment = icon(size: 16, color: .secondaryLabel, symbol: 1)
    static let iconRepost = icon(size: 16, color: .systemGreen, symbol: 2)
    static let iconShare = icon(size: 16, color: .secondaryLabel, symbol: 3)
    static let iconMore = icon(size: 16, color: .tertiaryLabel, symbol: 0)

    private static let smallAvatars: [UIImage] = (0..<8).map { index in
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20), format: format).image { ctx in
            let rect = CGRect(x: 0, y: 0, width: 20, height: 20)
            UIBezierPath(ovalIn: rect).addClip()
            UIColor(hue: CGFloat(index) / 8 + 0.12, saturation: 0.65, brightness: 0.85, alpha: 1).setFill()
            ctx.fill(rect)
        }
    }

    // MARK: Complex items

    static func complexItems(count: Int, seed: UInt64) -> [ComplexItem] {
        var rng = SeededGenerator(seed: seed ^ 0x434D_5058)
        let shareTitle = NSAttributedString(string: "Share", attributes: actionAttributes)
        return (0..<count).map { _ in
            let first = firstNames[rng.int(0...firstNames.count - 1)]
            let last = firstNames[rng.int(0...firstNames.count - 1)]
            let fullName = "\(first) \(last)"
            let handle = "@\(first.lowercased())_\(rng.int(10...999))"
            let time = "\(rng.int(1...59))\(["m", "h", "d"][rng.int(0...2)])"
            let subtitle = places[rng.int(0...places.count - 1)]
            let body = BenchData.sentence(words: rng.int(8...55), using: &rng)
            let tag = tags[rng.int(0...tags.count - 1)]
            let qFirst = firstNames[rng.int(0...firstNames.count - 1)]
            let qLast = firstNames[rng.int(0...firstNames.count - 1)]
            let qBody = BenchData.sentence(words: rng.int(6...28), using: &rng)
            let likes = "\(rng.int(1...980))"
            let comments = "\(rng.int(0...240))"
            let reposts = "\(rng.int(0...120))"
            return ComplexItem(
                name: NSAttributedString(string: fullName, attributes: BenchData.nameAttributes),
                handle: NSAttributedString(string: handle, attributes: handleAttributes),
                time: NSAttributedString(string: time, attributes: BenchData.timeAttributes),
                subtitle: NSAttributedString(string: subtitle, attributes: subtitleAttributes),
                body: NSAttributedString(string: body, attributes: BenchData.bodyAttributes),
                photoTag: NSAttributedString(string: tag, attributes: tagAttributes),
                quoteAuthor: NSAttributedString(string: "\(qFirst) \(qLast)", attributes: quoteAuthorAttributes),
                quoteTime: NSAttributedString(string: "\(rng.int(1...23))h", attributes: BenchData.timeAttributes),
                quoteBody: NSAttributedString(string: qBody, attributes: quoteBodyAttributes),
                likeTitle: NSAttributedString(string: likes, attributes: actionAttributes),
                commentTitle: NSAttributedString(string: comments, attributes: actionAttributes),
                repostTitle: NSAttributedString(string: reposts, attributes: actionAttributes),
                shareTitle: shareTitle,
                avatar: BenchData.avatars[rng.int(0...BenchData.avatars.count - 1)],
                photo: BenchData.photos[rng.int(0...BenchData.photos.count - 1)],
                quoteAvatar: smallAvatars[rng.int(0...smallAvatars.count - 1)],
                hasPhoto: rng.chance(0.75),
                hasQuote: rng.chance(0.65)
            )
        }
    }

    // MARK: Network image items & compressed payloads

    static func networkItems(count: Int, seed: UInt64) -> [NetworkFeedItem] {
        let base = BenchData.feedItems(count: count, seed: seed ^ 0x4E45_5457)
        return base.enumerated().map { index, item in
            NetworkFeedItem(
                name: item.name,
                time: item.time,
                body: item.body,
                avatarURL: URL(string: "bench://avatar/\(index)")!,
                photoURL: URL(string: "bench://photo/\(index)")!
            )
        }
    }

    // MARK: Video items

    static func videoItems(count: Int, seed: UInt64) -> [VideoFeedItem] {
        let base = BenchData.feedItems(count: count, seed: seed ^ 0x5649_4445)
        let videoURL = BenchVideoAsset.url
        return base.enumerated().map { index, item in
            VideoFeedItem(
                name: item.name,
                time: item.time,
                caption: item.body,
                posterURL: URL(string: "bench://photo/\(index)")!,
                videoURL: videoURL
            )
        }
    }

    // MARK: Map items

    private static let coordinates: [(String, CLLocationCoordinate2D)] = [
        ("San Francisco", CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194)),
        ("Tokyo", CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)),
        ("London", CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)),
        ("New York", CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060)),
        ("Seoul", CLLocationCoordinate2D(latitude: 37.5665, longitude: 126.9780)),
        ("Paris", CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522)),
        ("Sydney", CLLocationCoordinate2D(latitude: -33.8688, longitude: 151.2093)),
        ("Zurich", CLLocationCoordinate2D(latitude: 47.3769, longitude: 8.5417)),
        ("Seattle", CLLocationCoordinate2D(latitude: 47.6062, longitude: -122.3321)),
        ("Singapore", CLLocationCoordinate2D(latitude: 1.3521, longitude: 103.8198)),
        ("Berlin", CLLocationCoordinate2D(latitude: 52.5200, longitude: 13.4050)),
        ("Toronto", CLLocationCoordinate2D(latitude: 43.6532, longitude: -79.3832)),
        ("Melbourne", CLLocationCoordinate2D(latitude: -37.8136, longitude: 144.9631)),
        ("Amsterdam", CLLocationCoordinate2D(latitude: 52.3676, longitude: 4.9041)),
        ("Stockholm", CLLocationCoordinate2D(latitude: 59.3293, longitude: 18.0686)),
        ("Austin", CLLocationCoordinate2D(latitude: 30.2672, longitude: -97.7431)),
    ]

    static func mapItems(count: Int, seed: UInt64) -> [MapFeedItem] {
        var rng = SeededGenerator(seed: seed ^ 0x4D41_5053)
        return (0..<count).map { index in
            let (city, baseCoord) = coordinates[index % coordinates.count]
            let latOffset = Double(rng.int(0...100) - 50) * 0.0004
            let lonOffset = Double(rng.int(0...100) - 50) * 0.0004
            let center = CLLocationCoordinate2D(
                latitude: baseCoord.latitude + latOffset,
                longitude: baseCoord.longitude + lonOffset
            )
            let region = MKCoordinateRegion(
                center: center,
                span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)
            )
            let subtitle = String(format: "%.3f°, %.3f°", center.latitude, center.longitude)
            let caption = BenchData.sentence(words: rng.int(4...20), using: &rng)
            return MapFeedItem(
                title: NSAttributedString(string: city, attributes: BenchData.nameAttributes),
                subtitle: NSAttributedString(string: subtitle, attributes: BenchData.timeAttributes),
                caption: NSAttributedString(string: caption, attributes: BenchData.bodyAttributes),
                region: region
            )
        }
    }
}

/// Deterministic compressed JPEG/PNG payloads and off-thread decode helper shared identically by
/// Kime's `ImageLoader` and Texture's `ASImageDownloaderProtocol`.
enum BenchImageStore {
    static let decodeQueue = DispatchQueue(
        label: "dev.kime.bench.imagedecode",
        qos: .userInitiated,
        attributes: .concurrent
    )

    private static let photoJPEGs: [Data] = (0..<32).map { index in
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 150), format: format).image { ctx in
            let hue = CGFloat(index) / 32
            let top = UIColor(hue: hue, saturation: 0.65, brightness: 0.9, alpha: 1)
            let bottom = UIColor(
                hue: (hue + 0.15).truncatingRemainder(dividingBy: 1),
                saturation: 0.8,
                brightness: 0.45,
                alpha: 1
            )
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [top.cgColor, bottom.cgColor] as CFArray,
                locations: [0, 1]
            )!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 300, y: 150), options: [])
            // Add high-frequency detail so JPEG compression/decompression does realistic work.
            UIColor.white.withAlphaComponent(0.25).setStroke()
            for i in stride(from: 10, through: 290, by: 20) {
                let p = UIBezierPath(ovalIn: CGRect(
                    x: CGFloat(i),
                    y: CGFloat((i * 7 + index * 13) % 110),
                    width: 32,
                    height: 32
                ))
                p.lineWidth = 2
                p.stroke()
            }
        }
        return image.jpegData(compressionQuality: 0.82)!
    }

    private static let avatarPNGs: [Data] = (0..<16).map { index in
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: BenchConfig.avatarSize, format: format).image { ctx in
            let rect = CGRect(origin: .zero, size: BenchConfig.avatarSize)
            UIBezierPath(ovalIn: rect).addClip()
            let hue = CGFloat(index) / 16
            let top = UIColor(hue: hue, saturation: 0.6, brightness: 0.92, alpha: 1)
            let bottom = UIColor(hue: hue, saturation: 0.85, brightness: 0.55, alpha: 1)
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [top.cgColor, bottom.cgColor] as CFArray,
                locations: [0, 1]
            )!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: rect.height), options: [])
        }
        return image.pngData()!
    }

    static func warmUp() {
        _ = photoJPEGs.count
        _ = avatarPNGs.count
    }

    static func encodedData(for url: URL) -> Data? {
        let index = Int(url.lastPathComponent) ?? 0
        if url.host == "avatar" {
            return avatarPNGs[abs(index) % avatarPNGs.count]
        }
        return photoJPEGs[abs(index) % photoJPEGs.count]
    }

    /// Decodes compressed JPEG/PNG data into a display-ready `UIImage` off the main thread.
    static func decodeImage(for url: URL) -> UIImage? {
        guard let data = encodedData(for: url),
              let raw = UIImage(data: data, scale: 3) else { return nil }
        return raw.preparingForDisplay() ?? raw
    }
}

/// Generates a tiny valid local H.264 `.mp4` once for deterministic `VideoNode` / `ASVideoNode`
/// benchmarking (real `AVAsset` / `AVPlayer` / `AVPlayerLayer` without external network flakiness).
enum BenchVideoAsset {
    static let url: URL = {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("kime-bench-clip.mp4")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            return fileURL
        }
        generateClip(at: fileURL)
        return fileURL
    }()

    private static func generateClip(at url: URL) {
        try? FileManager.default.removeItem(at: url)
        let width = 320, height = 180
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
            fatalError("Failed to create AVAssetWriter")
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let fps: Int32 = 15
        let frames = 10
        let sem = DispatchSemaphore(value: 0)
        var frameIndex = 0
        let queue = DispatchQueue(label: "dev.kime.bench.videogen")
        input.requestMediaDataWhenReady(on: queue) {
            while input.isReadyForMoreMediaData, frameIndex < frames {
                var pb: CVPixelBuffer?
                if let pool = adaptor.pixelBufferPool {
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
                }
                if let pb {
                    CVPixelBufferLockBaseAddress(pb, [])
                    if let base = CVPixelBufferGetBaseAddress(pb) {
                        let bytes = base.assumingMemoryBound(to: UInt8.self)
                        let stride = CVPixelBufferGetBytesPerRow(pb)
                        let val = UInt8((frameIndex * 24 + 30) & 0xFF)
                        for y in 0..<height {
                            memset(bytes + y * stride, Int32(val), width * 4)
                        }
                    }
                    CVPixelBufferUnlockBaseAddress(pb, [])
                    let time = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
                    adaptor.append(pb, withPresentationTime: time)
                }
                frameIndex += 1
            }
            if frameIndex >= frames {
                input.markAsFinished()
                writer.finishWriting { sem.signal() }
            }
        }
        sem.wait()
    }
}

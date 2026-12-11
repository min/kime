import Foundation
import ImageIO
@testable import KimeKingfisher
import KimeNodes
import Kingfisher
import Synchronization
import UIKit
import UniformTypeIdentifiers

// Test helpers: a `URLProtocol` stub for Kingfisher's downloader session (no network), managers with
// their own downloader and cache, generated test images, an event recorder and polling.

// MARK: - Polling

/// Polls `condition` until it holds or `timeout` passes; returns whether it held.
@discardableResult func eventually(timeout: Duration = .seconds(10), _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while !condition() {
        if ContinuousClock.now > deadline {
            return false
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// A URL unique to the calling test.
func uniqueURL(_ name: String = "image.png") -> URL {
    URL(string: "https://kime-kingfisher-test.invalid/\(UUID().uuidString)/\(name)")!
}

// MARK: - Images

enum TestImages {
    /// A PNG of `width` x `height` pixels.
    static func png(width: Int = 40, height: Int = 30) -> Data {
        image(width: width, height: height).pngData() ?? Data()
    }

    /// A progressive JPEG with enough detail that its first half decodes to a preview.
    static func progressiveJPEG(width: Int = 512, height: Int = 512) -> Data {
        encode(image(width: width, height: height, noisy: true).cgImage!, type: .jpeg, properties: [
            kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: true],
            kCGImageDestinationLossyCompressionQuality: 0.95,
        ])
    }

    /// A baseline (non-progressive) JPEG.
    static func baselineJPEG(width: Int = 512, height: Int = 512) -> Data {
        encode(image(width: width, height: height, noisy: true).cgImage!, type: .jpeg, properties: [
            kCGImageDestinationLossyCompressionQuality: 0.95,
        ])
    }

    /// An animated GIF of `frames` frames, `delay` seconds each, looping forever.
    static func animatedGIF(frames: Int = 3, delay: Double = 0.05) -> Data {
        animated(
            type: .gif,
            frames: frames,
            container: [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]],
            frame: [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]]
        )
    }

    /// An APNG of `frames` frames, `delay` seconds each, playing twice.
    static func animatedPNG(frames: Int = 3, delay: Double = 0.05) -> Data {
        animated(
            type: .png,
            frames: frames,
            container: [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 2]],
            frame: [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]]
        )
    }

    static func image(width: Int, height: Int, color: UIColor = .orange, noisy: Bool = false) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            guard noisy else { return }
            var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
            for y in stride(from: 0, to: height, by: 4) {
                for x in stride(from: 0, to: width, by: 4) {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    UIColor(hue: CGFloat(seed >> 40 & 0xFF) / 255, saturation: 0.8, brightness: 0.9, alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
    }

    private static func animated(
        type: UTType,
        frames: Int,
        container: [CFString: Any],
        frame: [CFString: Any]
    ) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil)!
        CGImageDestinationSetProperties(destination, container as CFDictionary)
        let colors: [UIColor] = [.red, .green, .blue, .yellow]
        for index in 0..<frames {
            let image = image(width: 16, height: 16, color: colors[index % colors.count]).cgImage!
            CGImageDestinationAddImage(destination, image, frame as CFDictionary)
        }
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private static func encode(_ image: CGImage, type: UTType, properties: [CFString: Any]) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}

extension Data {
    /// The data split into `count` nearly equal chunks.
    func chunks(_ count: Int) -> [Data] {
        guard count > 1, !isEmpty else { return [self] }
        let size = (self.count + count - 1) / count
        return stride(from: 0, to: self.count, by: size).map { subdata(in: $0..<Swift.min($0 + size, self.count)) }
    }
}

extension UIImage {
    var pixelSize: CGSize {
        CGSize(width: cgImage?.width ?? 0, height: cgImage?.height ?? 0)
    }
}

// MARK: - URLProtocol stub

/// Serves registered responses to a `URLSession` whose configuration lists it in `protocolClasses`.
/// It has no stored state: everything lives in the static, lock-guarded registry keyed by URL (each
/// test uses unique URLs), so no unsafe annotation is needed.
final class StubURLProtocol: URLProtocol {
    struct Stub: Sendable {
        var statusCode = 200
        /// The body, delivered chunk by chunk.
        var chunks: [Data] = []
        /// When false, the body is delivered but loading never finishes (until stopped).
        var completes = true
        /// When true, loading waits after the first chunk until `resume(_:)` (or `stopLoading`).
        var pausesAfterFirstChunk = false
    }

    struct Record: Sendable {
        var starts = 0
        var stops = 0
        /// `URLSessionTask.priority` seen at each start.
        var startPriorities: [Float] = []
        var headers: [[String: String]] = []
        var isResumed = false
    }

    private struct Entry: Sendable {
        var stub: Stub
        var record = Record()
    }

    private static let registry = Mutex<[URL: Entry]>([:])

    static func register(_ stub: Stub, for url: URL) {
        registry.withLock { $0[url] = Entry(stub: stub) }
    }

    static func record(for url: URL) -> Record {
        registry.withLock { $0[url]?.record ?? Record() }
    }

    static func resume(_ url: URL) {
        registry.withLock { $0[url]?.record.isResumed = true }
    }

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let url = request.url else { return false }
        return registry.withLock { $0[url] != nil }
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let priority = task?.priority ?? -1
        let headers = request.allHTTPHeaderFields ?? [:]
        let entry = Self.registry.withLock { registry -> Entry? in
            registry[url]?.record.starts += 1
            registry[url]?.record.startPriorities.append(priority)
            registry[url]?.record.headers.append(headers)
            return registry[url]
        }
        guard let stub = entry?.stub else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
            return
        }
        let length = stub.chunks.reduce(0) { $0 + $1.count }
        let response = HTTPURLResponse(
            url: url,
            statusCode: stub.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Length": "\(length)"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for (index, chunk) in stub.chunks.enumerated() {
            client?.urlProtocol(self, didLoad: chunk)
            if index == 0, stub.pausesAfterFirstChunk {
                // startLoading is synchronous: poll until the test resumes (or the load stops).
                let deadline = Date(timeIntervalSinceNow: 30)
                while Date() < deadline {
                    let record = Self.record(for: url)
                    if record.isResumed || record.stops > 0 {
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.005)
                }
                if Self.record(for: url).stops > 0 {
                    return
                }
            }
        }
        if stub.completes {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        guard let url = request.url else { return }
        Self.registry.withLock { $0[url]?.record.stops += 1 }
    }
}

// MARK: - Managers

/// A manager whose downloader goes through `StubURLProtocol` and whose cache lives in a fresh
/// directory.
func makeManager() throws -> KingfisherManager {
    let name = "kime-kingfisher-tests-\(UUID().uuidString)"
    let downloader = Kingfisher.ImageDownloader(name: name)
    downloader.sessionConfiguration = StubURLProtocol.configuration()
    let cache = try Kingfisher.ImageCache(name: name, cacheDirectoryURL: FileManager.default.temporaryDirectory)
    return KingfisherManager(downloader: downloader, cache: cache)
}

// MARK: - Event recording

/// Collects the events of a load started with `ImageLoader.startLoading(request:onEvent:)`.
final class EventRecorder: Sendable {
    enum Entry: Sendable {
        case progress(Double)
        case preview(UIImage, Double)
    }

    private let entries = Mutex<[Entry]>([])

    /// The event handler to pass to `startLoading`.
    var handler: @Sendable (ImageLoadEvent) -> Void {
        { [self] event in
            let entry: Entry = switch event {
            case .progress(let value): .progress(value)
            case .preview(let image, let progress): .preview(image, progress)
            }
            entries.withLock { $0.append(entry) }
        }
    }

    var all: [Entry] {
        entries.withLock { $0 }
    }

    var progress: [Double] {
        all.compactMap {
            if case .progress(let value) = $0 {
                value
            } else {
                nil
            }
        }
    }

    var previews: [UIImage] {
        all.compactMap {
            if case .preview(let image, _) = $0 {
                image
            } else {
                nil
            }
        }
    }
}

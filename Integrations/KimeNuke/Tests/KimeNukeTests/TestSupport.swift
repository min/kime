import Foundation
import ImageIO
import KimeNodes
@testable import KimeNuke
import Nuke
import Synchronization
import UIKit
import UniformTypeIdentifiers

// Test helpers: a scriptable Nuke `DataLoading` (no network), a `URLProtocol` stub for the real
// `DataLoader`, generated test images, an event recorder and polling.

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
    URL(string: "https://kime-nuke-test.invalid/\(UUID().uuidString)/\(name)")!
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

    /// An animated GIF of `frames` frames, `delay` seconds each, looping forever.
    static func animatedGIF(frames: Int = 3, delay: Double = 0.05) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames, nil)!
        CGImageDestinationSetProperties(
            destination,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        )
        let colors: [UIColor] = [.red, .green, .blue, .yellow]
        for index in 0..<frames {
            let frame = image(width: 16, height: 16, color: colors[index % colors.count]).cgImage!
            CGImageDestinationAddImage(
                destination,
                frame,
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
            )
        }
        CGImageDestinationFinalize(destination)
        return data as Data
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

// MARK: - Mock data loader

/// A scriptable `DataLoading`: serves registered responses chunk by chunk from a task, optionally
/// pausing after the first chunk, and records starts, cancellations and request headers.
final class MockDataLoader: DataLoading {
    struct Response: Sendable {
        var statusCode = 200
        var chunks: [Data]
        /// When false, loading never completes (until cancelled).
        var completes = true
        /// When true, loading waits after the first chunk until `resume(_:)`.
        var pausesAfterFirstChunk = false
    }

    struct Record: Sendable {
        var starts = 0
        var cancellations = 0
        var headers: [[String: String]] = []
        var isResumed = false
    }

    private struct State: Sendable {
        var responses: [URL: Response] = [:]
        var records: [URL: Record] = [:]
    }

    private let state = Mutex(State())

    func register(_ response: Response, for url: URL) {
        state.withLock { $0.responses[url] = response }
    }

    func record(for url: URL) -> Record {
        state.withLock { $0.records[url] ?? Record() }
    }

    /// Lets a paused load deliver the rest.
    func resume(_ url: URL) {
        state.withLock { $0.records[url, default: Record()].isResumed = true }
    }

    func loadData(
        with request: URLRequest,
        didReceiveData: @escaping @Sendable (Data, URLResponse) -> Void,
        completion: @escaping @Sendable ((any Error)?) -> Void
    ) -> any Cancellable {
        let url = request.url!
        let headers = request.allHTTPHeaderFields ?? [:]
        let response = state.withLock { state -> Response? in
            state.records[url, default: Record()].starts += 1
            state.records[url, default: Record()].headers.append(headers)
            return state.responses[url]
        }
        let load = MockLoad { [weak self] in
            self?.state.withLock { $0.records[url, default: Record()].cancellations += 1 }
        }
        Task {
            guard let response else {
                completion(URLError(.fileDoesNotExist))
                return
            }
            let length = response.chunks.reduce(0) { $0 + $1.count }
            let urlResponse = HTTPURLResponse(
                url: url,
                statusCode: response.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Length": "\(length)"]
            )!
            // As the default `DataLoader`: an unacceptable status fails before the body is delivered.
            guard (200..<300).contains(response.statusCode) else {
                completion(DataLoader.Error.statusCodeUnacceptable(response.statusCode))
                return
            }
            for (index, chunk) in response.chunks.enumerated() {
                guard !load.isCancelled else { return }
                didReceiveData(chunk, urlResponse)
                if index == 0, response.pausesAfterFirstChunk {
                    await eventually(timeout: .seconds(30)) { load.isCancelled || self.record(for: url).isResumed }
                }
            }
            guard response.completes else { return }
            guard !load.isCancelled else { return }
            completion(nil)
        }
        return load
    }
}

/// One mock load; cancelling it records the cancellation once.
final class MockLoad: Cancellable {
    private let cancelled = Mutex(false)
    private let onCancel: @Sendable () -> Void

    init(onCancel: @escaping @Sendable () -> Void) {
        self.onCancel = onCancel
    }

    var isCancelled: Bool {
        cancelled.withLock { $0 }
    }

    func cancel() {
        let first = cancelled.withLock { cancelled -> Bool in
            defer { cancelled = true }
            return !cancelled
        }
        if first {
            onCancel()
        }
    }
}

// MARK: - URLProtocol stub

/// Serves registered responses to the real Nuke `DataLoader` (no network). State lives in a static,
/// lock-guarded registry keyed by URL, so no unsafe annotation is needed.
final class StubURLProtocol: URLProtocol {
    struct Stub: Sendable {
        var statusCode = 200
        var body = Data()
    }

    private static let registry = Mutex<[URL: Stub]>([:])

    static func register(_ stub: Stub, for url: URL) {
        registry.withLock { $0[url] = stub }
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
        guard let url = request.url, let stub = Self.registry.withLock({ $0[url] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
            return
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: stub.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Length": "\(stub.body.count)"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Pipelines

/// A pipeline with `loader`, its own memory cache, and optionally a disk cache in a fresh directory.
func makePipeline(
    loader: any DataLoading,
    diskCache: Bool = false,
    progressive: Bool = false
) throws -> ImagePipeline {
    var configuration = ImagePipeline.Configuration(dataLoader: loader)
    configuration.imageCache = Nuke.ImageCache()
    if diskCache {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kime-nuke-tests-\(UUID().uuidString)")
        configuration.dataCache = try DataCache(path: directory)
    }
    configuration.isProgressiveDecodingEnabled = progressive
    configuration.progressiveDecodingInterval = 0
    return ImagePipeline(configuration: configuration)
}

// MARK: - Event recording

/// Collects the progress and previews a load reports.
final class EventRecorder: Sendable {
    private let events = Mutex<[ImageLoadEvent]>([])

    /// The handler to pass to `startLoading(request:onEvent:)`.
    var handler: @Sendable (ImageLoadEvent) -> Void {
        { [self] event in events.withLock { $0.append(event) } }
    }

    var progress: [Double] {
        events.withLock { $0 }.compactMap {
            if case .progress(let value) = $0 {
                value
            } else {
                nil
            }
        }
    }

    var previews: [UIImage] {
        events.withLock { $0 }.compactMap {
            if case .preview(let image, _) = $0 {
                image
            } else {
                nil
            }
        }
    }
}

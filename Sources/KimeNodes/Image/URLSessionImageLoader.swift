import Foundation
import ImageIO
import KimeCore
import Synchronization
import UIKit

/// The default `URLSession`-based image loader.
public final class URLSessionImageLoader: ImageLoader {
    public static let shared = URLSessionImageLoader()

    let session: URLSession
    let contexts = Mutex<[URL: BasicImageDownloaderContext]>([:])

    public init(configuration: URLSessionConfiguration = .default) {
        session = URLSession(configuration: configuration)
    }

    public func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        let clock = ContinuousClock()
        let start = clock.now
        let fetched: FetchedData = if request.url.isFileURL {
            try await FetchedData(
                data: Task.detached(priority: .utility) { try Data(contentsOf: request.url) }.value,
                source: .file
            )
        } else {
            try await fetch(request.url, context: context)
        }
        try Task.checkCancellation()
        return try ImageResponse(
            content: Self.decode(fetched.data, for: request),
            source: fetched.source,
            dataSize: fetched.data.count,
            duration: start.duration(to: clock.now)
        )
    }

    package func context(for url: URL) -> BasicImageDownloaderContext {
        contexts.withLock { contexts in
            if let context = contexts[url], context.isLive {
                return context
            }
            let context = BasicImageDownloaderContext(url: url) { [weak self] url in
                self?.removeContextIfDone(for: url)
            }
            contexts[url] = context
            return context
        }
    }

    // MARK: - Fetching

    struct FetchedData: Sendable {
        var data: Data
        var source: ImageSource
    }

    private func fetch(_ url: URL, context loadContext: ImageLoadContext) async throws -> FetchedData {
        let subscriberID = BasicImageDownloaderContext.SubscriberID.next()
        let registration = Mutex<(context: BasicImageDownloaderContext?, isCancelled: Bool)>((nil, false))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<FetchedData, any Error>) in
                let subscriber = BasicImageDownloaderContext.Subscriber(
                    id: subscriberID,
                    loadContext: loadContext,
                    continuation: continuation,
                    priority: loadContext.priority
                )
                var context = context(for: url)
                while !context.addSubscriber(subscriber) {
                    context = self.context(for: url)
                }
                let joined = context
                let wasCancelled = registration.withLock { registration -> Bool in
                    registration.context = joined
                    return registration.isCancelled
                }
                if wasCancelled {
                    joined.removeSubscriber(subscriberID)
                    return
                }

                let session = session
                let initialPriority = joined.highestPriority ?? loadContext.priority
                let newTask = joined.createSessionTaskIfNecessary {
                    let task = session.dataTask(with: url)
                    task.priority = Self.sessionTaskPriority(for: initialPriority)
                    task.delegate = BasicImageDownloadTaskDelegate(context: joined)
                    return task
                }
                newTask?.resume()
                loadContext.onPriorityChange { [weak joined] priority in
                    guard let joined, joined.setPriority(priority, for: subscriberID) else { return }
                    joined.updateSessionTaskPriority()
                }
            }
        } onCancel: {
            let context = registration.withLock { registration -> BasicImageDownloaderContext? in
                registration.isCancelled = true
                return registration.context
            }
            context?.removeSubscriber(subscriberID)
        }
    }

    private func removeContextIfDone(for url: URL) {
        contexts.withLock { contexts in
            if let context = contexts[url], !context.isLive {
                contexts[url] = nil
            }
        }
    }

    static func sessionTaskPriority(for priority: ImageLoadPriority) -> Float {
        switch priority {
        case .preload: URLSessionTask.lowPriority
        case .imminent: URLSessionTask.defaultPriority
        case .visible: URLSessionTask.highPriority
        }
    }

    // MARK: - Decoding

    static func decode(_ data: Data, for request: ImageRequest) throws -> ImageContent {
        guard let source = CGImageSourceCreateWithData(
            data as CFData,
            [kCGImageSourceShouldCache: false] as CFDictionary
        ),
            CGImageSourceGetCount(source) > 0 else { throw ImageLoadingError.undecodableData }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let maxPixelSize = request.decodingMaxPixelSize(imagePixelSize: Self.orientedPixelSize(properties))

        if CGImageSourceGetCount(source) > 1,
           let animated = ImageIOAnimatedImage(
               data: data,
               maxPixelSize: maxPixelSize,
               scale: maxPixelSize == nil ? 1 : request.scale
           ) {
            return .animated(image: animated)
        }

        if let maxPixelSize {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return .still(image: UIImage(cgImage: thumbnail, scale: request.scale, orientation: .up))
            }
        }
        guard let image = UIImage(data: data) else { throw ImageLoadingError.undecodableData }
        return .still(image: image)
    }

    private static func orientedPixelSize(_ properties: [CFString: Any]) -> CGSize {
        let width = properties[kCGImagePropertyPixelWidth] as? Double ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Double ?? 0
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}

/// Something a download context can cancel; `URLSessionTask` conforms (a seam for tests).
package protocol DownloadTaskCancelling: AnyObject, Sendable {
    func cancel()
}

extension URLSessionTask: DownloadTaskCancelling {}

/// The state of one URL's download shared by every load of it.
package final class BasicImageDownloaderContext: Sendable {
    struct SubscriberID: Sendable, Hashable {
        let rawValue: UInt64
        static func next() -> SubscriberID {
            SubscriberID(rawValue: counter.add(1, ordering: .relaxed).newValue)
        }

        private static let counter = Atomic<UInt64>(0)
    }

    struct Subscriber: Sendable {
        let id: SubscriberID
        let loadContext: ImageLoadContext
        let continuation: CheckedContinuation<URLSessionImageLoader.FetchedData, any Error>
        var priority: ImageLoadPriority
    }

    struct State: Sendable {
        var isCancelled = false
        var isCompleted = false
        weak var sessionTask: (any DownloadTaskCancelling)?
        var subscribers: [Subscriber] = []
    }

    package let url: URL
    let state = Mutex(State())
    let onCancel: @Sendable (URL) -> Void

    init(url: URL, onCancel: @escaping @Sendable (URL) -> Void) {
        self.url = url
        self.onCancel = onCancel
    }

    package var sessionTask: (any DownloadTaskCancelling)? {
        get { state.withLock { $0.sessionTask } }
        set { state.withLock { $0.sessionTask = newValue } }
    }

    package var isCancelled: Bool {
        state.withLock { $0.isCancelled }
    }

    var isLive: Bool {
        state.withLock { !$0.isCancelled && !$0.isCompleted }
    }

    var highestPriority: ImageLoadPriority? {
        state.withLock { $0.subscribers.map(\.priority).max() }
    }

    package func cancel() {
        let (task, subscribers) = state.withLock { state -> ((any DownloadTaskCancelling)?, [Subscriber]) in
            state.isCancelled = true
            defer { state.subscribers = [] }
            return (state.sessionTask, state.subscribers)
        }
        task?.cancel()
        onCancel(url)
        for subscriber in subscribers {
            subscriber.continuation.resume(throwing: CancellationError())
        }
    }

    @discardableResult func addSubscriber(_ subscriber: Subscriber) -> Bool {
        state.withLock { state in
            guard !state.isCancelled, !state.isCompleted else { return false }
            state.subscribers.append(subscriber)
            return true
        }
    }

    @discardableResult func removeSubscriber(_ id: SubscriberID) -> Bool {
        let (removed, wasLast) = state.withLock { state -> (Subscriber?, Bool) in
            guard let index = state.subscribers.firstIndex(where: { $0.id == id }) else { return (nil, false) }
            let removed = state.subscribers.remove(at: index)
            return (removed, state.subscribers.isEmpty && !state.isCompleted && !state.isCancelled)
        }
        removed?.continuation.resume(throwing: CancellationError())
        if wasLast {
            cancel()
        } else if removed != nil {
            updateSessionTaskPriority()
        }
        return removed != nil
    }

    func performProgress(_ progress: Double) {
        for loadContext in state.withLock({ $0.subscribers.map(\.loadContext) }) {
            loadContext.report(event: .progress(value: progress))
        }
    }

    func complete(with result: Result<URLSessionImageLoader.FetchedData, any Error>) {
        let subscribers = state.withLock { state -> [Subscriber] in
            guard !state.isCompleted else { return [] }
            state.isCompleted = true
            state.sessionTask = nil
            defer { state.subscribers = [] }
            return state.subscribers
        }
        onCancel(url)
        for subscriber in subscribers {
            subscriber.continuation.resume(with: result)
        }
    }

    func createSessionTaskIfNecessary(_ make: () -> URLSessionTask) -> URLSessionTask? {
        state.withLock { state in
            guard !state.isCancelled, !state.isCompleted, state.sessionTask == nil else { return nil }
            let task = make()
            state.sessionTask = task
            return task
        }
    }

    func setPriority(_ priority: ImageLoadPriority, for id: SubscriberID) -> Bool {
        state.withLock { state in
            guard let index = state.subscribers.firstIndex(where: { $0.id == id }) else { return false }
            state.subscribers[index].priority = priority
            return true
        }
    }

    func updateSessionTaskPriority() {
        let (task, priority) = state.withLock { state in
            (state.sessionTask as? URLSessionTask, state.subscribers.map(\.priority).max())
        }
        if let task, let priority {
            task.priority = URLSessionImageLoader.sessionTaskPriority(for: priority)
        }
    }
}

/// The delegate of one session task: accumulates the body, reports progress, and completes the context.
final class BasicImageDownloadTaskDelegate: NSObject, URLSessionDataDelegate, Sendable {
    private struct Buffer: Sendable {
        var data = Data()
        var lastProgress: Double = 0
        var isFromLocalCache = false
    }

    private let context: BasicImageDownloaderContext
    private let buffer = Mutex(Buffer())

    init(context: BasicImageDownloaderContext) {
        self.context = context
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let expected = dataTask.countOfBytesExpectedToReceive
        let progress = buffer.withLock { buffer -> Double? in
            buffer.data.append(data)
            guard expected > 0 else { return nil }
            let progress = min(max(Double(buffer.data.count) / Double(expected), buffer.lastProgress), 1)
            buffer.lastProgress = progress
            return progress
        }
        if let progress {
            context.performProgress(progress)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let isFromLocalCache = metrics.transactionMetrics.last?.resourceFetchType == .localCache
        buffer.withLock { $0.isFromLocalCache = isFromLocalCache }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error {
            let reported: any Error = (error as? URLError)?.code == .cancelled ? CancellationError() : error
            context.complete(with: .failure(reported))
            return
        }
        if let response = task.response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) {
            context.complete(with: .failure(ImageLoadingError.httpStatus(code: response.statusCode)))
            return
        }
        let (data, isFromLocalCache) = buffer.withLock { ($0.data, $0.isFromLocalCache) }
        context.complete(with: .success(URLSessionImageLoader.FetchedData(
            data: data,
            source: isFromLocalCache ? .diskCache : .network
        )))
    }
}

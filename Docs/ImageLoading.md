# Image loading

`AsyncImageNode` and `MultiplexImageNode` load images through two small protocols: an
`ImageLoader` that loads, and an optional `ImageCache` that answers before the loader is asked.
Kime ships one loader, `URLSessionImageLoader` (URLSession and Image I/O, no third-party code).
Real pipelines plug in through the same protocols. Adapters for Nuke and Kingfisher are in
`Integrations/`.

## The model

```
node ──ImageRequest──▶ ImageCache ──miss──▶ ImageLoader
  ▲                     (memory / disk)       (network, disk, anything)
  └──────────────── ImageResponse: content + source ◀─┘
```

**`ImageRequest`** is what a node needs:

```swift
public struct ImageRequest: Sendable, Hashable {
    public var url: URL
    public var targetSize: CGSize?          // points; nil = whole image
    public var scale: CGFloat               // the node's contentsScale
    public var contentMode: ContentMode     // .fill or .fit
    public var priority: ImageLoadPriority  // .preload < .imminent < .visible, at the start
    public var allowsCaching: Bool          // the node's cachesImage
    public var options: ImageRequestOptions // typed values your app adds

    public var targetPixelSize: CGSize?     // targetSize × scale, rounded up to a size bucket
    public var cacheKey: ImageCacheKey      // URL + bucket + content mode + cache-relevant options
    public func decodingMaxPixelSize(imagePixelSize: CGSize) -> Int?  // for Image I/O thumbnails
}
```

Sizes are rounded up to buckets about 19% apart (2^(n/4) pixels, at least 16), so nodes of nearly
the same size share one decoded image and one cache entry, while a 44 pt avatar and a full-width
header of the same URL get their own.

**`ImageLoader`** loads one request:

```swift
public protocol ImageLoader: Sendable {
    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse
}
```

- Cancellation is task cancellation: when the node no longer needs the image, the task running
  `loadImage` is cancelled. Cancel your own work in `withTaskCancellationHandler`.
- `context.onPriorityChange { priority in … }` calls you at once with the current priority, then on
  every change. Register as soon as you have something to reprioritise; a change the node made in
  the meantime is not lost.
- `context.report(event: .progress(value: 0.4))` and `context.report(event: .preview(image: image, progress: 0.4))`.
  Previews are dropped while the node does not want them (it wants them while visible); check
  `context.wantsPreviews` to skip the work.
- `context.keepsResumeData` says whether the cancellation is a pause (the node left the preload
  range) rather than a goodbye (the URL changed).

**`ImageResponse`** is the result: `content` (`.still(image: UIImage)` or `.animated(image: any AnimatedImage)`),
`source` (`.memoryCache`, `.diskCache`, `.network`, `.file`), and optionally the data size, the
duration and your own `userInfo`.

**`ImageCache`** answers by request:

```swift
public protocol ImageCache: Sendable {
    func cachedImage(request: ImageRequest) async -> ImageResponse?
    func memoryCachedImage(request: ImageRequest) -> ImageResponse?   // default nil
    func store(response: ImageResponse, request: ImageRequest)        // default no-op
    func clearFetchedImage(request: ImageRequest)                     // default no-op
}
```

A pipeline that caches by itself is usually both the loader and the cache, with a no-op `store`.

**`AnimatedImage`** frames are asked for off the main thread, ahead of the play head:

```swift
public protocol AnimatedImage: AnyObject, Sendable {
    var coverImage: UIImage? { get }
    var frameCount: Int { get }
    var loopCount: Int { get }                       // 0 = forever
    func duration(index: Int) -> CFTimeInterval
    func frame(index: Int) async -> CGImage?         // nil = skip this frame
}
```

`ImageIOAnimatedImage(data:maxPixelSize:scale:)` plays GIF, APNG, animated WebP and HEIC
sequences; use it if your pipeline hands you data.

**Per node:**

```swift
node.requestModifier = { request in              // runs off the main thread, last
    request.options[AuthToken.self] = token
}
node.retryPolicy = .exponentialBackoff(maxAttempts: 3)   // default .none
node.onImageLoad = { image, info in … }                  // ImageLoadInfo: source, request, attempts
node.onAnimatedImageLoad = { animated, info in … }
node.onFailure = { error in … }
```

Options are declared once per app:

```swift
enum AuthToken: ImageRequestOption {
    typealias Value = String
    static var affectsCacheKey: Bool { false }   // the same image whoever asks (default true)
}
```

**Defaults:** `ImageLoading.set(loader:cache:)` sets what nodes created afterwards
use; `AsyncImageNode(cache:loader:)` overrides it for one node.

## What the node passes, and when

- **Building the request.** When an async image node enters the preload range (or
  `loadImage(url:)` is called), it builds the request from the URL, its size, its
  `contentsScale`, its `contentMode`, its interface state and `cachesImage`, then runs
  `requestModifier`. The size is the measured layout size, else the bounds. Content modes that
  draw the image at its own size (`.center`, `.top`, …) ask for the whole image (`targetSize` nil).
  A node that has no size yet asks for the whole image too.
- **Memory cache.** Before a synchronous display, the node asks `memoryCachedImage(request:)` on the
  main thread. Keep it fast.
- **Cache, then loader.** The load task asks `cachedImage(request:)`, then the loader. A result from
  the loader is passed to `store(response:request:)` when `allowsCaching`.
- **Priority.** `.preload` in the preload range, `.imminent` when display starts, `.visible` while
  visible; changes reach the context of the running load.
- **Cancellation.** URL change: cancelled (`keepsResumeData` false). Leaving the preload range:
  cancelled with `keepsResumeData` true, the image is cleared and `clearFetchedImage(request:)` is
  called. Deinit: cancelled. Each load sees one cancellation.
- **Retries.** After a failure, `retryPolicy` decides whether and when to try again; each attempt
  is a new `loadImage` call.
- **Growing.** When layout makes the node larger than its image's size bucket, the node loads the
  larger size and keeps the current image until it arrives.
- **Multiplex nodes** do the same per identifier and add the identifier to the request
  (`request.options[MultiplexImageIdentifierOption.self]`, not part of the cache key).

## Plugging in Nuke

```swift
import KimeNuke

NukeImageLoader.install()     // ImagePipeline.shared; every node created afterwards uses Nuke
```

The target size becomes Nuke thumbnail options in pixels, so Image I/O decodes straight to the
node's size, and each bucket is its own entry in Nuke's caches. Nuke's `cacheType` becomes the
source, the context's priority becomes `ImageTask.priority`, cancellation cancels the `ImageTask`,
and animations play through Nuke's frame decoder. To add headers or processors, pass a closure
that builds the Nuke request; start from `NukeImageLoader.defaultRequest(for:)`:

```swift
NukeImageLoader.install(pipeline: pipeline) { request in
    var nukeRequest = NukeImageLoader.defaultRequest(for: request)
    nukeRequest.processors = [.roundedCorners(radius: 8)]
    return nukeRequest
}
```

Details and limitations: `Integrations/KimeNuke/README.md`.

## Plugging in Kingfisher

```swift
import KimeKingfisher

KingfisherImageLoader.install()     // KingfisherManager.shared
```

The target size becomes a downsampling processor whose identifier includes the size bucket, so
Kingfisher caches each size separately. Kingfisher's `CacheType` becomes the source, priority and
cancellation reach the download task, and animated images play through `ImageIOAnimatedImage`.
Details and limitations: `Integrations/KimeKingfisher/README.md`.

## A custom loader in 40 lines

A loader over your own HTTP client, downsampling with Kime's helpers:

```swift
import ImageIO
import Kime

final class MyImageLoader: ImageLoader {
    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        var urlRequest = URLRequest(url: request.url)
        if let token = request.options[AuthToken.self] {
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        // URLSession cancels the data task when this task is cancelled.
        let (data, response) = try await session.data(for: urlRequest)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw ImageLoadingError.httpStatus(code: status)
        }
        context.report(event: .progress(value: 1))

        if ImageIOAnimatedImage.isAnimated(data: data), let animated = ImageIOAnimatedImage(data: data, scale: request.scale) {
            return ImageResponse(content: .animated(image: animated), source: .network, dataSize: data.count)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat
        else { throw ImageLoadingError.undecodableData }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: request.decodingMaxPixelSize(imagePixelSize: CGSize(width: width, height: height)) ?? Int(max(width, height)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImageLoadingError.undecodableData
        }
        return ImageResponse(image: UIImage(cgImage: image, scale: request.scale, orientation: .up), source: .network, dataSize: data.count)
    }
}

ImageLoading.set(loader: MyImageLoader(), cache: nil)
```

Not shown: priority (`context.onPriorityChange { task.priority = … }` on a `URLSessionTask` you
create yourself, as `URLSessionImageLoader` does) and progress while bytes arrive.

## Migrating from the URL-only API

| Before | Now |
|---|---|
| `ImageDownloader`, `download(_:) -> ImageDownloadStream` | `ImageLoader.loadImage(request:context:) async throws -> ImageResponse` |
| `ImageDownloadRequest(url:shouldRetry:priority:)` | `ImageRequest(url:targetSize:scale:contentMode:priority:allowsCaching:options:)` |
| `setPriority(_:for:)`, `setWantsProgressImages(_:for:)` | `context.onPriorityChange`, `context.wantsPreviews` (the node drives them through an `ImageLoadHandle`) |
| `prepareForResumption(of:)` | `context.keepsResumeData` when the task is cancelled |
| `.progress`, `.progressImage`, `.finished(DownloadedImage)` | `context.report(event: .progress / .preview)`, return an `ImageResponse` |
| `ImageContainer` (`UIImage`, `Data`) | `ImageContent.still(image:)` / `.animated(image:)` |
| `animatedImage(from:)` on the downloader | return `.animated(image: …)`; `ImageIOAnimatedImage(data:)` if you have data |
| `ImageCache.cachedImage(for: URL)`, `synchronouslyCachedImage(for:)`, `clearFetchedImage(for: URL)` | the same by `ImageRequest` (`memoryCachedImage(request:)`), plus `store(response:request:)` |
| `AnimatedImage.image(at:)` (called on main), `isPlaybackReady`, `frameInterval`, `clearAnimatedImageCache()`, … | `frame(index:) async`; the node buffers frames |
| `NetworkImageNode(cache:downloader:)`, `node.downloader` | `AsyncImageNode(cache:loader:)`, `node.loader` |
| `shouldRetryImageDownload` | `retryPolicy` (default `.none`) |
| `NetworkImageLoadInfo.sourceType` | `ImageLoadInfo.source` (memory / disk / network / file), `request`, `attempts` |
| `DefaultImageLoading.setProviders(downloader:cache:)` | `ImageLoading.set(loader:cache:)` |
| `ImageLoadingError.downloadEndedWithoutImage` | gone: a loader returns a response or throws |
